import 'package:flutter/material.dart';

import '../../core/diacritics.dart';
import '../../core/display_name.dart';
import '../../data/database.dart';
import '../../data/repositories/ingredient_repository.dart';
import '../../core/l10n_enums.dart';
import '../../l10n/generated/app_localizations.dart';
import '../settings/ingredient_form.dart';
import '../theme.dart';

/// Shared catalog autocomplete primitive (P8). Used by the dish editor to add
/// an ingredient to a dish, by the shopping list to add a manual item from
/// the catalog (FR-13 v0.7.1) and, in its multi-select form
/// ([showIngredientMultiPicker]), by "Cosa posso fare?" (FR-38.1).
///
/// Provides diacritics-insensitive substring search, a deliberate
/// "create new ingredient" action guarded by a fuzzy (Levenshtein) anti-
/// duplicate warning, and returns the selected or newly-created [Ingredient].
Future<Ingredient?> showIngredientPicker(
  BuildContext context, {
  required List<Ingredient> ingredients,
  required IngredientRepository repo,
}) {
  return showModalBottomSheet<Ingredient>(
    context: context,
    isScrollControlled: true,
    builder: (_) => IngredientPicker(ingredients: ingredients, repo: repo),
  );
}

/// Multi-select form of the same picker, for "Cosa posso fare?" (FR-38.1):
/// same list and search, but a tap toggles a row instead of closing the
/// sheet, and a confirm button returns the checked ingredients in the order
/// they were checked (null if the sheet is dismissed).
///
/// The "create new ingredient" action is not offered: you can only *have*
/// something the catalog already knows. A brand-new ingredient is in no dish
/// yet, so it could never match — creating it here would only add noise to
/// the catalog.
Future<List<Ingredient>?> showIngredientMultiPicker(
  BuildContext context, {
  required List<Ingredient> ingredients,
}) {
  return showModalBottomSheet<List<Ingredient>>(
    context: context,
    isScrollControlled: true,
    builder: (_) =>
        IngredientPicker(ingredients: ingredients, multiSelect: true),
  );
}

class IngredientPicker extends StatefulWidget {
  const IngredientPicker({
    super.key,
    required this.ingredients,
    this.repo,
    this.multiSelect = false,
  }) : assert(multiSelect || repo != null,
            'the single-select picker offers "create new", which needs a repo');

  final List<Ingredient> ingredients;

  /// Only needed by the "create new ingredient" action, which the
  /// multi-select form does not offer.
  final IngredientRepository? repo;

  /// Rows toggle and a confirm button returns them all, instead of the first
  /// tap returning one ingredient.
  final bool multiSelect;

  @override
  State<IngredientPicker> createState() => _IngredientPickerState();
}

class _IngredientPickerState extends State<IngredientPicker> {
  final _searchController = TextEditingController();
  String _query = '';

  /// Multi-select only: checked ids, in the order they were checked.
  final _checked = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Ingredient> _filtered(String locale) {
    if (_query.isEmpty) return widget.ingredients;
    final normalizedQuery = normalizeForSearch(_query);
    return widget.ingredients.where((ing) {
      final name = normalizeForSearch(ingredientDisplayName(ing, locale));
      return name.contains(normalizedQuery);
    }).toList();
  }

  List<Ingredient> _findSimilar(String query, String locale) {
    if (query.length < 2) return const [];
    final normalizedQuery = normalizeForSearch(query);
    return widget.ingredients.where((ing) {
      final name = normalizeForSearch(ingredientDisplayName(ing, locale));
      if (name.contains(normalizedQuery) || normalizedQuery.contains(name)) {
        return true;
      }
      return _editDistance(name, normalizedQuery) <= 2;
    }).toList();
  }

  static int _editDistance(String a, String b) {
    if (a.length > 8 || b.length > 8) {
      final prefixA = a.substring(0, a.length.clamp(0, 6));
      final prefixB = b.substring(0, b.length.clamp(0, 6));
      return _levenshtein(prefixA, prefixB);
    }
    return _levenshtein(a, b);
  }

