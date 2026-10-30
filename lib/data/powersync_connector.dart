import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import 'current_household.dart';

/// Whether a PostgREST error should discard the operation rather than retry.
///
/// Fatal errors are permanent: retrying won't fix them and would block the
/// entire upload queue. This includes:
/// - Class 22: data exception (bad value for column type, etc.)
/// - Class 23: integrity constraint violation (unique, FK, check)
/// - 42501: insufficient privilege (RLS denial — the operation is structurally
///   forbidden, e.g. a stale household write that RLS rejects)
///
/// ⚠️ HTTP 401/403 sono deliberatamente **transienti**, non fatali — e prima
/// erano classificati fatali: era una perdita di dati reale, non teorica.
/// Un 401 arriva anche quando il JWT è semplicemente **scaduto** (PWA riaperta
/// dopo più di un'ora in background): Supabase lo rinnova da solo un attimo
/// dopo, ma nel frattempo `uploadData` partiva col token vecchio, ogni riga in
/// coda prendeva 401, veniva "skippata" come permanente e il sync-down
/// successivo la revocava in locale — le spunte fatte al supermercato
/// sparivano, senza alcun errore. Trattarli come transienti fa ritentare
/// PowerSync: al retry `Supabase.instance.client` usa il token già rinnovato e
/// la coda drena. Se il 401/403 è invece davvero permanente (chiave revocata),
/// la coda si ferma e basta: "stalled-and-recoverable beats silently-dropped",
/// lo stesso principio già applicato a PGRST204. La negazione RLS strutturale
/// resta coperta da 42501, che PostgREST allega anche sotto un HTTP 403.
bool isFatalUploadError(PostgrestException e) {
  final code = e.code ?? '';
  return code.startsWith('22') || code.startsWith('23') || code == '42501';
}

// ---------------------------------------------------------------------------
// Batched CRUD sink
// ---------------------------------------------------------------------------

/// Abstraction over Supabase REST calls, enabling bulk operations and testing.
abstract class CrudUploadSink {
  Future<void> upsertRows(String table, List<Map<String, dynamic>> rows);
  Future<void> deleteRows(String table, List<String> ids);
  Future<void> patchRow(String table, String id, Map<String, dynamic> data);
}

/// Default [CrudUploadSink] backed by the live Supabase client.
class SupabaseCrudSink implements CrudUploadSink {
  @override
  Future<void> upsertRows(String table, List<Map<String, dynamic>> rows) =>
      Supabase.instance.client.from(table).upsert(rows);

  @override
  Future<void> deleteRows(String table, List<String> ids) =>
      Supabase.instance.client.from(table).delete().inFilter('id', ids);

  @override
  Future<void> patchRow(String table, String id, Map<String, dynamic> data) =>
      Supabase.instance.client.from(table).update(data).eq('id', id);
}

// ---------------------------------------------------------------------------
// Table ordering (FK constraints)
// ---------------------------------------------------------------------------

/// Ordine genitore→figlio per le FK. Ogni tabella sincronizzata DEVE stare
/// qui: una tabella assente finisce in coda con l'indice di fallback e
/// l'ordinamento dei suoi delete rispetto ai genitori diventa fortuna, non
/// garanzia (è successo a `list_recurring_exclusion`, che per mesi è rimasta
/// fuori — funzionava per coincidenza). Il tripwire in
/// `powersync_connector_test` confronta questa lista con `forkastSchema`.
const _tableOrder = [
  'household',
  'membership',
  'ingredient',
  'tag',
  'dish',
  'dish_tag',
  'dish_ingredient',
  'week_plan',
  'plan_day',
  'plan_day_dish',
  'shopping_list',
  'list_generated_row',
  'list_override',
  'list_manual_item',
  'list_check',
  'list_recurring_exclusion',
  'list_event',
];

/// Visibile solo per il tripwire di copertura in `powersync_connector_test`.
@visibleForTesting
List<String> get uploadTableOrder => List.unmodifiable(_tableOrder);

int _tableIndex(String table) {
  final i = _tableOrder.indexOf(table);
  return i >= 0 ? i : _tableOrder.length;
}

