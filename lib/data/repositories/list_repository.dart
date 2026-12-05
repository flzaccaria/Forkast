import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/deterministic_id.dart';
import '../../core/list_generation.dart';
import '../../core/week.dart';
import '../database.dart';
import 'plan_repository.dart';

/// Outcome of [ListRepository.planDishCheckingOwned] (FR-43).
class PlanWithOwnedResult {
  const PlanWithOwnedResult({
    required this.planned,
    required this.checked,
    required this.keptForOtherDinners,
  });

  /// False when the dish was already on that dinner: nothing was written.
  final bool planned;

  /// Owned ingredients now checked on the list.
  final int checked;

  /// Owned ingredients left unchecked because other planned dinners need
  /// them too: a check would hide their need as well.
  final int keptForOtherDinners;
}

/// Displayed row of the generated layer, with override and check applied.
class GeneratedItemView {
  GeneratedItemView({
    required this.ingredientId,
    required this.name,
    required this.unit,
    required this.category,
    required this.generatedQty,
    required this.overrideQty,
    required this.isQb,
    required this.removed,
    required this.hasOverride,
    required this.checked,
    this.seedKey,
    this.nameModified = false,
    this.isRecurring = false,
  });

  final String ingredientId;
  final String name;
  final String unit;
  final String? category;
  final double? generatedQty;
  final double? overrideQty;
  final bool isQb;
  final bool removed;
  final bool hasOverride;
  final bool checked;
  final String? seedKey;
  final bool nameModified;
  final bool isRecurring;

  /// Displayed quantity: the override takes precedence over the generated value.
  double? get displayQty => hasOverride ? overrideQty : generatedQty;
}

/// Displayed manual item, with check applied.
class ManualItemView {
  ManualItemView({
    required this.id,
    required this.name,
    required this.qty,
    required this.unit,
    required this.checked,
  });

  final String id;
  final String name;
  final double? qty;
  final String? unit;
  final bool checked;
}

/// Global two-layer shopping list (FR-10/12/13/21 v0.7.1). There is a single
/// list per household (not per week): the generated layer aggregates every
/// future planned dinner (plan days with date ≥ today), while the manual layer
/// (catalog-referenced/free-text items, overrides, checks, recurring
/// exclusions) persists across regenerations and across the advancing horizon.
/// All filtered by household (ADR-005), client-side UUIDs, local-first writes.
class ListRepository {
  ListRepository(this._db, this._householdId);

  final AppDatabase _db;
  final String _householdId;

  static const _uuid = Uuid();

  /// Audit-log retention (FR-34): keep at most the last [kListEventRetentionDays]
  /// days AND at most [kListEventMaxCount] events per list, whichever is
  /// tighter — pruned on every new event so the synced bucket stays small.
  static const kListEventRetentionDays = 30;
  static const kListEventMaxCount = 200;

  /// The single global shopping list for the household, if it exists yet.
  /// Ordered by `created_at` + `id` and capped at one row so that, in the rare
  /// window where two unsynced devices each created a list, every device
  /// converges on the same (oldest) row once synced instead of crashing on
  /// "too many rows" (cross-device invariants are best-effort, ADR §6).
  Stream<ShoppingList?> watchList() {
    return (_db.select(_db.shoppingLists)
          ..where((s) => s.householdId.equals(_householdId))
          ..orderBy([
            (s) => OrderingTerm.asc(s.createdAt),
            (s) => OrderingTerm.asc(s.id),
          ])
          ..limit(1))
        .watchSingleOrNull();
  }

  Future<ShoppingList?> _getList() {
    return (_db.select(_db.shoppingLists)
          ..where((s) => s.householdId.equals(_householdId))
          ..orderBy([
            (s) => OrderingTerm.asc(s.createdAt),
            (s) => OrderingTerm.asc(s.id),
          ])
          ..limit(1))
        .getSingleOrNull();
  }

  // --- Snapshot generation (FR-10/11/12) ------------------------------------

  // Every plan-derived line from the current ISO week onward, carrying the
  // ISO year/week + weekday so the exact horizon (date ≥ today) is applied in
  // Dart (ISO-week date maths lives in the tested core/week.dart, not SQL).
  //
  // Il bound `year*100 + week >= ?` è un SOPRAINSIEME sicuro dell'orizzonte
  // (la settimana ISO corrente contiene oggi; il filtro fine per giorno resta
  // in `isPlanDayInHorizon`) e serve a non far crescere il join per sempre:
  // i piani non vengono mai cancellati (FR-30), quindi senza bound il gather
  // — che gira a ogni notifica delle tabelle piano — scandiva l'intero
  // storico, con un costo che aumentava a ogni settimana di vita dell'app.
  // `week <= 53 < 100` rende l'ordinamento year*100+week corretto anche a
  // cavallo d'anno.
  static const _planGatherSql =
      'SELECT di.ingredient_id AS ingredient_id, i.unit AS unit, '
      'i.rounding_kind AS rounding_kind, i.is_qb AS is_qb, '
      'di.qty_base4 AS qty_base4, pd.guests AS guests, '
      'wp.year AS year, wp.week AS week, pd.day_of_week AS day_of_week '
      'FROM plan_day pd '
      'JOIN week_plan wp ON wp.id = pd.week_plan_id '
      'JOIN plan_day_dish pdd ON pdd.plan_day_id = pd.id '
      'JOIN dish_ingredient di ON di.dish_id = pdd.dish_id '
      'JOIN ingredient i ON i.id = di.ingredient_id '
      'WHERE wp.household_id = ? AND wp.year * 100 + wp.week >= ?';

  static int _currentYearWeek(DateTime now) =>
      isoWeekYear(now) * 100 + isoWeekNumber(now);

  Set<ResultSetImplementation> get _planGatherReadsFrom => {
        _db.planDays,
        _db.weekPlans,
        _db.planDayDishes,
        _db.dishIngredients,
        _db.ingredients,
      };

