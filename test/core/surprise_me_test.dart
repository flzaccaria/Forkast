import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_scope.dart';
import 'package:forkast/core/surprise_me.dart';

void main() {
  SurpriseMeCandidate candidate(String id,
      {DateTime? lastPlanned, String? difficulty, String? timeEstimate}) {
    return SurpriseMeCandidate(
      dishId: id,
      lastPlannedDate: lastPlanned,
      difficulty: difficulty,
      timeEstimate: timeEstimate,
    );
  }

  test('fills all empty days', () {
    final result = selectSurpriseDishes(
      emptyDays: [1, 2, 3],
      alreadyAssignedThisWeek: {},
      candidates: [candidate('a'), candidate('b'), candidate('c')],
    );
    expect(result.filledCount, 3);
    expect(result.requestedCount, 3);
    expect(result.isPartial, false);
    expect(result.assignments.keys, containsAll([1, 2, 3]));
  });

  test('no repeats within the week', () {
    final result = selectSurpriseDishes(
      emptyDays: [1, 2, 3],
      alreadyAssignedThisWeek: {},
      candidates: [candidate('a'), candidate('b'), candidate('c')],
    );
    final ids = result.assignments.values.toSet();
    expect(ids.length, 3);
  });

  test('prefers least recently planned', () {
    final oldDate = DateTime(2026, 1, 1);
    final recentDate = DateTime(2026, 6, 1);
    final result = selectSurpriseDishes(
      emptyDays: [1],
      alreadyAssignedThisWeek: {},
      candidates: [
        candidate('recent', lastPlanned: recentDate),
        candidate('old', lastPlanned: oldDate),
        candidate('never'),
      ],
    );
    expect(result.assignments[1], 'never');
  });

  test('partial fill when not enough candidates', () {
    final result = selectSurpriseDishes(
      emptyDays: [1, 2, 3],
      alreadyAssignedThisWeek: {},
      candidates: [candidate('a')],
    );
    expect(result.filledCount, 1);
    expect(result.requestedCount, 3);
    expect(result.isPartial, true);
  });

  test('excludes already assigned dishes', () {
    final result = selectSurpriseDishes(
      emptyDays: [1],
      alreadyAssignedThisWeek: {'a'},
      candidates: [candidate('a'), candidate('b')],
    );
    expect(result.assignments[1], 'b');
  });

  test('applies weekday difficulty filter', () {
    final result = selectSurpriseDishes(
      emptyDays: [DateTime.monday],
      alreadyAssignedThisWeek: {},
      candidates: [
        candidate('hard', difficulty: 'difficile'),
        candidate('easy', difficulty: 'facile'),
      ],
      weekdayDifficulty: 'facile',
    );
    expect(result.assignments[DateTime.monday], 'easy');
  });

  test('falls back to all candidates when no match for filter', () {
    final result = selectSurpriseDishes(
      emptyDays: [DateTime.monday],
      alreadyAssignedThisWeek: {},
      candidates: [candidate('hard', difficulty: 'difficile')],
      weekdayDifficulty: 'facile',
    );
    expect(result.assignments[DateTime.monday], 'hard');
  });

  test('empty input returns empty result', () {
    final result = selectSurpriseDishes(
      emptyDays: [],
      alreadyAssignedThisWeek: {},
      candidates: [candidate('a')],
    );
    expect(result.filledCount, 0);
    expect(result.requestedCount, 0);
    expect(result.isPartial, false);
  });

  // FR-42: "never planned" sorts first, so over the whole catalog Sorprendimi
  // proposed one of ~3.9k imported recipes nobody had cooked instead of
  // rotating the family's dishes. The scope narrows the pool first.
  group('scope (FR-42)', () {
    final longAgo = DateTime(2026, 1, 1);
    SurpriseMeCandidate family(String id, {DateTime? last, bool fav = false}) =>
        SurpriseMeCandidate(
            dishId: id, seedKey: id, lastPlannedDate: last, isFavorite: fav);
    SurpriseMeCandidate imported(String id, {bool fav = false}) =>
        SurpriseMeCandidate(
            dishId: id,
            seedKey: 'gz-$id',
            recipeSource: 'giallozafferano',
            isFavorite: fav);

    test('default (mine): a never-made import does not beat the family '
        'rotation', () {
      final result = selectSurpriseDishes(
        emptyDays: [1],
        alreadyAssignedThisWeek: {},
        candidates: [imported('agnolotti'), family('ragu', last: longAgo)],
      );
      expect(result.assignments[1], 'ragu');
    });

    test('a starred import is mine', () {
      final result = selectSurpriseDishes(
        emptyDays: [1, 2],
        alreadyAssignedThisWeek: {},
        candidates: [
          imported('agnolotti', fav: true),
          imported('arancini'),
          family('ragu', last: longAgo),
        ],
      );
      expect(result.assignments.values.toSet(), {'agnolotti', 'ragu'});
    });

    test('favorites: starred only, partial fill when they run out', () {
      final result = selectSurpriseDishes(
        emptyDays: [1, 2, 3],
        alreadyAssignedThisWeek: {},
        candidates: [
          family('ragu', fav: true),
          family('frittata'),
          imported('agnolotti'),
        ],
        scope: DishScope.favorites,
      );
      expect(result.assignments.values, ['ragu']);
      expect(result.isPartial, isTrue);
    });

    test('all: the old behavior, never-planned first', () {
      final result = selectSurpriseDishes(
        emptyDays: [1],
        alreadyAssignedThisWeek: {},
        candidates: [imported('agnolotti'), family('ragu', last: longAgo)],
        scope: DishScope.all,
      );
      expect(result.assignments[1], 'agnolotti');
    });
  });

  // Never planned sorts first, so the seeded "Leftovers" would come out at the
  // first tap and then stay in the rotation. Leftovers exist only if something
  // was cooked before: it is a choice, never a proposal.
  group('never proposed: Leftovers', () {
    final longAgo = DateTime(2026, 1, 1);
    SurpriseMeCandidate leftovers({bool fav = false}) => SurpriseMeCandidate(
        dishId: 'id-leftovers', seedKey: 'leftovers', isFavorite: fav);
    final ragu = SurpriseMeCandidate(
        dishId: 'ragu', seedKey: 'ragu', lastPlannedDate: longAgo);

    test('skipped although never planned sorts first', () {
      final result = selectSurpriseDishes(
        emptyDays: [1],
        alreadyAssignedThisWeek: {},
        candidates: [leftovers(), ragu],
      );
      expect(result.assignments[1], 'ragu');
    });

    test('in every scope, starred included', () {
      for (final scope in DishScope.values) {
        final result = selectSurpriseDishes(
          emptyDays: [1],
          alreadyAssignedThisWeek: {},
          candidates: [leftovers(fav: true)],
          scope: scope,
        );
        expect(result.assignments, isEmpty, reason: '$scope');
        expect(result.isPartial, isTrue, reason: '$scope');
      }
    });

    test('a hand-created dish named the same is an ordinary dish', () {
      final result = selectSurpriseDishes(
        emptyDays: [1],
        alreadyAssignedThisWeek: {},
        candidates: [SurpriseMeCandidate(dishId: 'mine')],
      );
      expect(result.assignments[1], 'mine');
    });
  });
}