/// True se [op] è un PUT che appartiene a un household diverso da [current].
/// La tabella `household` non ha una colonna household_id: lì l'id di riga È
/// l'household. Un PUT senza household_id nel payload non viene mai scartato.
bool _isForeignHousehold(CrudEntry op, String current) {
  if (op.op != UpdateType.put) return false;
  if (op.table == 'household') return op.id != current;
  final rowHousehold = op.opData?['household_id'];
  return rowHousehold is String && rowHousehold != current;
}

// ---------------------------------------------------------------------------
// Batch processing
// ---------------------------------------------------------------------------

/// Groups ops by table+type, executes bulk requests respecting FK order,
/// and isolates fatal rows without blocking the queue.
///
/// Upserts and patches run in parent→child order; deletes run in
/// child→parent order. Calls [batch.complete()] once after all ops.
///
/// ⚠️ Il raggruppamento riordina le operazioni (tutti gli upsert, poi tutti i
/// delete), e questo cambia l'esito SOLO quando un id viene cancellato e POI
/// riscritto. Con gli id deterministici del batch FR-36 succede: elimina un
/// piatto importato, poi "Rilancia import ricette" lo ricrea con lo STESSO id
/// nella stessa sessione offline — la coda contiene `delete X` seguito da
/// `put X`. Raggruppando, l'upsert correrebbe PRIMA e il delete DOPO: il
/// server finirebbe senza il piatto, e il sync-down lo cancellerebbe anche in
/// locale — il piatto appena reimportato sparirebbe da solo. In quel caso si
/// rinuncia al bulk e si processa nell'ordine originale della coda, che è
/// FK-valido per costruzione (era l'ordine delle scritture locali).
///
/// Il caso opposto — `put X` (o `patch X`) seguito da `delete X` — NON ha
/// bisogno dell'ordine di coda: raggruppato finisce comunque con X
/// cancellato, che è l'esito giusto. Fino al 30/10/2026 il controllo
/// scattava anche lì, e scattava di continuo: con le righe generate della
/// lista a id casuali, due rigenerazioni nella stessa coda (la prima inserisce
/// X, la seconda lo cancella) mandavano TUTTO il batch riga per riga — 63
/// righe di lista diventavano ~130 richieste e 15 secondi, durante i quali
/// l'altro telefono vedeva il piatto nuovo ma non la lista nuova, e la
/// rigenerava a sua volta: è così che sono nate le liste doppie.
@visibleForTesting
Future<void> processCrudBatch(CrudBatch batch, CrudUploadSink sink,
    {String? currentHouseholdId}) async {
  final upserts = <String, List<CrudEntry>>{};
  final patches = <String, List<CrudEntry>>{};
  final deletes = <String, List<CrudEntry>>{};
  final kept = <CrudEntry>[];

  var foreignSkipped = 0;
  for (final op in batch.crud) {
    // Skip client-side, a costo zero, dei PUT destinati a un household che
    // non è (più) quello del device — tipicamente il seed accodato per
    // l'household di bootstrap che il redeem del pairing ha CANCELLATO dal
    // server. Caricarli è inutile per costruzione: il server li respinge
    // (FK/RLS) e il fallback per-riga li sconterebbe a ~una richiesta HTTP
    // l'una (04/08/2026: ~30k richieste, ore di coda che bloccavano anche i
    // download). Solo i PUT portano household_id nel payload; PATCH/DELETE di
    // righe inesistenti server-side sono già no-op innocui via PostgREST.
    if (currentHouseholdId != null && _isForeignHousehold(op, currentHouseholdId)) {
      foreignSkipped++;
      continue;
    }
    kept.add(op);
    switch (op.op) {
      case UpdateType.put:
        (upserts[op.table] ??= []).add(op);
      case UpdateType.patch:
        (patches[op.table] ??= []).add(op);
      case UpdateType.delete:
        (deletes[op.table] ??= []).add(op);
    }
  }
  if (foreignSkipped > 0) {
    developer.log(
      'Scartate $foreignSkipped op destinate a un household abbandonato',
      name: 'SupabaseConnector',
    );
  }

  if (_rewritesAfterDelete(kept)) {
    await _processInOrder(batch, kept, sink);
    return;
  }

  // Upserts + patches: parent tables first.
  final upTables = {...upserts.keys, ...patches.keys}.toList()
    ..sort((a, b) => _tableIndex(a).compareTo(_tableIndex(b)));

  for (final table in upTables) {
    final ups = upserts[table];
    if (ups != null) await _upsertBatch(sink, table, ups);
    final pats = patches[table];
    if (pats != null) await _patchBatch(sink, table, pats);
  }

  // Deletes: child tables first (reverse FK order).
  final delTables = deletes.keys.toList()
    ..sort((a, b) => _tableIndex(b).compareTo(_tableIndex(a)));

  for (final table in delTables) {
    await _deleteBatch(sink, table, deletes[table]!);
  }

  await batch.complete();
}

