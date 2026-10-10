import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/dishes/dish_detail_screen.dart';
import 'package:forkast/ui/theme.dart';

import '../support/powersync_shape.dart';

/// The read-only dish card (FR-40), on the real PowerSync shape: what it
/// shows, the recipe link through the P2.3 allowlist, the star (FR-41) and
/// "Pianifica…" into the household's plan window.
void main() {
  late AppDatabase db;
  late DishRepository dishes;
  const hh = 'hh-1';

  Future<void> household({int guests = 4, int weekStartDay = 1}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: hh,
          defaultGuests: Value(guests),
          weekStartDay: Value(weekStartDay),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<String> seedDish({String? recipeUrl}) async {
    final now = DateTime.now().toUtc();
    for (final (id, qb) in [('pasta', false), ('sale', true)]) {
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: id,
            householdId: hh,
            name: id == 'pasta' ? 'Pasta' : 'Sale',
            unit: 'g',
            isQb: Value(qb),
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.tags).insert(TagsCompanion.insert(
          id: 'primo',
          householdId: hh,
          name: 'Primo',
          tagGroup: 'portata',
          sortOrder: const Value(0),
          createdAt: now,
          updatedAt: now,
        ));
    return dishes.create(
      name: 'Pasta al burro',
      ingredients: [
        DishIngredientDraft(ingredientId: 'pasta', qtyBase4: 320),
        DishIngredientDraft(ingredientId: 'sale', qtyBase4: null),
      ],
      tagIds: ['primo'],
      difficulty: 'facile',
      recipeUrl: recipeUrl,
      recipeSource: 'giallozafferano',
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
    dishes = DishRepository(db, hh);
  });

  tearDown(() async => db.close());

  Future<void> pumpDetail(WidgetTester tester, String dishId) async {
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: hh,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DishDetailScreen(dishId: dishId),
      ),
    ));
  }

  /// Drift reads complete on the real event loop: alternate real turns and
  /// frames (see `what_can_i_make_screen_test`).
  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 100; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
      final loading =
          find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      if (round >= 2 && !loading && !tester.binding.hasScheduledFrame) return;
    }
    fail('the screen never settled: still loading or animating');
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('shows the card: chips with the source, base-4 ingredients',
      (tester) async {
    final id = await seedDish(recipeUrl: 'https://www.giallozafferano.it/r');
    await pumpDetail(tester, id);
    await settle(tester);

    expect(find.text('Pasta al burro'), findsOneWidget);
    expect(find.text('Primo'), findsOneWidget);
    expect(find.text('Facile'), findsOneWidget);
    // Provenance lives here now, not on the catalog row (FR-39).
    expect(find.text('GialloZafferano'), findsOneWidget);
    expect(find.text('Le quantità sono per 4 persone'), findsOneWidget);
    expect(find.text('320 g'), findsOneWidget);
    expect(find.text('q.b.'), findsOneWidget);
    // Read-only: no text field anywhere on the card.
    expect(find.byType(TextField), findsNothing);
    // The original recipe, front and center, with its host.
    expect(find.text('Apri la ricetta originale'), findsOneWidget);
    expect(find.text('giallozafferano.it'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('a URL outside the http(s) allowlist gets no link (P2.3)',
      (tester) async {
    final id = await seedDish(recipeUrl: 'javascript:alert(1)');
    await pumpDetail(tester, id);
    await settle(tester);
    expect(find.text('Apri la ricetta originale'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the star sticks: the write is confirmed by a read (FR-41)',
      (tester) async {
    final id = await seedDish();
    await pumpDetail(tester, id);
    await settle(tester);

    await tester.tap(find.byTooltip('Aggiungi ai preferiti'));
    await settle(tester);
    // No re-emission on the PowerSync shape (see the repository test): the
    // star must still be on, not flicked back to its old state.
    expect(find.byTooltip('Togli dai preferiti'), findsOneWidget);
    expect((await dishes.getDish(id))!.isFavorite, isTrue);

    await unmount(tester);
  });

  testWidgets('"Pianifica…" plans it on a day of a Sunday-start window, with '
      'the household default guests', (tester) async {
    await household(guests: 6, weekStartDay: DateTime.sunday);
    final id = await seedDish();
    await pumpDetail(tester, id);
    await settle(tester);

    await tester.tap(find.text('Pianifica…'));
    await settle(tester);
    final tiles = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(ListTile),
    );
    expect(tiles, findsNWidgets(7));
    // The window's last day: a Saturday, never in the past.
    await tester.tap(tiles.last);
    await settle(tester);
    expect(find.textContaining('Pianificato per'), findsOneWidget);

    final saturday = planWindow(DateTime.now(), DateTime.sunday).last;
    final wp = await db.select(db.weekPlans).getSingle();
    final pd = await db.select(db.planDays).getSingle();
    final pdd = await db.select(db.planDayDishes).getSingle();
    expect((wp.year, wp.week),
        (isoWeekYear(saturday.date), isoWeekNumber(saturday.date)));
    expect(pd.dayOfWeek, DateTime.saturday);
    expect(pd.guests, 6);
    expect(pdd.dishId, id);

    await unmount(tester);
  });

  testWidgets('"Modifica" opens the editor; back returns to the card',
      (tester) async {
    final id = await seedDish();
    await pumpDetail(tester, id);
    await settle(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Modifica'));
    await settle(tester);
    expect(find.text('Modifica piatto'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.byType(DishDetailScreen), findsOneWidget);
    expect(find.text('Pasta al burro'), findsOneWidget);

    await unmount(tester);
  });
}
