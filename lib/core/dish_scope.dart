/// Which part of the dish catalog a view draws from (FR-41/42): the
/// household's own dishes, its favorites, or the whole library.
///
/// The catalog went from ~40 family dishes to ~4k imported recipes (FR-36/37).
/// "Tutti" is the library; "Miei" is what the family actually cooks. One
/// enum serves the catalog, the plan's dish picker and Sorprendimi, so the
/// three can never disagree on what "mine" means.
///
/// Pure: no drift types, so the rule is testable on its own and reusable by
/// `surprise_me.dart` without pulling in the data layer.
library;

enum DishScope {
  /// Default. See [isMyDish].
  mine('miei'),

  /// Starred dishes only (`dish.is_favorite`).
  favorites('preferiti'),

  /// The whole catalog, imported recipes included.
  all('tutti');

  const DishScope(this.key);

  /// Stable value for `shared_preferences`. Not the enum name, so renaming a
  /// member never resets a stored preference.
  final String key;

  /// Unknown or missing keys fall back to [mine], the default.
  static DishScope fromKey(String? key) => DishScope.values
      .firstWhere((s) => s.key == key, orElse: () => DishScope.mine);
}

/// Per-device view preference shared by the dish catalog and the plan's dish
/// picker: one choice, both screens. Not synced (same model as the list's
/// hide-checked funnel, FR-33).
const kDishScopePrefKey = 'dish_scope';

/// Per-device: the last scope chosen for Sorprendimi (FR-42).
const kSurpriseScopePrefKey = 'surprise_scope';

/// The source key a user may set on a dish to mark it as a family recipe.
/// Must stay a key of `knownRecipeSources` (pinned by `dish_scope_test`).
const kFamilyRecipeSource = 'famiglia';

/// Whether a dish is "mine" (FR-41): the household made it its own.
///
/// - **starred**, whatever its source (a starred Valdemarsro recipe is yours);
/// - **hand-created** (`seed_key` null) — typed in by the family, even if they
///   labelled where they copied it from;
/// - **no source**, i.e. the seeded family starter dishes;
/// - source **`famiglia`**.
///
/// What is left out is exactly the imported library (FR-36/37): those rows
/// carry both a `seed_key` and a site's source.
bool isMyDish({
  required String? seedKey,
  required String? recipeSource,
  required bool isFavorite,
}) =>
    isFavorite ||
    seedKey == null ||
    recipeSource == null ||
    recipeSource.isEmpty ||
    recipeSource == kFamilyRecipeSource;

/// Whether a dish belongs to [scope]. Composes in AND with the catalog
/// filters (`DishFilterState.matches`).
bool inDishScope(
  DishScope scope, {
  required String? seedKey,
  required String? recipeSource,
  required bool isFavorite,
}) =>
    switch (scope) {
      DishScope.all => true,
      DishScope.favorites => isFavorite,
      DishScope.mine => isMyDish(
          seedKey: seedKey,
          recipeSource: recipeSource,
          isFavorite: isFavorite,
        ),
    };
