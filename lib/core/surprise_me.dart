import 'dish_scope.dart';

/// Seed keys of dishes Sorprendimi never proposes, in any scope: they can only
/// be picked by hand. Leftovers exist only if something was cooked before, and
/// being never planned it would otherwise come out first. Keyed on `seed_key`,
/// which survives a rename.
const kNeverSurpriseSeedKeys = {'leftovers'};

class SurpriseMeCandidate {
  SurpriseMeCandidate({
    required this.dishId,
    this.difficulty,
    this.timeEstimate,
    this.lastPlannedDate,
    this.seedKey,
    this.recipeSource,
    this.isFavorite = false,
  });

  final String dishId;
  final String? difficulty;
  final String? timeEstimate;
  final DateTime? lastPlannedDate;

  /// What the scope needs (FR-42, see `isMyDish`). The defaults describe a
  /// hand-created dish, i.e. one that is "mine".
  final String? seedKey;
  final String? recipeSource;
  final bool isFavorite;
}

class SurpriseMeResult {
  SurpriseMeResult({
    required this.assignments,
    required this.requestedCount,
    required this.filledCount,
  });

  final Map<int, String> assignments;
  final int requestedCount;
  final int filledCount;
  bool get isPartial => filledCount < requestedCount;
}

/// Picks one dish per empty day, least recently planned first (FR-26/27).
///
/// [scope] narrows the pool before anything else (FR-42). It defaults to
/// [DishScope.mine] because "never planned" sorts first: over the whole
/// catalog that meant ~3.9k imported recipes nobody has cooked, so the
/// proposal was a stranger's dish instead of a rotation of the family's own.
/// When the scope has fewer dishes than empty days the result is partial,
/// as before.
SurpriseMeResult selectSurpriseDishes({
  required List<int> emptyDays,
  required Set<String> alreadyAssignedThisWeek,
  required List<SurpriseMeCandidate> candidates,
  String? weekdayDifficulty,
  String? weekdayTimeEstimate,
  DishScope scope = DishScope.mine,
}) {
  final assignments = <int, String>{};
  final used = Set<String>.of(alreadyAssignedThisWeek);
  final inScope = candidates
      .where((c) => !kNeverSurpriseSeedKeys.contains(c.seedKey))
      .where((c) => inDishScope(
            scope,
            seedKey: c.seedKey,
            recipeSource: c.recipeSource,
            isFavorite: c.isFavorite,
          ))
      .toList();

  for (final day in emptyDays) {
    final isWeekday = day >= DateTime.monday && day <= DateTime.friday;

    var pool = inScope.where((c) => !used.contains(c.dishId)).toList();

    if (isWeekday) {
      if (weekdayDifficulty != null) {
        final filtered =
            pool.where((c) => c.difficulty == weekdayDifficulty).toList();
        if (filtered.isNotEmpty) pool = filtered;
      }
      if (weekdayTimeEstimate != null) {
        final filtered =
            pool.where((c) => c.timeEstimate == weekdayTimeEstimate).toList();
        if (filtered.isNotEmpty) pool = filtered;
      }
    }

    pool.sort((a, b) {
      final aMs = a.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
      final bMs = b.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
      if (aMs != bMs) return aMs.compareTo(bMs);
      return a.dishId.compareTo(b.dishId);
    });

    if (pool.isEmpty) continue;
    final pick = pool.first;
    assignments[day] = pick.dishId;
    used.add(pick.dishId);
  }

  return SurpriseMeResult(
    assignments: assignments,
    requestedCount: emptyDays.length,
    filledCount: assignments.length,
  );
}
