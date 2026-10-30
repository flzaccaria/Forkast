import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/import_recipes.dart';
import 'package:forkast/data/powersync_schema.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/data/repositories/household_repository.dart';
import 'package:forkast/data/repositories/ingredient_repository.dart';
import 'package:forkast/data/repositories/list_repository.dart';
import 'package:forkast/data/repositories/plan_repository.dart';
import 'package:forkast/data/repositories/tag_repository.dart';
import 'package:forkast/data/seed_catalog.dart';
import 'package:forkast/data/seed_dishes.dart';

import '../support/powersync_shape.dart';

/// Queries against the shape PowerSync actually gives the database — see
/// [createPowerSyncShape]. The other repository tests use real columns, which
/// hide the one thing that matters here: whether SQLite can use the index at
/// all. It cannot for a column on the right of a LEFT JOIN, and that is how the
/// ingredient usage count cost ~27 s of SQLite worker per run on the web (93%
/// of a ~5 min first launch, 29/09/2026).
///
/// The shape is rebuilt from [forkastSchema], so a new index or column is
/// covered without touching this file.
void main() {
  group('ingredient usage count (watchAllWithUsage)', () {
    late AppDatabase db;
    late SelectLog log;
    late IngredientRepository repo;
    const householdId = 'hh-1';
    const now = '2026-09-29T10:00:00.000Z';

    Future<void> put(String table, String id, Map<String, Object?> data) =>
        db.customStatement(
            'INSERT INTO "ps_data__$table"(id, data) VALUES (?, ?)',
            [id, jsonEncode(data)]);

    Future<void> addIngredient(String id, String name) => put('ingredient', id, {
          'household_id': householdId,
          'name': name,
          'unit': 'g',
          'is_qb': 0,
          'category': 'Dispensa',
          'rounding_kind': 'weight',
          'name_modified': 0,
          'always_in_list': 0,
          'created_at': now,
          'updated_at': now,
        });

    var nextRow = 0;
    Future<void> useIn(String dishId, String ingredientId) =>
        put('dish_ingredient', 'di-${nextRow++}', {
          'dish_id': dishId,
          'ingredient_id': ingredientId,
          'household_id': householdId,
          'qty_base4': 100,
          'created_at': now,
          'updated_at': now,
        });

    setUp(() async {
      log = SelectLog();
      db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(log));
      await createPowerSyncShape(db);
      repo = IngredientRepository(db, householdId);
      await addIngredient('ing-a', 'Aglio');
      await addIngredient('ing-b', 'Basilico');
      await addIngredient('ing-c', 'Cipolle');
      await useIn('dish-1', 'ing-a');
      await useIn('dish-2', 'ing-a');
      await useIn('dish-2', 'ing-c');
    });

    tearDown(() async => db.close());

    test('counts each ingredient, including the unused ones', () async {
      final rows = await repo.watchAllWithUsage().first;
      expect({for (final r in rows) r.ingredient.name: r.usageCount},
          {'Aglio': 2, 'Basilico': 0, 'Cipolle': 1});
      expect([for (final r in rows) r.ingredient.name],
          ['Aglio', 'Basilico', 'Cipolle']);
    });

    test('uses the ingredient_id index instead of scanning dish_ingredient',
        () async {
      await repo.watchAllWithUsage().first;
      final plan = await queryPlan(
          db, log.selects.lastWhere((s) => s.sql.contains('"dish_ingredient"')));

      expect(plan, isNot(contains(startsWith('SCAN ps_data__dish_ingredient'))),
          reason: 'a scan here runs once per ingredient: ~27 s on the web '
              'with the full recipe batch. Plan: $plan');
      expect(plan.join('\n'),
          contains('ps_data__dish_ingredient__dish_ingredient_ingredient'));
    });

    test('a new dish_ingredient row re-emits the count', () async {
      final seen = <int>[];
      final first = Completer<void>();
      final second = Completer<void>();
      final sub = repo.watchAllWithUsage().listen((rows) {
        seen.add(rows.firstWhere((r) => r.ingredient.id == 'ing-b').usageCount);
        if (seen.length == 1) first.complete();
        if (seen.length == 2) second.complete();
      });

      await first.future;
      await useIn('dish-3', 'ing-b');
      db.notifyUpdates({const TableUpdate('dish_ingredient')});
      await second.future.timeout(const Duration(seconds: 5));

      expect(seen, [0, 1]);
      await sub.cancel();
    });
  });

  // Every repository read, on the seeded catalog, the family dishes and the
  // synthetic recipe batch (test/fixtures/recipe_batch), plus some months of
  // plans and a list. No read may SCAN dish_ingredient: with a real batch it is
  // ~90% of the rows (~42k of them), and on the web a scan of it costs hundreds
  // of milliseconds of SQLite worker — per run, and watched queries re-run on
  // every write. A new query that trips this needs a WHERE or a correlated
  // subquery on an indexed column (see `watchAllWithUsage`).
  //
  // A small dataset is enough: nothing here runs ANALYZE, so SQLite has no
  // statistics and picks the same plan whatever the row count. What decides
  // the plan is the PowerSync shape (views over JSON, expression indexes).
  group('no repository read scans dish_ingredient', () {
    late AppDatabase db;
    late SelectLog log;
    const hh = 'hh-batch';
    final now = DateTime.now();

    setUpAll(() async {
      String read(String p) => File(p).readAsStringSync();
      log = SelectLog();
      db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(log));
      await createPowerSyncShape(db);
      final ts = DateTime.now().toUtc();
      await db.into(db.households).insert(HouseholdsCompanion.insert(
            id: hh,
            defaultGuests: const Value(4),
            weekStartDay: const Value(1),
            createdAt: ts,
            updatedAt: ts,
          ));
      await seedCatalogIfNeeded(db, hh,
          csvOverride: read('assets/seed_ingredienti.csv'));
      await seedDishesIfNeeded(db, hh,
          dishesCsvOverride: read('assets/seed_piatti_template.csv'),
          mappingCsvOverride:
              read('assets/seed_piatti_ingredienti_template.csv'));
      await importRecipesFromCsv(db, hh,
          recipesCsvOverride: read('test/fixtures/recipe_batch/import_ricette.csv'),
          ingredientsCsvOverride:
              read('test/fixtures/recipe_batch/import_ricette_ingredienti.csv'),
          catalogCsvOverride: read('assets/seed_ingredienti.csv'));

      // Some months of history plus this week and the next, 1-2 dishes a night.
      final plan = PlanRepository(db, hh);
      final dishes = await db.select(db.dishes).get();
      var k = 0;
      for (var w = -8; w <= 1; w++) {
        final ref = now.add(Duration(days: 7 * w));
        for (var d = 1; d <= 7; d++) {
          final day = await plan.ensurePlanDay(
              isoWeekYear(ref), isoWeekNumber(ref), d);
          await plan.addDishes(day.id, [
            dishes[(k * 37) % dishes.length].id,
            if (d.isEven) dishes[(k * 53 + 11) % dishes.length].id,
          ]);
          k++;
        }
      }
      final ingredients = await db.select(db.ingredients).get();
      for (final i in ingredients.take(5)) {
        await IngredientRepository(db, hh)
            .setAlwaysInList(i.id, alwaysInList: true, defaultQty: 1);
      }
      final list = ListRepository(db, hh);
      final listId = await list.generate();
      await list.addManualItem(listId, name: 'Carta', qty: 1, unit: 'pz');
    });

    tearDownAll(() async => db.close());

    test('every read uses an index on dish_ingredient', () async {
      final ing = IngredientRepository(db, hh);
      final dish = DishRepository(db, hh);
      final tag = TagRepository(db, hh);
      final plan = PlanRepository(db, hh);
      final list = ListRepository(db, hh);
      final household = HouseholdRepository(db, hh);

      final anIngredient = (await db.select(db.ingredients).get())
          .firstWhere((i) => i.name == 'Aglio');
      final allDishes = await db.select(db.dishes).get();
      final aDish = allDishes.first;
      final anotherDish = allDishes[1];
      final aTag = (await db.select(db.tags).get()).first;
      final days = planWindow(now, 1);
      final today = days.firstWhere(
          (d) => d.date.day == now.day && d.date.month == now.month);
      final aDay =
          await plan.ensurePlanDay(today.year, today.week, today.dayOfWeek);
      final weekPlan = await plan.watchWeekPlan(today.year, today.week).first;
      final listId = (await list.watchList().first)!.id;

      final reads = <String, Future<Object?> Function()>{
        'ingredient.watchAll': () => ing.watchAll().first,
        'ingredient.watchAllWithUsage': () => ing.watchAllWithUsage().first,
        'ingredient.usageCount': () => ing.usageCount(anIngredient.id),
        'ingredient.dishesUsing': () => ing.dishesUsing(anIngredient.id),
        'ingredient.watchRecurring': () => ing.watchRecurring().first,
        'ingredient.isUnitLocked': () => ing.isUnitLocked(anIngredient.id),
        'dish.watchAllWithTagsAndLastPlanned': () =>
            dish.watchAllWithTagsAndLastPlanned().first,
        'dish.watchDistinctSources': () => dish.watchDistinctSources().first,
        'dish.watchCoverageIndex': () => dish.watchCoverageIndex().first,
        'dish.watchIngredients': () => dish.watchIngredients(aDish.id).first,
        'dish.getDish': () => dish.getDish(aDish.id),
        'dish.getIngredients': () => dish.getIngredients(aDish.id),
        'dish.plannedDinnerCount': () => dish.plannedDinnerCount(aDish.id),
        'tag.watchAll': () => tag.watchAll().first,
        'tag.watchByGroup': () => tag.watchByGroup('portata').first,
        'tag.watchDishTags': () => tag.watchDishTags(aDish.id).first,
        'tag.usageCount': () => tag.usageCount(aTag.id),
        'plan.watchWeekStartDay': () => plan.watchWeekStartDay().first,
        'plan.watchPastWeekPlans': () => plan.watchPastWeekPlans().first,
        'plan.watchWeekOverview': () =>
            plan.watchWeekOverview(weekPlan!.id).first,
        'plan.watchWindowOverview': () => plan.watchWindowOverview(days).first,
        'plan.watchDayDishes': () => plan.watchDayDishes(aDay.id).first,
        'plan.hasPlannedDishesWindow': () => plan.hasPlannedDishesWindow(days),
        'plan.watchHasAutoAssignedWindow': () =>
            plan.watchHasAutoAssignedWindow(days).first,
        'list.watchPlanHash': () => list.watchPlanHash(listId: listId).first,
        'list.generate': () => list.generate(),
        'list.watchGeneratedItems': () => list.watchGeneratedItems(listId).first,
        'list.watchHasDuplicateGeneratedRows': () =>
            list.watchHasDuplicateGeneratedRows(listId).first,
        'list.watchManualItems': () => list.watchManualItems(listId).first,
        'list.watchEvents': () => list.watchEvents(listId).first,
        'household.watch': () => household.watch().first,
        'startup: existingDishSeedKeys': () => existingDishSeedKeys(db, hh),
        // Catalog at scale (FR-40…43): the dish detail's reads, planning one
        // dish, and the "plan + check what you have" operation, which reads
        // the dish's rows by dish_id. Last, because the two writes plan a
        // dinner and must not change what the reads above see.
        'dish.watchDish': () => dish.watchDish(aDish.id).first,
        'dish.watchIngredientLines': () =>
            dish.watchIngredientLines(aDish.id).first,
        'dish.watchLastPlannedDate': () =>
            dish.watchLastPlannedDate(aDish.id).first,
        'plan.planDish': () => plan.planDish(today, aDish.id),
        'list.planDishCheckingOwned': () => list.planDishCheckingOwned(
              dishId: anotherDish.id,
              day: today,
              ownedIngredientIds: {anIngredient.id},
            ),
      };

      final offenders = <String>[];
      var checked = 0;
      for (final entry in reads.entries) {
        log.selects.clear();
        await entry.value();
        for (final select in List.of(log.selects)) {
          checked++;
          final plan = await queryPlan(db, select);
          if (plan.any((p) => p.startsWith('SCAN ps_data__dish_ingredient'))) {
            offenders.add('${entry.key}: $plan\n  ${select.sql}');
          }
        }
      }

      expect(checked, greaterThan(reads.length),
          reason: 'the reads must actually reach SQLite to be checked');
      expect(offenders, isEmpty, reason: offenders.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
