import 'package:flutter/material.dart';

import '../haptics.dart';
import '../theme.dart';

/// The dish chip groups — portata/difficoltà/tempo (FR-14) plus the recipe
/// source (FR-35): a small group icon is the primary way to tell them apart on
/// a chip, since labels can collide across groups (e.g. "Medio" exists in both
/// Difficoltà and Tempo) — colour alone isn't reliable (colourblind users,
/// dark/light theme) so the icon carries the meaning and any tint is only
/// secondary.
enum TagGroupKind { portata, difficolta, tempo, sorgente }

extension TagGroupKindIcon on TagGroupKind {
  IconData get icon => switch (this) {
        TagGroupKind.portata => Icons.restaurant_menu_outlined,
        TagGroupKind.difficolta => Icons.speed_outlined,
        TagGroupKind.tempo => Icons.schedule_outlined,
        TagGroupKind.sorgente => Icons.menu_book_outlined,
      };
}

/// Single shared renderer for dish-tag chips, used both as a read-only
/// label (dish rows) and as a selectable filter/editor chip. Keeping one
/// widget means the icon-per-group language and the selected-state styling
/// never drift apart between screens.
///
/// Pass [selected]/[onSelected] together to get a selectable chip (coral
/// fill when selected, via the shared chip theme); omit both for a neutral,
/// read-only display chip.
class GroupTagChip extends StatelessWidget {
  const GroupTagChip({
    super.key,
    required this.kind,
    required this.label,
    this.selected,
    this.onSelected,
  });

  final TagGroupKind kind;
  final String label;
  final bool? selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    if (selected == null || onSelected == null) {
      return _DisplayChip(kind: kind, label: label);
    }
    return FilterChip(
      avatar: Icon(kind.icon, size: 16),
      label: Text(label),
      selected: selected!,
      showCheckmark: false,
      onSelected: (sel) {
        Haptics.selection();
        onSelected!(sel);
      },
    );
  }
}

class _DisplayChip extends StatelessWidget {
  const _DisplayChip({required this.kind, required this.label});

  final TagGroupKind kind;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.border.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(kind.icon, size: 12, color: tokens.inkMuted),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: tokens.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}
