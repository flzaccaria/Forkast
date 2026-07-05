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
    this.notMadeSinceWeeks,
    this.sort = DishSort.name,
  });

  final Set<String> portataIds;
  final Set<Difficulty> difficulties;
  final Set<TimeEstimate> times;
  final int? notMadeSinceWeeks;
  final DishSort sort;

  bool get hasActiveFilters =>
      portataIds.isNotEmpty ||
      difficulties.isNotEmpty ||
      times.isNotEmpty ||
      notMadeSinceWeeks != null;

  bool matches({
    required Iterable<String> tagIds,
    required String? difficulty,
    required String? timeEstimate,
    required DateTime? lastPlannedDate,
  }) {
    if (portataIds.isNotEmpty && !tagIds.any(portataIds.contains)) {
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
