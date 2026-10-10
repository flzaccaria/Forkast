import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/ingredient_repository.dart';

/// Management rules for the ingredient catalog (FR-16/17/18) on a
/// "PowerSync-style" schema (without DEFAULT).
void main() {
  late AppDatabase db;
  late IngredientRepository repo;
  const householdId = 'hh-1';

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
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
    await exec('''CREATE TABLE list_generated_row (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty REAL, unit TEXT, is_qb INTEGER,
      created_at TEXT)''');
    await exec('''CREATE TABLE list_override (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty_override REAL, removed INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_check (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      manual_item_id TEXT, household_id TEXT, checked INTEGER,
      updated_at TEXT)''');
    await exec('''CREATE TABLE list_recurring_exclusion (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, created_at TEXT)''');
    await exec('''CREATE TABLE list_manual_item (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, household_id TEXT,
      name TEXT, qty REAL, unit TEXT, ingredient_id TEXT,
      created_at TEXT, updated_at TEXT)''');
    repo = IngredientRepository(db, householdId);
  });

  tearDown(() async => db.close());

  Future<void> seedDish(String id) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishes).insert(DishesCompanion.insert(
        id: id, householdId: householdId, name: id, createdAt: now, updatedAt: now));
  }

  Future<void> use(String dishId, String ingredientId, double? qty) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishIngredients).insert(DishIngredientsCompanion.insert(
          id: 'di-$dishId-$ingredientId',
          dishId: dishId,
          ingredientId: ingredientId,
          householdId: householdId,
          qtyBase4: Value(qty),
          createdAt: now,
          updatedAt: now,
        ));
  }

  group('FR-16 unit locked after use', () {
    test('the unit is modifiable until it is used', () async {
      final ing = await repo.create(name: 'Latte', unit: 'ml');
      await repo.update(ing.id, name: 'Latte', unit: 'l');
      final updated = await repo.watchAll().first;
      expect(updated.single.unit, 'l');
    });

    test('the unit no longer changes after use in a dish', () async {
      final ing = await repo.create(name: 'Latte', unit: 'ml');
      await seedDish('d1');
      await use('d1', ing.id, 200);

      expect(await repo.isUnitLocked(ing.id), true);
      await repo.update(ing.id, name: 'Latte intero', unit: 'l');
      final updated = await repo.watchAll().first;
      expect(updated.single.name, 'Latte intero'); // name yes
      expect(updated.single.unit, 'ml'); // unit no
    });
  });

  group('FR-17 protected deletion', () {
    test('not deletable if in use, deletable after removal', () async {
      final ing = await repo.create(name: 'Carne', unit: 'g');
      await seedDish('d1');
      await use('d1', ing.id, 600);

      expect(await repo.usageCount(ing.id), 1);
      expect(await repo.dishesUsing(ing.id), ['d1']);
      expect(await repo.deleteIfUnused(ing.id), false);

      await (db.delete(db.dishIngredients)
            ..where((di) => di.ingredientId.equals(ing.id)))
          .go();
      expect(await repo.deleteIfUnused(ing.id), true);
      expect(await repo.watchAll().first, isEmpty);
    });
  });

  group('department (category)', () {
    test('is saved at creation and read back', () async {
      final ing =
          await repo.create(name: 'Mele', unit: 'g', category: 'Ortofrutta');
      expect(ing.category, 'Ortofrutta');
      expect((await repo.watchAll().first).single.category, 'Ortofrutta');
    });

    test('is always modifiable, even if the unit is locked', () async {
      final ing = await repo.create(name: 'Latte', unit: 'ml');
      await seedDish('d1');
      await use('d1', ing.id, 200);
      expect(await repo.isUnitLocked(ing.id), true);

      await repo.update(ing.id,
          name: 'Latte', category: const Value('Latticini e uova'));
      expect((await repo.watchAll().first).single.category, 'Latticini e uova');

      // It can also be cleared ("No department").
      await repo.update(ing.id, name: 'Latte', category: const Value(null));
      expect((await repo.watchAll().first).single.category, isNull);
    });
  });

  group('FR-18 merge duplicates', () {
    test('merges only with matching units', () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'pz');
      expect(await repo.merge(sourceId: a.id, targetId: b.id), false);
      expect((await repo.watchAll().first).length, 2);
    });

    test('repoints the dish rows to the target', () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      await seedDish('d1');
      await use('d1', a.id, 300);

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      expect((await repo.watchAll().first).single.id, b.id);
      // The dish row now points to the target with the same quantity.
      expect(await repo.usageCount(b.id), 1);
      final rows = await db.select(db.dishIngredients).get();
      expect(rows.single.ingredientId, b.id);
      expect(rows.single.qtyBase4, 300);
    });

    test('sums the quantities when a dish already uses the target', () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      await seedDish('d1');
      await use('d1', a.id, 300);
      await use('d1', b.id, 200);

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final rows = await db.select(db.dishIngredients).get();
      expect(rows.length, 1);
      expect(rows.single.ingredientId, b.id);
      expect(rows.single.qtyBase4, 500);
    });

    test('deletes the source ingredient after merging (no ghost duplicate)',
        () async {
      final a = await repo.create(name: 'Pomodori freschi', unit: 'pz');
      final b = await repo.create(name: 'Pomodori doppione', unit: 'pz');
      await seedDish('d1');
      await use('d1', a.id, 2);

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final remaining = await repo.watchAll().first;
      expect(remaining.length, 1);
      expect(remaining.single.id, b.id);
    });

    test('drops stale generated rows tied to the source', () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      final now = DateTime.now().toUtc();
      await db.into(db.listGeneratedRows).insert(ListGeneratedRowsCompanion.insert(
            id: 'row-1',
            shoppingListId: 'list-1',
            ingredientId: a.id,
            householdId: householdId,
            unit: 'g',
            createdAt: now,
          ));

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final rows = await db.select(db.listGeneratedRows).get();
      expect(rows, isEmpty);
    });

    test('repoints an override to the target when there is no conflict',
        () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      final now = DateTime.now().toUtc();
      await db.into(db.listOverrides).insert(ListOverridesCompanion.insert(
            id: 'ov-1',
            shoppingListId: 'list-1',
            ingredientId: a.id,
            householdId: householdId,
            removed: const Value(false),
            createdAt: now,
            updatedAt: now,
          ));

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final rows = await db.select(db.listOverrides).get();
      expect(rows.single.ingredientId, b.id);
    });

    test('drops the source override when the target already has one for the same list',
        () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      final now = DateTime.now().toUtc();
      await db.into(db.listOverrides).insert(ListOverridesCompanion.insert(
            id: 'ov-source',
            shoppingListId: 'list-1',
            ingredientId: a.id,
            householdId: householdId,
            removed: const Value(false),
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.listOverrides).insert(ListOverridesCompanion.insert(
            id: 'ov-target',
            shoppingListId: 'list-1',
            ingredientId: b.id,
            householdId: householdId,
            removed: const Value(false),
            createdAt: now,
            updatedAt: now,
          ));

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final rows = await db.select(db.listOverrides).get();
      expect(rows.single.id, 'ov-target');
    });

    test('repoints a recurring exclusion and a check to the target', () async {
      final a = await repo.create(name: 'Pomodori', unit: 'g');
      final b = await repo.create(name: 'Pomodoro', unit: 'g');
      final now = DateTime.now().toUtc();
      await db.into(db.listRecurringExclusions).insert(
          ListRecurringExclusionsCompanion.insert(
              id: 'ex-1',
              shoppingListId: 'list-1',
              ingredientId: a.id,
              householdId: householdId,
              createdAt: now));
      await db.into(db.listChecks).insert(ListChecksCompanion.insert(
            id: 'chk-1',
            shoppingListId: 'list-1',
            householdId: householdId,
            ingredientId: Value(a.id),
            checked: const Value(true),
            updatedAt: now,
          ));

      expect(await repo.merge(sourceId: a.id, targetId: b.id), true);
      final exclusions = await db.select(db.listRecurringExclusions).get();
      expect(exclusions.single.ingredientId, b.id);
      final checks = await db.select(db.listChecks).get();
      expect(checks.single.ingredientId, b.id);
    });
  });

  group('FR-17/18 — riferimenti lista (il bug della resurrezione)', () {
    // Le FK lato Supabase sono NO ACTION: una riga lista che punta ancora
    // all'ingrediente respinge il DELETE sul server, `isFatalUploadError` lo
    // salta come permanente e il sync-down RESUSCITA l'ingrediente — senza
    // errori a schermo. merge() puliva tutto tranne list_manual_item;
    // deleteIfUnused non puliva niente.
    Future<String> seedIngredient(String id,
        {bool alwaysInList = false}) async {
      await repo.create(
          name: id, unit: 'g', isQb: false, alwaysInList: alwaysInList);
      final row = await (db.select(db.ingredients)
            ..where((i) => i.name.equals(id)))
          .getSingle();
      return row.id;
    }

    Future<void> addManualRef(String ingredientId) async {
      final now = DateTime.now().toUtc();
      await db.into(db.listManualItems).insert(ListManualItemsCompanion.insert(
            id: 'm-$ingredientId',
            shoppingListId: 'l-1',
            householdId: householdId,
            name: ingredientId,
            createdAt: now,
            updatedAt: now,
            ingredientId: Value(ingredientId),
          ));
    }

    test('deleteIfUnused pulisce OGNI riferimento lista nella transazione',
        () async {
      final id = await seedIngredient('Caffè', alwaysInList: true);
      await addManualRef(id);
      final now = DateTime.now().toUtc();
      await db.into(db.listGeneratedRows).insert(
          ListGeneratedRowsCompanion.insert(
              id: 'g-1',
              shoppingListId: 'l-1',
              ingredientId: id,
              householdId: householdId,
              unit: 'g',
              createdAt: now));
      await db.into(db.listRecurringExclusions).insert(
          ListRecurringExclusionsCompanion.insert(
              id: 'e-1',
              shoppingListId: 'l-1',
              ingredientId: id,
              householdId: householdId,
              createdAt: now));

      expect(await repo.deleteIfUnused(id), true);

      expect(
          await (db.select(db.listManualItems)
                ..where((m) => m.ingredientId.equals(id)))
              .get(),
          isEmpty);
      expect(
          await (db.select(db.listGeneratedRows)
                ..where((g) => g.ingredientId.equals(id)))
              .get(),
          isEmpty);
      expect(
          await (db.select(db.listRecurringExclusions)
                ..where((e) => e.ingredientId.equals(id)))
              .get(),
          isEmpty);
    });

    test('merge ripunta anche le voci manuali al target', () async {
      final source = await seedIngredient('Latte intero');
      final target = await seedIngredient('Latte');
      await addManualRef(source);

      expect(await repo.merge(sourceId: source, targetId: target), true);

      final rows = await db.select(db.listManualItems).get();
      expect(rows, hasLength(1));
      expect(rows.single.ingredientId, target,
          reason: 'la voce manuale deve seguire il merge, non restare '
              'appesa alla sorgente (che il server non può cancellare)');
    });
  });
}