  List<ListLineInput> _planRowsToLines(List<QueryRow> rows, DateTime now) {
    final out = <ListLineInput>[];
    for (final r in rows) {
      final year = r.read<int>('year');
      final week = r.read<int>('week');
      final dow = r.read<int>('day_of_week');
      // Past dinners fall out of the list on their own as the day advances.
      if (!isPlanDayInHorizon(year, week, dow, now)) continue;
      out.add(ListLineInput(
        ingredientId: r.read<String>('ingredient_id'),
        unit: r.read<String>('unit'),
        roundingKind: r.readNullable<String>('rounding_kind') ?? 'weight',
        isQb: r.read<int>('is_qb') != 0,
        qtyBase4: r.readNullable<double>('qty_base4'),
        guests: r.read<int>('guests'),
      ));
    }
    return out;
  }

  Future<List<ListLineInput>> _gatherPlanLines(DateTime now) async {
    final rows = await _db
        .customSelect(
          _planGatherSql,
          variables: [
            Variable.withString(_householdId),
            Variable.withInt(_currentYearWeek(now)),
          ],
          readsFrom: _planGatherReadsFrom,
        )
        .get();
    return _planRowsToLines(rows, now);
  }

  // --- Recurring ingredients (FR-28) ----------------------------------------

  ListLineInput _recurringToLine(Ingredient i) => ListLineInput(
        ingredientId: i.id,
        unit: i.unit,
        roundingKind: i.roundingKind ?? 'weight',
        isQb: i.isQb,
        // guests: 4 → identity scaling, so default_qty appears unchanged.
        qtyBase4: i.isQb ? null : i.defaultQty,
        guests: 4,
      );

  Future<List<ListLineInput>> _gatherRecurringLines(String? listId) async {
    final recurring = await (_db.select(_db.ingredients)
          ..where((i) =>
              i.householdId.equals(_householdId) & i.alwaysInList.equals(true)))
        .get();
    if (recurring.isEmpty) return const [];

    final excluded = <String>{};
    if (listId != null) {
      final exclusions = await (_db.select(_db.listRecurringExclusions)
            ..where((e) => e.shoppingListId.equals(listId)))
          .get();
      excluded.addAll(exclusions.map((e) => e.ingredientId));
    }

    return recurring
        .where((i) => !excluded.contains(i.id))
        .map(_recurringToLine)
        .toList();
  }

  // --- Catalog-referenced manual items (FR-13 v0.7.1) -----------------------

  // A manual item that references a catalog ingredient is folded into the
  // aggregation as a synthetic line (guests: 4 → identity scaling), so its
  // quantity sums with any plan-derived or recurring row for the same
  // ingredient (FR-12) and it inherits the ingredient's reparto/unit (FR-22).
  // Free-text items (ingredient_id NULL) stay in the separate manual section.
  static const _manualCatalogSql =
      'SELECT m.id AS id, m.ingredient_id AS ingredient_id, m.qty AS qty, '
      'i.unit AS unit, i.rounding_kind AS rounding_kind, i.is_qb AS is_qb '
      'FROM list_manual_item m '
      'JOIN ingredient i ON i.id = m.ingredient_id '
      'WHERE m.shopping_list_id = ? AND m.ingredient_id IS NOT NULL';

  ListLineInput _manualRowToLine(QueryRow r) {
    final isQb = r.read<int>('is_qb') != 0;
    return ListLineInput(
      ingredientId: r.read<String>('ingredient_id'),
      unit: r.read<String>('unit'),
      roundingKind: r.readNullable<String>('rounding_kind') ?? 'weight',
      isQb: isQb,
      qtyBase4: isQb ? null : r.readNullable<double>('qty'),
      guests: 4,
    );
  }

  /// Catalog manual items with their id, so that [generate] can leave out the
  /// ones already bought (see [boughtManualItemIds]).
  Future<List<({String id, ListLineInput line})>> _gatherManualCatalogItems(
      String? listId) async {
    if (listId == null) return const [];
    final rows = await _db
        .customSelect(
          _manualCatalogSql,
          variables: [Variable.withString(listId)],
          readsFrom: {_db.listManualItems, _db.ingredients},
        )
        .get();
    return [
      for (final r in rows) (id: r.read<String>('id'), line: _manualRowToLine(r))
    ];
  }

  /// [excludeManualIds]: catalog manual items to leave out of the lines.
  Future<List<ListLineInput>> _gatherAllLines(String? listId,
      {DateTime? asOf, Set<String> excludeManualIds = const {}}) async {
    final now = asOf ?? DateTime.now();
    final plan = await _gatherPlanLines(now);
    final recurring = await _gatherRecurringLines(listId);
    final manual = await _gatherManualCatalogItems(listId);
    return [
      ...plan,
      ...recurring,
      for (final m in manual)
        if (!excludeManualIds.contains(m.id)) m.line,
    ];
  }

  /// Current plan fingerprint over all future plan days + recurring + catalog
  /// manual items, to detect divergence (FR-21). Because the horizon depends
  /// on [asOf] (default: now), the hash changes on its own as days pass —
  /// which is what makes a dinner leave the list the day after it was cooked.
  Future<String> currentPlanHash({String? listId, DateTime? asOf}) async {
    final lines = await _gatherAllLines(listId, asOf: asOf);
    return planHash(lines);
  }

  /// Reactive plan fingerprint: re-emits whenever the plan tables, recurring
  /// ingredient configuration, recurring **exclusions** or catalog manual
  /// items change. Used by the list screen to trigger automatic regeneration
  /// (FR-21 v0.6/v0.7.1). The horizon is evaluated at each emit; the screen
  /// additionally re-checks at midnight so a day passing regenerates even
  /// with no table change.
  ///
  /// ⚠️ Deve calcolare lo STESSO insieme di righe di [currentPlanHash] —
  /// esclusioni ricorrenti comprese. Prima le ignorava (e non osservava
  /// `list_recurring_exclusion`), con due effetti: l'hash emesso era
  /// inservibile (la schermata lo buttava e ricalcolava tutto da capo, doppio
  /// costo a ogni notifica) e un'esclusione arrivata in sync-down dall'altro
  /// dispositivo — o azzerata da "Reset spesa" — non faceva mai rigenerare.
  Stream<String> watchPlanHash({String? listId}) {
    final streams = <Stream<List<ListLineInput>>>[
      _watchPlanLines(),
      _watchRecurringLines(listId),
      _watchManualCatalogLines(listId),
    ];
    return _combineLatestHash(streams);
  }

