import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/plan/plan_screen.dart';
import 'package:forkast/ui/theme.dart';

import '../support/powersync_shape.dart';

/// T4 (touch ergonomics): a horizontal swipe on the plan body moves the
/// window by a week — exactly what the ‹/› arrows do — while a short, slow
/// drag does nothing.
void main() {
  group('weekSwipeDelta', () {
    test('a fling decides by velocity', () {
      expect(weekSwipeDelta(dx: -20, velocity: -900), 1);
      expect(weekSwipeDelta(dx: 20, velocity: 900), -1);
    });

    test('a slow drag decides by travel', () {
      expect(weekSwipeDelta(dx: -120, velocity: 0), 1);
      expect(weekSwipeDelta(dx: 120, velocity: 0), -1);
    });

    test('short and slow is not a swipe', () {
      expect(weekSwipeDelta(dx: -30, velocity: -100), 0);
      expect(weekSwipeDelta(dx: 0, velocity: 0), 0);
    });
  });

  group('PlanScreen', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await createPowerSyncShape(db);
    });

    tearDown(() async => db.close());

    Future<void> settle(WidgetTester tester) async {
      for (var round = 0; round < 100; round++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
        if (round >= 2 && !tester.binding.hasScheduledFrame) return;
      }
      fail('the screen never settled');
    }

    String weekLabel(WidgetTester tester) =>
        tester.widget<Text>(find.textContaining('Settimana ')).data!;

    testWidgets('swipe left → next week, swipe right → back; a nudge does '
        'nothing', (tester) async {
      await tester.pumpWidget(AppScope(
        database: db,
        householdId: 'hh-1',
        child: MaterialApp(
          theme: forkastLightTheme,
          locale: const Locale('it'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PlanScreen(),
        ),
      ));
      await settle(tester);
      final start = weekLabel(tester);

      await tester.fling(find.byType(ListView), const Offset(-300, 0), 1000);
      await settle(tester);
      final next = weekLabel(tester);
      expect(next, isNot(start));

      await tester.fling(find.byType(ListView), const Offset(300, 0), 1000);
      await settle(tester);
      expect(weekLabel(tester), start);

      await tester.drag(find.byType(ListView), const Offset(-30, 0));
      await settle(tester);
      expect(weekLabel(tester), start);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
