import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift_sqlite_async/drift_sqlite_async.dart';
import 'package:powersync/powersync.dart' show PowerSyncDatabase, SyncStatus;

import 'sync_diagnostics.dart';
import 'sync_notify_policy.dart';
import 'tables/household.dart';
import 'tables/membership.dart';
import 'tables/ingredient.dart';
import 'tables/tag.dart';
import 'tables/dish.dart';
import 'tables/dish_tag.dart';
import 'tables/dish_ingredient.dart';
import 'tables/week_plan.dart';
import 'tables/plan_day.dart';
import 'tables/plan_day_dish.dart';
import 'tables/shopping_list.dart';
import 'tables/list_generated_row.dart';
import 'tables/list_override.dart';
import 'tables/list_manual_item.dart';
import 'tables/list_check.dart';
import 'tables/list_recurring_exclusion.dart';
import 'tables/list_event.dart';

part 'database.g.dart';

@DriftDatabase(tables: [
  Households,
  Memberships,
  Ingredients,
  Tags,
  Dishes,
  DishTags,
  DishIngredients,
  WeekPlans,
  PlanDays,
  PlanDayDishes,
  ShoppingLists,
  ListGeneratedRows,
  ListOverrides,
  ListManualItems,
  ListChecks,
  ListRecurringExclusions,
  ListEvents,
])
class AppDatabase extends _$AppDatabase {
  /// drift operates on top of the database managed by PowerSync: same SQLite
  /// file, so local writes end up in PowerSync's upload queue.
  AppDatabase(PowerSyncDatabase db)
      : powerSync = db,
        super(SqliteAsyncDriftConnection(db)) {
    _syncUpdatesSub = _listenPowerSyncUpdates(db);
    _syncStatusSub = _listenPowerSyncStatus(db);
  }

  /// Constructor for tests: operates on any connection (e.g. an in-memory
  /// database). Allows replicating the "PowerSync-style" schema (without
  /// drift's DEFAULTs) and verifying that inserts always set explicit
  /// values. Do not use in production.
  AppDatabase.forTesting(super.connection) : powerSync = null;

  /// Underlying PowerSync instance, to observe its sync state.
  /// Null in tests, where there is no sync.
  final PowerSyncDatabase? powerSync;

  // ⚠️ NIENTE `discardUploadQueue()` (`DELETE FROM ps_crud`) — provato e
  // rimosso il 04/08/2026. Svuotare a mano la coda interna di PowerSync
  // sembrava il modo ovvio di buttare le op destinate a un household
  // abbandonato, ma manipolare lo stato del client fuori dalla sua API lo
  // lascia in attesa di un write-checkpoint che non arriverà mai: il device
  // resta "Connesso", non segnala errori e non applica più NESSUN checkpoint
  // finché non si ricarica la pagina (riprodotto da SM-16). Le op condannate
  // si scartano nel connector, che le salta senza richieste HTTP lasciando
  // coerente lo stato del client — vedi `_isForeignHousehold`.

  StreamSubscription<void>? _syncUpdatesSub;
  StreamSubscription<SyncStatus>? _syncStatusSub;

  /// Bridges PowerSync sync-down notifications to drift's stream queries.
  ///
  /// PowerSync's sync worker writes to the underlying SQLite in a separate
  /// isolate. Although [SqliteAsyncDriftConnection] subscribes to
  /// [PowerSyncDatabase.updates], cross-isolate notifications can be lost
  /// depending on timing and platform. This explicit bridge ensures that
  /// every sync-down change invalidates the affected drift `.watch()` streams.
  StreamSubscription<void> _listenPowerSyncUpdates(PowerSyncDatabase db) {
    final knownTables = allTables.map((t) => t.actualTableName).toSet();
    return db.updates.listen((event) {
      final updates = mapPowerSyncTables(event.tables, knownTables);
      if (updates.isNotEmpty) {
        // Diagnostica (volatile, visibile in Impostazioni → Sincronizzazione):
        // serve a sapere SE l'evento è arrivato, prima di chiedersi perché lo
        // schermo non si aggiorna. Vedi `SyncDiagnostics`.
        SyncDiagnostics.instance
            .recordBridge(updates.map((u) => u.table));
        notifyUpdates(updates);
      }
    });
  }

  /// Prefix PowerSync uses for its internal data tables (`ps_data__ingredient`).
  static const powerSyncTablePrefix = 'ps_data__';

  /// Translates the raw table names in a PowerSync `updates` event into the
  /// drift [TableUpdate]s whose `.watch()` streams must be invalidated.
  ///
  /// PowerSync stores rows in internal tables prefixed [powerSyncTablePrefix]
  /// (e.g. `ps_data__ingredient`). The SDK normally strips this prefix before
  /// emitting (the `D2` helper in `web/powersync_db.worker.js`), so the names
  /// arriving here are already logical — but we strip defensively so the bridge
  /// keeps working whether it receives the physical (`ps_data__ingredient`) or
  /// logical (`ingredient`) name. Names with no drift counterpart in
  /// [knownTables] (other PowerSync-internal tables) are dropped.
  ///
  /// Extracted as a pure function so the physical→logical mapping is unit
  /// tested — see `test/data/powersync_table_mapping_test.dart`.
  static Set<TableUpdate> mapPowerSyncTables(
    Iterable<String> rawTables,
    Set<String> knownTables,
  ) {
    final updates = <TableUpdate>{};
    for (final raw in rawTables) {
      final logical = raw.startsWith(powerSyncTablePrefix)
          ? raw.substring(powerSyncTablePrefix.length)
          : raw;
      if (knownTables.contains(logical)) {
        updates.add(TableUpdate(logical));
      }
    }
    return updates;
  }