/// True se in [ops] (in ordine di coda) un id viene cancellato e poi
/// riscritto da un PUT o un PATCH: l'unica forma che il raggruppamento
/// sbaglierebbe (vedi [processCrudBatch]).
bool _rewritesAfterDelete(List<CrudEntry> ops) {
  final deleted = <String>{};
  for (final op in ops) {
    final key = '${op.table}/${op.id}';
    if (op.op == UpdateType.delete) {
      deleted.add(key);
    } else if (deleted.contains(key)) {
      return true;
    }
  }
  return false;
}

/// Percorso lento per il caso delete-then-recreate: ogni operazione viene
/// eseguita singolarmente, nell'ordine esatto della coda locale. Niente bulk,
/// ma preserva la causalità (il delete di X resta PRIMA della sua ricreazione).
/// [ops] sono le operazioni del batch già filtrate (household abbandonati).
Future<void> _processInOrder(
    CrudBatch batch, List<CrudEntry> ops, CrudUploadSink sink) async {
  for (final op in ops) {
    try {
      switch (op.op) {
        case UpdateType.put:
          await sink.upsertRows(op.table, [_entryToRow(op)]);
        case UpdateType.patch:
          await sink.patchRow(op.table, op.id, op.opData ?? {});
        case UpdateType.delete:
          await sink.deleteRows(op.table, [op.id]);
      }
    } on PostgrestException catch (e) {
      if (isFatalUploadError(e)) {
        _logSkipped(op, e);
        continue;
      }
      rethrow;
    }
  }
  await batch.complete();
}

/// Tetto di righe per SINGOLA richiesta HTTP di upsert. Il batch da coda può
/// arrivare a 1000 op (`getCrudBatch(limit: 1000)`), ma spedirle in un'unica
/// POST produce body da ~0,5–1 MB che una rete mobile debole non completa:
/// il client vede `ClientException: Failed to fetch`, PowerSync ritenta la
/// STESSA richiesta enorme all'infinito e la prima sync non finisce mai
/// (incidente live 04/08/2026, upload dei piatti seed su Android). 250 righe
/// ≈ 40–125 KB di body: passa anche su reti povere, e 30k righe restano
/// ~120 richieste invece delle ~300 dei batch da 100.
const _maxRowsPerUpsert = 250;

/// Tetto di id per singola DELETE: gli id viaggiano nell'URL (`inFilter`), e
/// 1000 UUID ≈ 37 KB di query string — oltre i limiti tipici (8–16 KB).
/// 100 id ≈ 3,7 KB, sicuro ovunque.
const _maxIdsPerDelete = 100;

@visibleForTesting
int get maxRowsPerUpsert => _maxRowsPerUpsert;

@visibleForTesting
int get maxIdsPerDelete => _maxIdsPerDelete;

