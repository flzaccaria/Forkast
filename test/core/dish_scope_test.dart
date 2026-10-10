import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_filter.dart';
import 'package:forkast/core/dish_scope.dart';
import 'package:forkast/core/recipe_source.dart';

/// "Miei · Preferiti · Tutti" (FR-41): what counts as the household's own
/// dish, now that ~4k imported recipes share the catalog with ~40 family ones.
void main() {
  bool mine({String? seedKey, String? source, bool fav = false}) =>
      isMyDish(seedKey: seedKey, recipeSource: source, isFavorite: fav);

  group('isMyDish', () {
    test('a hand-created dish is mine, whatever source it was labelled with',
        () {
      expect(mine(), isTrue);
      expect(mine(source: 'giallozafferano'), isTrue);
    });

    test('a seeded family dish (seed_key, no source) is mine', () {
      expect(mine(seedKey: 'pasta-al-ragu'), isTrue);
      expect(mine(seedKey: 'pasta-al-ragu', source: ''), isTrue);
    });

    test('source "famiglia" is mine', () {
      expect(mine(seedKey: 'x', source: kFamilyRecipeSource), isTrue);
    });

    test('an imported recipe (seed_key + a site) is not mine…', () {
      expect(mine(seedKey: 'agnolotti-del-plin', source: 'giallozafferano'),
          isFalse);
      expect(mine(seedKey: 'arla-lasagne', source: 'arla'), isFalse);
    });

    test('…until it is starred', () {
      expect(
          mine(seedKey: 'arla-lasagne', source: 'arla', fav: true), isTrue);
    });

    test('the family key is a curated source (a rename must not silently '
        'empty "Miei")', () {
      expect(knownRecipeSources, contains(kFamilyRecipeSource));
    });
  });

  group('inDishScope', () {
    bool inScope(DishScope s, {String? seedKey, String? source, bool fav = false}) =>
        inDishScope(s, seedKey: seedKey, recipeSource: source, isFavorite: fav);

    test('all: everything', () {
      expect(inScope(DishScope.all, seedKey: 'k', source: 'arla'), isTrue);
    });

    test('favorites: only starred, family dishes included', () {
      expect(inScope(DishScope.favorites), isFalse);
      expect(inScope(DishScope.favorites, fav: true), isTrue);
      expect(inScope(DishScope.favorites, seedKey: 'k', source: 'arla',
          fav: true), isTrue);
    });

    test('favorites are always part of mine', () {
      for (final source in [null, 'arla', 'giallozafferano', 'famiglia']) {
        for (final seedKey in [null, 'k']) {
          final fav = inScope(DishScope.favorites,
              seedKey: seedKey, source: source, fav: true);
          final m = inScope(DishScope.mine,
              seedKey: seedKey, source: source, fav: true);
          expect(!fav || m, isTrue, reason: '$seedKey/$source');
        }
      }
    });

    test('composes in AND with the catalog filters', () {
      const filter = DishFilterState(sources: {'arla'});
      bool visible(DishScope s, {required bool fav}) =>
          inScope(s, seedKey: 'arla-lasagne', source: 'arla', fav: fav) &&
          filter.matches(
            tagIds: const [],
            difficulty: null,
            timeEstimate: null,
            lastPlannedDate: null,
            recipeSource: 'arla',
          );
      expect(visible(DishScope.all, fav: false), isTrue);
      expect(visible(DishScope.mine, fav: false), isFalse);
      expect(visible(DishScope.mine, fav: true), isTrue);
    });
  });

  group('DishScope.fromKey', () {
    test('round-trips every scope through its stored key', () {
      for (final s in DishScope.values) {
        expect(DishScope.fromKey(s.key), s);
      }
    });

    test('unknown or missing → mine, the default', () {
      expect(DishScope.fromKey(null), DishScope.mine);
      expect(DishScope.fromKey('boh'), DishScope.mine);
    });
  });
}
