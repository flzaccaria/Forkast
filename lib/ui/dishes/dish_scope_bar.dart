import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/dish_scope.dart';
import '../../l10n/generated/app_localizations.dart';

String dishScopeLabel(DishScope scope, AppLocalizations l) => switch (scope) {
      DishScope.mine => l.dishScopeMine,
      DishScope.favorites => l.dishScopeFavorites,
      DishScope.all => l.dishScopeAll,
    };

/// Reads a per-device scope preference ([kDishScopePrefKey] for the catalog
/// and the picker, [kSurpriseScopePrefKey] for Sorprendimi). Falls back to
/// "Miei" when nothing is stored — or when storage is unavailable (private
/// window, blocked site data): a view preference is never worth an error.
Future<DishScope> loadDishScope(String prefKey) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return DishScope.fromKey(prefs.getString(prefKey));
  } catch (_) {
    return DishScope.mine;
  }
}

/// Stores a per-device scope preference. Best-effort, see [loadDishScope].
Future<void> saveDishScope(String prefKey, DishScope scope) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefKey, scope.key);
  } catch (_) {}
}

/// "Miei · Preferiti · Tutti" (FR-41): which part of the catalog the list
/// draws from. First-class, above the toolbar, not inside the filter sheet:
/// with ~4k imported recipes it is the first decision, not a refinement.
///
/// One control with three segments rather than a "Miei · Tutti" toggle plus a
/// separate "Preferiti" chip: favorites are always part of "Miei", so the
/// chip would have made two of its four combinations identical.
class DishScopeBar extends StatelessWidget {
  const DishScopeBar({super.key, required this.scope, required this.onChanged});

  final DishScope scope;
  final ValueChanged<DishScope> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<DishScope>(
          segments: [
            ButtonSegment(
              value: DishScope.mine,
              label: Text(l.dishScopeMine),
            ),
            ButtonSegment(
              value: DishScope.favorites,
              icon: const Icon(Icons.star_outline, size: 18),
              label: Text(l.dishScopeFavorites),
            ),
            ButtonSegment(
              value: DishScope.all,
              label: Text(l.dishScopeAll),
            ),
          ],
          selected: {scope},
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      ),
    );
  }
}

/// The favorite toggle (FR-41), on catalog rows and on the dish detail. A
/// full-size icon button: on a row it sits next to the row's own tap target,
/// so it must be easy to hit on purpose and hard to hit by accident.
class FavoriteStarButton extends StatelessWidget {
  const FavoriteStarButton({
    super.key,
    required this.isFavorite,
    required this.onChanged,
  });

  final bool isFavorite;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return IconButton(
      icon: Icon(isFavorite ? Icons.star : Icons.star_outline),
      color: isFavorite ? Theme.of(context).colorScheme.primary : null,
      tooltip: isFavorite ? l.favoriteRemove : l.favoriteAdd,
      isSelected: isFavorite,
      onPressed: () => onChanged(!isFavorite),
    );
  }
}
