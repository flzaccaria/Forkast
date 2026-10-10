import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/list_view.dart';
import 'package:forkast/core/screen_wakelock.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/data/repositories/list_repository.dart';
import 'package:forkast/data/repositories/plan_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/list/list_screen.dart';
import 'package:forkast/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/powersync_shape.dart';

/// Touch ergonomics of the shopping list (10/10/2026): FR-44 — a tap on the
/// row checks, editing is behind a long-press, and with hide-checked on (the
/// default) the undo SnackBar brings a vanished row back; FR-45 — the screen
/// wake lock follows the tab and the app lifecycle, through an injected fake.
void main() {
  late AppDatabase db;
  late ListRepository lists;
  const hh = 'hh-1';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
    lists = ListRepository(db, hh);
    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: hh,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),
          createdAt: now,
          updatedAt: now,
        ));
    for (final (id, name, qb) in [
      ('pasta', 'Pasta', false),
      ('sale', 'Sale', true),
    ]) {
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: id,
            householdId: hh,
            name: name,
            unit: 'g',
            isQb: Value(qb),
            createdAt: now,
            updatedAt: now,
          ));
    }
    final dishId = await DishRepository(db, hh).create(
      name: 'Pasta al burro',
      ingredients: [
        DishIngredientDraft(ingredientId: 'pasta', qtyBase4: 320),
        DishIngredientDraft(ingredientId: 'sale', qtyBase4: null),
      ],
    );
    // Tomorrow's dinner: always inside the list horizon (date ≥ today).
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final plans = PlanRepository(db, hh);
    final day = await plans.ensurePlanDay(
        isoWeekYear(tomorrow), isoWeekNumber(tomorrow), tomorrow.weekday);
    await plans.addDishes(day.id, [dishId]);
  });

  tearDown(() async => db.close());

  Future<void> pumpList(
    WidgetTester tester, {
    ValueNotifier<bool>? currentTab,
    ScreenWakeLock? wakeLock,
  }) async {
    final tab = currentTab ?? ValueNotifier(true);
    // Never the platform plugin in a test: a fake even when the test is not
    // about the wake lock.
    final lock = wakeLock ?? _FakeWakeLock();
    // A failed expectation must not leave the tree (and its midnight timer,
    // its streams) mounted for the next test: unmount in any case.
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: hh,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ValueListenableBuilder<bool>(
          valueListenable: tab,
          builder: (_, current, __) =>
              ListScreen(isCurrentTab: current, wakeLock: lock),
        ),
      ),
    ));
  }

  /// Alternates real turns and frames until [done] holds, bounded. Drift
  /// reads complete on the real event loop, and the list streams in in two
  /// steps (the list row, then its generated rows): waiting for "no spinner"
  /// alone can return between the two, with the empty state on screen.
  Future<void> waitUntil(WidgetTester tester, bool Function() done,
      {required String what}) async {
    for (var round = 0; round < 200; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
      if (done()) return;
    }
    fail('timed out waiting for $what');
  }

  Future<void> waitFor(WidgetTester tester, Finder f) =>
      waitUntil(tester, () => f.evaluate().isNotEmpty, what: '$f');

  Future<void> waitGone(WidgetTester tester, Finder f) =>
      waitUntil(tester, () => f.evaluate().isEmpty, what: 'gone: $f');

  /// A few real turns + frames, for a write to land and streams to re-emit.
  Future<void> settle(WidgetTester tester) async {
    for (var round = 0; round < 6; round++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The midnight timer and the streams must go before teardown.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  /// A database call from the test body, after the screen has written.
  ///
  /// Started on the real event loop and then *pumped* to completion. The
  /// screen's own writes (from taps, in the fake-async zone) leave drift's
  /// executor chain holding fake-zone futures: a call awaited entirely inside
  /// one `runAsync` then waits for a microtask nobody flushes — the test hangs
  /// with no timeout (10/10/2026, the "removed row" case).
  Future<T> dbCall<T>(WidgetTester tester, Future<T> Function() call) async {
    T? result;
    Object? error;
    var done = false;
    await tester.runAsync(() async {
      call().then((v) {
        result = v;
        done = true;
      }, onError: (Object e) {
        error = e;
        done = true;
      });
    });
    await waitUntil(tester, () => done, what: 'database call');
    if (error != null) throw error!;
    return result as T;
  }

  Future<int> checks(WidgetTester tester) =>
      dbCall(tester, () => db.listChecks.count().getSingle());

  Finder row(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(InkWell)).first;

  group('FR-44 — tap = check', () {
    testWidgets(
        'a tap on the row checks it; with hide-checked (default) the row '
        'vanishes and the SnackBar undoes', (tester) async {
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));
      expect(await checks(tester), 0);

      await tester.tap(find.text('Pasta'));
      // Hidden by the default funnel (FR-32) — so the undo is load-bearing.
      await waitGone(tester, find.text('Pasta'));

      expect(await checks(tester), 1);
      expect(find.text('✓ Pasta'), findsAtLeastNWidgets(1));

      expect(find.text('✓ Pasta'), findsOneWidget);
      // Let the SnackBar finish sliding in: tapped mid-animation, the action
      // is not where the finder says, and the tap lands on the FAB below —
      // which opens the ingredient picker, whose "Pasta" tile then passes
      // for the row (10/10/2026, the first version of this test).
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Annulla'));
      await settle(tester);
      expect(await checks(tester), 0);

      // The un-check is a DELETE through a PowerSync view: SQLite reports 0
      // changed rows and drift does not re-emit by itself (CLAUDE.md, "A
      // write through a PowerSync view does not make drift re-emit"). In the
      // app the PowerSync → drift bridge notifies right after; here the
      // test plays the bridge.
      db.notifyUpdates({TableUpdate.onTable(db.listChecks)});
      await waitFor(tester, find.text('Pasta'));

      expect(find.text('Pasta'), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(2)); // Pasta + Sale, back
      await unmount(tester);
    });

    testWidgets('the checkbox still works, same action', (tester) async {
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));

      await tester.tap(find.byType(Checkbox).first);
      await waitGone(tester, find.text('Pasta'));

      expect(await checks(tester), 1);
      await unmount(tester);
    });

    testWidgets('with "show checked" on, a tap checks in place: no SnackBar',
        (tester) async {
      SharedPreferences.setMockInitialValues({kShowCheckedPrefKey: true});
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));

      await tester.tap(find.text('Pasta'));
      await settle(tester);

      expect(await checks(tester), 1);
      expect(find.text('Pasta'), findsOneWidget);
      expect(find.text('✓ Pasta'), findsNothing);

      // …and a second tap un-checks it.
      await tester.tap(find.text('Pasta'));
      await settle(tester);
      expect(await checks(tester), 0);
      await unmount(tester);
    });

    testWidgets('a long-press opens the edit sheet and does not check',
        (tester) async {
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));

      await tester.longPress(find.text('Pasta'));
      await waitFor(tester, find.text('Modifica quantità'));

      expect(find.text('Rimuovi dalla lista'), findsOneWidget);
      expect(await checks(tester), 0);
      await unmount(tester);
    });

    testWidgets(
        'a removed row cannot be checked: its tap opens the sheet, '
        'where "restore" lives', (tester) async {
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));
      final list = await dbCall(tester, () => lists.watchList().first);
      await dbCall(tester, () => lists.removeGeneratedRow(list!.id, 'pasta'));
      await waitFor(tester, find.text('rimosso'));

      await tester.tap(find.text('Pasta'));
      await waitFor(tester, find.text('Ripristina valore calcolato'));

      expect(await checks(tester), 0);
      await unmount(tester);
    });

    testWidgets('rows are at least 56 px tall', (tester) async {
      await pumpList(tester);
      await waitFor(tester, find.text('Pasta'));
      expect(tester.getSize(row('Pasta')).height,
          greaterThanOrEqualTo(kListRowMinHeight));
      expect(kListRowMinHeight, greaterThanOrEqualTo(56));
      await unmount(tester);
    });
  });

  group('FR-45 — screen awake while shopping', () {
    testWidgets('held while Lista is the current tab, released on tab switch',
        (tester) async {
      final lock = _FakeWakeLock();
      final tab = ValueNotifier(true);
      await pumpList(tester, currentTab: tab, wakeLock: lock);
      await tester.pump();
      expect(lock.held, isTrue);

      tab.value = false; // another tab: Lista stays alive in the IndexedStack
      await tester.pump();
      expect(lock.held, isFalse);

      tab.value = true;
      await tester.pump();
      expect(lock.held, isTrue);

      await unmount(tester);
      expect(lock.held, isFalse, reason: 'released in dispose');
    });

    testWidgets('released in background, re-acquired on resume',
        (tester) async {
      final lock = _FakeWakeLock();
      await pumpList(tester, wakeLock: lock);
      await tester.pump();
      expect(lock.held, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(lock.held, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(lock.held, isTrue);

      // Transitions only: no redundant enable/disable storms.
      expect(lock.log, [true, false, true]);
      await unmount(tester);
    });

    testWidgets('never held when Lista is not the current tab',
        (tester) async {
      final lock = _FakeWakeLock();
      await pumpList(tester, currentTab: ValueNotifier(false), wakeLock: lock);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(lock.log, isEmpty);
      await unmount(tester);
    });
  });
}

class _FakeWakeLock implements ScreenWakeLock {
  bool held = false;
  final log = <bool>[];

  @override
  Future<void> enable() async {
    held = true;
    log.add(true);
  }

  @override
  Future<void> disable() async {
    held = false;
    log.add(false);
  }
}