  Stream<List<ListLineInput>> _watchPlanLines() {
    // Il bound settimana è congelato all'apertura dello stream: va bene,
    // perché è solo un sovrainsieme — il filtro esatto per giorno gira in
    // _planRowsToLines a ogni emissione, e il timer di mezzanotte della
    // schermata Lista rigenera comunque al cambio di giorno.
    return _db
        .customSelect(
          _planGatherSql,
          variables: [
            Variable.withString(_householdId),
            Variable.withInt(_currentYearWeek(DateTime.now())),
          ],
          readsFrom: _planGatherReadsFrom,
        )
        .watch()
        .map((rows) => _planRowsToLines(rows, DateTime.now()));
  }

  /// Righe ricorrenti reattive, **esclusioni applicate** — come la versione
  /// one-shot [_gatherRecurringLines], di cui deve rispecchiare il risultato.
  Stream<List<ListLineInput>> _watchRecurringLines(String? listId) {
    final exclusionFilter = listId == null
        ? '0 = 1'
        : 'i.id IN (SELECT e.ingredient_id FROM list_recurring_exclusion e '
            'WHERE e.shopping_list_id = ?)';
    return _db
        .customSelect(
          'SELECT i.* FROM ingredient i '
          'WHERE i.household_id = ? AND i.always_in_list = 1 '
          'AND NOT ($exclusionFilter) '
          'ORDER BY i.id',
          variables: [
            Variable.withString(_householdId),
            if (listId != null) Variable.withString(listId),
          ],
          readsFrom: {_db.ingredients, _db.listRecurringExclusions},
        )
        .watch()
        .map((rows) => rows
            .map((r) => _db.ingredients.map(r.data))
            .map(_recurringToLine)
            .toList());
  }

  Stream<List<ListLineInput>> _watchManualCatalogLines(String? listId) {
    if (listId == null) return Stream.value(const []);
    return _db
        .customSelect(
          _manualCatalogSql,
          variables: [Variable.withString(listId)],
          readsFrom: {_db.listManualItems, _db.ingredients},
        )
        .watch()
        .map((rows) => rows.map(_manualRowToLine).toList());
  }

