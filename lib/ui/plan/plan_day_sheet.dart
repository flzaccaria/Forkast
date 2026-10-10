import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/display_name.dart';
import '../../core/week.dart';
import '../../data/repositories/list_repository.dart';
import '../../data/repositories/plan_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Plans [dishId] on a dinner chosen in [showPlanDaySheet] and says so in a
/// SnackBar ("Pianifica…", FR-40).
///
/// With [ownedIngredientIds] — the "Cosa posso fare?" selection, when the
/// dish was opened from there — the ingredients of this dish the user has are
/// also checked on the list (FR-43), through the one repository operation
/// that gets the order right (`ListRepository.planDishCheckingOwned`). The
/// selection is only read: it is never stored (FR-38.6).
Future<void> planDishFromCatalog(
  BuildContext context, {
  required String dishId,
  Set<String>? ownedIngredientIds,
}) async {
  final l = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context).toString();
  final scope = AppScope.of(context);
  final messenger = ScaffoldMessenger.of(context);

  final day = await showPlanDaySheet(context);
  if (day == null) return;
  final dayLabel = DateFormat.MMMEd(locale).format(day.date);

  try {
    final String message;
    if (ownedIngredientIds != null && ownedIngredientIds.isNotEmpty) {
      final r = await ListRepository(scope.database, scope.householdId)
          .planDishCheckingOwned(
        dishId: dishId,
        day: day,
        ownedIngredientIds: ownedIngredientIds,
      );
      if (!r.planned) {
        message = l.planDishAlready(dayLabel);
      } else {
        final head = r.checked > 0
            ? l.planDishChecked(dayLabel, r.checked)
            : l.planDishDone(dayLabel);
        message = r.keptForOtherDinners > 0
            ? '$head · ${l.planDishKeptShared(r.keptForOtherDinners)}'
            : head;
      }
    } else {
      final planned = await PlanRepository(scope.database, scope.householdId)
          .planDish(day, dishId);
      message =
          planned ? l.planDishDone(dayLabel) : l.planDishAlready(dayLabel);
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  } catch (e, st) {
    // Surfaced, never swallowed: a plan that silently did not happen is the
    // worst outcome here (see DayScreen._ensureDay in CLAUDE.md).
    debugPrint('planDishFromCatalog fallita: $e\n$st');
    messenger.showSnackBar(SnackBar(content: Text(l.dishEditorSaveError)));
  }
}

/// Lets the user pick a dinner: the plan window that contains today (FR-20,
/// the same 7 consecutive dates the Piano tab shows, from the household's
/// week start day), with the dishes already on each evening for context.
/// Earlier windows and past days are not offered: this is for planning
/// ahead, while the Piano tab stays the place to edit history.
Future<PlanWindowDay?> showPlanDaySheet(BuildContext context) {
  return showModalBottomSheet<PlanWindowDay>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PlanDaySheet(),
  );
}

class _PlanDaySheet extends StatefulWidget {
  const _PlanDaySheet();

  @override
  State<_PlanDaySheet> createState() => _PlanDaySheetState();
}

class _PlanDaySheetState extends State<_PlanDaySheet> {
  late PlanRepository _repo;
  bool _started = false;
  int? _weekStartDay; // null until read
  int _offsetWeeks = 0;

  // Memoized per window (CLAUDE.md: never create a stream in build()).
  Stream<Map<PlanDayKey, DayOverview>>? _overview;
  String? _overviewKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = PlanRepository(scope.database, scope.householdId);
    if (!_started) {
      _started = true;
      // Degrading read (schema default = Monday), never getSingle(): the
      // household row may not have synced down yet.
      _repo.weekStartDay().then((v) {
        if (mounted) setState(() => _weekStartDay = v);
      }, onError: (Object e) {
        if (mounted) setState(() => _weekStartDay = DateTime.monday);
      });
    }
  }

  List<PlanWindowDay> get _window => planWindow(
        DateTime.now().add(Duration(days: 7 * _offsetWeeks)),
        _weekStartDay ?? DateTime.monday,
      );

  Stream<Map<PlanDayKey, DayOverview>> _ensureOverview(
      List<PlanWindowDay> window) {
    final key = window.first.date.toIso8601String();
    if (_overviewKey != key) {
      _overviewKey = key;
      _overview = _repo.watchWindowOverview(window);
    }
    return _overview!;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    if (_weekStartDay == null) {
      return const SafeArea(
        child: SizedBox(
          height: 160,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    final window = _window;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final month = DateFormat.MMM(locale);
    final range = '${window.first.date.day} ${month.format(window.first.date)}'
        ' – ${window.last.date.day} ${month.format(window.last.date)}';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: l.planSheetPrevWeek,
                  // The window with today is the earliest one offered.
                  onPressed: _offsetWeeks == 0
                      ? null
                      : () => setState(() => _offsetWeeks--),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(l.planSheetTitle,
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(range,
                          style:
                              TextStyle(fontSize: 13, color: tokens.inkMuted)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: l.planSheetNextWeek,
                  onPressed: () => setState(() => _offsetWeeks++),
                ),
              ],
            ),
            const SizedBox(height: 4),
            StreamBuilder<Map<PlanDayKey, DayOverview>>(
              stream: _ensureOverview(window),
              builder: (context, snap) {
                final overview = snap.data ?? const {};
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final day in window)
                      _dayTile(context, day, overview, today, locale),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _dayTile(
    BuildContext context,
    PlanWindowDay day,
    Map<PlanDayKey, DayOverview> overview,
    DateTime today,
    String locale,
  ) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final primary = Theme.of(context).colorScheme.primary;
    final isPast = day.date.isBefore(today);
    final isToday = day.date == today;
    final ov = overview[(
      year: day.year,
      week: day.week,
      dayOfWeek: day.dayOfWeek,
    )];
    final dishes = [
      for (final d in ov?.dishes ?? const <DishSeedInfo>[])
        localizedSeedName(
          storedName: d.name,
          seedKey: d.seedKey,
          nameModified: d.nameModified,
          locale: locale,
        ),
    ];
    final tile = ListTile(
      enabled: !isPast,
      dense: true,
      leading: SizedBox(
        width: 44,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              DateFormat.E(locale).format(day.date),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: isToday ? primary : tokens.inkMuted,
              ),
            ),
            Text(
              '${day.date.day}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: isToday ? primary : null,
              ),
            ),
          ],
        ),
      ),
      title: Text(
        dishes.isEmpty ? l.planNoDishes : dishes.join(', '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          color: dishes.isEmpty ? tokens.inkMuted : null,
        ),
      ),
      onTap: isPast ? null : () => Navigator.of(context).pop(day),
    );
    // A past evening is not offered: the whole row fades, not just its
    // number, so "not selectable" reads at a glance.
    return isPast ? Opacity(opacity: 0.4, child: tile) : tile;
  }
}