/// Bulk upsert in chunk; on fatal error, falls back to per-row to isolate the
/// bad row (within the failing chunk only).
Future<void> _upsertBatch(
    CrudUploadSink sink, String table, List<CrudEntry> entries) async {
  for (var start = 0; start < entries.length; start += _maxRowsPerUpsert) {
    final chunk = entries.sublist(
        start,
        start + _maxRowsPerUpsert > entries.length
            ? entries.length
            : start + _maxRowsPerUpsert);
    final rows = chunk.map(_entryToRow).toList();
    try {
      await sink.upsertRows(table, rows);
    } on PostgrestException catch (e) {
      if (!isFatalUploadError(e)) rethrow;
      for (var i = 0; i < chunk.length; i++) {
        try {
          await sink.upsertRows(table, [rows[i]]);
        } on PostgrestException catch (rowErr) {
          if (isFatalUploadError(rowErr)) {
            _logSkipped(chunk[i], rowErr);
            continue;
          }
          rethrow;
        }
      }
    }
  }
}

/// Bulk delete in chunk; same fallback strategy as upsert.
Future<void> _deleteBatch(
    CrudUploadSink sink, String table, List<CrudEntry> entries) async {
  for (var start = 0; start < entries.length; start += _maxIdsPerDelete) {
    final chunk = entries.sublist(
        start,
        start + _maxIdsPerDelete > entries.length
            ? entries.length
            : start + _maxIdsPerDelete);
    final ids = chunk.map((e) => e.id).toList();
    try {
      await sink.deleteRows(table, ids);
    } on PostgrestException catch (e) {
      if (!isFatalUploadError(e)) rethrow;
      for (final entry in chunk) {
        try {
          await sink.deleteRows(table, [entry.id]);
        } on PostgrestException catch (rowErr) {
          if (isFatalUploadError(rowErr)) {
            _logSkipped(entry, rowErr);
            continue;
          }
          rethrow;
        }
      }
    }
  }
}

/// Patches stay per-row (partial update can't be grouped safely).
Future<void> _patchBatch(
    CrudUploadSink sink, String table, List<CrudEntry> entries) async {
  for (final entry in entries) {
    try {
      await sink.patchRow(table, entry.id, entry.opData ?? {});
    } on PostgrestException catch (e) {
      if (isFatalUploadError(e)) {
        _logSkipped(entry, e);
        continue;
      }
      rethrow;
    }
  }
}

Map<String, dynamic> _entryToRow(CrudEntry e) {
  final data = Map<String, dynamic>.of(e.opData ?? {});
  data['id'] = e.id;
  return data;
}

void _logSkipped(CrudEntry op, PostgrestException e) {
  // P3.1: the Postgrest message can echo offending column values (e.g. on a
  // constraint violation). Log the full detail only in debug; in release keep
  // it to table + error code, no row data.
  if (kDebugMode) {
    developer.log(
      'Skipping fatally rejected op ${op.op.toJson()} '
      '${op.table}/${op.id}: ${e.code} – ${e.message}',
      name: 'SupabaseConnector',
    );
  } else {
    developer.log(
      'Skipping fatally rejected op on ${op.table} (code ${e.code})',
      name: 'SupabaseConnector',
    );
  }
}

// ---------------------------------------------------------------------------
// Connector
// ---------------------------------------------------------------------------

/// Connects PowerSync to Supabase: provides the credentials (anon token)
/// and flushes the upload queue to the Postgres tables.
class SupabaseConnector extends PowerSyncBackendConnector {
  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return null;
    return PowerSyncCredentials(
      endpoint: AppConfig.powersyncUrl,
      token: session.accessToken,
    );
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    // Default limit is 100 ops per call: draining the FR-36 import
    // (~30k rows) took ~300 queue cycles. 1000 op per giro riduce i cicli;
    // la dimensione della SINGOLA richiesta HTTP resta però limitata da
    // _maxRowsPerUpsert/_maxIdsPerDelete — una POST monolitica da 1000 righe
    // moriva "Failed to fetch" su rete mobile debole e, ritentata identica
    // all'infinito, bloccava la prima sync per sempre (04/08/2026).
    final batch = await database.getCrudBatch(limit: 1000);
    if (batch == null) return;
    await processCrudBatch(batch, SupabaseCrudSink(),
        currentHouseholdId: CurrentHousehold.id);
  }
}
