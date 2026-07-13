/// Per-device view preferences for the shopping list tab (FR-32/33).
///
/// The "hide checked" funnel is a **view filter only**: it never deletes or
/// alters `list_check`. It is remembered per-device via `shared_preferences`
/// and is NOT synced (two phones in the same household can differ).
const kShowCheckedPrefKey = 'list_show_checked';

/// FR-32/33: when checked items are hidden, drop them so the list shortens as
/// you shop. Grouping (by reparto) runs on the filtered set, so a department
/// whose visible items are all gone loses its header naturally.
List<T> applyCheckedFilter<T>(
  List<T> items, {
  required bool showChecked,
  required bool Function(T) isChecked,
}) {
  if (showChecked) return items;
  return items.where((item) => !isChecked(item)).toList();
}
