import 'diacritics.dart';

// "What can I make?" (FR-38): rank the dishes by how much of them the
// ingredients the user has already cover.
//
// Pure and independent of the drift-generated types, same style as
// `dish_filter.dart`: the data layer hands over plain (dish, ingredient, q.b.)
// rows, the UI hands over its own dish objects through accessors, so every
// rule below is testable without a database. The rules, in one place:
//
// - **Binary** (FR-38.2): a dish needs an ingredient or it doesn't. Quantities
//   are not an input at all, so they cannot leak into the comparison.
// - **q.b. excluded** (FR-38.3): "to taste" ingredients count as always
//   available, selected or not. They never enter the comparison: not in the
//   denominator, not in the missing list.
// - **Shown** (FR-38.4): the dishes sharing at least one selected ingredient.
//   A dish with no non-q.b. ingredient has no defined coverage and is hidden.
// - **Order** (FR-38.4): coverage descending, then fewer missing, then name.
// - **Filters** (FR-38.5): the catalog's own filters apply on top, AND.
//
// The selection itself is ephemeral UI state (FR-38.6): nothing here is
// persisted or synced.

/// One `dish_ingredient` row joined with its catalog entry's q.b. flag: the
/// raw input of [CoverageIndex].
class CoverageIndexRow {
  const CoverageIndexRow({
    required this.dishId,
    required this.ingredientId,
    required this.isQb,
  });

  final String dishId;
  final String ingredientId;
  final bool isQb;
}

/// `dishId → ids of the dish's non-q.b. ingredients`.
///
/// Built **once** when the mode opens, from a single query over the whole
/// household (`DishRepository.watchCoverageIndex`). A selection change is then
/// a pass over this map in memory ([rankByCoverage]) — never a query per tap.
/// With the FR-36 batch that is ~2.8k dishes and ~27.6k rows: a SQL round-trip
/// per tap would queue behind whatever the SQLite worker is doing (on web,
/// the upload queue), while the in-memory pass is a few milliseconds.
class CoverageIndex {
  CoverageIndex._(this._required);

  factory CoverageIndex.fromRows(Iterable<CoverageIndexRow> rows) {
    final required = <String, Set<String>>{};
    for (final row in rows) {
      if (row.isQb) continue; // FR-38.3: always available, never compared
      (required[row.dishId] ??= <String>{}).add(row.ingredientId);
    }
    return CoverageIndex._(required);
  }

  final Map<String, Set<String>> _required;

  /// The dish's non-q.b. ingredient ids. Empty for a dish made only of q.b.
  /// ingredients, or one the index does not know.
  Set<String> requiredFor(String dishId) => _required[dishId] ?? const {};
}

/// A ranked dish: the caller's own object plus its coverage.
class DishCoverage<T> {
  const DishCoverage({
    required this.dish,
    required this.requiredCount,
    required this.missingIngredientIds,
  });

  final T dish;

  /// How many non-q.b. ingredients the dish needs (the denominator).
  final int requiredCount;

  /// The dish's non-q.b. ingredients that are not in the selection.
  final List<String> missingIngredientIds;

  int get missingCount => missingIngredientIds.length;
  int get haveCount => requiredCount - missingCount;

  /// Share of the dish's non-q.b. ingredients the user has, in (0, 1].
  double get coverage => haveCount / requiredCount;

  bool get isComplete => missingIngredientIds.isEmpty;
}

/// Whether [selected] contains anything the comparison can use. q.b.
/// ingredients are always available (FR-38.3), so a selection made only of
/// them ranks nothing: the UI should keep asking for an ingredient instead of
/// claiming that no dish uses what was picked.
bool hasComparableSelection(
  Iterable<String> selected,
  bool Function(String ingredientId) isQb,
) =>
    selected.any((id) => !isQb(id));

/// The dishes among [dishes] that share at least one ingredient with
/// [selectedIngredientIds], ordered by coverage (FR-38.4).
///
/// [where] is the catalog's own filter predicate (FR-38.5), AND-ed with the
/// coverage condition. [nameOf] should return the name as displayed: ties are
/// broken on it accent- and case-insensitively, the same key the ingredient
/// catalog sorts by (FR-23), then on the id so the order is deterministic.
List<DishCoverage<T>> rankByCoverage<T>(
  Iterable<T> dishes, {
  required CoverageIndex index,
  required Set<String> selectedIngredientIds,
  required String Function(T dish) idOf,
  required String Function(T dish) nameOf,
  bool Function(T dish)? where,
}) {
  if (selectedIngredientIds.isEmpty) return <DishCoverage<T>>[];
  final ranked = <_Ranked<T>>[];
  for (final dish in dishes) {
    final id = idOf(dish);
    final required = index.requiredFor(id);
    if (required.isEmpty) continue; // coverage undefined (FR-38.4)
    final missing = [
      for (final ingredientId in required)
        if (!selectedIngredientIds.contains(ingredientId)) ingredientId,
    ];
    if (missing.length == required.length) continue; // nothing in common
    if (where != null && !where(dish)) continue;
    ranked.add(_Ranked(
      DishCoverage(
        dish: dish,
        requiredCount: required.length,
        missingIngredientIds: missing,
      ),
      id,
      // Normalized once per result, not once per comparison: the sort below
      // compares O(n log n) times, and with common ingredients n reaches the
      // thousands on the FR-36 batch.
      normalizeForSearch(nameOf(dish)),
    ));
  }
  ranked.sort(_compare);
  return [for (final r in ranked) r.coverage];
}

class _Ranked<T> {
  _Ranked(this.coverage, this.id, this.sortName);

  final DishCoverage<T> coverage;
  final String id;
  final String sortName;
}

int _compare(_Ranked<Object?> a, _Ranked<Object?> b) {
  final ca = a.coverage, cb = b.coverage;
  // have_a / required_a  vs  have_b / required_b, cross-multiplied: integer
  // arithmetic, so equal shares (1/3, 2/6) tie with no floating point
  // involved.
  final byCoverage = (cb.haveCount * ca.requiredCount)
      .compareTo(ca.haveCount * cb.requiredCount);
  if (byCoverage != 0) return byCoverage;
  final byMissing = ca.missingCount.compareTo(cb.missingCount);
  if (byMissing != 0) return byMissing;
  final byName = a.sortName.compareTo(b.sortName);
  if (byName != 0) return byName;
  return a.id.compareTo(b.id);
}
