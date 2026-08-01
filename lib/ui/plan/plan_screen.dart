import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/display_name.dart';
import '../../core/week.dart';
import '../../data/database.dart';
import '../../data/repositories/plan_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import 'day_screen.dart';
import 'history_screen.dart';

class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  late PlanRepository _repo;
  late Stream<WeekPlan?> _weekPlanStream;
  int _weekStartDay = DateTime.monday;
  StreamSubscription<int>? _weekStartDaySub;

  Stream<Map<int, DayOverview>>? _overviewStream;
  String? _overviewWeekPlanId;
  Stream<bool>? _autoAssignedStream;
  int? _autoAssignedKey;

  DateTime _reference = DateTime.now();

  int get _year => isoWeekYear(_reference);
  int get _week => isoWeekNumber(_reference);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = PlanRepository(scope.database, scope.householdId);
    _weekPlanStream = _repo.watchWeekPlan(_year, _week);
    _convergeCurrentWeek();
    _overviewStream = null;
    _overviewWeekPlanId = null;
    _autoAssignedStream = null;
    _autoAssignedKey = null;
    // In STREAM, non one-shot: il Piano vive in un IndexedStack, quindi il
    // suo State sopravvive alla navigazione e `didChangeDependencies` non
    // rigira tornando da Impostazioni — con la lettura singola, cambiare il
    // giorno di inizio settimana non sortiva alcun effetto fino a un reload
    // (e un cambio fatto dall'altro device non arrivava mai). L'`onError`
    // non è pro forma: senza, un errore qui è un'eccezione asincrona non
    // catturata, visibile solo come `pageerror` minificato. Il giorno di
    // inizio settimana non vale una schermata rotta: si tiene il default.
    _weekStartDaySub?.cancel();
    _weekStartDaySub = _repo.watchWeekStartDay().listen((v) {
      if (mounted && v != _weekStartDay) setState(() => _weekStartDay = v);
    }, onError: (Object e, StackTrace st) {
      debugPrint('PlanScreen.watchWeekStartDay fallita, resto sul default: $e');
    });
  }

  @override
  void dispose() {
    _weekStartDaySub?.cancel();
    super.dispose();
  }

  Stream<Map<int, DayOverview>> _ensureOverviewStream(String weekPlanId) {
    if (_overviewWeekPlanId != weekPlanId) {
      _overviewWeekPlanId = weekPlanId;
      _overviewStream = _repo.watchWeekOverview(weekPlanId);
    }
    return _overviewStream!;
  }

  /// Memoizzato per (year, week), come [_ensureOverviewStream]: creato dentro
  /// build() veniva ricreato a ogni rebuild e il bottone "Annulla" lampeggiava
  /// (StreamBuilder su uno stream nuovo riparte da hasData == false).
  Stream<bool> _ensureAutoAssignedStream() {
    final key = _year * 100 + _week;
    if (_autoAssignedKey != key) {
      _autoAssignedKey = key;
      _autoAssignedStream = _repo.watchHasAutoAssigned(_year, _week);
    }
    return _autoAssignedStream!;
  }

  void _refreshWeekStream() {
    _weekPlanStream = _repo.watchWeekPlan(_year, _week);
    _convergeCurrentWeek();
  }

  /// Best-effort cleanup of duplicate week plans created by a cross-device race
  /// (see [PlanRepository.watchWeekPlan]); a no-op when there is nothing to
  /// merge. Fire-and-forget: the streams already read the canonical row, so a
  /// failure here just leaves the physical cleanup for the next open/edit.
  void _convergeCurrentWeek() {
    unawaited(_repo.convergeWeek(_year, _week).catchError((_) {}));
  }

  void _shiftWeek(int deltaWeeks) {
    _reference = _reference.add(Duration(days: 7 * deltaWeeks));
    _refreshWeekStream();
    setState(() {});
  }

  void _goToday() {
    _reference = DateTime.now();
    _refreshWeekStream();
    setState(() {});
  }

  String _shortDayName(int dow) {
    final locale = Localizations.localeOf(context).toString();
    final date = DateTime(2024, 1, dow); // 2024-01-01 is Monday
    return DateFormat.E(locale).format(date);
  }

  String _shortMonthName(DateTime date) {
    final locale = Localizations.localeOf(context).toString();
    return DateFormat.MMM(locale).format(date);
  }

  Future<void> _copyPreviousWeek() async {
    final l = AppLocalizations.of(context);
    final prev = _reference.subtract(const Duration(days: 7));
    final fromYear = isoWeekYear(prev);
    final fromWeek = isoWeekNumber(prev);

    if (!await _repo.hasPlannedDishes(fromYear, fromWeek)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.planPrevWeekEmpty)),
        );
      }
      return;
    }

    var replace = false;
    if (await _repo.hasPlannedDishes(_year, _week)) {
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.planWeekNotEmpty),
          content: Text(l.planWeekNotEmptyMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('merge'),
              child: Text(l.planMerge),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('replace'),
              child: Text(l.planReplace),
            ),
          ],
        ),
      );
      if (choice == null) return;
      replace = choice == 'replace';
    }

    await _repo.copyWeek(
      fromYear: fromYear,
      fromWeek: fromWeek,
      toYear: _year,
      toWeek: _week,
      replace: replace,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.planWeekCopied)),
      );
    }
  }

  Future<void> _surpriseMe() async {
    final l = AppLocalizations.of(context);
    final result = await _repo.surpriseMe(_year, _week);
    if (!mounted) return;
    if (result.filledCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.surpriseMeNoDishes)),
      );
    } else if (result.isPartial) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(l.surpriseMePartial(result.filledCount, result.requestedCount))),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.surpriseMeSuccess)),
      );
    }
  }

  Future<void> _undoSurpriseMe() async {
    await _repo.undoSurpriseMe(_year, _week);
  }

  Future<void> _openDay(int dayOfWeek) async {
    final date = dateOfIsoWeek(_year, _week, dayOfWeek);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DayScreen(
          year: _year,
          week: _week,
          dayOfWeek: dayOfWeek,
          date: date,
        ),
      ),
    );
  }

  /// Intervallo di date della settimana ISO — SEMPRE lunedì→domenica.
  ///
  /// Non passare `_weekStartDay` come weekday a [dateOfIsoWeek]: con inizio
  /// settimana = domenica restituirebbe la domenica DI CHIUSURA della
  /// settimana ISO, e l'intestazione mostrerebbe un intervallo spostato in
  /// avanti di quasi una settimana rispetto alle date reali della griglia.
  /// `week_start_day` riordina solo la VISTA (orderedWeekdays); l'unità dati
  /// resta la settimana ISO, e l'etichetta deve dire la verità su quella.
  String _rangeLabel() {
    final first = dateOfIsoWeek(_year, _week, DateTime.monday);
    final last = first.add(const Duration(days: 6));
    return '${first.day} ${_shortMonthName(first)} – '
        '${last.day} ${_shortMonthName(last)}';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final weekdays = orderedWeekdays(_weekStartDay);
    return Scaffold(
      appBar: forkastAppBar(context),
      body: Column(
        children: [
          _WeekHeader(
            label: l.planWeekLabel(_week, _year),
            range: _rangeLabel(),
            onPrev: () => _shiftWeek(-1),
            onNext: () => _shiftWeek(1),
            onToday: _goToday,
            onHistory: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistoryScreen()),
            ),
          ),
          Divider(
            height: 0.5,
            color: Theme.of(context).extension<ForkastTokens>()!.border,
          ),
          Expanded(
            child: StreamBuilder<WeekPlan?>(
              stream: _weekPlanStream,
              builder: (context, planSnap) {
                final weekPlan = planSnap.data;
                if (weekPlan == null) {
                  return _buildDayList(weekdays, const {}, weekEmpty: true);
                }
                return StreamBuilder<Map<int, DayOverview>>(
                  stream: _ensureOverviewStream(weekPlan.id),
                  builder: (context, overviewSnap) {
                    final overview = overviewSnap.data ?? const {};
                    final isEmpty = overview.values
                        .every((ov) => ov.dishCount == 0);
                    return _buildDayList(weekdays, overview,
                        weekEmpty: isEmpty);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDayList(
    List<int> weekdays,
    Map<int, DayOverview> overview, {
    required bool weekEmpty,
  }) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final today = DateTime.now();
    return Column(
      children: [
        if (weekEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _copyPreviousWeek,
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: Text(l.planCopyPrevWeek),
                style: OutlinedButton.styleFrom(
                  foregroundColor: tokens.ink,
                  side: BorderSide(color: tokens.border),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ),
        Expanded(
          child: ListView.separated(
            itemCount: weekdays.length,
            separatorBuilder: (_, __) => Divider(
              height: 0.5,
              indent: 20,
              endIndent: 20,
              color: tokens.border,
            ),
            itemBuilder: (context, i) {
              final dow = weekdays[i];
              final date = dateOfIsoWeek(_year, _week, dow);
              final ov = overview[dow];
              final isToday = date.year == today.year &&
                  date.month == today.month &&
                  date.day == today.day;
              return _DayRow(
                dayName: _shortDayName(dow),
                dayNumber: date.day,
                isToday: isToday,
                dishes: ov?.dishes ?? const [],
                guests: ov?.guests,
                onTap: () => _openDay(dow),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              StreamBuilder<bool>(
                stream: _ensureAutoAssignedStream(),
                builder: (context, snap) {
                  if (snap.data != true) return const SizedBox.shrink();
                  return TextButton.icon(
                    onPressed: _undoSurpriseMe,
                    icon: const Icon(Icons.undo_outlined, size: 16),
                    label: Text(l.surpriseMeUndo),
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.inkMuted,
                      textStyle: const TextStyle(fontSize: 13),
                    ),
                  );
                },
              ),
              TextButton.icon(
                onPressed: _surpriseMe,
                icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                label: Text(l.surpriseMe),
                style: TextButton.styleFrom(
                  foregroundColor: tokens.inkMuted,
                  textStyle: const TextStyle(fontSize: 13),
                ),
              ),
              if (!weekEmpty)
                TextButton.icon(
                  onPressed: _copyPreviousWeek,
                  icon: const Icon(Icons.copy_all_outlined, size: 16),
                  label: Text(l.planCopyPrevWeek),
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.inkMuted,
                    textStyle: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.dayName,
    required this.dayNumber,
    required this.isToday,
    required this.dishes,
    this.guests,
    required this.onTap,
  });

  final String dayName;
  final int dayNumber;
  final bool isToday;
  final List<DishSeedInfo> dishes;
  final int? guests;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final primary = Theme.of(context).colorScheme.primary;
    final isEmpty = dishes.isEmpty;
    // Empty days are shrunk and lightened relative to planned ones (avatar +
    // padding scale down together) so a week with only a few dinners planned
    // doesn't read as emptier than it is.
    final avatarSize = isEmpty ? 36.0 : 44.0;
    final verticalPadding = isEmpty ? 8.0 : 14.0;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: verticalPadding),
        decoration: isToday
            ? BoxDecoration(
                color: primary.withValues(alpha: 0.06),
              )
            : null,
        child: Row(
          crossAxisAlignment:
              isEmpty ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Container(
              width: avatarSize,
              height: avatarSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isToday ? primary : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    dayName,
                    style: TextStyle(
                      fontSize: isEmpty ? 10 : 11,
                      fontWeight: FontWeight.w500,
                      color: isToday ? Colors.white : tokens.inkMuted,
                    ),
                  ),
                  Text(
                    '$dayNumber',
                    style: TextStyle(
                      fontSize: isEmpty ? 13 : 15,
                      fontWeight: FontWeight.w500,
                      color: isToday ? Colors.white : tokens.ink,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: isEmpty
                  ? Text(
                      l.planNoDishes,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.inkMuted,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 2),
                        for (final d in dishes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              localizedSeedName(
                                storedName: d.name,
                                seedKey: d.seedKey,
                                nameModified: d.nameModified,
                                locale: locale,
                              ),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: tokens.ink,
                              ),
                            ),
                          ),
                        if (guests != null)
                          Text(
                            l.planGuests(guests!),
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
    );
  }
}

class _WeekHeader extends StatelessWidget {
  const _WeekHeader({
    required this.label,
    required this.range,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
    required this.onHistory,
  });

  final String label;
  final String range;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            onPressed: onPrev,
          ),
          Expanded(
            child: Column(
              children: [
                Text(label,
                    style: Theme.of(context).textTheme.titleSmall),
                Text(range,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.inkMuted,
                    )),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            onPressed: onNext,
          ),
          TextButton(onPressed: onToday, child: Text(l.planToday)),
          IconButton(
            icon: const Icon(Icons.history_outlined, size: 20),
            tooltip: l.historyTitle,
            onPressed: onHistory,
          ),
        ],
      ),
    );
  }
}
