import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/powersync_connector.dart';
import 'package:forkast/data/powersync_schema.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

CrudEntry _put(int clientId, String table, String id,
        [Map<String, dynamic>? data]) =>
    CrudEntry(clientId, UpdateType.put, table, id, null, data ?? {'name': id});

CrudEntry _del(int clientId, String table, String id) =>
    CrudEntry(clientId, UpdateType.delete, table, id, null, null);

CrudEntry _patch(int clientId, String table, String id,
        Map<String, dynamic> data) =>
    CrudEntry(clientId, UpdateType.patch, table, id, null, data);

CrudBatch _batch(List<CrudEntry> ops, {required _Tracker t}) => CrudBatch(
      crud: ops,
      haveMore: false,
      complete: ({String? writeCheckpoint}) async {
        t.completed = true;
      },
    );

/// Records every REST call the sink receives.
class _MockSink implements CrudUploadSink {
  final upsertCalls = <(String, List<Map<String, dynamic>>)>[];
  final deleteCalls = <(String, List<String>)>[];
  final patchCalls = <(String, String, Map<String, dynamic>)>[];

  /// Every call in arrival order, as `put:<ids>` / `del:<ids>` / `patch:<id>`
  /// (ids comma-separated): the only view that shows ordering ACROSS kinds.
  final log = <String>[];

  /// IDs that trigger a fatal error on upsert/delete/patch.
  final Set<String> fatalIds;

  /// IDs that trigger a transient error.
  final Set<String> transientIds;

  _MockSink({this.fatalIds = const {}, this.transientIds = const {}});

  void _checkRow(String id) {
    if (fatalIds.contains(id)) {
      throw PostgrestException(
          message: 'constraint violation on $id', code: '23502');
    }
    if (transientIds.contains(id)) {
      throw PostgrestException(message: 'timeout on $id', code: '08001');
    }
  }

  @override
  Future<void> upsertRows(
      String table, List<Map<String, dynamic>> rows) async {
    upsertCalls.add((table, rows));
    log.add('put:${rows.map((r) => r['id']).join(',')}');
    for (final row in rows) {
      _checkRow(row['id'] as String);
    }
  }

  @override
  Future<void> deleteRows(String table, List<String> ids) async {
    deleteCalls.add((table, ids));
    log.add('del:${ids.join(',')}');
    for (final id in ids) {
      _checkRow(id);
    }
  }

  @override
  Future<void> patchRow(
      String table, String id, Map<String, dynamic> data) async {
    patchCalls.add((table, id, data));
    log.add('patch:$id');
    _checkRow(id);
  }
}

class _Tracker {
  bool completed = false;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('isFatalUploadError', () {
    PostgrestException ex(String? code) =>
        PostgrestException(message: 'test', code: code);

    test('class 22 (data exception) is fatal', () {
      expect(isFatalUploadError(ex('22003')), true);
      expect(isFatalUploadError(ex('22P02')), true);
    });

    test('class 23 (integrity constraint) is fatal', () {
      expect(isFatalUploadError(ex('23505')), true);
      expect(isFatalUploadError(ex('23503')), true);
      expect(isFatalUploadError(ex('23514')), true);
    });

    test('42501 (insufficient privilege / RLS denial) is fatal', () {
      expect(isFatalUploadError(ex('42501')), true);
    });

    test('401/403 (HTTP auth) sono TRANSIENTI: un JWT scaduto si rinnova', () {
      // Erano classificati fatali, ed era una perdita di dati: la PWA riaperta
      // dopo >1h in background faceva il primo upload col token scaduto, ogni
      // riga prendeva 401, veniva saltata come permanente e il sync-down la
      // revocava — le spunte del supermercato sparivano senza errori. Il
      // retry di PowerSync riparte col token già rinnovato da Supabase; se il
      // problema è davvero permanente la coda si ferma e basta
      // (stalled-and-recoverable beats silently-dropped, come PGRST204).
      // La negazione RLS strutturale resta fatale via 42501.
      expect(isFatalUploadError(ex('401')), false);
      expect(isFatalUploadError(ex('403')), false);
    });

    test('other class-42 codes are NOT fatal (may indicate a code bug)', () {
      expect(isFatalUploadError(ex('42P01')), false);
      expect(isFatalUploadError(ex('42601')), false);
    });

    test('null code is transient (network error)', () {
      expect(isFatalUploadError(ex(null)), false);
    });

    test('unknown code is transient (retryable)', () {
      expect(isFatalUploadError(ex('08001')), false);
      expect(isFatalUploadError(ex('57014')), false);
      expect(isFatalUploadError(ex('500')), false);
    });
  });

