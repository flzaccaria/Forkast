import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/data/repositories/plan_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/dishes/dish_detail_screen.dart';
import 'package:forkast/ui/plan/day_screen.dart';
import 'package:forkast/ui/plan/dish_picker_screen.dart';
import 'package:forkast/ui/plan/plan_screen.dart';
import 'package:forkast/ui/plan/tonight_card.dart';
import 'package:forkast/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/powersync_shape.dart';

/// The "Stasera" card (FR-46) on the real PowerSync shape: tonight full and
/// empty, its tap targets, "Sorprendimi stasera", pinned to today while the
/// grid moves, and the midnight rollover through an injected clock.
void main() {
  late AppDatabase db;
  late DishRepository dishes;
  late PlanRepository plan;
  const hh = 'hh-1';

  /// Wednesday, late afternoon: the moment the card is for.
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
    dishes = DishRepository(db, hh);
    plan = PlanRepository(db, hh);
    now = DateTime(2026, 11, 4, 17, 30);
    final ts = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: hh,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),
          createdAt: ts,
          updatedAt: ts,
        ));
  });

  tearDown(() async => db.close());

  Future<String> dish(String name) =>
      dishes.create(name: name, ingredients: const []);

  Future<void> pumpPlan(WidgetTester tester) async {
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: hh,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PlanScreen(now: () => now),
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
    fail('the screen never settled');
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Finder inCard(Finder f) =>
      find.descendant(of: find.byType(TonightCard), matching: f);

  Future<void> back(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
  }

  testWidgets('tonight empty: the date, "Scegli…" and "Sorprendimi stasera"',
      (tester) async {
    await pumpPlan(tester);
    await settle(tester);

    expect(inCard(find.text('Stasera')), findsOneWidget);
    expect(inCard(find.text('mercoledì 4 novembre · niente in programma')),
        findsOneWidget);
    expect(inCard(find.text('Scegli…')), findsOneWidget);
    expect(inCard(find.text('Sorprendimi stasera')), findsOneWidget);
    // The browser smoke set finds today's ROW by "Nessun piatto" and the
    // header's "Oggi" by substring: neither may appear in the card.
    expect(inCard(find.textContaining('Nessun piatto')), findsNothing);
    expect(inCard(find.textContaining(RegExp('oggi', caseSensitive: false))),
        findsNothing);

    await unmount(tester);
  });

  testWidgets('tonight full: dishes and guests; a dish opens its detail, the '
      'header opens the day', (tester) async {
    final pasta = await dish('Pasta al burro');
    await plan.planDish(planDayOf(now), pasta);
    await pumpPlan(tester);
    await settle(tester);

    expect(inCard(find.text('Pasta al burro')), findsOneWidget);
    expect(inCard(find.text('mercoledì 4 novembre · 4 commensali')),
        findsOneWidget);
    expect(inCard(find.text('Scegli…')), findsNothing);

    await tester.tap(inCard(find.text('Pasta al burro')));
    await settle(tester);
    expect(find.byType(DishDetailScreen), findsOneWidget);
    await back(tester);

    await tester.tap(inCard(find.text('Stasera')));
    await settle(tester);
    expect(find.byType(DayScreen), findsOneWidget);
    expect(find.text('Mercoledì 4'), findsOneWidget);
    await back(tester);

    await unmount(tester);
  });

  testWidgets('pinned to today: the grid moves a week, the card stays',
      (tester) async {
    final pasta = await dish('Pasta al burro');
    await plan.planDish(planDayOf(now), pasta);
    await pumpPlan(tester);
    await settle(tester);
    // Card + today's grid row.
    expect(find.text('Pasta al burro'), findsNWidgets(2));

    // The week header's arrow, not the card's chevron (the card comes first).
    await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_right));
    await settle(tester);
    expect(find.text('Settimana 46 · 2026'), findsOneWidget);
    // Only the card now: it reads today on its own stream.
    expect(inCard(find.text('Pasta al burro')), findsOneWidget);
    expect(find.text('Pasta al burro'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('"Sorprendimi stasera" fills only today, auto-assigned; the '
      "SnackBar's Annulla takes it back", (tester) async {
    await dish('Pasta al burro');
    await dish('Risotto');
    await pumpPlan(tester);
    await settle(tester);

    await tester.tap(inCard(find.text('Sorprendimi stasera')));
    await settle(tester);
    await tester.tap(find.text('Tutti'));
    await settle(tester);

    final window = planWindow(now, DateTime.monday);
    final overview = await tester
        .runAsync(() => plan.watchWindowOverview(window).first);
    final today = planDayOf(now);
    expect(overview!.keys,
        [(year: today.year, week: today.week, dayOfWeek: today.dayOfWeek)],
        reason: 'only tonight, not the week');
    expect(
        await tester
            .runAsync(() => plan.watchHasAutoAssignedWindow([today]).first),
        isTrue);
    expect(inCard(find.text('mercoledì 4 novembre · niente in programma')),
        findsNothing);
    expect(find.text('La cena di stasera è scelta.'), findsOneWidget);

    // Let the SnackBar finish entering, or the tap lands under it.
    await tester.pump(const Duration(milliseconds: 500));
    // The SnackBar's, not the week footer's "Annulla" (also on now).
    await tester.tap(find.descendant(
        of: find.byType(SnackBar), matching: find.text('Annulla')));
    await settle(tester);
    expect(
        await tester
            .runAsync(() => plan.watchHasAutoAssignedWindow([today]).first),
        isFalse);
    // A DELETE through a PowerSync view changes "0 rows" for drift, which then
    // does not re-emit by itself; in the app the PowerSync bridge notifies.
    db.notifyUpdates({TableUpdate.onTable(db.planDayDishes)});
    await settle(tester);
    expect(inCard(find.text('mercoledì 4 novembre · niente in programma')),
        findsOneWidget);

    await unmount(tester);
  });

  testWidgets('"Scegli…" goes straight to the picker and plans tonight',
      (tester) async {
    await dish('Pasta al burro');
    await pumpPlan(tester);
    await settle(tester);

    await tester.tap(inCard(find.text('Scegli…')));
    await settle(tester);
    expect(find.byType(DishPickerScreen), findsOneWidget);
    await tester.tap(find.text('Pasta al burro'));
    await settle(tester);
    await tester.tap(find.text('Aggiungi (1)'));
    await settle(tester);

    expect(find.byType(DishPickerScreen), findsNothing);
    expect(inCard(find.text('Pasta al burro')), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('midnight: the card moves to the new day, even across the week '
      'boundary, while the grid stays where it was', (tester) async {
    final sunday = await dish('Pasta al burro');
    final monday = await dish('Risotto');
    now = DateTime(2026, 11, 8, 23, 59, 30); // Sunday, last window day
    await plan.planDish(planDayOf(now), sunday);
    await plan.planDish(planDayOf(DateTime(2026, 11, 9)), monday);
    await pumpPlan(tester);
    await settle(tester);
    expect(inCard(find.text('Pasta al burro')), findsOneWidget);
    expect(find.text('Settimana 45 · 2026'), findsOneWidget);

    now = DateTime(2026, 11, 9, 0, 0, 2);
    await tester.pump(const Duration(seconds: 31)); // the midnight timer
    await settle(tester);
    expect(inCard(find.text('lunedì 9 novembre · 4 commensali')),
        findsOneWidget);
    expect(inCard(find.text('Risotto')), findsOneWidget);
    expect(find.text('Settimana 45 · 2026'), findsOneWidget,
        reason: 'the grid is not moved under the user');

    await unmount(tester);
  });

  testWidgets('resume re-reads the clock: a suspended PWA ran no timer',
      (tester) async {
    await pumpPlan(tester);
    await settle(tester);
    expect(inCard(find.textContaining('mercoledì 4 novembre')), findsOneWidget);

    now = DateTime(2026, 11, 5, 7, 45);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(inCard(find.textContaining('giovedì 5 novembre')), findsOneWidget);

    await unmount(tester);
  });
}