  static int _levenshtein(String a, String b) {
    final m = a.length, n = b.length;
    var prev = List.generate(n + 1, (j) => j);
    for (var i = 1; i <= m; i++) {
      final curr = List.filled(n + 1, 0);
      curr[0] = i;
      for (var j = 1; j <= n; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        curr[j] = [curr[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost]
            .reduce((a, b) => a < b ? a : b);
      }
      prev = curr;
    }
    return prev[n];
  }

  Future<void> _createNew(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final similar = _findSimilar(_query, locale);
    if (similar.isNotEmpty && context.mounted) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.dishEditorSimilarExisting),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.dishEditorSimilarExistingMessage),
              const SizedBox(height: 8),
              for (final s in similar.take(5))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '• ${ingredientDisplayName(s, locale)}',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l.dishEditorCreateAnyway),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }
    if (!context.mounted) return;
    final created = await showIngredientForm(context, repo: widget.repo!);
    if (created != null && context.mounted) {
      Navigator.of(context).pop(created);
    }
  }

  void _toggle(String id, bool? checked) {
    setState(() {
      if (checked == true) {
        _checked.add(id);
      } else {
        _checked.remove(id);
      }
    });
  }

  void _confirm() {
    final byId = {for (final ing in widget.ingredients) ing.id: ing};
    Navigator.of(context).pop([for (final id in _checked) byId[id]!]);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final filtered = _filtered(locale);
    final multi = widget.multiSelect;
    // viewInsets.bottom = tastiera: senza, il fondo della lista (e l'azione
    // "Crea «…»", o il bottone di conferma della selezione multipla) resta
    // COPERTO dalla tastiera su iOS — la SearchBar ha l'autofocus, quindi la
    // tastiera è su fin dall'apertura del foglio.
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SearchBar(
                controller: _searchController,
                hintText: l.ingredientsSearchHint,
                leading: Icon(Icons.search, color: tokens.inkMuted),
                // Selezione multipla: il foglio resta aperto dopo ogni tocco,
                // quindi anche la query resta — un tap la svuota per cercare
                // il prossimo ingrediente.
                trailing: [
                  if (multi && _query.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip:
                          MaterialLocalizations.of(context).clearButtonTooltip,
                      onPressed: () => setState(() {
                        _searchController.clear();
                        _query = '';
                      }),
                    ),
                ],
                autoFocus: true,
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Divider(height: 0.5, color: tokens.border),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (!multi) ...[
                    ListTile(
                      leading: const Icon(Icons.add),
                      title: Text(l.dishEditorCreateIngredient),
                      onTap: () => _createNew(context),
                    ),
                    Divider(height: 0.5, color: tokens.border),
                  ],
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 24, horizontal: 16),
                      child: Text(
                        // "Crea il primo ingrediente" non vale in selezione
                        // multipla: qui non si crea, e una lista vuota può
                        // anche voler dire "hai già scelto tutto".
                        widget.ingredients.isEmpty && !multi
                            ? l.dishEditorCatalogEmpty
                            : l.ingredientsNoResults,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: tokens.inkMuted),
                      ),
                    )
                  else
                    for (final ing in filtered)
                      if (multi)
                        CheckboxListTile(
                          title: Text(ingredientDisplayName(ing, locale)),
                          subtitle: Text(ing.isQb
                              ? l.quantoBasta
                              : localizedUnitSymbol(ing.unit, l)),
                          value: _checked.contains(ing.id),
                          onChanged: (checked) => _toggle(ing.id, checked),
                        )
                      else
                        ListTile(
                          title: Text(ingredientDisplayName(ing, locale)),
                          subtitle: Text(ing.isQb
                              ? l.quantoBasta
                              : localizedUnitSymbol(ing.unit, l)),
                          onTap: () => Navigator.of(context).pop(ing),
                        ),
                ],
              ),
            ),
            if (multi)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _checked.isEmpty ? null : _confirm,
                    child: Text(l.pickerAddCount(_checked.length)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
