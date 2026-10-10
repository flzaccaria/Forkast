import 'package:flutter/material.dart';

import '../../core/dish_enums.dart';
import '../../core/display_name.dart';
import '../../core/l10n_enums.dart';
import '../../core/last_planned.dart';
import '../../data/database.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme.dart';
import '../widgets/group_tag_chip.dart';

/// What a dish row says about a dish: name, classification chips and, when
/// the dish has actually been planned, how long ago. One renderer for the
/// dish catalog and the plan's dish picker (FR-15 parity), so the two never
/// drift apart. The tap target, checkbox or star around it belongs to the
/// caller.
class DishRowContent extends StatelessWidget {
  const DishRowContent({
    super.key,
    required this.dish,
    required this.tags,
    this.lastPlannedDate,
    this.coverage,
    this.footer,
  });

  final Dish dish;
  final List<Tag> tags;
  final DateTime? lastPlannedDate;

  /// "Cosa posso fare?" only: the dish's coverage line (FR-38.4).
  final Widget? coverage;

  /// An extra line under everything else (the picker's "già in questa cena").
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final chips = <Widget>[
      // Courses only: the old "attributo" tags are archived, not shown (v0.6).
      for (final tag in tags)
        if (tag.tagGroup == TagGroup.portata)
          GroupTagChip(kind: TagGroupKind.portata, label: tag.name),
      if (Difficulty.tryParse(dish.difficulty) case final diff?)
        GroupTagChip(
          kind: TagGroupKind.difficolta,
          label: diff.localizedLabel(l),
        ),
      if (TimeEstimate.tryParse(dish.timeEstimate) case final time?)
        GroupTagChip(kind: TagGroupKind.tempo, label: time.localizedLabel(l)),
      // No source chip here (FR-39): on ~4k imported rows it repeats the same
      // two or three labels and says nothing about the dish. Provenance stays
      // in the filter sheet's "Sorgente" section (FR-35) and on the dish
      // detail (FR-40).
    ];

    return Column(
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
        if (coverage != null) ...[
          const SizedBox(height: 4),
          coverage!,
        ],
        // Only a dish that was actually planned says when (FR-39): "mai" on
        // thousands of never-made imports is noise. The "meno recenti" sort
        // and the "non fatto da N settimane" filter still treat null as the
        // oldest.
        if (lastPlannedDate != null) ...[
          const SizedBox(height: 2),
          Text(
            formatLastPlanned(lastPlannedDate, l),
            style: TextStyle(fontSize: 12, color: tokens.inkMuted),
          ),
        ],
        if (footer != null) ...[
          const SizedBox(height: 2),
          footer!,
        ],
      ],
    );
  }
}
