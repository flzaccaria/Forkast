import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_scope.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/data/repositories/plan_repository.dart';

import '../support/powersync_shape.dart';

/// Repository side of "catalog at scale" (FR-40…42): the reads behind the
/// dish detail, the favorite star, planning one dish from the catalog, and
/// Sorprendimi's scope. On the real PowerSync shape (JSON views built from
/// `forkastSchema`), so `is_favorite` is exercised exactly as synced.
void main() {
  late AppDatabase db;
  late DishRepository dishes;
  late PlanRepository plan;
  const hh = 'hh-1';

  Future<void> household({int defaultGuests = 4, int weekStartDay = 1}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: hh,
          defaultGuests: Value(defaultGuests),
          weekStartDay: Value(weekStartDay),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<void> ingredient(String id, {bool qb = false}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: id,
          householdId: hh,
          name: id,
          unit: 'g',
          isQb: Value(qb),
          createdAt: now,
          updatedAt: now,
        ));
  }

  /// An imported recipe as the FR-36 batch writes it: seed_key + source, and
  /// no is_favorite at all (the import never sets it).
  Future<void> importedDish(String id, String source) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishes).insert(DishesCompanion.insert(
          id: id,
          householdId: hh,
          name: id,
          seedKey: Value('$source-$id'),
          recipeSource: Value(source),
          createdAt: now,
          updatedAt: now,
        ));
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
    dishes = DishRepository(db, hh);
    plan = PlanRepository(db, hh);
  });

  tearDown(() async => db.close());

  group('favorites (FR-41)', () {
    test('a new dish is not a favorite; the star round-trips', () async {
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      expect((await dishes.getDish(id))!.isFavorite, isFalse);

      await dishes.setFavorite(id, true);
      expect((await dishes.getDish(id))!.isFavorite, isTrue);
      await dishes.setFavorite(id, false);
      expect((await dishes.getDish(id))!.isFavorite, isFalse);
    });

    test('an imported row without the column reads as "not a favorite"',
        () async {
      await importedDish('agnolotti', 'giallozafferano');
      final d = (await dishes.getDish('agnolotti'))!;
      expect(d.isFavorite ?? false, isFalse);
    });

    test('watchDish shows the star and is household-scoped', () async {
      await importedDish('agnolotti', 'giallozafferano');
      await dishes.setFavorite('agnolotti', true);
      expect((await dishes.watchDish('agnolotti').first)!.isFavorite, isTrue);
      expect(await DishRepository(db, 'other').watchDish('agnolotti').first,
          isNull);
    });

    test('on the PowerSync shape an update does NOT re-emit by itself', () async {
      // Pins the reason the screens confirm the star with a direct read: the
      // UPDATE goes through the view's INSTEAD OF trigger, SQLite counts 0
      // changed rows, and drift notifies only when rows > 0. In the app the
      // PowerSync → drift bridge re-emits later. If this ever starts failing
      // (drift or the shape changed), the screens' re-read is merely
      // redundant, not wrong.
      await importedDish('agnolotti', 'giallozafferano');
      final seen = <bool?>[];
      final sub =
          dishes.watchDish('agnolotti').listen((d) => seen.add(d?.isFavorite));
      await pumpEventQueue();
      await dishes.setFavorite('agnolotti', true);
      await pumpEventQueue();
      expect(seen, [null]);
      await sub.cancel();
    });

    test('setFavorite never touches another household', () async {
      await importedDish('agnolotti', 'giallozafferano');
      await DishRepository(db, 'other').setFavorite('agnolotti', true);
      expect((await dishes.getDish('agnolotti'))!.isFavorite ?? false, isFalse);
    });
  });

  group('dish detail reads (FR-40)', () {
    test('watchIngredientLines joins the catalog, q.b. without quantity',
        () async {
      await ingredient('pasta');
      await ingredient('sale', qb: true);
      final id = await dishes.create(name: 'Pasta al burro', ingredients: [
        DishIngredientDraft(ingredientId: 'pasta', qtyBase4: 320),
        DishIngredientDraft(ingredientId: 'sale', qtyBase4: null),
      ]);
      final lines = {
        for (final l in await dishes.watchIngredientLines(id).first)
          l.ingredient.id: l,
      };
      expect(lines.keys, unorderedEquals(['pasta', 'sale']));
      expect(lines['pasta']!.qtyBase4, 320);
      expect(lines['pasta']!.ingredient.unit, 'g');
      expect(lines['sale']!.ingredient.isQb, isTrue);
      expect(lines['sale']!.qtyBase4, isNull);
    });

    test('watchLastPlannedDate: null until planned, then that week', () async {
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      expect(await dishes.watchLastPlannedDate(id).first, isNull);

      final past = DateTime.now().subtract(const Duration(days: 21));
      final day = await plan.ensurePlanDay(
          isoWeekYear(past), isoWeekNumber(past), DateTime.wednesday);
      await plan.addDishes(day.id, [id]);
      expect(await dishes.watchLastPlannedDate(id).first,
          dateOfIsoWeek(isoWeekYear(past), isoWeekNumber(past), 1));
      // Same rule as the whole-catalog map the rows use.
      expect((await dishes.watchLastPlannedMap().first)[id],
          await dishes.watchLastPlannedDate(id).first);
    });
  });

  group('planDish (FR-40, "Pianifica…")', () {
    PlanWindowDay lastDayOfWindow(int weekStartDay) =>
        planWindow(DateTime.now(), weekStartDay).last;

    test('creates the evening with the household default guests', () async {
      await household(defaultGuests: 6);
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      final day = lastDayOfWindow(1);

      expect(await plan.planDish(day, id), isTrue);
      final pd = await plan.ensurePlanDay(day.year, day.week, day.dayOfWeek);
      expect(pd.guests, 6);
      final entries = await plan.watchDayDishes(pd.id).first;
      expect(entries.map((e) => e.dishId), [id]);
    });

    test('degrades to 4 guests when the household row has not synced yet',
        () async {
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      final day = lastDayOfWindow(1);
      expect(await plan.planDish(day, id), isTrue);
      final pd = await plan.ensurePlanDay(day.year, day.week, day.dayOfWeek);
      expect(pd.guests, 4);
    });

    test('a second time on the same dinner writes nothing', () async {
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      final day = lastDayOfWindow(1);
      expect(await plan.planDish(day, id), isTrue);
      expect(await plan.planDish(day, id), isFalse);
      expect(await db.select(db.planDayDishes).get(), hasLength(1));
    });

    test('a Sunday-start window targets the right ISO coordinates', () async {
      final id = await dishes.create(name: 'Carbonara', ingredients: const []);
      // Sunday start: the window straddles two ISO weeks (FR-20); its last
      // day is a Saturday whose ISO week may differ from the first day's.
      final day = lastDayOfWindow(DateTime.sunday);
      expect(day.dayOfWeek, DateTime.saturday);
      await plan.planDish(day, id);

      final wp = await db.select(db.weekPlans).getSingle();
      final pd = await db.select(db.planDays).getSingle();
      expect((wp.year, wp.week), (isoWeekYear(day.date), isoWeekNumber(day.date)));
      expect(pd.dayOfWeek, DateTime.saturday);
    });
  });

  group('Sorprendimi scope through the repository (FR-42)', () {
    test('default: the family dish, not the never-made import', () async {
      await household();
      final family = await dishes.create(name: 'Ragù', ingredients: const []);
      await importedDish('agnolotti', 'giallozafferano');
      // Make the family dish "recent" so that, unscoped, the import would win.
      final last = DateTime.now().subtract(const Duration(days: 14));
      final pastDay = await plan.ensurePlanDay(
          isoWeekYear(last), isoWeekNumber(last), DateTime.monday);
      await plan.addDishes(pastDay.id, [family]);

      final window = [planWindow(DateTime.now(), 1).last];
      final result = await plan.surpriseMeWindow(window);
      expect(result.assignments.values, [family]);

      await plan.undoSurpriseMeWindow(window);
      final all = await plan.surpriseMeWindow(window, scope: DishScope.all);
      expect(all.assignments.values, ['agnolotti']);
    });

    test('favorites: only starred, partial when none', () async {
      await household();
      await importedDish('agnolotti', 'giallozafferano');
      final window = [planWindow(DateTime.now(), 1).last];

      final none =
          await plan.surpriseMeWindow(window, scope: DishScope.favorites);
      expect(none.filledCount, 0);

      await dishes.setFavorite('agnolotti', true);
      final starred =
          await plan.surpriseMeWindow(window, scope: DishScope.favorites);
      expect(starred.assignments.values, ['agnolotti']);
    });

    test('the seeded Leftovers is never proposed but can be planned by hand',
        () async {
      await household();
      final now = DateTime.now().toUtc();
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: 'id-leftovers',
            householdId: hh,
            name: 'Leftovers',
            seedKey: const Value('leftovers'),
            createdAt: now,
            updatedAt: now,
          ));
      final window = [planWindow(DateTime.now(), 1).last];

      final result = await plan.surpriseMeWindow(window, scope: DishScope.all);
      expect(result.filledCount, 0);

      expect(await plan.planDish(window.single, 'id-leftovers'), isTrue);
    });
  });
}
