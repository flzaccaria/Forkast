import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/list_repository.dart';

/// Global two-layer list flow (FR-10/11/12/13/21 v0.7.1) on a "PowerSync-style"
/// schema (tables without DEFAULT), which also catches the unapplied drift
/// defaults (is_qb, removed, checked).
void main() {
  late AppDatabase db;
  late ListRepository repo;
  const householdId = 'hh-1';

  // Deterministic "today": Wednesday 15 July 2026 (ISO week 29).
  final asOf = DateTime(2026, 7, 15);
  final curYear = isoWeekYear(asOf);
  final curWeek = isoWeekNumber(asOf);

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await exec('''CREATE TABLE household (
      id TEXT PRIMARY KEY, name TEXT, default_guests INTEGER,
      week_start_day INTEGER, seeded_at TEXT, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE ingredient (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, unit TEXT,
      is_qb INTEGER, category TEXT, rounding_kind TEXT,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      always_in_list INTEGER DEFAULT 0, default_qty REAL,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT,
      difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT, is_favorite INTEGER,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      always_in_list INTEGER DEFAULT 0, default_qty REAL,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_ingredient (
      id TEXT PRIMARY KEY, dish_id TEXT, ingredient_id TEXT, household_id TEXT,
      qty_base4 REAL, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE week_plan (
      id TEXT PRIMARY KEY, household_id TEXT, year INTEGER, week INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day (
      id TEXT PRIMARY KEY, week_plan_id TEXT, household_id TEXT,
      day_of_week INTEGER, guests INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day_dish (
      id TEXT PRIMARY KEY, plan_day_id TEXT, dish_id TEXT, household_id TEXT,
      sort_order INTEGER, auto_assigned INTEGER DEFAULT 0, created_at TEXT)''');
    await exec('''CREATE TABLE shopping_list (
      id TEXT PRIMARY KEY, household_id TEXT,
      generated_at TEXT, plan_hash TEXT, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_generated_row (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty REAL, unit TEXT, is_qb INTEGER, created_at TEXT)''');
    await exec('''CREATE TABLE list_override (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty_override REAL, removed INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_manual_item (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, household_id TEXT,
      ingredient_id TEXT, name TEXT,
      qty REAL, unit TEXT, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_check (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      manual_item_id TEXT, household_id TEXT, checked INTEGER, updated_at TEXT)''');
    await exec('''CREATE TABLE list_recurring_exclusion (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, created_at TEXT)''');
    await exec('''CREATE TABLE list_event (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, household_id TEXT,
      action TEXT, ingredient_id TEXT, name TEXT, qty REAL, unit TEXT,
      device TEXT, created_at TEXT)''');

    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: householdId,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),
          createdAt: now,
          updatedAt: now,
        ));
    repo = ListRepository(db, householdId);
  });

  tearDown(() async => db.close());

  Future<void> seedIngredient(String id, String name,
      {String unit = 'g',
      bool isQb = false,
      String roundingKind = 'weight',
      bool alwaysInList = false,
      double? defaultQty}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: id,
          householdId: householdId,
          name: name,
          unit: unit,
          isQb: Value(isQb),
          roundingKind: Value(roundingKind),
          alwaysInList: Value(alwaysInList),
          defaultQty: Value(defaultQty),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<void> seedDishIngredient(String dishId, String ingredientId,
      double? qtyBase4) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishIngredients).insert(DishIngredientsCompanion.insert(
          id: 'di-$dishId-$ingredientId',
          dishId: dishId,
          ingredientId: ingredientId,
          householdId: householdId,
          qtyBase4: Value(qtyBase4),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<String> ensureWeekPlan(int year, int week) async {
    final id = 'wp-$year-$week';
    final existing =
        await (db.select(db.weekPlans)..where((w) => w.id.equals(id)))
            .getSingleOrNull();
    if (existing != null) return id;
    final now = DateTime.now().toUtc();
    await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
          id: id,
          householdId: householdId,
          year: year,
          week: week,
          createdAt: now,
          updatedAt: now,
        ));
    return id;
  }

  /// Creates an evening (in ISO year/week/dayOfWeek) with a dish and one
  /// ingredient row.
  Future<void> seedDinner({
    required int year,
    required int week,
    required int dayOfWeek,
    required int guests,
    required String dishId,
    required String ingredientId,
    required double? qtyBase4,
  }) async {
    final now = DateTime.now().toUtc();
    final weekPlanId = await ensureWeekPlan(year, week);
    final planDayId = 'pd-$year-$week-$dayOfWeek';
    final existingDish =
        await (db.select(db.dishes)..where((d) => d.id.equals(dishId)))
            .getSingleOrNull();
    if (existingDish == null) {
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: dishId,
            householdId: householdId,
            name: dishId,
            createdAt: now,
            updatedAt: now,
          ));
    }
    final existingDay =
        await (db.select(db.planDays)..where((d) => d.id.equals(planDayId)))
            .getSingleOrNull();
    if (existingDay == null) {
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: planDayId,
            weekPlanId: weekPlanId,
            householdId: householdId,
            dayOfWeek: dayOfWeek,
            guests: guests,
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.planDayDishes).insert(PlanDayDishesCompanion.insert(
            id: 'pdd-$planDayId-$dishId',
            planDayId: planDayId,
            dishId: dishId,
            householdId: householdId,
            sortOrder: const Value(0),
            createdAt: now,
          ));
    }
    await seedDishIngredient(dishId, ingredientId, qtyBase4);
  }

  Future<String> listId() async => (await repo.watchList().first)!.id;

  test('generate rescales and aggregates all future dinners into one list',
      () async {
    await seedIngredient('carne', 'Carne');
    await seedIngredient('sale', 'Sale', isQb: true);
    // Two dinners in different future weeks → a single aggregated list.
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: DateTime.sunday, // later this week
        guests: 6, // x1.5
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600); // -> 900
    final next = asOf.add(const Duration(days: 7));
    await seedDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        guests: 4,
        dishId: 'd2',
        ingredientId: 'carne',
        qtyBase4: 200); // -> 200, sums to 1100
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: DateTime.sunday,
        guests: 6,
        dishId: 'd1',
        ingredientId: 'sale',
        qtyBase4: null);

    final id = await repo.generate(asOf: asOf);
    final list = await repo.watchList().first;
    expect(list, isNotNull);
    expect(list!.id, id);

    final items = await repo.watchGeneratedItems(id).first;
    final carne = items.firstWhere((i) => i.ingredientId == 'carne');
    final sale = items.firstWhere((i) => i.ingredientId == 'sale');
    expect(carne.displayQty, 1100);
    expect(sale.isQb, true);
    expect(sale.displayQty, isNull);
  });

  test('past dinners are excluded; a day passing drops its ingredients',
      () async {
    await seedIngredient('carne', 'Carne');
    // A dinner exactly today.
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);

    final id = await repo.generate(asOf: asOf);
    expect((await repo.watchGeneratedItems(id).first).length, 1);

    // The next day the dinner is in the past → regeneration empties the list.
    await repo.generate(asOf: asOf.add(const Duration(days: 1)));
    expect((await repo.watchGeneratedItems(id).first), isEmpty);
  });

  test('override: modification, removal and restore', () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    await repo.setOverrideQty(id, 'carne', 500);
    var item = (await repo.watchGeneratedItems(id).first).single;
    expect(item.hasOverride, true);
    expect(item.displayQty, 500);

    await repo.removeGeneratedRow(id, 'carne');
    item = (await repo.watchGeneratedItems(id).first).single;
    expect(item.removed, true);

    await repo.restoreGeneratedRow(id, 'carne');
    item = (await repo.watchGeneratedItems(id).first).single;
    expect(item.hasOverride, false);
    expect(item.removed, false);
    expect(item.displayQty, 600);
  });

  test('free-text manual items: addition and removal', () async {
    await repo.generate(asOf: asOf);
    final id = await listId();

    await repo.addManualItem(id, name: 'Tovaglioli', qty: 2, unit: 'pz');
    var manual = await repo.watchManualItems(id).first;
    expect(manual.single.name, 'Tovaglioli');

    await repo.removeManualItem(id, manual.single.id);
    manual = await repo.watchManualItems(id).first;
    expect(manual, isEmpty);
  });

  test('catalog manual item aggregates into the generated row (FR-13)',
      () async {
    await seedIngredient('pasta', 'Pasta');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'pasta',
        qtyBase4: 400);
    final id = await repo.generate(asOf: asOf);

    // Add 100 g of pasta from the catalog → sums, no duplicate row.
    await repo.addManualItem(id,
        name: 'Pasta', qty: 100, unit: 'g', ingredientId: 'pasta');
    await repo.generate(asOf: asOf);

    final generated = await repo.watchGeneratedItems(id).first;
    final pasta = generated.singleWhere((i) => i.ingredientId == 'pasta');
    expect(pasta.displayQty, 500);
    // A catalog-referenced item does not show in the free-text manual section.
    expect(await repo.watchManualItems(id).first, isEmpty);
  });

  test('catalog manual item appears even when not in the plan', () async {
    await seedIngredient('pane', 'Pane', unit: 'pz', roundingKind: 'whole');
    await repo.generate(asOf: asOf);
    final id = await listId();

    await repo.addManualItem(id,
        name: 'Pane', qty: 2, unit: 'pz', ingredientId: 'pane');
    await repo.generate(asOf: asOf);

    final generated = await repo.watchGeneratedItems(id).first;
    final pane = generated.singleWhere((i) => i.ingredientId == 'pane');
    expect(pane.displayQty, 2);
  });

  test('checks persist across regeneration (FR-21)', () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    await repo.setIngredientChecked(id, 'carne', true);
    expect((await repo.watchGeneratedItems(id).first).single.checked, true);

    await repo.generate(asOf: asOf);
    expect((await repo.watchGeneratedItems(id).first).single.checked, true);

    await repo.setIngredientChecked(id, 'carne', false);
    expect((await repo.watchGeneratedItems(id).first).single.checked, false);
  });

  test('reset clears checks and re-activates excluded recurring (FR-29/31)',
      () async {
    await seedIngredient('olio', 'Olio',
        alwaysInList: true, defaultQty: 1, unit: 'l', roundingKind: 'volume');
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    // Recurring olio is present.
    expect(
        (await repo.watchGeneratedItems(id).first)
            .where((i) => i.ingredientId == 'olio')
            .length,
        1);

    // Exclude it and regenerate → gone; persists across regenerations.
    await repo.excludeRecurring(id, 'olio');
    await repo.generate(asOf: asOf);
    expect(
        (await repo.watchGeneratedItems(id).first)
            .where((i) => i.ingredientId == 'olio'),
        isEmpty);

    // Check carne, then reset: check cleared AND exclusion cleared.
    await repo.setIngredientChecked(id, 'carne', true);
    await repo.resetChecks(id);
    await repo.generate(asOf: asOf);

    final items = await repo.watchGeneratedItems(id).first;
    expect(items.firstWhere((i) => i.ingredientId == 'carne').checked, false);
    expect(items.where((i) => i.ingredientId == 'olio').length, 1);
  });

  // --- Audit log (FR-34) ----------------------------------------------------

  test('manual add/remove log added/removed events with snapshots', () async {
    await repo.generate(asOf: asOf);
    final id = await listId();

    await repo.addManualItem(id, name: 'Tovaglioli', qty: 2, unit: 'pz');
    var events = await repo.watchEvents(id).first;
    expect(events.length, 1);
    expect(events.single.action, 'added');
    expect(events.single.name, 'Tovaglioli');
    expect(events.single.qty, 2);

    final manual = (await repo.watchManualItems(id).first).single;
    await repo.removeManualItem(id, manual.id);
    events = await repo.watchEvents(id).first; // newest first
    expect(events.length, 2);
    expect(events.first.action, 'removed');
    expect(events.first.name, 'Tovaglioli');
  });

  test('removing a generated row logs a removed event; restore logs added',
      () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    await repo.removeGeneratedRow(id, 'carne');
    var events = await repo.watchEvents(id).first;
    expect(events.single.action, 'removed');
    expect(events.single.name, 'Carne');
    expect(events.single.qty, 600);

    await repo.restoreGeneratedRow(id, 'carne');
    events = await repo.watchEvents(id).first;
    expect(events.first.action, 'added');
    expect(events.first.name, 'Carne');
  });

  test('editing quantity (not add/remove) does not log an event', () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    await repo.setOverrideQty(id, 'carne', 500);
    expect(await repo.watchEvents(id).first, isEmpty);
  });

  test('automatic regeneration does not log events', () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);
    await repo.generate(asOf: asOf);
    await repo.generate(asOf: asOf);
    expect(await repo.watchEvents(id).first, isEmpty);
  });

  test('retention cap keeps only the most recent kListEventMaxCount events',
      () async {
    await repo.generate(asOf: asOf);
    final id = await listId();

    for (var i = 0; i < ListRepository.kListEventMaxCount + 15; i++) {
      await repo.addManualItem(id, name: 'item-$i', qty: 1, unit: 'pz');
    }
    final events = await repo.watchEvents(id).first;
    expect(events.length, ListRepository.kListEventMaxCount);
    // Newest kept, oldest pruned.
    expect(events.first.name, 'item-${ListRepository.kListEventMaxCount + 14}');
    expect(events.any((e) => e.name == 'item-0'), false);
  });

  test('currentPlanHash diverges when the plan changes', () async {
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    await repo.generate(asOf: asOf);
    final list = await repo.watchList().first;

    await (db.update(db.planDays)
          ..where((d) => d.id.equals('pd-$curYear-$curWeek-${asOf.weekday}')))
        .write(const PlanDaysCompanion(guests: Value(8)));

    final current = await repo.currentPlanHash(asOf: asOf, listId: list!.id);
    expect(current, isNot(list.planHash));
  });

  test(
      'watchPlanHash applica le esclusioni: coincide con currentPlanHash '
      'e reagisce a excludeRecurring', () async {
    await seedIngredient('olio', 'Olio',
        alwaysInList: true, defaultQty: 1, unit: 'l', roundingKind: 'volume');
    await seedIngredient('carne', 'Carne');
    await seedDinner(
        year: curYear,
        week: curWeek,
        dayOfWeek: asOf.weekday,
        guests: 4,
        dishId: 'd1',
        ingredientId: 'carne',
        qtyBase4: 600);
    final id = await repo.generate(asOf: asOf);

    // Prima del fix lo stream ignorava le esclusioni: l'hash emesso era
    // diverso da currentPlanHash (quindi inservibile — la schermata lo
    // buttava e ricalcolava tutto) e un'esclusione non faceva mai ri-emettere
    // (list_recurring_exclusion non era osservata), quindi né il sync-down
    // dall'altro device né "Reset spesa" rigeneravano.
    final emitted = await repo.watchPlanHash(listId: id).first;
    final current = await repo.currentPlanHash(listId: id);
    expect(emitted, current,
        reason: 'lo stream deve calcolare lo STESSO insieme di righe');

    await repo.excludeRecurring(id, 'olio');
    final afterExclusion = await repo.watchPlanHash(listId: id).first;
    expect(afterExclusion, isNot(emitted),
        reason: "l'esclusione deve cambiare il fingerprint");
    expect(afterExclusion, await repo.currentPlanHash(listId: id));
  });
}
