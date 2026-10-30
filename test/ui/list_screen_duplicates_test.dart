import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

/// Una lista doppia arrivata dal sync si ripara da sola (30/10/2026).
///
/// L'impronta della lista è calcolata sugli input, non sulle righe: una lista
/// con due righe per ingrediente — scritta da una versione precedente agli id
/// deterministici, per esempio da una coda d'upload rimasta ferma su un
/// telefono — ha l'impronta "giusta", e il confronto dell'impronta non la
/// vedrebbe mai. La schermata osserva i doppioni e rigenera.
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
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: 'pasta',
          householdId: hh,
          name: 'Pasta',
          unit: 'g',
          isQb: const Value(false),
          createdAt: now,
          updatedAt: now,
        ));
    final dishId = await DishRepository(db, hh).create(
      name: 'Pasta al burro',
      ingredients: [DishIngredientDraft(ingredientId: 'pasta', qtyBase4: 320)],
    );
    // Tomorrow's dinner: always inside the list horizon (date ≥ today).
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final plans = PlanRepository(db, hh);
    final day = await plans.ensurePlanDay(
        isoWeekYear(tomorrow), isoWeekNumber(tomorrow), tomorrow.weekday);
    await plans.addDishes(day.id, [dishId]);
  });

  tearDown(() async => db.close());

  Future<void> pumpList(WidgetTester tester) async {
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
        home: ListScreen(isCurrentTab: true, wakeLock: _NoWakeLock()),
      ),
    ));
  }

  /// Alternates real turns and frames until [done] holds, bounded (see
  /// `list_screen_touch_test` for why both are needed).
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

  /// A database call from the test body, started on the real event loop and
  /// then pumped to completion (`list_screen_touch_test`, harness lesson 2).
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

  Future<List<String>> pastaRowIds() async {
    final rows = await (db.select(db.listGeneratedRows)
          ..where((g) => g.ingredientId.equals('pasta')))
        .get();
    return [for (final r in rows) r.id];
  }

  testWidgets(
      'una seconda riga per lo stesso ingrediente arrivata dal sync: la '
      'schermata rigenera e ne resta una, quella canonica', (tester) async {
    await pumpList(tester);
    await waitUntil(tester, () => find.text('Pasta').evaluate().isNotEmpty,
        what: 'the generated row');
    final canonical = await dbCall(tester, pastaRowIds);
    expect(canonical, hasLength(1));
    final listId = (await dbCall(tester, () => lists.watchList().first))!.id;

    // La riga a id casuale di un'altra lista, come quelle che una coda
    // d'upload ferma su un telefono carica alla riapertura.
    await dbCall(tester, () async {
      await db.into(db.listGeneratedRows).insert(
            ListGeneratedRowsCompanion.insert(
              id: 'legacy-pasta',
              shoppingListId: listId,
              ingredientId: 'pasta',
              householdId: hh,
              qty: const Value(320),
              unit: 'g',
              // Esplicito: le viste PowerSync non hanno default, e una riga
              // dal server porta sempre is_qb.
              isQb: const Value(false),
              createdAt: DateTime.now().toUtc(),
            ),
          );
      // Nell'app è il bridge PowerSync → drift a notificare il sync-down.
      db.notifyUpdates(
          {TableUpdate.onTable(db.listGeneratedRows, kind: UpdateKind.insert)});
    });

    var ids = <String>[];
    for (var round = 0; round < 40; round++) {
      ids = await dbCall(tester, pastaRowIds);
      if (ids.length == 1) break;
    }
    expect(ids, canonical,
        reason: 'la riga doppia è sparita, quella canonica è rimasta');

    // La cancellazione passa da una vista PowerSync: drift non riemette da
    // solo (nell'app lo fa il bridge).
    db.notifyUpdates(
        {TableUpdate.onTable(db.listGeneratedRows, kind: UpdateKind.delete)});
    await waitUntil(tester, () => find.text('Pasta').evaluate().length == 1,
        what: 'a single Pasta row on screen');

    // The midnight timer and drift's cancelled streams must go before
    // teardown.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

class _NoWakeLock implements ScreenWakeLock {
  @override
  Future<void> enable() async {}

  @override
  Future<void> disable() async {}
}
