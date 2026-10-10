import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_scope.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/dish_repository.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/dishes/dishes_screen.dart';
import 'package:forkast/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The catalog at the scale of the FR-36/37 batches. The row (FR-39): "mai"
/// and the source chip carried no information on ~4k imported rows, so a row
/// shows its recency only when the dish was actually planned, and its source
/// only in the filter sheet. The scope (FR-41): "Miei" by default, imports
/// in "Tutti", a star makes an import "mine".
void main() {
  late AppDatabase db;
  const householdId = 'hh-1';

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    // The row tests look at the whole catalog; the scope tests set their own.
    SharedPreferences.setMockInitialValues(
        {kDishScopePrefKey: DishScope.all.key});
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
    // An imported recipe nobody has made yet…
    await repo.create(
      name: 'Agnolotti del plin',
      ingredients: const [],
      tagIds: ['primo'],
      difficulty: 'difficile',
      timeEstimate: 'lento',
      recipeSource: 'giallozafferano',
    );
    // As the FR-36 import writes it: a seed_key next to the site's source.
    await exec("UPDATE dish SET seed_key = 'agnolotti-del-plin' "
        "WHERE name = 'Agnolotti del plin'");
    // …and a family dish cooked three weeks ago.
    final carbonara = await repo.create(
      name: 'Carbonara',
      ingredients: const [],
      tagIds: ['primo'],
      difficulty: 'facile',
      timeEstimate: 'veloce',
    );
    final past = DateTime.now().subtract(const Duration(days: 21));
    await exec("INSERT INTO week_plan VALUES ('wp', '$householdId', "
        "${isoWeekYear(past)}, ${isoWeekNumber(past)}, '', '')");
    await exec("INSERT INTO plan_day VALUES "
        "('pd', 'wp', '$householdId', 3, 4, '', '')");
    await exec("INSERT INTO plan_day_dish VALUES "
        "('pdd', 'pd', '$carbonara', '$householdId', 0, 0, '')");
  });

  tearDown(() async => db.close());

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: householdId,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const DishesScreen(isCurrentTab: true),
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

  /// See `what_can_i_make_screen_test`: the filter sheet reads the courses
  /// and sources with drift futures that complete on the real event loop.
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

  testWidgets('a never-planned row shows no "mai" and no source chip',
      (tester) async {
    await pumpScreen(tester);

    expect(find.text('Agnolotti del plin'), findsOneWidget);
    // The classification chips stay…
    expect(find.text('Difficile'), findsOneWidget);
    expect(find.text('Lento'), findsOneWidget);
    // …the noise goes.
    expect(find.text('mai'), findsNothing);
    expect(find.text('GialloZafferano'), findsNothing);

    await unmount(tester);
  });

  testWidgets('a planned row still says how long ago', (tester) async {
    await pumpScreen(tester);

    expect(find.text('Carbonara'), findsOneWidget);
    expect(find.text('3 settimane fa'), findsOneWidget);

    await unmount(tester);
  });

  // SM-7 in the browser suite finds the row as role `button`. Flutter web
  // gives that role to a tappable node with NO child nodes; a tappable node
  // that contains the star button is exposed as `group` instead — which is
  // what happened when the star took the chevron's place inside the row's
  // InkWell (run of 10/10/2026: the dish was on screen, the locator found no
  // button). It is also worse for a screen reader: a "group" does not say it
  // can be opened. So the content is its own leaf node, the star its sibling.
  testWidgets('the row is one tappable leaf node, the star its sibling',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpScreen(tester);

    final row = tester.getSemantics(find.text('Carbonara'));
    final data = row.getSemanticsData();
    expect(data.hasAction(SemanticsAction.tap), isTrue,
        reason: 'the row opens the dish');
    expect(data.label, contains('Carbonara'));
    expect(row.childrenCount, 0,
        reason: 'a tappable node with children is a `group` on the web, '
            'not a `button`: the star must not be nested in the row');
    // The star is still there, as a button of its own (its name is the
    // tooltip, which is what the browser exposes as the accessible name).
    final star =
        tester.getSemantics(find.byTooltip('Aggiungi ai preferiti').last);
    expect(star.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(identical(star, row), isFalse);

    await unmount(tester);
    semantics.dispose();
  });

  testWidgets('the source stays available in the filter sheet (FR-35)',
      (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Filtri'));
    await settle(tester);
    // The curated label, not the stored slug.
    expect(find.widgetWithText(FilterChip, 'GialloZafferano'), findsOneWidget);

    await unmount(tester);
  });

  group('scope (FR-41)', () {
    testWidgets('"Miei" by default hides the import; "Tutti" shows it and '
        'is remembered', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpScreen(tester);
      expect(find.text('Carbonara'), findsOneWidget);
      expect(find.text('Agnolotti del plin'), findsNothing);

      await tester.tap(find.text('Tutti'));
      await tester.pumpAndSettle();
      expect(find.text('Agnolotti del plin'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kDishScopePrefKey), DishScope.all.key);

      await unmount(tester);
    });

    testWidgets('a star on the row makes the import "mine"', (tester) async {
      await pumpScreen(tester); // "Tutti"
      // Rows are alphabetical: the first star is Agnolotti's.
      await tester.tap(find.byTooltip('Aggiungi ai preferiti').first);
      await settle(tester);
      final agnolotti = await (db.select(db.dishes)
            ..where((d) => d.name.equals('Agnolotti del plin')))
          .getSingle();
      expect(agnolotti.isFavorite, isTrue);

      await tester.tap(find.text('Miei'));
      await tester.pumpAndSettle();
      expect(find.text('Agnolotti del plin'), findsOneWidget);
      expect(find.byTooltip('Togli dai preferiti'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('"Preferiti" with none says how, and "Cerca in tutti" '
        'gets out', (tester) async {
      await pumpScreen(tester);
      await tester.tap(find.text('Preferiti'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Tocca la stella'), findsOneWidget);

      await tester.tap(find.text('Cerca in tutti'));
      await tester.pumpAndSettle();
      expect(find.text('Agnolotti del plin'), findsOneWidget);

      await unmount(tester);
    });
  });
}
