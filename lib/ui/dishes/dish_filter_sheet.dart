import 'package:flutter/material.dart';

import '../../core/dish_enums.dart';
import '../../core/dish_filter.dart';
import '../../core/l10n_enums.dart';
import '../../core/recipe_source.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../widgets/group_tag_chip.dart';
import '../haptics.dart';

/// Opens the dish filter sheet. Shared by the dish catalog and the plan's
/// dish picker, so filtering a recipe is the same gesture wherever a dish is
/// chosen (FR-15).
Future<void> showDishFilterSheet(
  BuildContext context, {
  required TagRepository tagRepo,
  required DishRepository dishRepo,
  required DishFilterState initial,
  required ValueChanged<DishFilterState> onApply,
  bool showSort = true,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => DishFilterSheet(
      tagRepo: tagRepo,
      dishRepo: dishRepo,
      initial: initial,
      showSort: showSort,
      onApply: onApply,
    ),
  );
}

// ---------------------------------------------------------------------------
// Filter bottom sheet (FR-15, FR-25): Portata/Difficoltà/Tempo multi-select
// in OR per group, recency threshold, sort — batch-applied via Confirm,
// same pattern as the Ingredienti filter sheet.
// ---------------------------------------------------------------------------

class DishFilterSheet extends StatefulWidget {
  const DishFilterSheet({
    super.key,
    required this.tagRepo,
    required this.dishRepo,
    required this.initial,
    required this.onApply,
    this.showSort = true,
  });

  final TagRepository tagRepo;
  final DishRepository dishRepo;
  final DishFilterState initial;
  final ValueChanged<DishFilterState> onApply;

  /// False in "Cosa posso fare?", where the order is the coverage (FR-38.4).
  /// The sort in [initial] is kept as it is, for when the mode is left.
  final bool showSort;

  @override
  State<DishFilterSheet> createState() => _DishFilterSheetState();
}

class _DishFilterSheetState extends State<DishFilterSheet> {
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

  /// A filter chip clicks (T3): haptic on select, then the state change.
  void _pick(VoidCallback change) {
    Haptics.selection();
    setState(change);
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
                        _pick(() => _notMadeSinceWeeks = sel ? w : null),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            if (widget.showSort) ...[
              Text(l.dishesSortLabel,
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text(l.ingredientsSortName),
                    selected: _sort == DishSort.name,
                    onSelected: (_) => _pick(() => _sort = DishSort.name),
                  ),
                  ChoiceChip(
                    label: Text(l.dishSortLeastRecent),
                    selected: _sort == DishSort.leastRecent,
                    onSelected: (_) =>
                        _pick(() => _sort = DishSort.leastRecent),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),

            FilledButton(onPressed: _apply, child: Text(l.confirm)),
          ],
        ),
      ),
    );
  }
}
