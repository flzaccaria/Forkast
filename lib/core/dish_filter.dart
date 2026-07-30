import 'dish_enums.dart';
import 'last_planned.dart';

/// Sort order for the dish catalog (FR-15).
enum DishSort { name, leastRecent }

/// Dish catalog filter/sort state (FR-15, FR-25): course (portata),
/// difficulty and time are OR-within-group, AND-across-group; recency is a
/// single threshold. Kept independent of the drift-generated `Dish`/`Tag`
/// types (see `matches`) so it can be reused by "Sorprendimi" (FR-27, which
/// must respect the same filters) without pulling in the data layer.
class DishFilterState {
  const DishFilterState({
    this.portataIds = const {},
    this.difficulties = const {},
    this.times = const {},
    this.sources = const {},
    this.notMadeSinceWeeks,
    this.sort = DishSort.name,
  });

  final Set<String> portataIds;
  final Set<Difficulty> difficulties;
  final Set<TimeEstimate> times;

  /// Selected `recipe_source` keys (FR-35). Plain strings, not an enum: the
  /// source vocabulary is extensible (`lib/core/recipe_source.dart`), so any
  /// value present in the catalog is filterable without a code change.
  final Set<String> sources;
  final int? notMadeSinceWeeks;
  final DishSort sort;

  bool get hasActiveFilters =>
      portataIds.isNotEmpty ||
      difficulties.isNotEmpty ||
      times.isNotEmpty ||
      sources.isNotEmpty ||
      notMadeSinceWeeks != null;

  bool matches({
    required Iterable<String> tagIds,
    required String? difficulty,
    required String? timeEstimate,
    required DateTime? lastPlannedDate,
    String? recipeSource,
  }) {
    if (portataIds.isNotEmpty && !tagIds.any(portataIds.contains)) {
      return false;
    }
    if (sources.isNotEmpty &&
        (recipeSource == null || !sources.contains(recipeSource))) {
      return false;
    }
    if (difficulties.isNotEmpty) {
      final d = Difficulty.tryParse(difficulty);
      if (d == null || !difficulties.contains(d)) return false;
    }
    if (times.isNotEmpty) {
      final t = TimeEstimate.tryParse(timeEstimate);
      if (t == null || !times.contains(t)) return false;
    }
    if (notMadeSinceWeeks != null) {
      final w = weeksAgo(lastPlannedDate);
      if (!(w < 0 || w >= notMadeSinceWeeks!)) return false;
    }
    return true;
  }
}
