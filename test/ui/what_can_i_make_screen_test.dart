import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/dishes/dish_detail_screen.dart';
import 'package:forkast/ui/dishes/dishes_screen.dart';
import 'package:forkast/ui/theme.dart';

/// "Cosa posso fare?" (FR-38) in the real dish catalog screen: the glue the
/// pure tests cannot see — the picker in multi-select without "create new",
/// the ranked rows with "Manca N", the filters on top, and the selection
/// forgotten when the mode is left (FR-38.6).
void main() {
  late AppDatabase db;
  const householdId = 'hh-1';

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // Same "PowerSync-style" schema (no DEFAULTs) as dish_repository_test.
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

    final now = DateTime.now().toUtc();
    for (final (name, isQb) in [
      ('Pasta', false),
      ('Uova', false),
      ('Guanciale', false),
      ('Zucchine', false),
      ('Parmigiano', false),
      ('Sale', true),
    ]) {
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: name.toLowerCase(),
            householdId: householdId,
            name: name,
            unit: 'g',
            isQb: Value(isQb),
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.tags).insert(TagsCompanion.insert(
          id: 'primo',
          householdId: householdId,
          name: 'Primo',
          tagGroup: 'portata',
          sortOrder: const Value(0),
          createdAt: now,
          updatedAt: now,
        ));

    final repo = DishRepository(db, householdId);
    DishIngredientDraft row(String id, [double? qty = 100]) =>
        DishIngredientDraft(ingredientId: id, qtyBase4: qty);
    await repo.create(
      name: 'Carbonara',
      ingredients: [row('pasta'), row('uova'), row('guanciale')],
      tagIds: ['primo'],
    );
    await repo.create(
      name: 'Frittata',
      ingredients: [
        row('uova'),
        row('zucchine'),
        row('parmigiano'),
        row('sale', null),
      ],
    );
    await repo.create(name: 'Pasta al burro', ingredients: [row('pasta')]);
  });

  tearDown(() async => db.close());

  /// [currentTab] stands in for `AppShell`: flipping it to false is what a
  /// switch to another tab looks like from the dish screen.
  Future<void> pumpScreen(WidgetTester tester,
      {ValueNotifier<bool>? currentTab}) async {
    final tab = currentTab ?? ValueNotifier(true);
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: householdId,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ValueListenableBuilder<bool>(
          valueListenable: tab,
          builder: (_, current, __) => DishesScreen(isCurrentTab: current),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// Drift keeps a cancelled query stream alive for one more tick: unmount
  /// and let it close, or the test ends with a pending timer.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  /// Reads started by a tap (the picker's catalog, the coverage index, the
  /// dish editor's preload) are drift futures that complete on the real event
  /// loop, while their continuations run in the tester's fake-async zone. So:
  /// alternate the two — a real turn, then a frame — until nothing is loading
  /// or animating.
  ///
  /// Never a bare `pumpAndSettle` here: on a spinner waiting for such a read
  /// it grinds to its fake 10-minute timeout (minutes of real time) and fails
  /// far from the cause. The first rounds always run, because a pushed route
  /// shows its spinner only from its first frame — stopping at "no spinner"
  /// on round 0 is exactly how the editor test hung.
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

  Finder chip(String label) => find.widgetWithText(FilterChip, label);

  Future<void> pick(WidgetTester tester, List<String> names) async {
    for (final name in names) {
      await tester.tap(find.widgetWithText(CheckboxListTile, name));
      await tester.pump();
    }
    await tester.tap(find.text('Aggiungi (${names.length})'));
    await settle(tester);
  }

  testWidgets('select → ranked by coverage with "Manca N", expandable',
      (tester) async {
    await pumpScreen(tester);
    expect(find.text('Carbonara'), findsOneWidget);

    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);

    // The picker opened by itself, multi-select and without "create new".
    expect(find.byType(CheckboxListTile), findsWidgets);
    expect(find.text('Crea nuovo ingrediente'), findsNothing);

    await pick(tester, ['Uova', 'Zucchine']);

    // Frittata 2/3 (Sale is q.b.: not counted), Carbonara 1/3; Pasta al
    // burro shares nothing and is hidden. The coverage line is one rich-text
    // paragraph, hence textContaining.
    expect(find.text('Pasta al burro'), findsNothing);
    expect(find.text('2 piatti'), findsOneWidget);
    expect(find.textContaining('2 di 3 ingredienti · Manca 1'), findsOneWidget);
    expect(
        find.textContaining('1 di 3 ingredienti · Mancano 2'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Frittata')).dy,
      lessThan(tester.getTopLeft(find.text('Carbonara')).dy),
    );

    // Expanding lists the missing names; q.b. Sale is not among them.
    await tester.tap(find.textContaining('Manca 1'));
    await tester.pump();
    expect(find.text('Parmigiano'), findsOneWidget);
    expect(find.textContaining('Sale'), findsNothing);

    // Removing a chip re-ranks: with Uova alone both dishes are at 1 of 3.
    await tester.tap(find.descendant(
      of: find.widgetWithText(InputChip, 'Zucchine'),
      matching: find.byIcon(Icons.clear),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Frittata'), findsOneWidget);
    expect(find.text('Carbonara'), findsOneWidget);
    expect(find.textContaining('1 di 3 ingredienti · Mancano 2'),
        findsNWidgets(2));

    await unmount(tester);
  });

  testWidgets('the catalog filters apply on top (FR-38.5)', (tester) async {
    await pumpScreen(tester);
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    await pick(tester, ['Uova']);
    expect(find.text('2 piatti'), findsOneWidget);

    await tester.tap(find.byTooltip('Filtri'));
    await settle(tester); // the sheet reads the courses from the database
    // Sorting is the coverage here: the sheet does not offer it.
    expect(find.text('Ordina per'), findsNothing);
    await tester.tap(find.widgetWithText(FilterChip, 'Primo'));
    await tester.pump();
    // The sheet is taller than the test viewport: bring "Conferma" in.
    await tester.ensureVisible(find.text('Conferma'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conferma'));
    await tester.pumpAndSettle();

    expect(find.text('1 piatto'), findsOneWidget);
    expect(find.text('Carbonara'), findsOneWidget);
    expect(find.text('Frittata'), findsNothing);

    await unmount(tester);
  });

  testWidgets('leaving the mode forgets the selection (FR-38.6)',
      (tester) async {
    await pumpScreen(tester);
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    await pick(tester, ['Pasta']);
    expect(find.widgetWithText(InputChip, 'Pasta'), findsOneWidget);

    // Leave: the name search is back, the chips are gone.
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    expect(find.byType(SearchBar), findsOneWidget);
    expect(find.byType(InputChip), findsNothing);
    expect(find.text('Frittata'), findsOneWidget); // the full catalog again

    // Come back: the picker opens on an empty selection; dismiss it and
    // the screen asks for ingredients instead of remembering "Pasta".
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    await tester.tapAt(const Offset(10, 10)); // tap the barrier
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNothing);
    expect(find.textContaining('Dimmi cosa hai in casa'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('switching tab leaves the mode (FR-38.6)', (tester) async {
    final tab = ValueNotifier(true);
    await pumpScreen(tester, currentTab: tab);
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    await pick(tester, ['Pasta']);
    expect(find.widgetWithText(InputChip, 'Pasta'), findsOneWidget);

    // A rebuild that keeps the tab on screen changes nothing.
    tab.value = true;
    tab.notifyListeners(); // ignore: invalid_use_of_protected_member
    await tester.pump();
    expect(find.widgetWithText(InputChip, 'Pasta'), findsOneWidget);

    // Switch away and back: the mode is off and the selection is gone.
    tab.value = false;
    await tester.pump();
    tab.value = true;
    await settle(tester);
    expect(find.byType(SearchBar), findsOneWidget);
    expect(find.byType(InputChip), findsNothing);
    expect(tester.widget<FilterChip>(chip('Cosa posso fare?')).selected,
        isFalse);
    expect(find.text('Frittata'), findsOneWidget); // the full catalog again

    await unmount(tester);
  });

  testWidgets('opening a dish is not leaving: the selection survives (FR-40)',
      (tester) async {
    await pumpScreen(tester);
    await tester.tap(chip('Cosa posso fare?'));
    await settle(tester);
    await pick(tester, ['Pasta']);

    // The dish detail is a route above the screen (FR-38.7/FR-40), not a tab.
    // It carries the selection: the row the user has is marked (FR-43).
    await tester.tap(find.text('Carbonara'));
    await settle(tester);
    expect(find.byType(DishDetailScreen), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Modifica'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DishDetailScreen),
        matching: find.byIcon(Icons.check_circle_outline),
      ),
      findsOneWidget, // Pasta, the only selected ingredient Carbonara uses
    );
    // Not `pageBack()`: it looks the button up by the English tooltip "Back",
    // and this app runs in Italian ("Indietro").
    await tester.tap(find.byType(BackButton));
    await settle(tester);

    expect(find.widgetWithText(InputChip, 'Pasta'), findsOneWidget);
    expect(tester.widget<FilterChip>(chip('Cosa posso fare?')).selected,
        isTrue);
    expect(find.text('Carbonara'), findsOneWidget);

    await unmount(tester);
  });
}
