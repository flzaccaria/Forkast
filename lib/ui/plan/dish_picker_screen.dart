import 'package:flutter/material.dart';

import '../../core/diacritics.dart';
import '../../core/dish_filter.dart';
import '../../core/dish_scope.dart';
import '../../core/display_name.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../dishes/dish_filter_sheet.dart';
import '../dishes/dish_row_content.dart';
import '../dishes/dish_scope_bar.dart';
import '../theme.dart';

/// Picks the dishes of a dinner. The decision moment, so it gets the
/// catalog's tools (FR-15, catalog parity): the same "Miei · Preferiti ·
/// Tutti" scope — same per-device preference —, the same filter sheet, the
/// same row (chips and recency). "Cosa posso fare?" stays in the catalog.
class DishPickerScreen extends StatefulWidget {
  const DishPickerScreen({super.key, this.alreadySelected = const []});

  final List<String> alreadySelected;

  @override
  State<DishPickerScreen> createState() => _DishPickerScreenState();
}

class _DishPickerScreenState extends State<DishPickerScreen> {
  // Vedi day_screen.dart: `didChangeDependencies` può rigirare, e su un campo
  // `late final` la riassegnazione solleva `LateInitializationError`.
  late DishRepository _repo;
  late TagRepository _tagRepo;
  late Stream<List<DishWithLastPlanned>> _stream;
  String? _householdId;
  late final Set<String> _already = widget.alreadySelected.toSet();
  final _selected = <String>{};
  final _searchController = TextEditingController();
  String _query = '';
  DishFilterState _filter = const DishFilterState();
  DishScope _scope = DishScope.mine;
  bool _scopeRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = DishRepository(scope.database, scope.householdId);
    _tagRepo = TagRepository(scope.database, scope.householdId);
    // Lo stream si crea UNA VOLTA per household, senza query: la ricerca e i
    // filtri lavorano in memoria. Stessa scelta (e stesso motivo) di
    // DishesScreen — vedi il commento lungo lì. Qui il difetto era anche
    // peggiore: passando la query allo stream, ogni tasto ne creava uno
    // NUOVO, e `StreamBuilder` su uno stream diverso butta via lo snapshot
    // precedente e torna a `hasData == false`: il picker restava sullo
    // spinner per tutta la digitazione.
    if (_householdId != scope.householdId) {
      _householdId = scope.householdId;
      _stream = _repo.watchAllWithTagsAndLastPlanned();
    }
    if (!_scopeRequested) {
      _scopeRequested = true;
      loadDishScope(kDishScopePrefKey).then((s) {
        if (mounted && s != _scope) setState(() => _scope = s);
      });
    }
  }

  void _setScope(DishScope scope) {
    setState(() => _scope = scope);
    saveDishScope(kDishScopePrefKey, scope);
  }

  /// Search on the DISPLAYED (translated) name, accent- and case-insensitive
  /// (FR-23), plus scope (FR-41) and the catalog filters, then the sort —
  /// exactly as the catalog does.
  List<DishWithLastPlanned> _visible(
    List<DishWithLastPlanned> items,
    String locale, [
    DishScope? scope,
  ]) {
    final needle =
        _query.trim().isEmpty ? null : normalizeForSearch(_query.trim());
    final result = items
        .where((d) =>
            (needle == null ||
                normalizeForSearch(dishDisplayName(d.dish, locale))
                    .contains(needle)) &&
            inDishScope(
              scope ?? _scope,
              seedKey: d.dish.seedKey,
              recipeSource: d.dish.recipeSource,
              isFavorite: d.dish.isFavorite ?? false,
            ) &&
            _filter.matches(
              tagIds: d.tags.map((t) => t.id),
              difficulty: d.dish.difficulty,
              timeEstimate: d.dish.timeEstimate,
              lastPlannedDate: d.lastPlannedDate,
              recipeSource: d.dish.recipeSource,
            ))
        .toList();
    if (_filter.sort == DishSort.leastRecent) {
      result.sort((a, b) {
        final aw = a.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        final bw = b.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        return aw.compareTo(bw);
      });
    }
    return result;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final hasFilters = _filter.hasActiveFilters;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.pickerTitle),
        actions: [
          TextButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.of(context).pop(_selected.toList()),
            child: Text(l.pickerAddCount(_selected.length)),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SearchBar(
              controller: _searchController,
              hintText: l.dishesSearchHint,
              leading: const Icon(Icons.search),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          DishScopeBar(scope: _scope, onChanged: _setScope),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Badge(
                  isLabelVisible: hasFilters,
                  child: IconButton(
                    icon: Icon(
                      hasFilters ? Icons.filter_alt : Icons.filter_alt_outlined,
                      size: 20,
                    ),
                    tooltip: l.dishesFilterTitle,
                    onPressed: () => showDishFilterSheet(
                      context,
                      tagRepo: _tagRepo,
                      dishRepo: _repo,
                      initial: _filter,
                      onApply: (f) => setState(() => _filter = f),
                    ),
                  ),
                ),
                if (hasFilters)
                  IconButton(
                    icon: const Icon(Icons.filter_alt_off, size: 18),
                    tooltip: l.dishesFilterReset,
                    onPressed: () =>
                        setState(() => _filter = const DishFilterState()),
                  ),
              ],
            ),
          ),
          Expanded(
            child: StreamBuilder<List<DishWithLastPlanned>>(
              stream: _stream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final locale = Localizations.localeOf(context).toString();
                final raw = snapshot.data!;
                final dishes = _visible(raw, locale);
                if (dishes.isEmpty) {
                  return _empty(context, raw, locale);
                }
                return Column(
                  children: [
                    if (_query.isNotEmpty || hasFilters)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            l.dishesResultCount(dishes.length),
                            style: TextStyle(
                                fontSize: 12, color: tokens.inkMuted),
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView.separated(
                        itemCount: dishes.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 0.5,
                          indent: 20,
                          endIndent: 20,
                          color: tokens.border,
                        ),
                        itemBuilder: (context, i) => _row(context, dishes[i]),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// A checkbox row (the browser suite relies on `checkbox` here, vs
  /// `button` in the catalog) whose content is the catalog's own.
  Widget _row(BuildContext context, DishWithLastPlanned item) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final dish = item.dish;
    final alreadyAdded = _already.contains(dish.id);
    return CheckboxListTile(
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
      title: DishRowContent(
        dish: dish,
        tags: item.tags,
        lastPlannedDate: item.lastPlannedDate,
        footer: alreadyAdded
            ? Text(
                l.pickerAlreadyInDinner,
                style: TextStyle(fontSize: 12, color: tokens.inkMuted),
              )
            : null,
      ),
      value: alreadyAdded || _selected.contains(dish.id),
      onChanged: alreadyAdded
          ? null
          : (checked) => setState(() {
                if (checked == true) {
                  _selected.add(dish.id);
                } else {
                  _selected.remove(dish.id);
                }
              }),
    );
  }

  Widget _empty(
      BuildContext context, List<DishWithLastPlanned> raw, String locale) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final scopeEmptiedIt = _scope != DishScope.all &&
        _visible(raw, locale, DishScope.all).isNotEmpty;
    final String text;
    if (raw.isEmpty) {
      text = l.pickerEmptyCatalog;
    } else if (scopeEmptiedIt) {
      text = _scope == DishScope.favorites
          ? l.dishScopeEmptyFavorites
          : l.dishScopeEmptyMine;
    } else {
      text = l.dishesNoResults;
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.inkMuted)),
            if (scopeEmptiedIt) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => _setScope(DishScope.all),
                icon: const Icon(Icons.travel_explore_outlined, size: 18),
                label: Text(l.dishScopeShowAll),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