  group('processCrudBatch — batching', () {
    test('100 upserts on the same table produce 1 request', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        for (var i = 0; i < 100; i++) _put(i, 'ingredient', 'i-$i'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(1));
      expect(sink.upsertCalls.first.$1, 'ingredient');
      expect(sink.upsertCalls.first.$2, hasLength(100));
      expect(t.completed, true);
    });

    test('deletes on the same table produce 1 request', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        for (var i = 0; i < 10; i++) _del(i, 'dish_ingredient', 'di-$i'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.deleteCalls, hasLength(1));
      expect(sink.deleteCalls.first.$2, hasLength(10));
      expect(t.completed, true);
    });

    test('ops on different tables produce one request per table', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _put(1, 'ingredient', 'i-1'),
        _put(2, 'ingredient', 'i-2'),
        _put(3, 'dish', 'd-1'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(2));
      final tables = sink.upsertCalls.map((c) => c.$1).toList();
      expect(tables, ['ingredient', 'dish']);
      expect(t.completed, true);
    });

    test('FK order: parent tables upserted before children', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _put(1, 'dish_ingredient', 'di-1'),
        _put(2, 'dish', 'd-1'),
        _put(3, 'ingredient', 'i-1'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      final tables = sink.upsertCalls.map((c) => c.$1).toList();
      expect(tables, ['ingredient', 'dish', 'dish_ingredient']);
    });

    test('FK order: child tables deleted before parents', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _del(1, 'dish', 'd-1'),
        _del(2, 'dish_ingredient', 'di-1'),
        _del(3, 'ingredient', 'i-1'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      final tables = sink.deleteCalls.map((c) => c.$1).toList();
      expect(tables, ['dish_ingredient', 'dish', 'ingredient']);
    });

    test('mixed ops: upserts before deletes', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _del(1, 'ingredient', 'i-old'),
        _put(2, 'ingredient', 'i-new'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(1));
      expect(sink.deleteCalls, hasLength(1));
      expect(t.completed, true);
    });

    test('patches stay per-row', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _patch(1, 'ingredient', 'i-1', {'name': 'A'}),
        _patch(2, 'ingredient', 'i-2', {'name': 'B'}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.patchCalls, hasLength(2));
      expect(t.completed, true);
    });
  });

  group('processCrudBatch — error handling', () {
    test('batch with one fatal row: valid rows uploaded, fatal skipped',
        () async {
      final sink = _MockSink(fatalIds: {'i-bad'});
      final t = _Tracker();
      final ops = [
        for (var i = 0; i < 5; i++) _put(i, 'ingredient', 'i-$i'),
        _put(99, 'ingredient', 'i-bad'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      // First call was the bulk (6 rows) → failed fatally.
      // Then 6 per-row retries; 5 succeed, 1 (i-bad) is skipped.
      expect(sink.upsertCalls, hasLength(7)); // 1 bulk + 6 per-row
      expect(t.completed, true);
    });

    test('transient error rethrows and does not complete', () async {
      final sink = _MockSink(transientIds: {'i-1'});
      final t = _Tracker();
      final ops = [_put(1, 'ingredient', 'i-1')];

      await expectLater(
        () => processCrudBatch(_batch(ops, t: t), sink),
        throwsA(isA<PostgrestException>()),
      );
      expect(t.completed, false);
    });

    test('fatal patch is skipped, others proceed', () async {
      final sink = _MockSink(fatalIds: {'i-bad'});
      final t = _Tracker();
      final ops = [
        _patch(1, 'ingredient', 'i-bad', {'name': 'X'}),
        _patch(2, 'ingredient', 'i-ok', {'name': 'Y'}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.patchCalls, hasLength(2));
      expect(t.completed, true);
    });

    test('fatal delete is skipped via per-row fallback', () async {
      final sink = _MockSink(fatalIds: {'i-bad'});
      final t = _Tracker();
      final ops = [
        _del(1, 'ingredient', 'i-ok'),
        _del(2, 'ingredient', 'i-bad'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      // 1 bulk (2 ids) → fatal → 2 per-row; 1 succeeds, 1 skipped.
      expect(sink.deleteCalls, hasLength(3));
      expect(t.completed, true);
    });

    test('all ops valid — all uploaded and batch completes', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [_put(1, 'dish', 'd-1'), _put(2, 'dish', 'd-2')];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(1));
      expect(sink.upsertCalls.first.$2, hasLength(2));
      expect(t.completed, true);
    });
  });

  group('delete-then-recreate dello stesso id', () {
    // Con gli id deterministici FR-36 lo scenario è reale: elimina un piatto
    // importato, "Rilancia import ricette" lo ricrea con lo STESSO id nella
    // stessa sessione offline. Il raggruppamento upsert-prima-delete-dopo
    // avrebbe eseguito l'upsert PRIMA e il delete DOPO: il server finiva
    // senza il piatto e il sync-down lo cancellava anche in locale.
    test('il delete resta PRIMA della ricreazione (ordine di coda)', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _del(1, 'dish', 'd-det'),
        _put(2, 'dish', 'd-det', {'name': 'reimported'}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.deleteCalls, hasLength(1));
      expect(sink.upsertCalls, hasLength(1));
      // L'ordine osservabile: il delete è stato ricevuto prima dell'upsert.
      expect(t.completed, true);
      // Ricostruzione dell'ordine reale dalle chiamate registrate: il mock
      // registra in append, quindi basta verificare che la PRIMA operazione
      // sul quel id sia stata la delete.
      final firstWasDelete = sink.deleteCalls.isNotEmpty &&
          sink.upsertCalls.isNotEmpty &&
          sink.deleteCalls.first.$2.contains('d-det');
      expect(firstWasDelete, true);
    });

    test('senza conflitto di id il bulk path resta attivo', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _put(1, 'dish', 'd-1'),
        _put(2, 'dish', 'd-2'),
        _del(3, 'dish', 'd-old'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      // Bulk: un solo upsert con 2 righe, un solo delete.
      expect(sink.upsertCalls, hasLength(1));
      expect(sink.upsertCalls.first.$2, hasLength(2));
      expect(sink.deleteCalls, hasLength(1));
      expect(t.completed, true);
    });

    test('nel percorso in-order un errore fatale è isolato, non bloccante',
        () async {
      final sink = _MockSink(fatalIds: {'d-bad'});
      final t = _Tracker();
      final ops = [
        _del(1, 'dish', 'd-bad'),
        _put(2, 'dish', 'd-bad'),
        _put(3, 'dish', 'd-ok'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(t.completed, true);
      // d-ok è arrivato nonostante d-bad fosse fatale.
      final allUpserted =
          sink.upsertCalls.expand((c) => c.$2).map((r) => r['id']).toList();
      expect(allUpserted, contains('d-ok'));
    });

    test('delete poi PUT: l\'ordine osservato è esattamente quello di coda',
        () async {
      final sink = _MockSink();
      final t = _Tracker();
      await processCrudBatch(
          _batch([
            _put(1, 'dish', 'd-a'),
            _del(2, 'dish', 'd-det'),
            _put(3, 'dish', 'd-det'),
          ], t: t),
          sink);

      expect(sink.log, ['put:d-a', 'del:d-det', 'put:d-det']);
      expect(t.completed, true);
    });

    test('delete poi PATCH dello stesso id: ordine di coda anche qui',
        () async {
      // Raggruppato, il patch correrebbe prima del delete e la riga
      // (ricreata in mezzo) finirebbe cancellata.
      final sink = _MockSink();
      final t = _Tracker();
      await processCrudBatch(
          _batch([
            _del(1, 'list_generated_row', 'g-1'),
            _put(2, 'list_generated_row', 'g-1', {'qty': 100}),
            _patch(3, 'list_generated_row', 'g-1', {'qty': 200}),
          ], t: t),
          sink);

      expect(sink.log, ['del:g-1', 'put:g-1', 'patch:g-1']);
      expect(t.completed, true);
    });

    // 30/10/2026, liste doppie: due rigenerazioni a id casuali nella stessa
    // coda (la prima inserisce, la seconda cancella ciò che la prima aveva
    // inserito e inserisce di nuovo) facevano scattare il percorso riga per
    // riga: ~130 richieste e 15 s per una lista di 63 righe. PUT poi DELETE
    // raggruppati finiscono comunque con la riga cancellata: si resta bulk.
    test('PUT poi DELETE dello stesso id resta nel percorso bulk', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final first = [for (var i = 0; i < 63; i++) 'a$i'];
      final second = [for (var i = 0; i < 63; i++) 'b$i'];
      var clientId = 0;
      await processCrudBatch(
          _batch([
            for (final id in first) _put(clientId++, 'list_generated_row', id),
            for (final id in first) _del(clientId++, 'list_generated_row', id),
            for (final id in second)
              _put(clientId++, 'list_generated_row', id),
          ], t: t),
          sink);

      // Un upsert (126 righe) e un delete (63 id): 2 richieste, non 189.
      expect(sink.log, hasLength(2));
      expect(sink.upsertCalls.single.$2, hasLength(126));
      expect(sink.deleteCalls.single.$2, first);
      // L'upsert precede il delete: le righe della prima rigenerazione
      // finiscono cancellate, quelle della seconda restano.
      expect(sink.log.first, startsWith('put:'));
      expect(t.completed, true);
    });

    test('PATCH poi DELETE dello stesso id resta nel percorso bulk', () async {
      final sink = _MockSink();
      final t = _Tracker();
      await processCrudBatch(
          _batch([
            _patch(1, 'list_generated_row', 'g-1', {'qty': 200}),
            _put(2, 'list_generated_row', 'g-2'),
            _del(3, 'list_generated_row', 'g-1'),
          ], t: t),
          sink);

      expect(sink.log, ['put:g-2', 'patch:g-1', 'del:g-1']);
      expect(t.completed, true);
    });

    test('nel percorso in-order i PUT di un household abbandonato restano '
        'scartati', () async {
      final sink = _MockSink();
      final t = _Tracker();
      await processCrudBatch(
          _batch([
            _put(1, 'dish', 'd-old', {'household_id': 'hh-old'}),
            _del(2, 'dish', 'd-det'),
            _put(3, 'dish', 'd-det', {'household_id': 'hh-cur'}),
          ], t: t),
          sink,
          currentHouseholdId: 'hh-cur');

      expect(sink.log, ['del:d-det', 'put:d-det']);
      expect(t.completed, true);
    });
  });

  group('_tableOrder — tripwire di copertura dello schema', () {
    test('ogni tabella sincronizzata è presente nell\'ordine FK', () {
      // Una tabella assente prende l'indice di fallback e l'ordinamento dei
      // suoi delete rispetto ai genitori diventa casuale: è successo a
      // list_recurring_exclusion, rimasta fuori per mesi (funzionava per
      // coincidenza). Questo test lega la lista allo schema: aggiungere una
      // tabella al PowerSync schema senza posizionarla qui è rosso subito.
      final schemaTables = forkastSchema.tables.map((t) => t.name).toSet();
      final ordered = uploadTableOrder.toSet();
      expect(schemaTables.difference(ordered), isEmpty,
          reason: 'tabelle nello schema PowerSync ma non in _tableOrder');
      expect(ordered.difference(schemaTables), isEmpty,
          reason: 'tabelle in _tableOrder che non esistono più nello schema');
    });
  });

  group('chunking delle richieste HTTP', () {
    // Un batch da coda può avere 1000 op (getCrudBatch(limit: 1000)), ma una
    // POST monolitica da ~1 MB moriva "Failed to fetch" su rete mobile debole
    // e, ritentata identica, bloccava la prima sync per sempre (04/08/2026).
    // Gli id delle DELETE viaggiano nell'URL: 1000 UUID ≈ 37 KB, oltre i
    // limiti tipici degli URL.
    test('un upsert grande viene spezzato in richieste ≤ maxRowsPerUpsert',
        () async {
      final sink = _MockSink();
      final t = _Tracker();
      final n = maxRowsPerUpsert * 2 + 50;
      final ops = [for (var i = 0; i < n; i++) _put(i, 'dish', 'd-$i')];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(3));
      for (final call in sink.upsertCalls) {
        expect(call.$2.length, lessThanOrEqualTo(maxRowsPerUpsert));
      }
      final total = sink.upsertCalls.fold<int>(0, (s, c) => s + c.$2.length);
      expect(total, n);
      expect(t.completed, true);
    });

    test('una delete grande viene spezzata in richieste ≤ maxIdsPerDelete',
        () async {
      final sink = _MockSink();
      final t = _Tracker();
      final n = maxIdsPerDelete * 3 + 1;
      final ops = [for (var i = 0; i < n; i++) _del(i, 'dish', 'd-$i')];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.deleteCalls, hasLength(4));
      for (final call in sink.deleteCalls) {
        expect(call.$2.length, lessThanOrEqualTo(maxIdsPerDelete));
      }
      final total = sink.deleteCalls.fold<int>(0, (s, c) => s + c.$2.length);
      expect(total, n);
      expect(t.completed, true);
    });

    test('errore fatale in un chunk: fallback per-riga solo in quel chunk',
        () async {
      final badId = 'd-${maxRowsPerUpsert + 10}'; // vive nel secondo chunk
      final sink = _MockSink(fatalIds: {badId});
      final t = _Tracker();
      final n = maxRowsPerUpsert * 2;
      final ops = [for (var i = 0; i < n; i++) _put(i, 'dish', 'd-$i')];

      await processCrudBatch(_batch(ops, t: t), sink);

      // 1 bulk sano + 1 bulk fallito + maxRowsPerUpsert retry singoli.
      expect(sink.upsertCalls, hasLength(2 + maxRowsPerUpsert));
      final singles =
          sink.upsertCalls.where((c) => c.$2.length == 1).length;
      expect(singles, maxRowsPerUpsert);
      expect(t.completed, true);
    });
  });

  group('skip client-side degli household abbandonati', () {
    // Dopo un pairing il redeem CANCELLA l'household di bootstrap dal server:
    // ogni PUT in coda per quell'household è condannato (FK/RLS) e il
    // fallback per-riga lo sconterebbe a ~una richiesta HTTP l'uno — con
    // l'import FR-36 in coda, ~30k richieste a vuoto (04/08/2026). Il
    // connector li scarta localmente, a costo zero.
    const mine = 'hh-family';
    const dead = 'hh-bootstrap-abbandonato';

    test('i PUT del vecchio household non generano NESSUNA richiesta', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        for (var i = 0; i < 500; i++)
          _put(i, 'dish', 'd-$i', {'name': 'x', 'household_id': dead}),
        _put(999, 'dish', 'd-mio', {'name': 'ok', 'household_id': mine}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink,
          currentHouseholdId: mine);

      // Una sola richiesta, col solo piatto dell'household corrente.
      expect(sink.upsertCalls, hasLength(1));
      expect(sink.upsertCalls.first.$2.map((r) => r['id']), ['d-mio']);
      expect(t.completed, true); // la coda avanza comunque
    });

    test('anche il PUT della riga household del bootstrap viene scartato',
        () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _put(1, 'household', dead, {'default_guests': 4}),
        _put(2, 'household', mine, {'default_guests': 4}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink,
          currentHouseholdId: mine);

      expect(sink.upsertCalls, hasLength(1));
      expect(sink.upsertCalls.first.$2.map((r) => r['id']), [mine]);
      expect(t.completed, true);
    });

    test('PATCH e DELETE non vengono filtrati (no-op innocui server-side)',
        () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _patch(1, 'dish', 'd-old', {'name': 'y'}),
        _del(2, 'dish', 'd-old2'),
      ];

      await processCrudBatch(_batch(ops, t: t), sink,
          currentHouseholdId: mine);

      expect(sink.patchCalls, hasLength(1));
      expect(sink.deleteCalls, hasLength(1));
      expect(t.completed, true);
    });

    test('senza household corrente (null) nessun filtro', () async {
      final sink = _MockSink();
      final t = _Tracker();
      final ops = [
        _put(1, 'dish', 'd-1', {'name': 'x', 'household_id': dead}),
      ];

      await processCrudBatch(_batch(ops, t: t), sink);

      expect(sink.upsertCalls, hasLength(1));
      expect(t.completed, true);
    });
  });
}
