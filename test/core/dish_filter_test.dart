import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/dish_filter.dart';

/// Dish catalog filters (FR-15, FR-25) plus the recipe-source filter (FR-35).
/// `DishFilterState` is also what "Sorprendimi" (FR-27) reuses, so a change here
/// changes dish selection too.
void main() {
  bool matches(
    DishFilterState f, {
    Iterable<String> tagIds = const [],
    String? difficulty,
    String? timeEstimate,
    DateTime? lastPlannedDate,
    String? recipeSource,
  }) =>
      f.matches(
        tagIds: tagIds,
        difficulty: difficulty,
        timeEstimate: timeEstimate,
        lastPlannedDate: lastPlannedDate,
        recipeSource: recipeSource,
      );

  group('recipe source filter (FR-35)', () {
    test('no source selected → every dish passes', () {
      const f = DishFilterState();
      expect(matches(f, recipeSource: 'giallozafferano'), isTrue);
      expect(matches(f, recipeSource: null), isTrue);
      expect(f.hasActiveFilters, isFalse);
    });

    test('one source selected → only dishes from that source', () {
      const f = DishFilterState(sources: {'giallozafferano'});
      expect(matches(f, recipeSource: 'giallozafferano'), isTrue);
      expect(matches(f, recipeSource: 'misya'), isFalse);
      expect(f.hasActiveFilters, isTrue);
    });

    test('a dish with no source is excluded once a source is selected', () {
      const f = DishFilterState(sources: {'giallozafferano'});
      expect(matches(f, recipeSource: null), isFalse);
      expect(matches(f, recipeSource: ''), isFalse);
    });

    test('multiple sources are OR-ed within the group', () {
      const f = DishFilterState(sources: {'giallozafferano', 'misya'});
      expect(matches(f, recipeSource: 'giallozafferano'), isTrue);
      expect(matches(f, recipeSource: 'misya'), isTrue);
      expect(matches(f, recipeSource: 'ricette-di-mamma'), isFalse);
    });

    test('an unlisted source filters like any other (extensible)', () {
      const f = DishFilterState(sources: {'ricette-di-mamma'});
      expect(matches(f, recipeSource: 'ricette-di-mamma'), isTrue);
      expect(matches(f, recipeSource: 'giallozafferano'), isFalse);
    });

    test('AND-ed across groups with difficulty', () {
      const f = DishFilterState(
        sources: {'giallozafferano'},
        difficulties: {Difficulty.facile},
      );
      expect(
        matches(f, recipeSource: 'giallozafferano', difficulty: 'facile'),
        isTrue,
      );
      // Right source, wrong difficulty.
      expect(
        matches(f, recipeSource: 'giallozafferano', difficulty: 'difficile'),
        isFalse,
      );
      // Right difficulty, wrong source.
      expect(
        matches(f, recipeSource: 'misya', difficulty: 'facile'),
        isFalse,
      );
    });
  });
}
