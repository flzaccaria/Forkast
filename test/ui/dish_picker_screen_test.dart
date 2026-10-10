import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_scope.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/plan/dish_picker_screen.dart';
import 'package:forkast/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/powersync_shape.dart';

/// The plan's dish picker at catalog parity (FR-15 applied to the picker):
/// same scope and preference as the catalog (FR-41), same filter sheet, same
/// row content — and still checkbox rows.
void main() {
  late AppDatabase db;
  const hh = 'hh-1';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
    final now = DateTime.now().toUtc();
    for (final (id, name, order) in [
      ('primo', 'Primo', 0),
      ('unico', 'Unico', 1),
    ]) {
      await db.into(db.tags).insert(TagsCompanion.insert(
            id: id,
            householdId: hh,
            name: name,
            tagGroup: 'portata',
            sortOrder: Value(order),
            createdAt: now,
            updatedAt: now,
          ));
    }
    // A family dish (hand-created) and two imported recipes.
    await DishRepository(db, hh).create(
        name: 'Carbonara', ingredients: const [], tagIds: ['primo']);
    for (final (id, name, source, tag) in [
      ('agnolotti', 'Agnolotti del plin', 'giallozafferano', 'primo'),
      ('frikadeller', 'Frikadeller', 'valdemarsro', 'unico'),
    ]) {
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: id,
            householdId: hh,
            name: name,
            seedKey: Value('$source-$id'),
            recipeSource: Value(source),
            createdAt: now,
            updatedAt: now,
          ));
      await db.into(db.dishTags).insert(DishTagsCompanion.insert(
            id: 'dt-$id',
            dishId: id,
            tagId: tag,
            householdId: hh,
            createdAt: now,
          ));
    }
  });

  tearDown(() async => db.close());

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

  Future<void> pumpPicker(WidgetTester tester) async {
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: hh,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const DishPickerScreen(),
      ),
    ));
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('defaults to "Miei"; "Tutti" is remembered for the catalog too',
      (tester) async {
    await pumpPicker(tester);
    expect(find.text('Carbonara'), findsOneWidget);
    expect(find.text('Agnolotti del plin'), findsNothing);
    // Still checkbox rows (the browser suite relies on it), now with chips.
    expect(find.widgetWithText(CheckboxListTile, 'Carbonara'), findsOneWidget);
    expect(find.text('Primo'), findsOneWidget);

    await tester.tap(find.text('Tutti'));
    await settle(tester);
    expect(find.text('Agnolotti del plin'), findsOneWidget);
    expect(find.text('Frikadeller'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kDishScopePrefKey), DishScope.all.key);

    await unmount(tester);
  });

  testWidgets('the catalog filter sheet works here (FR-15 parity)',
      (tester) async {
    SharedPreferences.setMockInitialValues({kDishScopePrefKey: 'tutti'});
    await pumpPicker(tester);
    expect(find.text('Frikadeller'), findsOneWidget);
    expect(find.text('Carbonara'), findsOneWidget);

    await tester.tap(find.byTooltip('Filtri'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'Unico'));
    await tester.pump();
    // The sheet's ListView is lazy and, with a "Sorgente" section, taller
    // than the test viewport: "Conferma" is not even built until scrolled to.
    await tester.scrollUntilVisible(
      find.text('Conferma'),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await settle(tester);

    expect(find.text('1 piatto'), findsOneWidget);
    expect(find.text('Frikadeller'), findsOneWidget);
    expect(find.text('Carbonara'), findsNothing);

    // Selecting still works as before.
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Frikadeller'));
    await tester.pump();
    expect(find.text('Aggiungi (1)'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('a search "Miei" cannot answer offers "Cerca in tutti"',
      (tester) async {
    await pumpPicker(tester);
    await tester.enterText(find.byType(SearchBar), 'agnol');
    await settle(tester);
    expect(find.text('Nessuno dei tuoi piatti corrisponde.'), findsOneWidget);

    await tester.tap(find.text('Cerca in tutti'));
    await settle(tester);
    expect(find.text('Agnolotti del plin'), findsOneWidget);

    await unmount(tester);
  });
}
