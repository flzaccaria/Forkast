import 'package:flutter/material.dart';

import '../../core/dish_enums.dart';
import '../../core/diacritics.dart';
import '../../core/dish_filter.dart';
import '../../core/display_name.dart';
import '../../core/l10n_enums.dart';
import '../../core/last_planned.dart';
import '../../core/recipe_source.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import '../widgets/group_tag_chip.dart';
import 'confirm_delete_dish.dart';
import 'dish_editor_screen.dart';

class DishesScreen extends StatefulWidget {
  const DishesScreen({super.key});

  @override
  State<DishesScreen> createState() => _DishesScreenState();
}

class _DishesScreenState extends State<DishesScreen> {
  late DishRepository _repo;
  late TagRepository _tagRepo;
  late Stream<List<DishWithLastPlanned>> _stream;
  final _searchController = TextEditingController();
  String _query = '';
  DishFilterState _filter = const DishFilterState();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = DishRepository(scope.database, scope.householdId);
    _tagRepo = TagRepository(scope.database, scope.householdId);
    _refreshStream();
  }

  /// Lo stream si crea UNA VOLTA, senza query: la ricerca filtra in memoria.
  ///
  /// Ricrearlo a ogni tasto (com'era) rifà tre query su tutto il catalogo —
  /// piatti, tag, ultima pianificazione — e con le ~2.800 ricette del batch
  /// FR-36 il risultato nuovo non arrivava più entro tempi utili: la lista
  /// restava sul contenuto precedente mentre l'intestazione mostrava già il
  /// conteggio nuovo, e sembrava che la ricerca non filtrasse affatto.
  ///
  /// Filtrare in memoria è anche ciò che la schermata Ingredienti fa da sempre
  /// (ed è il motivo per cui la SUA ricerca non ha mai avuto il problema), è
  /// istantaneo su qualche migliaio di righe, e in più rende la ricerca
  /// insensibile agli accenti come richiede FR-23 — cosa che il `LIKE` di
  /// SQLite non faceva.
  void _refreshStream() {
    _stream = _repo.watchAllWithTagsAndLastPlanned();
  }

  List<DishWithLastPlanned> _applyFilterAndSort(
      List<DishWithLastPlanned> items) {
    final needle =
        _query.trim().isEmpty ? null : normalizeForSearch(_query.trim());
    var result = items
        .where((d) =>
            (needle == null ||
                normalizeForSearch(d.dish.name).contains(needle)) &&
            _filter.matches(
              tagIds: d.tags.map((t) => t.id),
              difficulty: d.dish.difficulty,
              timeEstimate: d.dish.timeEstimate,
              lastPlannedDate: d.lastPlannedDate,
              recipeSource: d.dish.recipeSource,
            ))
        .toList();
    if (_filter.sort == DishSort.leastRecent) {
      result = [...result]..sort((a, b) {
        final aw = a.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        final bw = b.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        return aw.compareTo(bw);
      });
    }
    return result;
  }

  void _resetFilters() {
    setState(() => _filter = const DishFilterState());
  }

  Future<void> _openFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DishFilterSheet(
        tagRepo: _tagRepo,
        dishRepo: _repo,
        initial: _filter,
        onApply: (f) => setState(() => _filter = f),
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Ricrea lo stream al rientro dall'editor.
  ///
  /// ⚠️ Non è una precauzione: lo stream combinato del catalogo
  /// (`watchAllWithTagsAndLastPlanned`) **non riemette** quando un piatto viene
  /// creato o eliminato in locale sul backend web di PowerSync — verificato:
  /// dopo il salvataggio il piatto non compare, ma dopo un reload della pagina
  /// c'è. Prima questo difetto era invisibile perché la schermata ricreava lo
  /// stream a ogni tasto della ricerca, quindi cercare il piatto appena creato
  /// lo faceva riapparire per effetto collaterale — ed è anche il motivo per
  /// cui SM-7 passava senza in realtà verificare la reattività.
  ///
  /// Qui il punto di rientro è deterministico e non costa nulla. La causa
  /// profonda (il combineLatest scritto a mano in `DishRepository`) resta da
  /// affrontare a parte.
  Future<void> _reloadAfter(Future<void> action) async {
    await action;
    if (!mounted) return;
    setState(_refreshStream);
  }

  Future<void> _openEditor() async {
    await _reloadAfter(Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DishEditorScreen()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Scaffold(
      appBar: forkastAppBar(context),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SearchBar(
              controller: _searchController,
              hintText: l.dishesSearchHint,
              leading: Icon(Icons.search, color: tokens.inkMuted),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          _DishToolbar(
            hasFilters: _filter.hasActiveFilters,
            onOpenFilters: _openFilters,
            onResetFilters: _resetFilters,
          ),
          Expanded(
            child: StreamBuilder<List<DishWithLastPlanned>>(
              stream: _stream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final raw = snapshot.data!;
                if (raw.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        _query.isEmpty
                            ? l.dishesEmptyState
                            : l.dishesNoResults,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: tokens.inkMuted),
                      ),
                    ),
                  );
                }
                final dishes = _applyFilterAndSort(raw);
                if (dishes.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l.dishesNoResults,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.inkMuted),
                          ),
                          if (_filter.hasActiveFilters) ...[
                            const SizedBox(height: 12),
                            TextButton.icon(
                              onPressed: _resetFilters,
                              icon: const Icon(Icons.filter_alt_off, size: 18),
                              label: Text(l.dishesFilterReset),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }
                return Column(
                  children: [
                    if (_query.isNotEmpty || _filter.hasActiveFilters)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            l.dishesResultCount(dishes.length),
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.inkMuted,
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.only(bottom: kListFabClearance),
                        itemCount: dishes.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 0.5,
                          indent: 20,
                          endIndent: 20,
                          color: tokens.border,
                        ),
                        itemBuilder: (context, i) {
                          final item = dishes[i];
                          return _DishRow(
                            dish: item.dish,
                            tags: item.tags,
                            lastPlannedDate: item.lastPlannedDate,
                            onTap: () => _reloadAfter(
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      DishEditorScreen(dishId: item.dish.id),
                                ),
                              ),
                            ),
                            onDismiss: () async {
                              final ok = await confirmAndDeleteDish(
                                context,
                                repo: _repo,
                                dishId: item.dish.id,
                              );
                              if (mounted) setState(_refreshStream);
                              return ok;
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _openEditor,
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({
    required this.dish,
    required this.tags,
    this.lastPlannedDate,
    required this.onTap,
    required this.onDismiss,
  });

  final Dish dish;
  final List<Tag> tags;
  final DateTime? lastPlannedDate;
  final VoidCallback onTap;
  final Future<bool?> Function() onDismiss;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final chips = <Widget>[];
    for (final tag in tags) {
      chips.add(GroupTagChip(kind: TagGroupKind.portata, label: tag.name));
    }
    final diff = Difficulty.tryParse(dish.difficulty);
    if (diff != null) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.difficolta,
        label: diff.localizedLabel(l),
      ));
    }
    final time = TimeEstimate.tryParse(dish.timeEstimate);
    if (time != null) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.tempo,
        label: time.localizedLabel(l),
      ));
    }
    // Recipe provenance (FR-35): the label is not translated — it is the name
    // of a site/collection.
    final source = dish.recipeSource;
    if (source != null && source.isNotEmpty) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.sorgente,
        label: recipeSourceLabel(source),
      ));
    }

    return Dismissible(
      key: ValueKey(dish.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Theme.of(context).colorScheme.error,
        child: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.onError,
        ),
      ),
      confirmDismiss: (_) => onDismiss(),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dishDisplayName(dish, locale),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: tokens.ink,
                      ),
                    ),
                    if (chips.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 4, children: chips),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      formatLastPlanned(lastPlannedDate, l),
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: tokens.inkMuted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Toolbar: filter icon (badge when active) + reset
// ---------------------------------------------------------------------------

