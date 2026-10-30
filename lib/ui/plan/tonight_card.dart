import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/display_name.dart';
import '../../data/repositories/plan_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme.dart';

/// "Stasera" (FR-46): tonight's dinner at the top of the Plan, one tap from
/// the recipe. Pinned to TODAY whatever week the grid is showing, and "today"
/// until local midnight, with no time-of-day logic: the PlanScreen rebuilds it
/// at midnight, the card itself only renders.
///
/// Its wording deliberately avoids two strings the browser smoke set finds
/// the day rows by: "Nessun piatto" (SM-10 picks today's row by its number +
/// "Nessun piatto", with `.first()` — the card sits above the grid) and
/// "Oggi" (SM-11/13 click the week header's "Oggi" by substring, in strict
/// mode). It also has no icon-only button: the week arrows are found as the
/// only two unnamed buttons on screen.
class TonightCard extends StatelessWidget {
  const TonightCard({
    super.key,
    required this.date,
    required this.overview,
    required this.loading,
    required this.onOpenDay,
    required this.onOpenDish,
    required this.onChoose,
    required this.onSurprise,
  });

  /// Today's local date.
  final DateTime date;

  /// Today's evening, null when it has no `plan_day` row yet.
  final DayOverview? overview;

  /// True until the first read arrives: only the header shows, so the empty
  /// state's buttons never flash over a dinner that is about to appear.
  final bool loading;

  /// The header: today's [DayScreen] (guests, add/remove dishes).
  final VoidCallback onOpenDay;

  /// A dish row: its detail, where the recipe link is (FR-40).
  final ValueChanged<String> onOpenDish;

  /// Empty tonight: pick dishes for today.
  final VoidCallback onChoose;

  /// Empty tonight: Sorprendimi for today only.
  final VoidCallback onSurprise;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final primary = Theme.of(context).colorScheme.primary;
    final dishes = overview?.dishes ?? const <DishSeedInfo>[];
    final guests = overview?.guests;
    final dateLabel = DateFormat.MMMMEEEEd(locale).format(date);
    final subtitle = loading
        ? dateLabel
        : dishes.isEmpty
            ? '$dateLabel · ${l.tonightEmpty}'
            : guests != null
                ? '$dateLabel · ${l.planGuests(guests)}'
                : dateLabel;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Material(
        color: primary.withValues(alpha: 0.06),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: primary.withValues(alpha: 0.18)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onOpenDay,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Row(
                  children: [
                    Icon(Icons.dinner_dining_outlined, color: primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.tonightTitle,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: primary,
                            ),
                          ),
                          Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 13,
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
            if (!loading && dishes.isNotEmpty)
              for (final d in dishes)
                InkWell(
                  onTap: () => onOpenDish(d.dishId),
                  child: Padding(
                    // Aligned with the title, past the header icon.
                    padding: const EdgeInsets.fromLTRB(52, 8, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            localizedSeedName(
                              storedName: d.name,
                              seedKey: d.seedKey,
                              nameModified: d.nameModified,
                              locale: locale,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: tokens.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.menu_book_outlined,
                            size: 20, color: primary),
                      ],
                    ),
                  ),
                ),
            if (!loading && dishes.isEmpty)
              Padding(
                // The card's full width, not the title's indent: both
                // buttons fit on one line on a ~390 px phone (Wrap otherwise).
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton(
                      onPressed: onChoose,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: tokens.ink,
                        side: BorderSide(color: tokens.border),
                      ),
                      child: Text(l.tonightChoose),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: onSurprise,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(l.tonightSurprise),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
