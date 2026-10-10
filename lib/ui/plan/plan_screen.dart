import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/dish_scope.dart';
import '../../core/display_name.dart';
import '../../core/week.dart';
import '../../data/repositories/plan_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../dishes/dish_scope_bar.dart';
import '../haptics.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import 'day_screen.dart';
import 'history_screen.dart';

/// Weeks to move for a horizontal swipe on the plan body (T4): +1 for a swipe
/// to the left (next week), −1 to the right (previous), 0 when the gesture is
/// both too short and too slow to be a swipe. A fling decides by velocity, a
/// slow drag by travel. Pure, so the thresholds are testable.
int weekSwipeDelta({required double dx, required double velocity}) {
  const minTravel = 80.0; // px
  const minVelocity = 300.0; // px/s
  final fling = velocity.abs() >= minVelocity;
  if (!fling && dx.abs() < minTravel) return 0;
  final direction = fling ? velocity : dx;
  return direction < 0 ? 1 : -1;
}

class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  late PlanRepository _repo;
  int _weekStartDay = DateTime.monday;
  StreamSubscription<int>? _weekStartDaySub;

  Stream<Map<PlanDayKey, DayOverview>>? _overviewStream;
  String? _overviewKey;
  Stream<bool>? _autoAssignedStream;
  String? _autoAssignedKey;

  DateTime _reference = DateTime.now();

  /// Spostamento orizzontale accumulato dello swipe in corso (T4).
  double _swipeDx = 0;

  /// La finestra di 7 date consecutive mostrata dalla griglia (FR-20): parte
  /// da `week_start_day` e con inizio ≠ lunedì attraversa due settimane ISO.
  /// Le date sono sempre crescenti; ogni giorno porta le sue coordinate ISO.
  List<PlanWindowDay> get _window => planWindow(_reference, _weekStartDay);

  /// Chiave di memoizzazione degli stream: identifica la finestra (la prima
  /// data determina le altre sei).
  String get _windowKey => _window.first.date.toIso8601String();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = PlanRepository(scope.database, scope.householdId);
    _convergeWindow();
    _overviewStream = null;
    _overviewKey = null;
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
      final start = (v >= 1 && v <= 7) ? v : DateTime.monday;
      if (mounted && start != _weekStartDay) {
        setState(() => _weekStartDay = start);
        _convergeWindow();
      }
    }, onError: (Object e, StackTrace st) {
      debugPrint('PlanScreen.watchWeekStartDay fallita, resto sul default: $e');
    });
  }

  @override
  void dispose() {
    _weekStartDaySub?.cancel();
    super.dispose();
  }

  /// Memoizzato per finestra: creato dentro build() veniva ricreato a ogni
  /// rebuild e la griglia lampeggiava (StreamBuilder su uno stream nuovo
  /// riparte da hasData == false).
  Stream<Map<PlanDayKey, DayOverview>> _ensureOverviewStream() {
    final key = _windowKey;
    if (_overviewKey != key) {
      _overviewKey = key;
      _overviewStream = _repo.watchWindowOverview(_window);
    }
    return _overviewStream!;
  }

  /// Memoizzato per finestra, come [_ensureOverviewStream]: il bottone
  /// "Annulla" lampeggiava con lo stream ricreato a ogni rebuild.
  Stream<bool> _ensureAutoAssignedStream() {
    final key = _windowKey;
    if (_autoAssignedKey != key) {
      _autoAssignedKey = key;
      _autoAssignedStream = _repo.watchHasAutoAssignedWindow(_window);
    }
    return _autoAssignedStream!;
  }

  /// Best-effort cleanup of duplicate week plans created by a cross-device race
  /// (see [PlanRepository.watchWeekPlan]); a no-op when there is nothing to
  /// merge. Fire-and-forget: the streams already read the canonical row, so a
  /// failure here just leaves the physical cleanup for the next open/edit.
  void _convergeWindow() {
    final weeks = <(int, int)>{for (final d in _window) (d.year, d.week)};
    for (final w in weeks) {
      unawaited(_repo.convergeWeek(w.$1, w.$2).catchError((_) {}));
    }
  }

  void _shiftWeek(int deltaWeeks) {
    _reference = _reference.add(Duration(days: 7 * deltaWeeks));
    _convergeWindow();
    setState(() {});
  }

  void _goToday() {
    _reference = DateTime.now();
    _convergeWindow();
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
    // La finestra precedente: stessa forma della visibile, 7 giorni indietro
    // (stessi weekday, allineati per indice — è ciò che copyWindow accoppia).
    final from = planWindow(
      _reference.subtract(const Duration(days: 7)),
      _weekStartDay,
    );
    final to = _window;

    if (!await _repo.hasPlannedDishesWindow(from)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.planPrevWeekEmpty)),
        );
      }
      return;
    }

    var replace = false;
    if (await _repo.hasPlannedDishesWindow(to)) {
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

    await _repo.copyWindow(from: from, to: to, replace: replace);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.planWeekCopied)),
      );
    }
  }

  /// Sorprendimi (FR-26/27) with a scope (FR-42): a one-tap sheet, the last
  /// choice remembered per device and marked. "Annulla" is unchanged.
  Future<void> _surpriseMe() async {
    final l = AppLocalizations.of(context);
    final last = await loadDishScope(kSurpriseScopePrefKey);
    if (!mounted) return;
    final scope = await showModalBottomSheet<DishScope>(
      context: context,
      builder: (_) => _SurpriseScopeSheet(selected: last),
    );
    if (scope == null || !mounted) return;
    Haptics.selection();
    unawaited(saveDishScope(kSurpriseScopePrefKey, scope));
    final result = await _repo.surpriseMeWindow(_window, scope: scope);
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
    await _repo.undoSurpriseMeWindow(_window);
  }

  Future<void> _openDay(PlanWindowDay day) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DayScreen(
          year: day.year,
          week: day.week,
          dayOfWeek: day.dayOfWeek,
          date: day.date,
        ),
      ),
    );
  }

  /// La settimana ISO che dà il NOME alla finestra: quella del suo lunedì.
  /// Una finestra contiene sempre esattamente un lunedì; con inizio = lunedì
  /// coincide con la settimana mostrata, altrimenti è la settimana ISO di 6
  /// dei 7 giorni. L'unità dati resta la settimana ISO: l'etichetta deve
  /// nominare una settimana vera, non inventarne una spostata.
  PlanWindowDay get _labelWeek =>
      _window.firstWhere((d) => d.dayOfWeek == DateTime.monday);

  /// Intervallo di date della finestra mostrata (prima → ultima), sempre
  /// coerente con le righe della griglia.
  String _rangeLabel() {
    final first = _window.first.date;
    final last = _window.last.date;
    return '${first.day} ${_shortMonthName(first)} – '
        '${last.day} ${_shortMonthName(last)}';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final window = _window;
    return Scaffold(
      appBar: forkastAppBar(context),
      body: Column(
        children: [
          _WeekHeader(
            label: l.planWeekLabel(_labelWeek.week, _labelWeek.year),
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
            // T4 reachability: a horizontal swipe on the week BODY is exactly
            // a tap on ‹/› — no new data path, the window model and the
            // memoized streams are untouched. On the body, not the screen
            // edge: edge swipes belong to iOS back navigation (and, in the
            // PWA, to Safari's own back). The arrows stay.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => _swipeDx = 0,
              onHorizontalDragUpdate: (d) => _swipeDx += d.delta.dx,
              onHorizontalDragEnd: (d) {
                final delta = weekSwipeDelta(
                  dx: _swipeDx,
                  velocity: d.primaryVelocity ?? 0,
                );
                _swipeDx = 0;
                if (delta == 0) return;
                Haptics.selection();
                _shiftWeek(delta);
              },
              child: StreamBuilder<Map<PlanDayKey, DayOverview>>(
                stream: _ensureOverviewStream(),
                builder: (context, overviewSnap) {
                  final overview = overviewSnap.data ?? const {};
                  final isEmpty =
                      overview.values.every((ov) => ov.dishCount == 0);
                  return _buildDayList(window, overview, weekEmpty: isEmpty);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDayList(
    List<PlanWindowDay> window,
    Map<PlanDayKey, DayOverview> overview, {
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
            itemCount: window.length,
            separatorBuilder: (_, __) => Divider(
              height: 0.5,
              indent: 20,
              endIndent: 20,
              color: tokens.border,
            ),
            itemBuilder: (context, i) {
              final day = window[i];
              final ov = overview[(
                year: day.year,
                week: day.week,
                dayOfWeek: day.dayOfWeek,
              )];
              final isToday = day.date.year == today.year &&
                  day.date.month == today.month &&
                  day.date.day == today.day;
              return _DayRow(
                dayName: _shortDayName(day.dayOfWeek),
                dayNumber: day.date.day,
                isToday: isToday,
                dishes: ov?.dishes ?? const [],
                guests: ov?.guests,
                onTap: () => _openDay(day),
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

/// Where Sorprendimi draws from (FR-42). Tapping an option runs it: one
/// decision, no extra confirm.
class _SurpriseScopeSheet extends StatelessWidget {
  const _SurpriseScopeSheet({required this.selected});

  final DishScope selected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    Widget option(DishScope scope, IconData icon, String detail) => ListTile(
          leading: Icon(icon),
          title: Text(dishScopeLabel(scope, l)),
          subtitle: Text(detail),
          trailing:
              scope == selected ? Icon(Icons.check, color: primary) : null,
          selected: scope == selected,
          onTap: () => Navigator.of(context).pop(scope),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(l.surpriseScopeTitle,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            option(DishScope.mine, Icons.home_outlined,
                l.surpriseScopeMineDetail),
            option(DishScope.favorites, Icons.star_outline,
                l.surpriseScopeFavoritesDetail),
            option(DishScope.all, Icons.menu_book_outlined,
                l.surpriseScopeAllDetail),
          ],
        ),
      ),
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