class _DishToolbar extends StatelessWidget {
  const _DishToolbar({
    required this.hasFilters,
    required this.onOpenFilters,
    required this.onResetFilters,
  });

  final bool hasFilters;
  final VoidCallback onOpenFilters;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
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
              onPressed: onOpenFilters,
            ),
          ),
          if (hasFilters)
            IconButton(
              icon: const Icon(Icons.filter_alt_off, size: 18),
              tooltip: l.dishesFilterReset,
              onPressed: onResetFilters,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Filter bottom sheet (FR-15, FR-25): Portata/Difficoltà/Tempo multi-select
// in OR per group, recency threshold, sort — batch-applied via Confirm,
// same pattern as the Ingredienti filter sheet.
// ---------------------------------------------------------------------------

class _DishFilterSheet extends StatefulWidget {
  const _DishFilterSheet({
    required this.tagRepo,
    required this.dishRepo,
    required this.initial,
    required this.onApply,
  });

  final TagRepository tagRepo;
  final DishRepository dishRepo;
  final DishFilterState initial;
  final ValueChanged<DishFilterState> onApply;

  @override
  State<_DishFilterSheet> createState() => _DishFilterSheetState();
}

class _DishFilterSheetState extends State<_DishFilterSheet> {
  late final Set<String> _portataIds = Set.of(widget.initial.portataIds);
  late final Set<Difficulty> _difficulties = Set.of(widget.initial.difficulties);
  late final Set<TimeEstimate> _times = Set.of(widget.initial.times);
  late final Set<String> _sources = Set.of(widget.initial.sources);
  late int? _notMadeSinceWeeks = widget.initial.notMadeSinceWeeks;
  late DishSort _sort = widget.initial.sort;

  // Subscribed once, NOT inside build(): every chip tap calls setState, and a
  // stream recreated per rebuild hands back a data-less first snapshot — which
  // would make the section it feeds blink out from under the finger that just
  // tapped it.
  late final Stream<List<Tag>> _portate =
      widget.tagRepo.watchByGroup(TagGroup.portata);
  late final Stream<List<String>> _sourceOptions =
      widget.dishRepo.watchDistinctSources();

  void _apply() {
    widget.onApply(DishFilterState(
      portataIds: _portataIds,
      difficulties: _difficulties,
      times: _times,
      sources: _sources,
      notMadeSinceWeeks: _notMadeSinceWeeks,
      sort: _sort,
    ));
    Navigator.of(context).pop();
  }

  void _reset() {
    setState(() {
      _portataIds.clear();
      _difficulties.clear();
      _times.clear();
      _sources.clear();
      _notMadeSinceWeeks = null;
      _sort = DishSort.name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: ListView(
          shrinkWrap: true,
          children: [
            Row(
              children: [
                Text(l.dishesFilterTitle,
                    style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                TextButton(onPressed: _reset, child: Text(l.dishesFilterReset)),
              ],
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorCourse,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            StreamBuilder<List<Tag>>(
              stream: _portate,
              builder: (context, snapshot) {
                final tags = snapshot.data ?? const [];
                if (tags.isEmpty) {
                  return Text(
                    l.dishEditorNoCoursesDefined,
                    style: Theme.of(context).textTheme.bodySmall,
                  );
                }
                return Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final tag in tags)
                      GroupTagChip(
                        kind: TagGroupKind.portata,
                        label: tag.name,
                        selected: _portataIds.contains(tag.id),
                        onSelected: (sel) => setState(() {
                          if (sel) {
                            _portataIds.add(tag.id);
                          } else {
                            _portataIds.remove(tag.id);
                          }
                        }),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorDifficulty,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final d in Difficulty.values)
                  GroupTagChip(
                    kind: TagGroupKind.difficolta,
                    label: d.localizedLabel(l),
                    selected: _difficulties.contains(d),
                    onSelected: (sel) => setState(() {
                      if (sel) {
                        _difficulties.add(d);
                      } else {
                        _difficulties.remove(d);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorTime,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final t in TimeEstimate.values)
                  GroupTagChip(
                    kind: TagGroupKind.tempo,
                    label: t.localizedLabel(l),
                    selected: _times.contains(t),
                    onSelected: (sel) => setState(() {
                      if (sel) {
                        _times.add(t);
                      } else {
                        _times.remove(t);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // Recipe source (FR-35). Options come from the catalog itself
            // (watchDistinctSources), so an unlisted site is filterable as soon
            // as one dish carries it — the section hides when nothing has one.
            StreamBuilder<List<String>>(
              stream: _sourceOptions,
              builder: (context, snapshot) {
                final sources = snapshot.data ?? const <String>[];
                if (sources.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.dishEditorRecipeSource,
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final s in sources)
                          GroupTagChip(
                            kind: TagGroupKind.sorgente,
                            label: recipeSourceLabel(s),
                            selected: _sources.contains(s),
                            onSelected: (sel) => setState(() {
                              if (sel) {
                                _sources.add(s);
                              } else {
                                _sources.remove(s);
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                );
              },
            ),

            Text(l.dishLastPlannedLabel,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final w in [2, 4, 8])
                  ChoiceChip(
                    label: Text('${l.dishFilterNotMadeSince} ${l.dishFilterWeeks(w)}'),
                    selected: _notMadeSinceWeeks == w,
                    onSelected: (sel) =>
                        setState(() => _notMadeSinceWeeks = sel ? w : null),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            Text(l.dishesSortLabel,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text(l.ingredientsSortName),
                  selected: _sort == DishSort.name,
                  onSelected: (_) => setState(() => _sort = DishSort.name),
                ),
                ChoiceChip(
                  label: Text(l.dishSortLeastRecent),
                  selected: _sort == DishSort.leastRecent,
                  onSelected: (_) => setState(() => _sort = DishSort.leastRecent),
                ),
              ],
            ),
            const SizedBox(height: 24),

            FilledButton(onPressed: _apply, child: Text(l.confirm)),
          ],
        ),
      ),
    );
  }
}
