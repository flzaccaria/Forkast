import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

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
/// delete), e questo è corretto SOLO finché nessun id compare in entrambi i
/// gruppi. Con gli id deterministici del batch FR-36 può succedere: elimina un
/// piatto importato, poi "Rilancia import ricette" lo ricrea con lo STESSO id
/// nella stessa sessione offline — la coda contiene `delete X` seguito da
/// `put X`. Raggruppando, l'upsert correrebbe PRIMA e il delete DOPO: il
/// server finirebbe senza il piatto, e il sync-down lo cancellerebbe anche in
/// locale — il piatto appena reimportato sparirebbe da solo. In quel caso
/// (raro) si rinuncia al bulk e si processa nell'ordine originale della coda,
/// che è FK-valido per costruzione (era l'ordine delle scritture locali).
@visibleForTesting
Future<void> processCrudBatch(CrudBatch batch, CrudUploadSink sink) async {
  final upserts = <String, List<CrudEntry>>{};
  final patches = <String, List<CrudEntry>>{};
  final deletes = <String, List<CrudEntry>>{};

  for (final op in batch.crud) {
    switch (op.op) {
      case UpdateType.put:
        (upserts[op.table] ??= []).add(op);
      case UpdateType.patch:
        (patches[op.table] ??= []).add(op);
      case UpdateType.delete:
        (deletes[op.table] ??= []).add(op);
    }
  }

  final deletedIds =
      deletes.values.expand((l) => l).map((e) => '${e.table}/${e.id}').toSet();
  final conflict = [...upserts.values, ...patches.values]
      .expand((l) => l)
      .any((e) => deletedIds.contains('${e.table}/${e.id}'));
  if (conflict) {
    await _processInOrder(batch, sink);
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

/// Percorso lento per il caso delete-then-recreate: ogni operazione viene
/// eseguita singolarmente, nell'ordine esatto della coda locale. Niente bulk,
/// ma preserva la causalità (il delete di X resta PRIMA della sua ricreazione).
Future<void> _processInOrder(CrudBatch batch, CrudUploadSink sink) async {
  for (final op in batch.crud) {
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

/// Bulk upsert; on fatal error, falls back to per-row to isolate the bad row.
Future<void> _upsertBatch(
    CrudUploadSink sink, String table, List<CrudEntry> entries) async {
  final rows = entries.map(_entryToRow).toList();
  try {
    await sink.upsertRows(table, rows);
  } on PostgrestException catch (e) {
    if (!isFatalUploadError(e)) rethrow;
    for (var i = 0; i < entries.length; i++) {
      try {
        await sink.upsertRows(table, [rows[i]]);
      } on PostgrestException catch (rowErr) {
        if (isFatalUploadError(rowErr)) {
          _logSkipped(entries[i], rowErr);
          continue;
        }
        rethrow;
      }
    }
  }
}

/// Bulk delete; same fallback strategy as upsert.
Future<void> _deleteBatch(
    CrudUploadSink sink, String table, List<CrudEntry> entries) async {
  final ids = entries.map((e) => e.id).toList();
  try {
    await sink.deleteRows(table, ids);
  } on PostgrestException catch (e) {
    if (!isFatalUploadError(e)) rethrow;
    for (final entry in entries) {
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
    // (~30k rows) took ~300 HTTP round-trips. The ops are already grouped
    // into per-table bulk upserts, so a larger batch is the same number of
    // requests per cycle with a bigger payload (~hundreds of KB at 1000).
    final batch = await database.getCrudBatch(limit: 1000);
    if (batch == null) return;
    await processCrudBatch(batch, SupabaseCrudSink());
  }
}