  /// Emits a fresh hash whenever any source stream changes, once all sources
  /// have produced their first value. Order-independent (planHash sorts).
  Stream<String> _combineLatestHash(
      List<Stream<List<ListLineInput>>> streams) {
    final latest = List<List<ListLineInput>?>.filled(streams.length, null);
    final subs = <StreamSubscription<List<ListLineInput>>>[];
    late StreamController<String> controller;

    void emitIfReady() {
      if (latest.any((e) => e == null)) return;
      controller.add(planHash([for (final l in latest) ...l!]));
    }

    controller = StreamController<String>(
      onListen: () {
        for (var i = 0; i < streams.length; i++) {
          final idx = i;
          subs.add(streams[idx].listen((v) {
            latest[idx] = v;
            emitIfReady();
          }, onError: controller.addError));
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }

  /// Generates (or regenerates) the global snapshot, creating the list on
  /// first use and saving the plan hash. Brings the generated rows in line
  /// with the plan by difference, on deterministic ids (one row per
  /// ingredient, the same id on every device); the manual layer (overrides,
  /// manual items, checks, exclusions) remains (FR-21). Recurring ingredients (FR-28) and catalog-referenced manual
  /// items (FR-13) are folded in and aggregated with plan-derived quantities.
  ///
  /// **Eccezione a "il livello manuale persiste"**: la spunta e la rimozione
  /// di un ingrediente il cui fabbisogno è cresciuto — o che è appena
  /// (ri)comparso in lista — vengono azzerate, perché descrivevano una spesa
  /// diversa da quella attuale. Vedi [staleManualIngredientIds] per il perché.
  /// E, per quegli stessi ingredienti, le voci manuali che la spunta copriva
  /// sono **comprate** ed escono dalla lista ([boughtManualItemIds]): senza,
  /// azzerare la spunta riportava a galla anche la quantità già comprata,
  /// sommata a quella nuova.
  Future<String> generate({DateTime? asOf}) async {
    final existing = await _getList();
    final listId = existing?.id ?? _uuid.v4();

    final at = asOf ?? DateTime.now();
    final fixedLines = [
      ...await _gatherPlanLines(at),
      ...await _gatherRecurringLines(existing?.id),
    ];
    final manual = await _gatherManualCatalogItems(existing?.id);
    final now = DateTime.now().toUtc();

    await _db.transaction(() async {
      // Snapshot precedente, letto PRIMA della delete: è il termine di
      // paragone per capire quali spunte/rimozioni non descrivono più il
      // fabbisogno corrente.
      final previous = await (_db.select(_db.listGeneratedRows)
            ..where((g) => g.shoppingListId.equals(listId)))
          .get();
      final previousQty = {
        for (final p in previous) p.ingredientId: p.isQb ? null : p.qty,
      };

      var lines = [...fixedLines, for (final m in manual) m.line];
      var rows = aggregateList(lines);
      final stale = {
        ...staleManualIngredientIds(previousQty: previousQty, current: rows),
        // Un q.b. non ha quantità, quindi un suo rientro è invisibile al
        // confronto qui sopra: se l'utente lo ri-aggiunge a mano dopo averlo
        // spuntato, la vecchia spunta va comunque azzerata, o la riga fusa
        // resta nascosta dall'imbuto (il caso "biscotti per bambini").
        if (existing != null) ...await _reAddedManualIngredientIds(listId),
      };

      // La spunta di questi ingredienti sta per essere azzerata: la parte
      // manuale che copriva è già in dispensa e si toglie PRIMA di
      // aggregare, altrimenti torna in lista sommata al fabbisogno nuovo.
      final bought = existing == null || stale.isEmpty
          ? const <String>{}
          : await _boughtManualItemIds(listId, onlyIngredients: stale);
      if (bought.isNotEmpty) {
        lines = [
          ...fixedLines,
          for (final m in manual)
            if (!bought.contains(m.id)) m.line,
        ];
        rows = aggregateList(lines);
      }
      // Hash delle righe SENZA le voci comprate, che qui sotto vengono
      // cancellate: è lo stesso che currentPlanHash/watchPlanHash
      // calcoleranno dopo il commit. Con le voci dentro, la lista
      // risulterebbe divergente a ogni notifica e si rigenererebbe in loop.
      final hash = planHash(lines);

      if (existing == null) {
        await _db.into(_db.shoppingLists).insert(
              ShoppingListsCompanion.insert(
                id: listId,
                householdId: _householdId,
                generatedAt: now,
                planHash: hash,
                createdAt: now,
                updatedAt: now,
              ),
            );
      } else {
        await (_db.update(_db.shoppingLists)
              ..where((s) => s.id.equals(listId)))
            .write(ShoppingListsCompanion(
          generatedAt: Value(now),
          planHash: Value(hash),
          updatedAt: Value(now),
        ));
      }

      // Scrittura per DIFFERENZA, su id DETERMINISTICI per (lista,
      // ingrediente) — non più "cancella tutto e reinserisci con id casuali"
      // (30/10/2026). Con id casuali due dispositivi che rigeneravano insieme
      // cancellavano ciascuno solo le righe che conoscevano, e sul server
      // sopravvivevano ENTRAMBE le liste nuove: ogni voce compariva due
      // volte, e restava doppia finché una rigenerazione nata per altri
      // motivi non le cancellava tutte (l'impronta è sugli input, e una lista
      // doppia ha l'impronta "giusta"). Con lo stesso id le due scritture
      // convergono sulla stessa riga.
      // Il diff conta quanto l'id: si carica solo ciò che è cambiato, e
      // soprattutto la coda non contiene mai "cancella X, poi ricrea X", che
      // costringe il connettore all'invio riga per riga (processCrudBatch) e
      // allarga la finestra in cui l'altro dispositivo vede metà lista.
      // Le righe con id non canonico (casuali, pre-30/10/2026, o ripuntate da
      // un merge) escono qui, sostituite da quella canonica.
      final desired = {
        for (final row in rows) _generatedRowId(listId, row.ingredientId): row,
      };
      final previousById = {for (final p in previous) p.id: p};
      final obsolete = [
        for (final p in previous)
          if (!desired.containsKey(p.id)) p.id,
      ];
      if (obsolete.isNotEmpty) {
        await (_db.delete(_db.listGeneratedRows)
              ..where((g) => g.id.isIn(obsolete)))
            .go();
      }

      // Insert/update singole e awaited, NON `batch()`: questa transazione
      // contiene già l'upsert della shopping_list e il DELETE qui sopra sulla
      // stessa tabella in cui il batch scriverebbe — esattamente la forma che
      // sul backend web di PowerSync committava solo l'ultimo statement
      // (il bug documentato di DishRepository.update/create). Con una lista
      // di decine di righe il batch non compra niente; la correttezza sì.
      for (final entry in desired.entries) {
        final id = entry.key;
        final row = entry.value;
        final old = previousById[id];
        if (old == null) {
          await _db.into(_db.listGeneratedRows).insert(
                ListGeneratedRowsCompanion.insert(
                  id: id,
                  shoppingListId: listId,
                  ingredientId: row.ingredientId,
                  householdId: _householdId,
                  qty: Value(row.qty),
                  unit: row.unit,
                  isQb: Value(row.isQb),
                  createdAt: now,
                ),
              );
        } else if (old.ingredientId != row.ingredientId ||
            old.qty != row.qty ||
            old.unit != row.unit ||
            old.isQb != row.isQb) {
          await (_db.update(_db.listGeneratedRows)
                ..where((g) => g.id.equals(id)))
              .write(ListGeneratedRowsCompanion(
            ingredientId: Value(row.ingredientId),
            qty: Value(row.qty),
            unit: Value(row.unit),
            isQb: Value(row.isQb),
          ));
        }
      }

      await _deleteManualItems(listId, bought);
      await _clearStaleManualState(listId, stale);
    });

    return listId;
  }

  /// Id della riga generata di [ingredientId] in [listId]. Deterministico
  /// (vedi [deterministicId]): due dispositivi che rigenerano la stessa lista
  /// scrivono la stessa riga, e sul server ne resta una. `kind` e la forma
  /// della chiave sono congelati: cambiarli non perde dati, ma fa riscrivere
  /// da capo il livello generato di ogni lista alla prima rigenerazione.
  String _generatedRowId(String listId, String ingredientId) =>
      deterministicId(
        kind: 'list_generated_row',
        householdId: _householdId,
        key: '$listId/$ingredientId',
      );

  /// Voci manuali di [listId] già coperte da una spunta (vedi
  /// [boughtManualItemIds]).
  ///
  /// [onlyIngredients] limita alle spunte di quegli ingredienti, e quindi
  /// alle sole voci da catalogo: è il caso della rigenerazione. Null = tutte
  /// le spunte, voci a testo libero comprese: "Reset spesa".
  Future<Set<String>> _boughtManualItemIds(String listId,
      {Set<String>? onlyIngredients}) async {
    final checks = await (_db.select(_db.listChecks)
          ..where((c) => c.shoppingListId.equals(listId)))
        .get();
    final ingredientCheckedAt = <String, DateTime>{};
    final checkedItemIds = <String>{};
    for (final c in checks) {
      if (!c.checked) continue;
      final ingredientId = c.ingredientId;
      if (ingredientId != null &&
          (onlyIngredients == null || onlyIngredients.contains(ingredientId))) {
        // Due spunte sullo stesso ingrediente (finestra di sync fra
        // dispositivi): vale la più recente, che copre tutto ciò che c'era.
        final prev = ingredientCheckedAt[ingredientId];
        if (prev == null || c.updatedAt.isAfter(prev)) {
          ingredientCheckedAt[ingredientId] = c.updatedAt;
        }
      }
      final manualItemId = c.manualItemId;
      if (manualItemId != null && onlyIngredients == null) {
        checkedItemIds.add(manualItemId);
      }
    }
    if (ingredientCheckedAt.isEmpty && checkedItemIds.isEmpty) return const {};

    final items = await (_db.select(_db.listManualItems)
          ..where((m) => m.shoppingListId.equals(listId)))
        .get();
    return boughtManualItemIds(
      items: [
        for (final m in items)
          (id: m.id, ingredientId: m.ingredientId, createdAt: m.createdAt),
      ],
      ingredientCheckedAt: ingredientCheckedAt,
      checkedItemIds: checkedItemIds,
    );
  }

  /// Ingredienti con una voce manuale da catalogo aggiunta **dopo** la loro
  /// ultima spunta (vedi [reAddedManualIngredientIds]): un fabbisogno nuovo
  /// che il confronto di quantità non vede per i q.b., e la cui spunta va
  /// quindi azzerata insieme alle altre stale.
  Future<Set<String>> _reAddedManualIngredientIds(String listId) async {
    final checks = await (_db.select(_db.listChecks)
          ..where((c) =>
              c.shoppingListId.equals(listId) & c.checked.equals(true)))
        .get();
    final ingredientCheckedAt = <String, DateTime>{};
    for (final c in checks) {
      final ingredientId = c.ingredientId;
      if (ingredientId == null) continue;
      final prev = ingredientCheckedAt[ingredientId];
      if (prev == null || c.updatedAt.isAfter(prev)) {
        ingredientCheckedAt[ingredientId] = c.updatedAt;
      }
    }
    if (ingredientCheckedAt.isEmpty) return const {};

    final items = await (_db.select(_db.listManualItems)
          ..where((m) =>
              m.shoppingListId.equals(listId) & m.ingredientId.isNotNull()))
        .get();
    return reAddedManualIngredientIds(
      items: [
        for (final m in items)
          (id: m.id, ingredientId: m.ingredientId, createdAt: m.createdAt),
      ],
      ingredientCheckedAt: ingredientCheckedAt,
    );
  }

  /// Cancella voci manuali comprate. Non è un'azione dell'utente sulla
  /// singola voce, quindi non entra nel log (FR-34), come la rigenerazione.
  Future<void> _deleteManualItems(String listId, Set<String> ids) async {
    if (ids.isEmpty) return;
    final idList = ids.toList();
    // Prima le spunte che le referenziano, come in [removeManualItem].
    await (_db.delete(_db.listChecks)
          ..where((c) =>
              c.shoppingListId.equals(listId) & c.manualItemId.isIn(idList)))
        .go();
    await (_db.delete(_db.listManualItems)
          ..where((m) =>
              m.shoppingListId.equals(listId) & m.id.isIn(idList)))
        .go();
  }

  /// Azzera spunte e rimozioni che non descrivono più il fabbisogno corrente
  /// (vedi [staleManualIngredientIds]).
  ///
  /// Gli **override di quantità** sopravvivono di proposito: sono un valore
  /// digitato dall'utente ("di farina ne compro comunque 2 kg"), non una
  /// constatazione sullo stato della spesa, e la riga resta visibile con
  /// l'etichetta "modificato" — quindi il fabbisogno cresciuto è comunque
  /// sotto gli occhi, e "Ripristina calcolato" è a un tap. Si cancella solo
  /// l'override di **rimozione**, che invece nasconderebbe la riga.
  ///
  /// Cross-device è best-effort (ADR §6): ogni dispositivo confronta il
  /// proprio snapshot locale, quindi in una finestra di sync può azzerare una
  /// spunta in anticipo. Errare per eccesso di visibilità è il verso giusto —
  /// il guasto che questo corregge era una riga che spariva in silenzio.
  Future<void> _clearStaleManualState(String listId, Set<String> stale) async {
    if (stale.isEmpty) return;
    final ids = stale.toList();

    await (_db.delete(_db.listChecks)
          ..where((c) =>
              c.shoppingListId.equals(listId) & c.ingredientId.isIn(ids)))
        .go();
    await (_db.delete(_db.listOverrides)
          ..where((o) =>
              o.shoppingListId.equals(listId) &
              o.ingredientId.isIn(ids) &
              o.removed.equals(true)))
        .go();
  }

  // --- Combined reading of the two layers -----------------------------------

  Stream<List<GeneratedItemView>> watchGeneratedItems(String listId) {
    return _db.customSelect(
      'SELECT g.ingredient_id AS ingredient_id, i.name AS name, '
      'g.unit AS unit, i.category AS category, g.qty AS qty, g.is_qb AS is_qb, '
      'i.seed_key AS seed_key, i.name_modified AS name_modified, '
      'i.always_in_list AS always_in_list, '
      'o.qty_override AS qty_override, o.removed AS removed, '
      'o.id AS override_id, c.checked AS checked '
      'FROM list_generated_row g '
      'JOIN ingredient i ON i.id = g.ingredient_id '
      'LEFT JOIN list_override o ON o.shopping_list_id = g.shopping_list_id '
      'AND o.ingredient_id = g.ingredient_id '
      'LEFT JOIN list_check c ON c.shopping_list_id = g.shopping_list_id '
      'AND c.ingredient_id = g.ingredient_id '
      'WHERE g.shopping_list_id = ? '
      'ORDER BY i.name',
      variables: [Variable.withString(listId)],
      readsFrom: {
        _db.listGeneratedRows,
        _db.ingredients,
        _db.listOverrides,
        _db.listChecks,
      },
    ).watch().map((rows) {
      return rows.map((r) {
        final hasOverride = r.readNullable<String>('override_id') != null;
        return GeneratedItemView(
          ingredientId: r.read<String>('ingredient_id'),
          name: r.read<String>('name'),
          unit: r.read<String>('unit'),
          category: r.readNullable<String>('category'),
          generatedQty: r.readNullable<double>('qty'),
          overrideQty: r.readNullable<double>('qty_override'),
          isQb: r.read<int>('is_qb') != 0,
          removed: (r.readNullable<int>('removed') ?? 0) != 0,
          hasOverride: hasOverride,
          checked: (r.readNullable<int>('checked') ?? 0) != 0,
          seedKey: r.readNullable<String>('seed_key'),
          nameModified: (r.readNullable<int>('name_modified') ?? 0) != 0,
          isRecurring: (r.readNullable<int>('always_in_list') ?? 0) != 0,
        );
      }).toList();
    });
  }

  /// True quando il livello generato di [listId] ha più righe per lo stesso
  /// ingrediente: una lista che [generate] non produce mai, quindi arrivata
  /// dal sync. La schermata Lista la ripara rigenerando.
  ///
  /// Serve perché l'impronta ([watchPlanHash]) è calcolata sugli input, non
  /// sulle righe: una lista doppia ha l'impronta "giusta" e, senza questo
  /// controllo, restava doppia finché una rigenerazione nata per altri motivi
  /// non la sostituiva. Le fonti note: le righe a id casuale scritte da una
  /// versione dell'app precedente agli id deterministici (anche da una coda
  /// d'upload rimasta ferma su un telefono, 30/10/2026), e un merge di
  /// ingredienti che ripunta una riga su un ingrediente già in lista.
  /// La riparazione converge: le righe che produce sono le stesse su ogni
  /// dispositivo.
  Stream<bool> watchHasDuplicateGeneratedRows(String listId) {
    return _db.customSelect(
      'SELECT COUNT(*) - COUNT(DISTINCT ingredient_id) AS extra '
      'FROM list_generated_row WHERE shopping_list_id = ?',
      variables: [Variable.withString(listId)],
      readsFrom: {_db.listGeneratedRows},
    ).watchSingle().map((r) => r.read<int>('extra') > 0);
  }

  /// Free-text manual items only (legacy items with no catalog reference).
  /// Catalog-referenced manual items live in the generated/aggregated layer.
  Stream<List<ManualItemView>> watchManualItems(String listId) {
    return _db.customSelect(
      'SELECT m.id AS id, m.name AS name, m.qty AS qty, m.unit AS unit, '
      'c.checked AS checked '
      'FROM list_manual_item m '
      'LEFT JOIN list_check c ON c.shopping_list_id = m.shopping_list_id '
      'AND c.manual_item_id = m.id '
      'WHERE m.shopping_list_id = ? AND m.ingredient_id IS NULL '
      'ORDER BY m.created_at',
      variables: [Variable.withString(listId)],
      readsFrom: {_db.listManualItems, _db.listChecks},
    ).watch().map((rows) {
      return rows
          .map((r) => ManualItemView(
                id: r.read<String>('id'),
                name: r.read<String>('name'),
                qty: r.readNullable<double>('qty'),
                unit: r.readNullable<String>('unit'),
                checked: (r.readNullable<int>('checked') ?? 0) != 0,
              ))
          .toList();
    });
  }

  // --- Overrides on generated rows (FR-13/21) -------------------------------

  Future<void> _upsertOverride(
    String listId,
    String ingredientId, {
    double? qtyOverride,
    required bool removed,
  }) async {
    final now = DateTime.now().toUtc();
    final existing = await (_db.select(_db.listOverrides)
          ..where((o) =>
              o.shoppingListId.equals(listId) &
              o.ingredientId.equals(ingredientId)))
        .getSingleOrNull();
    if (existing == null) {
      await _db.into(_db.listOverrides).insert(
            ListOverridesCompanion.insert(
              id: _uuid.v4(),
              shoppingListId: listId,
              ingredientId: ingredientId,
              householdId: _householdId,
              qtyOverride: Value(qtyOverride),
              removed: Value(removed),
              createdAt: now,
              updatedAt: now,
            ),
          );
    } else {
      await (_db.update(_db.listOverrides)
            ..where((o) => o.id.equals(existing.id)))
          .write(ListOverridesCompanion(
        qtyOverride: Value(qtyOverride),
        removed: Value(removed),
        updatedAt: Value(now),
      ));
    }
  }

  Future<void> setOverrideQty(
          String listId, String ingredientId, double qty) =>
      _upsertOverride(listId, ingredientId, qtyOverride: qty, removed: false);

  Future<void> removeGeneratedRow(String listId, String ingredientId) async {
    final snap = await _generatedSnapshot(listId, ingredientId);
    await _upsertOverride(listId, ingredientId,
        qtyOverride: null, removed: true);
    await _logEvent(listId,
        action: 'removed',
        ingredientId: ingredientId,
        name: snap.name,
        qty: snap.qty,
        unit: snap.unit);
  }

  /// Restores a generated row to its computed value, deleting the override.
  /// When the override was a *removal*, restoring re-adds the row to the list,
  /// so it is logged as an `added` event (FR-34 — an undo is a new event).
  Future<void> restoreGeneratedRow(String listId, String ingredientId) async {
    final existing = await (_db.select(_db.listOverrides)
          ..where((o) =>
              o.shoppingListId.equals(listId) &
              o.ingredientId.equals(ingredientId)))
        .getSingleOrNull();
    await (_db.delete(_db.listOverrides)
          ..where((o) =>
              o.shoppingListId.equals(listId) &
              o.ingredientId.equals(ingredientId)))
        .go();
    if (existing?.removed == true) {
      final snap = await _generatedSnapshot(listId, ingredientId);
      await _logEvent(listId,
          action: 'added',
          ingredientId: ingredientId,
          name: snap.name,
          qty: snap.qty,
          unit: snap.unit);
    }
  }

  /// Snapshot (name/qty/unit) of a generated row + its ingredient, for the
  /// audit log. Prefers the override qty when present, else the generated qty.
  Future<({String name, double? qty, String? unit})> _generatedSnapshot(
      String listId, String ingredientId) async {
    final ingredient = await (_db.select(_db.ingredients)
          ..where((i) => i.id.equals(ingredientId)))
        .getSingleOrNull();
    final gen = await (_db.select(_db.listGeneratedRows)
          ..where((g) =>
              g.shoppingListId.equals(listId) &
              g.ingredientId.equals(ingredientId)))
        .getSingleOrNull();
    return (
      name: ingredient?.name ?? ingredientId,
      qty: gen?.qty,
      unit: ingredient?.unit ?? gen?.unit,
    );
  }

  // --- Manual items (FR-13) -------------------------------------------------

  /// Adds a manual item. When [ingredientId] is set the item references the
  /// catalog and is aggregated into the generated layer (the caller should
  /// regenerate); when null it is a free-text item shown in the manual
  /// section. New adds always go through the catalog lookup (FR-13 v0.7.1);
  /// free text is only reachable via the deliberate "create ingredient" path.
  Future<void> addManualItem(
    String listId, {
    required String name,
    double? qty,
    String? unit,
    String? ingredientId,
  }) async {
    final now = DateTime.now().toUtc();
    await _db.into(_db.listManualItems).insert(
          ListManualItemsCompanion.insert(
            id: _uuid.v4(),
            shoppingListId: listId,
            householdId: _householdId,
            ingredientId: Value(ingredientId),
            name: name,
            qty: Value(qty),
            unit: Value(unit),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await _logEvent(listId,
        action: 'added',
        ingredientId: ingredientId,
        name: name,
        qty: qty,
        unit: unit);
  }

  Future<void> removeManualItem(String listId, String manualItemId) async {
    final item = await (_db.select(_db.listManualItems)
          ..where((m) => m.id.equals(manualItemId)))
        .getSingleOrNull();
    await _db.transaction(() async {
      await (_db.delete(_db.listChecks)
            ..where((c) =>
                c.shoppingListId.equals(listId) &
                c.manualItemId.equals(manualItemId)))
          .go();
      await (_db.delete(_db.listManualItems)
            ..where((m) => m.id.equals(manualItemId)))
          .go();
    });
    if (item != null) {
      await _logEvent(listId,
          action: 'removed',
          ingredientId: item.ingredientId,
          name: item.name,
          qty: item.qty,
          unit: item.unit);
    }
  }

  // --- Purchase checks, idempotent and persistent (FR-21) -------------------

  Future<void> setIngredientChecked(
      String listId, String ingredientId, bool checked) async {
    if (!checked) {
      await (_db.delete(_db.listChecks)
            ..where((c) =>
                c.shoppingListId.equals(listId) &
                c.ingredientId.equals(ingredientId)))
          .go();
      return;
    }
    final existing = await (_db.select(_db.listChecks)
          ..where((c) =>
              c.shoppingListId.equals(listId) &
              c.ingredientId.equals(ingredientId)))
        .getSingleOrNull();
    if (existing != null) return;
    await _db.into(_db.listChecks).insert(
          ListChecksCompanion.insert(
            id: _uuid.v4(),
            shoppingListId: listId,
            ingredientId: Value(ingredientId),
            householdId: _householdId,
            checked: const Value(true),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
  }

  Future<void> setManualChecked(
      String listId, String manualItemId, bool checked) async {
    if (!checked) {
      await (_db.delete(_db.listChecks)
            ..where((c) =>
                c.shoppingListId.equals(listId) &
                c.manualItemId.equals(manualItemId)))
          .go();
      return;
    }
    final existing = await (_db.select(_db.listChecks)
          ..where((c) =>
              c.shoppingListId.equals(listId) &
              c.manualItemId.equals(manualItemId)))
        .getSingleOrNull();
    if (existing != null) return;
    await _db.into(_db.listChecks).insert(
          ListChecksCompanion.insert(
            id: _uuid.v4(),
            shoppingListId: listId,
            manualItemId: Value(manualItemId),
            householdId: _householdId,
            checked: const Value(true),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
  }

  // --- Plan from "Cosa posso fare?" (FR-43) ---------------------------------

  /// Plans [dishId] on [day] and checks, on the list, the ingredients of that
  /// dish the user said they have ([ownedIngredientIds], the ephemeral FR-38
  /// selection: read here, never stored).
  ///
  /// ⚠️ **The order is the feature.** [generate] drops the check of every
  /// ingredient whose need grows or that (re)appears (see
  /// [staleManualIngredientIds]) — and planning a dish is exactly that. A
  /// check written before regenerating would be wiped by it, either here or
  /// by the Lista tab's own auto-regeneration racing ahead. So: plan →
  /// explicit [generate] → then the checks, which the next regeneration
  /// leaves alone because the need no longer changes.
  ///
  /// Only an ingredient this dish brings onto the list is checked. One that
  /// was already there for another dinner stays unchecked: checks are per
  /// ingredient, so checking it would hide that other dinner's need too —
  /// the silent-vanishing row FR-21 was revised to prevent. The baseline is
  /// computed read-only before planning, from the same lines [generate] uses.
  Future<PlanWithOwnedResult> planDishCheckingOwned({
    required String dishId,
    required PlanWindowDay day,
    required Set<String> ownedIngredientIds,
    DateTime? asOf,
  }) async {
    final di = _db.dishIngredients;
    final dishRows = await (_db.selectOnly(di)
          ..addColumns([di.ingredientId])
          ..where(di.dishId.equals(dishId) & di.householdId.equals(_householdId)))
        .get();
    final owned = ownedIngredientIds
        .intersection({for (final r in dishRows) r.read(di.ingredientId)!});

    final listBefore = await _getList();
    // Una voce manuale già comprata non è il fabbisogno di un'altra cena: la
    // rigenerazione qui sotto la toglie (il piatto fa crescere quel
    // fabbisogno), quindi non deve impedire la spunta del posseduto.
    final boughtBefore = listBefore == null || owned.isEmpty
        ? const <String>{}
        : await _boughtManualItemIds(listBefore.id, onlyIngredients: owned);
    final neededBefore = {
      for (final r in aggregateList(await _gatherAllLines(listBefore?.id,
          asOf: asOf, excludeManualIds: boughtBefore)))
        r.ingredientId,
    };

    final planned =
        await PlanRepository(_db, _householdId).planDish(day, dishId);
    if (!planned) {
      return const PlanWithOwnedResult(
          planned: false, checked: 0, keptForOtherDinners: 0);
    }

    final listId = await generate(asOf: asOf);
    if (owned.isEmpty) {
      return const PlanWithOwnedResult(
          planned: true, checked: 0, keptForOtherDinners: 0);
    }
    final neededNow = {
      for (final g in await (_db.select(_db.listGeneratedRows)
            ..where((g) => g.shoppingListId.equals(listId)))
          .get())
        g.ingredientId,
    };
    var checked = 0;
    var kept = 0;
    for (final id in owned) {
      // Not on the list (the day is past the horizon): nothing to check.
      if (!neededNow.contains(id)) continue;
      if (neededBefore.contains(id)) {
        kept++;
        continue;
      }
      await setIngredientChecked(listId, id, true);
      checked++;
    }
    return PlanWithOwnedResult(
        planned: true, checked: checked, keptForOtherDinners: kept);
  }

  // --- Shopping reset (FR-31 v0.7.1) ----------------------------------------

  /// "Reset spesa": starts a new shopping cycle by clearing all purchase
  /// checks and re-activating every excluded recurring ingredient (FR-29).
  /// Manual items already checked were bought and leave with the cycle
  /// (17/10/2026, see [boughtManualItemIds]); unchecked ones stay. Preserves
  /// generated rows and overrides. The caller regenerates afterwards.
  Future<void> resetChecks(String listId) async {
    await _db.transaction(() async {
      // Letto PRIMA di cancellare le spunte: sono loro a dire cosa è comprato.
      await _deleteManualItems(listId, await _boughtManualItemIds(listId));
      await (_db.delete(_db.listChecks)
            ..where((c) => c.shoppingListId.equals(listId)))
          .go();
      await (_db.delete(_db.listRecurringExclusions)
            ..where((e) => e.shoppingListId.equals(listId)))
          .go();
    });
  }

  // --- Recurring exclusions (FR-29 v0.7.1) ----------------------------------

  /// Excludes a recurring ingredient from the global list. The exclusion
  /// persists across regenerations and is cleared only by "reset spesa"
  /// ([resetChecks]).
  Future<void> excludeRecurring(String listId, String ingredientId) async {
    final now = DateTime.now().toUtc();
    await _db.into(_db.listRecurringExclusions).insert(
          ListRecurringExclusionsCompanion.insert(
            id: _uuid.v4(),
            shoppingListId: listId,
            ingredientId: ingredientId,
            householdId: _householdId,
            createdAt: now,
          ),
        );
  }

  /// Re-includes a previously excluded recurring ingredient.
  Future<void> includeRecurring(String listId, String ingredientId) {
    return (_db.delete(_db.listRecurringExclusions)
          ..where((e) =>
              e.shoppingListId.equals(listId) &
              e.ingredientId.equals(ingredientId)))
        .go();
  }

  // --- Audit log (FR-34 v0.7.1) ---------------------------------------------

  /// Household-synced, append-only history of user add/remove actions on the
  /// list, most recent first. Snapshots keep it readable after ingredient
  /// deletion. Only user actions are logged (see [_logEvent]); automatic
  /// regeneration churn and check/uncheck are not.
  Stream<List<ListEvent>> watchEvents(String listId) {
    return (_db.select(_db.listEvents)
          ..where((e) => e.shoppingListId.equals(listId))
          ..orderBy([
            (e) => OrderingTerm.desc(e.createdAt),
            (e) => OrderingTerm.desc(e.id),
          ]))
        .watch();
  }

  /// Appends an audit event and prunes to the retention cap. Called only from
  /// user-initiated add/remove paths — never from [generate] (regeneration is
  /// silent churn, FR-21) and never from check/uncheck.
  Future<void> _logEvent(
    String listId, {
    required String action,
    String? ingredientId,
    required String name,
    double? qty,
    String? unit,
  }) async {
    await _db.into(_db.listEvents).insert(
          ListEventsCompanion.insert(
            id: _uuid.v4(),
            shoppingListId: listId,
            householdId: _householdId,
            action: action,
            ingredientId: Value(ingredientId),
            name: name,
            qty: Value(qty),
            unit: Value(unit),
            createdAt: DateTime.now().toUtc(),
          ),
        );
    await _pruneEvents(listId);
  }

  /// Enforces the retention cap: drop events older than the retention window,
  /// then, if still over the count cap, drop the oldest beyond it.
  Future<void> _pruneEvents(String listId) async {
    final cutoff = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: kListEventRetentionDays));
    await (_db.delete(_db.listEvents)
          ..where((e) =>
              e.shoppingListId.equals(listId) &
              e.createdAt.isSmallerThanValue(cutoff)))
        .go();

    final remaining = await (_db.select(_db.listEvents)
          ..where((e) => e.shoppingListId.equals(listId))
          ..orderBy([
            (e) => OrderingTerm.desc(e.createdAt),
            (e) => OrderingTerm.desc(e.id),
          ]))
        .get();
    if (remaining.length > kListEventMaxCount) {
      final overflowIds =
          remaining.skip(kListEventMaxCount).map((e) => e.id).toList();
      await (_db.delete(_db.listEvents)..where((e) => e.id.isIn(overflowIds)))
          .go();
    }
  }
}
