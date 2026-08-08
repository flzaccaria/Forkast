import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/list_view.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/list_repository.dart';

/// Spunte e rimozioni che non descrivono più il fabbisogno corrente (FR-21,
/// rivisto 08/08/2026) — vedi `staleManualIngredientIds`.
///
/// Regressione della segnalazione "ho aggiunto la pizza anche la settimana
/// prossima e gli ingredienti non sono comparsi in lista": l'aggregazione era
/// giusta (caso A), ma la riga restava spuntata dalla spesa precedente e
/// l'imbuto "nascondi spuntati" — attivo di default — la faceva sparire senza
/// alcun segnale.
void main() {
  late AppDatabase db;
  late ListRepository repo;
  const householdId = 'hh-1';

  // "Oggi": mercoledì 15 luglio 2026 (settimana ISO 29).
  final asOf = DateTime(2026, 7, 15);
  final curYear = isoWeekYear(asOf);
  final curWeek = isoWeekNumber(asOf);
  final next = asOf.add(const Duration(days: 7));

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
      difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT,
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

  Future<void> seedIngredient(String id, String name) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: id,
          householdId: householdId,
          name: name,
          unit: 'g',
          isQb: const Value(false),
          alwaysInList: const Value(false),
          nameModified: const Value(false),
          roundingKind: const Value('weight'),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<void> seedDish(String dishId, Map<String, double> ingredients) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishes).insert(DishesCompanion.insert(
          id: dishId,
          householdId: householdId,
          name: dishId,
          createdAt: now,
          updatedAt: now,
        ));
    for (final e in ingredients.entries) {
      await db.into(db.dishIngredients).insert(DishIngredientsCompanion.insert(
            id: 'di-$dishId-${e.key}',
            dishId: dishId,
            ingredientId: e.key,
            householdId: householdId,
            qtyBase4: Value(e.value),
            createdAt: now,
            updatedAt: now,
          ));
    }
  }

  Future<void> planDinner({
    required int year,
    required int week,
    required int dayOfWeek,
    required String dishId,
    int guests = 4,
  }) async {
    final now = DateTime.now().toUtc();
    final wpId = 'wp-$year-$week';
    final wp = await (db.select(db.weekPlans)..where((w) => w.id.equals(wpId)))
        .getSingleOrNull();
    if (wp == null) {
      await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
            id: wpId,
            householdId: householdId,
            year: year,
            week: week,
            createdAt: now,
            updatedAt: now,
          ));
    }
    final pdId = 'pd-$year-$week-$dayOfWeek';
    final pd = await (db.select(db.planDays)..where((d) => d.id.equals(pdId)))
        .getSingleOrNull();
    if (pd == null) {
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: pdId,
            weekPlanId: wpId,
            householdId: householdId,
            dayOfWeek: dayOfWeek,
            guests: guests,
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.planDayDishes).insert(PlanDayDishesCompanion.insert(
          id: 'pdd-$pdId-$dishId',
          planDayId: pdId,
          dishId: dishId,
          householdId: householdId,
          sortOrder: const Value(0),
          createdAt: now,
        ));
  }

  test('A — pizza in due settimane: le quantità si sommano', () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza giovedì di questa settimana (futuro).
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.thursday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    var items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 500);

    // Pizza anche lunedì prossimo.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 1000, reason: '500 + 500');
  });

  test('B — la riga rientra in lista dopo che la cena è passata: non spuntata',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza lunedì di questa settimana → in lista.
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.monday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);

    // L'utente fa la spesa e spunta la farina.
    await repo.setIngredientChecked(id, 'farina', true);

    // Lunedì passa: la cena esce dall'orizzonte, la riga sparisce.
    id = await repo.generate(asOf: asOf); // asOf = mercoledì
    var items = await repo.watchGeneratedItems(id).first;
    expect(items, isEmpty, reason: 'la cena di lunedì è passata');

    // Ora pianifico la pizza la settimana prossima.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    items = await repo.watchGeneratedItems(id).first;

    expect(items.single.displayQty, 500, reason: 'la riga è stata rigenerata');
    expect(items.single.checked, isFalse,
        reason: 'una riga NUOVA non deve nascere già spuntata');

    final visibili = applyCheckedFilter(items,
        showChecked: false, isChecked: (x) => x.checked);
    expect(visibili, isNotEmpty,
        reason: 'con il filtro di default la riga deve essere VISIBILE');
  });

  test('D — riga già spuntata e fabbisogno raddoppiato: torna visibile',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza venerdì di questa settimana (ancora futura).
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.friday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.setIngredientChecked(id, 'farina', true);

    // Aggiungo la pizza anche lunedì prossimo → servono 1000 g, non 500.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    final items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 1000);

    final visibili = applyCheckedFilter(items,
        showChecked: false, isChecked: (x) => x.checked);
    expect(visibili, isNotEmpty,
        reason: 'il fabbisogno è aumentato: la riga deve tornare visibile');
  });

  test('E — fabbisogno invariato: la spunta PERSISTE (FR-21)', () async {
    await seedIngredient('farina', 'Farina');
    await seedIngredient('lievito', 'Lievito');
    await seedDish('pizza', {'farina': 500});
    await seedDish('pane', {'lievito': 10});

    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.friday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.setIngredientChecked(id, 'farina', true);

    // Cambia il piano (nuova cena, altro ingrediente): la farina non è toccata.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pane');
    id = await repo.generate(asOf: asOf);

    final items = await repo.watchGeneratedItems(id).first;
    final farina = items.firstWhere((i) => i.ingredientId == 'farina');
    expect(farina.displayQty, 500);
    expect(farina.checked, isTrue,
        reason: 'quantità invariata: la spunta sopravvive alla rigenerazione');
  });

  test('C — riga rimossa a mano: torna quando una nuova cena la richiede',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.monday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.removeGeneratedRow(id, 'farina');

    // Cena passata + nuova cena la settimana prossima.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    final items = await repo.watchGeneratedItems(id).first;
    expect(items.single.removed, isFalse,
        reason: 'la rimozione riguardava la lista di allora, non quella nuova');
  });
}
