import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/what_can_i_make.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';

/// Creation, modification and deletion of dishes on a "PowerSync-style" schema
/// (without DEFAULT).
void main() {
  late AppDatabase db;
  late DishRepository repo;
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
    await exec('''CREATE TABLE tag (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, "group" TEXT,
      color TEXT, sort_order INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_tag (
      id TEXT PRIMARY KEY, dish_id TEXT, tag_id TEXT, household_id TEXT,
      created_at TEXT)''');
    await exec('''CREATE TABLE week_plan (
      id TEXT PRIMARY KEY, household_id TEXT, year INTEGER, week INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day (
      id TEXT PRIMARY KEY, week_plan_id TEXT, household_id TEXT,
      day_of_week INTEGER, guests INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day_dish (
      id TEXT PRIMARY KEY, plan_day_id TEXT, dish_id TEXT, household_id TEXT,
      sort_order INTEGER, auto_assigned INTEGER DEFAULT 0, created_at TEXT)''');
    repo = DishRepository(db, householdId);
  });

  tearDown(() async => db.close());

  Future<void> seedIngredient(String id, {bool isQb = false}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: id,
          householdId: householdId,
          name: id,
          unit: 'g',
          isQb: Value(isQb),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<String> seedTag(String id, String group) async {
    final now = DateTime.now().toUtc();
    await db.into(db.tags).insert(TagsCompanion.insert(
          id: id,
          householdId: householdId,
          name: id,
          tagGroup: group,
          sortOrder: const Value(0),
          createdAt: now,
          updatedAt: now,
        ));
    return id;
  }

  test('create saves name, ingredients and tags', () async {
    await seedIngredient('carne');
    await seedTag('primo', 'portata');
    final id = await repo.create(
      name: 'Ragù',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 600)],
      tagIds: ['primo'],
    );
    expect((await repo.getDish(id))!.name, 'Ragù');
    expect((await repo.getIngredients(id)).single.qtyBase4, 600);
  });

  test('update rewrites name, ingredients and tags', () async {
    await seedIngredient('carne');
    await seedIngredient('sale', isQb: true);
    await seedTag('primo', 'portata');
    await seedTag('secondo', 'portata');
    final id = await repo.create(
      name: 'Ragù',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 600)],
      tagIds: ['primo'],
    );

    await repo.update(
      id,
      name: 'Ragù bianco',
      ingredients: [
        DishIngredientDraft(ingredientId: 'carne', qtyBase4: 500),
        DishIngredientDraft(ingredientId: 'sale', qtyBase4: null),
      ],
      tagIds: ['secondo'],
    );

    expect((await repo.getDish(id))!.name, 'Ragù bianco');
    final ings = await repo.getIngredients(id);
    expect(ings.length, 2);
    expect(ings.firstWhere((i) => i.ingredientId == 'carne').qtyBase4, 500);

    final tags = await db.select(db.dishTags).get();
    expect(tags.single.tagId, 'secondo'); // replaced, not accumulated
  });

  test('watchAllWithTags re-emits after local create', () async {
    await seedIngredient('carne');

    final emissions = <List<DishWithTags>>[];
    final sub = repo.watchAllWithTags().listen(emissions.add);
    // Allow initial query to fire.
    await pumpEventQueue();
    expect(emissions, hasLength(1));
    expect(emissions.last, isEmpty);

    // Create a dish — the stream must re-emit with the new dish.
    await repo.create(
      name: 'Carbonara',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 400)],
    );
    await pumpEventQueue();
    expect(emissions, hasLength(2));
    expect(emissions.last, hasLength(1));
    expect(emissions.last.first.dish.name, 'Carbonara');

    await sub.cancel();
  });

  test('delete removes dish, rows, tags and plan assignments', () async {
    await seedIngredient('carne');
    await seedTag('primo', 'portata');
    final id = await repo.create(
      name: 'Ragù',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 600)],
      tagIds: ['primo'],
    );
    // Assign the dish to an evening.
    final now = DateTime.now().toUtc();
    await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
        id: 'wp', householdId: householdId, year: 2026, week: 25,
        createdAt: now, updatedAt: now));
    await db.into(db.planDays).insert(PlanDaysCompanion.insert(
        id: 'pd', weekPlanId: 'wp', householdId: householdId,
        dayOfWeek: 1, guests: 4, createdAt: now, updatedAt: now));
    await db.into(db.planDayDishes).insert(PlanDayDishesCompanion.insert(
        id: 'pdd', planDayId: 'pd', dishId: id, householdId: householdId,
        sortOrder: const Value(0), createdAt: now));

    await repo.delete(id);

    expect(await repo.getDish(id), isNull);
    expect(await repo.getIngredients(id), isEmpty);
    expect(await db.select(db.dishTags).get(), isEmpty);
    expect(await db.select(db.planDayDishes).get(), isEmpty);
  });

  test('update preserves all ingredients when editing an existing dish', () async {
    // Regression: on web PowerSync, batch() inside transaction() after DELETE
    // on the same table only committed the last insert, so editing a dish with
    // N ingredients resulted in only 1 surviving.
    await seedIngredient('carne');
    await seedIngredient('cipolla');
    await seedIngredient('pomodoro');
    final id = await repo.create(
      name: 'Sugo',
      ingredients: [
        DishIngredientDraft(ingredientId: 'carne', qtyBase4: 300),
        DishIngredientDraft(ingredientId: 'cipolla', qtyBase4: 100),
      ],
    );

    // Simulate the edit-dish flow: keep original ingredients + add a new one.
    await repo.update(
      id,
      name: 'Sugo',
      ingredients: [
        DishIngredientDraft(ingredientId: 'carne', qtyBase4: 300),
        DishIngredientDraft(ingredientId: 'cipolla', qtyBase4: 100),
        DishIngredientDraft(ingredientId: 'pomodoro', qtyBase4: 400),
      ],
    );

    final ings = await repo.getIngredients(id);
    expect(ings.length, 3, reason: 'all three ingredients must survive the update');
    expect(ings.map((i) => i.ingredientId).toSet(),
        containsAll(['carne', 'cipolla', 'pomodoro']));
  });

  test('recipe_url is saved and retrieved', () async {
    await seedIngredient('carne');
    final id = await repo.create(
      name: 'Pasta al forno',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 300)],
      recipeUrl: 'https://example.com/pasta',
    );
    final dish = await repo.getDish(id);
    expect(dish!.recipeUrl, 'https://example.com/pasta');

    await repo.update(id,
      name: 'Pasta al forno',
      ingredients: [DishIngredientDraft(ingredientId: 'carne', qtyBase4: 300)],
      recipeUrl: const Value(null),
    );
    final updated = await repo.getDish(id);
    expect(updated!.recipeUrl, isNull);
  });

  group('recipe_source (FR-35)', () {
    Future<String> createWithSource(String name, String? source) async {
      await seedIngredient(name);
      return repo.create(
        name: name,
        ingredients: [DishIngredientDraft(ingredientId: name, qtyBase4: 100)],
        recipeSource: source,
      );
    }

    test('is saved, retrieved and clearable', () async {
      final id = await createWithSource('lasagne', 'sitoricette');
      expect((await repo.getDish(id))!.recipeSource, 'sitoricette');

      await repo.update(id,
          name: 'lasagne',
          ingredients: [
            DishIngredientDraft(ingredientId: 'lasagne', qtyBase4: 100)
          ],
          recipeSource: const Value(null));
      expect((await repo.getDish(id))!.recipeSource, isNull);
    });

    test('watchAll filtered by source returns only those recipes', () async {
      await createWithSource('lasagne', 'sitoricette');
      await createWithSource('tiramisu', 'blogricette');
      await createWithSource('pastina', null);

      final sr = await repo.watchAll(recipeSource: 'sitoricette').first;
      expect(sr.map((d) => d.name), ['lasagne']);

      final blogricette = await repo.watchAll(recipeSource: 'blogricette').first;
      expect(blogricette.map((d) => d.name), ['tiramisu']);

      // No filter → everything, including the source-less dish.
      expect(await repo.watchAll().first, hasLength(3));
    });

    test('watchDistinctSources lists each source once, curated first', () async {
      await createWithSource('lasagne', 'sitoricette');
      await createWithSource('ragu', 'sitoricette');
      await createWithSource('torta', 'ricette-di-mamma');
      await createWithSource('polpette', 'famiglia');
      await createWithSource('pastina', null);

      expect(await repo.watchDistinctSources().first,
          ['famiglia', 'ricette-di-mamma', 'sitoricette']);
    });

    test('watchDistinctSources is empty when no dish carries a source', () async {
      await createWithSource('pastina', null);
      expect(await repo.watchDistinctSources().first, isEmpty);
    });
  });

  group('coverage index (FR-38)', () {
    Future<String> dish(String name, Map<String, double?> ingredients) =>
        repo.create(
          name: name,
          ingredients: [
            for (final e in ingredients.entries)
              DishIngredientDraft(ingredientId: e.key, qtyBase4: e.value),
          ],
        );

    test('maps each dish to its non-q.b. ingredients (FR-38.3)', () async {
      await seedIngredient('pasta');
      await seedIngredient('uova');
      await seedIngredient('pepe', isQb: true);
      final carbonara =
          await dish('Carbonara', {'pasta': 320, 'uova': 4, 'pepe': null});

      final index = await repo.watchCoverageIndex().first;
      expect(index.requiredFor(carbonara), {'pasta', 'uova'});
    });

    test('quantities make no difference: the match is binary (FR-38.2)',
        () async {
      await seedIngredient('pasta');
      await seedIngredient('uova');
      final poca = await dish('Poca pasta', {'pasta': 1, 'uova': 1});
      final tanta = await dish('Tanta pasta', {'pasta': 1000, 'uova': 12});

      final index = await repo.watchCoverageIndex().first;
      final ranked = rankByCoverage<String>(
        [poca, tanta],
        index: index,
        selectedIngredientIds: {'pasta'},
        idOf: (id) => id,
        nameOf: (id) => id,
      );
      expect(ranked, hasLength(2));
      expect(ranked.map((r) => r.coverage), everyElement(0.5));
      expect(ranked.map((r) => r.missingIngredientIds), everyElement(['uova']));
    });

    test('only reads the current household', () async {
      await seedIngredient('pasta');
      final mine = await dish('Pasta al burro', {'pasta': 320});
      await exec("INSERT INTO ingredient (id, household_id, name, unit, is_qb) "
          "VALUES ('riso-altrui', 'hh-2', 'Riso', 'g', 0)");
      await exec("INSERT INTO dish_ingredient (id, dish_id, ingredient_id, "
          "household_id, qty_base4) "
          "VALUES ('di-altrui', 'risotto-altrui', 'riso-altrui', 'hh-2', 300)");

      final index = await repo.watchCoverageIndex().first;
      expect(index.requiredFor(mine), {'pasta'});
      expect(index.requiredFor('risotto-altrui'), isEmpty);
    });

    test('a row whose ingredient is not in the local catalog is left out',
        () async {
      // Sync order can deliver a dish_ingredient row before its ingredient:
      // with nothing to name it, it must not surface as a nameless "missing".
      await seedIngredient('pasta');
      final id = await dish('Pasta e ceci', {'pasta': 320});
      await exec("INSERT INTO dish_ingredient (id, dish_id, ingredient_id, "
          "household_id, qty_base4) "
          "VALUES ('di-ceci', '$id', 'ceci-non-ancora-arrivati', "
          "'$householdId', 200)");

      final index = await repo.watchCoverageIndex().first;
      expect(index.requiredFor(id), {'pasta'});
    });

    test('an unset q.b. flag (nullable PowerSync column) reads as not q.b.',
        () async {
      await exec("INSERT INTO ingredient (id, household_id, name, unit, is_qb) "
          "VALUES ('zucchine', '$householdId', 'Zucchine', 'g', NULL)");
      final frittata = await dish('Frittata', {'zucchine': 300});

      final index = await repo.watchCoverageIndex().first;
      expect(index.requiredFor(frittata), {'zucchine'});
    });

    test('re-emits when a dish gains an ingredient', () async {
      await seedIngredient('pasta');
      await seedIngredient('pecorino');
      final id = await dish('Cacio e pepe', {'pasta': 320});

      final emissions = <CoverageIndex>[];
      final sub = repo.watchCoverageIndex().listen(emissions.add);
      await pumpEventQueue();
      expect(emissions.last.requiredFor(id), {'pasta'});

      await repo.update(id,
          name: 'Cacio e pepe',
          ingredients: [
            DishIngredientDraft(ingredientId: 'pasta', qtyBase4: 320),
            DishIngredientDraft(ingredientId: 'pecorino', qtyBase4: 120),
          ]);
      await pumpEventQueue();
      expect(emissions.last.requiredFor(id), {'pasta', 'pecorino'});

      await sub.cancel();
    });
  });
}