  /// Fallback for [_listenPowerSyncUpdates]: the per-table bridge above can
  /// silently drop notifications for the initial bulk sync-down (the exact
  /// risk called out in its own doc comment), leaving drift `.watch()`
  /// streams that were subscribed before that sync completed stuck on their
  /// empty/stale first result forever — a new query would see the data, but
  /// nothing tells the already-open stream to re-run. `statusStream` is a
  /// single, reliable, cross-isolate-safe signal (not per-table diffing), so
  /// every time a sync cycle completes we force *all* known tables to
  /// re-notify, guaranteeing every open stream re-queries at least once.
  /// Throttle del fallback: notificare TUTTE le tabelle a ogni checkpoint era
  /// la singola fonte di carico più grossa durante il drenaggio della coda di
  /// upload. Con il batch FR-36 in coda (~30k righe) `lastSyncedAt` cambia a
  /// ogni giro di sync — centinaia di volte — e ogni cambio faceva ri-eseguire
  /// OGNI `.watch()` aperto (le tre query full-catalog del catalogo Piatti, il
  /// join della Lista, la pipeline dell'hash…): è una parte consistente del
  /// "l'app è impastata finché la coda non drena". Il primo sync notifica
  /// SEMPRE e subito (è il caso BT-187 per cui il fallback esiste: idratare
  /// gli stream aperti prima del primo checkpoint); i successivi sono solo
  /// belt-and-braces contro una notifica per-tabella persa, e possono
  /// aspettare: al massimo una volta ogni [_statusFallbackMinGap].
  /// ⚠️ Il throttle RIMANDA, non scarta — e si applica SOLO mentre il device è
  /// occupato, cioè upload **o** download: il bucket bulk di un device appena
  /// abbinato scorre per minuti con `uploading` a false.
  /// ⚠️ Il segnale di "sono arrivati dati" è `newestCheckpoint`, NON
  /// `lastSyncedAt` da solo: quest'ultimo avanza solo a sync completo su TUTTE
  /// le priorità, quindi con le due bucket restava fermo per minuti e il
  /// fallback non scattava mai — il "devo refreshare per vederlo" isolato da
  /// SM-16 il 05/08/2026, con A a coda ferma e la riga presente su B solo dopo
  /// un reload.
  /// Fino al 04/08/2026 il throttle faceva l'opposto: `lastSyncedAt` veniva
  /// aggiornato prima del controllo e la notifica throttlata spariva, quindi
  /// su un device fermo (nessun checkpoint successivo) la modifica arrivata
  /// dall'altro telefono restava invisibile finché non si ricaricava la
  /// pagina. Riprodotto da SM-16 (`test/browser/pairing.spec.ts`), politica
  /// pura in `sync_notify_policy.dart`, regressione in
  /// `sync_notify_policy_test.dart`.
  static const _statusFallbackMinGap = Duration(seconds: 30);

  Timer? _pendingFallback;

  StreamSubscription<SyncStatus> _listenPowerSyncStatus(PowerSyncDatabase db) {
    final allUpdates =
        allTables.map((t) => TableUpdate(t.actualTableName)).toSet();
    // Checkpoint più recente fra quello COMPLETO e quelli per priorità: con le
    // due bucket (04/08/2026) su un device appena abbinato il sync completo non
    // si chiude per minuti, e `lastSyncedAt` da solo tiene il fallback spento
    // proprio quando serve. Vedi `newestCheckpoint`.
    DateTime? checkpointOf(SyncStatus s) => newestCheckpoint(
          s.lastSyncedAt,
          s.priorityStatusEntries.map((e) => e.lastSyncedAt),
        );

    DateTime? lastSyncedAt = checkpointOf(db.currentStatus);
    DateTime? lastNotified;

    void fire() {
      _pendingFallback?.cancel();
      _pendingFallback = null;
      lastNotified = DateTime.now();
      SyncDiagnostics.instance.recordFallback();
      notifyUpdates(allUpdates);
    }

    return db.statusStream.listen((status) {
      final syncedAt = checkpointOf(status);
      if (syncedAt == null) return;
      // `isAfter` e non `!=`: il massimo sui parziali potrebbe momentaneamente
      // regredire (entry di priorità diverse in ordine diverso) e un `!=`
      // rifarebbe scattare il fallback all'indietro. Qui il segnale resta
      // monotono.
      final last = lastSyncedAt;
      if (last != null && !syncedAt.isAfter(last)) return;
      final isFirstSync = last == null;
      lastSyncedAt = syncedAt;
      final now = DateTime.now();
      final action = decideFallbackNotify(
        isFirstSync: isFirstSync,
        // Upload E download: durante il bucket bulk `uploading` è false, e
        // senza il download qui ogni checkpoint parziale notificherebbe tutte
        // le tabelle per l'intera durata dello stream.
        busy: status.uploading || status.downloading,
        now: now,
        lastNotified: lastNotified,
        minGap: _statusFallbackMinGap,
      );
      switch (action) {
        case FallbackAction.notifyNow:
          fire();
        case FallbackAction.defer:
          // Una sola notifica in coda: quando scatta copre tutti i
          // checkpoint accumulati (notifica TUTTE le tabelle).
          _pendingFallback ??= Timer(
            _statusFallbackMinGap - now.difference(lastNotified!),
            fire,
          );
      }
    });
  }

  @override
  int get schemaVersion => 1;

  /// PowerSync creates and manages the schema (views + triggers). drift must
  /// not create or migrate tables: the strategies stay empty.
  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {},
        onUpgrade: (m, from, to) async {},
      );

  @override
  Future<void> close() async {
    _pendingFallback?.cancel();
    await _syncUpdatesSub?.cancel();
    await _syncStatusSub?.cancel();
    await super.close();
  }
}
