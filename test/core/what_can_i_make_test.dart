import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/dish_filter.dart';
import 'package:forkast/core/what_can_i_make.dart';

/// "Cosa posso fare?" (FR-38): coverage ranking, q.b. exclusion, visibility,
/// ordering, and composition with the catalog filters (`DishFilterState`, the
/// same object the dish catalog uses).
///
/// The binary rule (FR-38.2) has no quantity to test here — the index rows
/// carry none, by construction. The end-to-end check that quantities stored
/// in the database make no difference lives in `dish_repository_test`, group
/// "coverage index (FR-38)".
void main() {
  // Ingredient ids. `pepe` and `sale` are q.b. in the catalog.
  const pasta = 'pasta',
      uova = 'uova',
      guanciale = 'guanciale',
      pecorino = 'pecorino',
      zucchine = 'zucchine',
      parmigiano = 'parmigiano',
      riso = 'riso',
      cipolla = 'cipolla',
      brodo = 'brodo',
      pepe = 'pepe',
      sale = 'sale';
  const qb = {pepe, sale};

  List<CoverageIndexRow> rowsOf(Map<String, List<String>> recipes) => [
        for (final e in recipes.entries)
          for (final ing in e.value)
            CoverageIndexRow(
              dishId: e.key,
              ingredientId: ing,
              isQb: qb.contains(ing),
            ),
      ];

  const recipes = {
    'carbonara': [pasta, uova, guanciale, pecorino, pepe],
    'frittata': [uova, zucchine, parmigiano, sale],
    'risotto': [riso, zucchine, cipolla, brodo, parmigiano],
  };
  final index = CoverageIndex.fromRows(rowsOf(recipes));
  final dishes = [
    const _Dish('carbonara', 'Carbonara'),
    const _Dish('frittata', 'Frittata di zucchine'),
    const _Dish('risotto', 'Risotto alle zucchine'),
  ];

  List<DishCoverage<_Dish>> rank(
    Set<String> selected, {
    CoverageIndex? idx,
    List<_Dish>? among,
    DishFilterState? filter,
  }) =>
      rankByCoverage<_Dish>(
        among ?? dishes,
        index: idx ?? index,
        selectedIngredientIds: selected,
        idOf: (d) => d.id,
        nameOf: (d) => d.name,
        where: filter == null ? null : (d) => d.matches(filter),
      );

  List<String> ids(List<DishCoverage<_Dish>> results) =>
      [for (final r in results) r.dish.id];

  group('CoverageIndex', () {
    test('keeps only the non-q.b. ingredients of each dish (FR-38.3)', () {
      expect(index.requiredFor('carbonara'),
          {pasta, uova, guanciale, pecorino});
      expect(index.requiredFor('frittata'), {uova, zucchine, parmigiano});
    });

    test('a dish made only of q.b. ingredients has nothing to compare', () {
      final idx = CoverageIndex.fromRows(rowsOf({
        'condimento': [sale, pepe],
      }));
      expect(idx.requiredFor('condimento'), isEmpty);
    });

    test('a dish the index does not know has nothing to compare', () {
      expect(index.requiredFor('sconosciuto'), isEmpty);
    });
  });

  group('rankByCoverage — rules', () {
    test('coverage is have / required, over non-q.b. ingredients only', () {
      final risotto =
          rank({zucchine, parmigiano}).firstWhere((r) => r.dish.id == 'risotto');
      expect(risotto.requiredCount, 5);
      expect(risotto.haveCount, 2);
      expect(risotto.missingCount, 3);
      expect(risotto.coverage, closeTo(0.4, 1e-9));
      expect(risotto.isComplete, isFalse);
      // Exactly required \ selected.
      expect(risotto.missingIngredientIds.toSet(), {riso, cipolla, brodo});
    });

    test('q.b. ingredients are excluded even when missing (FR-38.3)', () {
      // Pepe (q.b.) is not selected, and the carbonara is still complete:
      // not in the denominator, not in the missing list.
      final carbonara = rank({pasta, uova, guanciale, pecorino})
          .firstWhere((r) => r.dish.id == 'carbonara');
      expect(carbonara.isComplete, isTrue);
      expect(carbonara.coverage, 1.0);
      expect(carbonara.requiredCount, 4);
      expect(carbonara.missingIngredientIds, isNot(contains(pepe)));
    });

    test('selecting a q.b. ingredient changes nothing (FR-38.3)', () {
      final without = rank({zucchine});
      final withQb = rank({zucchine, sale, pepe});
      expect(ids(withQb), ids(without));
      expect([for (final r in withQb) r.coverage],
          [for (final r in without) r.coverage]);
    });

    test('a selection of q.b. ingredients alone ranks nothing', () {
      expect(rank({sale, pepe}), isEmpty);
      expect(hasComparableSelection({sale, pepe}, qb.contains), isFalse);
      expect(hasComparableSelection({sale, uova}, qb.contains), isTrue);
      expect(hasComparableSelection(const <String>{}, qb.contains), isFalse);
    });

    test('an empty selection ranks nothing', () {
      expect(rank(const {}), isEmpty);
    });

    test('dishes with zero selected ingredients are hidden (FR-38.4)', () {
      expect(ids(rank({riso})), ['risotto']);
      expect(ids(rank({guanciale})), ['carbonara']);
    });

    test('dishes made only of q.b. ingredients are hidden (FR-38.4)', () {
      final idx = CoverageIndex.fromRows(rowsOf({
        ...recipes,
        'condimento': [sale, pepe],
      }));
      final results = rank(
        {sale, pepe, uova},
        idx: idx,
        among: [...dishes, const _Dish('condimento', 'Condimento')],
      );
      expect(ids(results), isNot(contains('condimento')));
      expect(ids(results), containsAll(['carbonara', 'frittata']));
    });

    test('dishes without any ingredient row are hidden', () {
      final results =
          rank({uova}, among: [...dishes, const _Dish('vuoto', 'Vuoto')]);
      expect(ids(results), isNot(contains('vuoto')));
    });

    test('the same ingredient listed twice counts once (presence, not amount)',
        () {
      final idx = CoverageIndex.fromRows([
        ...rowsOf({'carbonara': recipes['carbonara']!}),
        const CoverageIndexRow(
            dishId: 'carbonara', ingredientId: uova, isQb: false),
      ]);
      final carbonara = rank({uova}, idx: idx, among: [dishes.first]).single;
      expect(carbonara.requiredCount, 4);
      expect(carbonara.haveCount, 1);
    });
  });

  group('rankByCoverage — order (FR-38.4)', () {
    test('coverage descending', () {
      // frittata 3/3, risotto 2/5, carbonara 1/4.
      final results = rank({uova, zucchine, parmigiano});
      expect(ids(results), ['frittata', 'risotto', 'carbonara']);
      expect([for (final r in results) r.coverage],
          [1.0, closeTo(0.4, 1e-9), 0.25]);
    });

    test('equal coverage: fewer missing ingredients first', () {
      // Both at 50%: "corto" misses 1 of 2, "lungo" misses 2 of 4.
      final idx = CoverageIndex.fromRows(rowsOf({
        'lungo': [uova, pasta, riso, brodo],
        'corto': [uova, zucchine],
      }));
      final results = rank(
        {uova, pasta},
        idx: idx,
        // "Lungo" sorts first by name: only the missing count can flip it.
        among: const [_Dish('lungo', 'A lungo'), _Dish('corto', 'B corto')],
      );
      expect(ids(results), ['corto', 'lungo']);
      expect(results.first.coverage, results.last.coverage);
    });

    test('then name, accent- and case-insensitive (FR-23)', () {
      final idx = CoverageIndex.fromRows(rowsOf({
        'b': [uova, pasta],
        'c': [uova, riso],
        'a': [uova, brodo],
      }));
      // Binary order would be "Bruschetta" < "arrosto" < "Àrancini"
      // (uppercase first, accented letters after 'z').
      final results = rank({uova}, idx: idx, among: const [
        _Dish('b', 'Bruschetta'),
        _Dish('c', 'arrosto'),
        _Dish('a', 'Àrancini'),
      ]);
      expect([for (final r in results) r.dish.name],
          ['Àrancini', 'arrosto', 'Bruschetta']);
    });

    test('then id, so identical names still have a stable order', () {
      final idx = CoverageIndex.fromRows(rowsOf({
        'id-2': [uova, pasta],
        'id-1': [uova, riso],
      }));
      final results = rank({uova}, idx: idx, among: const [
        _Dish('id-2', 'Frittata'),
        _Dish('id-1', 'Frittata'),
      ]);
      expect(ids(results), ['id-1', 'id-2']);
    });

    test('equal shares over different denominators tie (1/3 = 2/6)', () {
      // Same share: the tie must fall through to the missing count (2 < 4).
      final idx = CoverageIndex.fromRows(rowsOf({
        'sei': [uova, pasta, riso, brodo, cipolla, guanciale],
        'tre': [uova, zucchine, pecorino],
      }));
      final results = rank(
        {uova, pasta},
        idx: idx,
        among: const [_Dish('sei', 'A sei'), _Dish('tre', 'B tre')],
      );
      expect(ids(results), ['tre', 'sei']);
    });
  });

  group('composition with the catalog filters (FR-38.5)', () {
    final lastWeek = DateTime.now().subtract(const Duration(days: 8));
    final longAgo = DateTime.now().subtract(const Duration(days: 70));
    final catalog = [
      _Dish('carbonara', 'Carbonara',
          tagIds: const ['primo'],
          difficulty: 'medio',
          timeEstimate: 'veloce',
          recipeSource: 'giallozafferano',
          lastPlannedDate: longAgo),
      _Dish('frittata', 'Frittata di zucchine',
          tagIds: const ['secondo'],
          difficulty: 'facile',
          timeEstimate: 'veloce',
          recipeSource: 'giallozafferano',
          lastPlannedDate: lastWeek),
      const _Dish('risotto', 'Risotto alle zucchine',
          tagIds: ['primo'], difficulty: 'medio', timeEstimate: 'lento'),
    ];
    // Unfiltered: frittata 3/3, risotto 2/5, carbonara 1/4.
    const selection = {uova, zucchine, parmigiano};

    List<String> rankWith(DishFilterState filter) =>
        ids(rank(selection, among: catalog, filter: filter));

    test('no filter: every dish sharing an ingredient', () {
      expect(rankWith(const DishFilterState()),
          ['frittata', 'risotto', 'carbonara']);
    });

    test('course (portata)', () {
      expect(rankWith(const DishFilterState(portataIds: {'primo'})),
          ['risotto', 'carbonara']);
    });

    test('difficulty', () {
      expect(
          rankWith(const DishFilterState(difficulties: {Difficulty.medio})),
          ['risotto', 'carbonara']);
    });

    test('time', () {
      expect(rankWith(const DishFilterState(times: {TimeEstimate.veloce})),
          ['frittata', 'carbonara']);
    });

    test('source (FR-35): a dish without one is excluded', () {
      expect(rankWith(const DishFilterState(sources: {'giallozafferano'})),
          ['frittata', 'carbonara']);
    });

    test('not made since N weeks (never planned counts as not made)', () {
      expect(rankWith(const DishFilterState(notMadeSinceWeeks: 4)),
          ['risotto', 'carbonara']);
    });

    test('filters AND across groups, and keep the coverage order', () {
      expect(
          rankWith(const DishFilterState(
            portataIds: {'primo'},
            times: {TimeEstimate.veloce},
          )),
          ['carbonara']);
    });

    test('a filter only removes: it never adds a dish with no match', () {
      // The risotto passes the filter but shares nothing with {guanciale}.
      expect(
          ids(rank({guanciale},
              among: catalog,
              filter: const DishFilterState(portataIds: {'primo'}))),
          ['carbonara']);
    });
  });

  test('a selection change re-ranks from the same index, without rebuilding it',
      () {
    // Counts how many times the raw rows are read: the index must read them
    // exactly once, however many selections are ranked afterwards.
    final raw = rowsOf(recipes);
    var rowReads = 0;
    Iterable<CoverageIndexRow> counted() sync* {
      for (final row in raw) {
        rowReads++;
        yield row;
      }
    }

    final idx = CoverageIndex.fromRows(counted());
    expect(rowReads, raw.length);

    expect(ids(rank({riso}, idx: idx)), ['risotto']);
    expect(ids(rank({guanciale, pasta}, idx: idx)), ['carbonara']);
    expect(ids(rank({uova, zucchine, parmigiano}, idx: idx)),
        ['frittata', 'risotto', 'carbonara']);

    expect(rowReads, raw.length, reason: 'the index was rebuilt');
    expect(idx.requiredFor('risotto'), {riso, zucchine, cipolla, brodo, parmigiano},
        reason: 'ranking must not mutate the index');
  });
}

/// A catalog dish as the UI sees it, reduced to what ranking and filtering
/// read — the pure module takes accessors, not drift types.
class _Dish {
  const _Dish(
    this.id,
    this.name, {
    this.tagIds = const [],
    this.difficulty,
    this.timeEstimate,
    this.recipeSource,
    this.lastPlannedDate,
  });

  final String id;
  final String name;
  final List<String> tagIds;
  final String? difficulty;
  final String? timeEstimate;
  final String? recipeSource;
  final DateTime? lastPlannedDate;

  bool matches(DishFilterState f) => f.matches(
        tagIds: tagIds,
        difficulty: difficulty,
        timeEstimate: timeEstimate,
        lastPlannedDate: lastPlannedDate,
        recipeSource: recipeSource,
      );
}
