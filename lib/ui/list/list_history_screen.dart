import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/qty_format.dart';
import '../../data/database.dart';
import '../../data/repositories/list_repository.dart';
import '../../core/l10n_enums.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Audit log of the global shopping list (FR-34): the shared, timestamped
/// history of what was added/removed, so the two devices can coordinate.
/// Append-only, most recent first, grouped by day. Names/quantities are
/// snapshots, so entries stay readable after an ingredient is deleted.
class ListHistoryScreen extends StatefulWidget {
  const ListHistoryScreen({super.key, required this.listId});

  final String listId;

  @override
  State<ListHistoryScreen> createState() => _ListHistoryScreenState();
}

class _ListHistoryScreenState extends State<ListHistoryScreen> {
  late ListRepository _repo;
  late Stream<List<ListEvent>> _stream;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = ListRepository(scope.database, scope.householdId);
    _stream = _repo.watchEvents(widget.listId);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Scaffold(
      appBar: AppBar(title: Text(l.listHistoryTitle)),
      body: StreamBuilder<List<ListEvent>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final events = snapshot.data!;
          if (events.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.visibility_outlined,
                        size: 48, color: tokens.inkMuted),
                    const SizedBox(height: 12),
                    Text(
                      l.listHistoryEmpty,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: tokens.inkMuted, fontSize: 15),
                    ),
                  ],
                ),
              ),
            );
          }
          return _buildGroupedList(context, events);
        },
      ),
    );
  }

  Widget _buildGroupedList(BuildContext context, List<ListEvent> events) {
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final dayFmt = DateFormat.yMMMMEEEEd(locale);

    // Events already come newest-first; split into day sections on local dates.
    final widgets = <Widget>[];
    String? currentDay;
    for (final e in events) {
      final local = e.createdAt.toLocal();
      final dayKey = DateFormat('yyyy-MM-dd').format(local);
      if (dayKey != currentDay) {
        currentDay = dayKey;
        widgets.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(
            dayFmt.format(local),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ));
      }
      widgets.add(_EventTile(event: e, locale: locale, tokens: tokens));
    }
    return ListView(children: widgets);
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.locale,
    required this.tokens,
  });

  final ListEvent event;
  final String locale;
  final ForkastTokens tokens;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final removed = event.action == 'removed';
    final icon = removed ? Icons.remove_circle_outline : Icons.add_circle_outline;
    final color = removed ? tokens.inkMuted : Theme.of(context).colorScheme.primary;
    final actionLabel = removed ? l.listHistoryRemoved : l.listHistoryAdded;
    final time = DateFormat.Hm(locale).format(event.createdAt.toLocal());
    final qty = event.qty;
    final qtyLabel = qty != null
        ? ' · ${formatQty(qty, locale: locale)} '
                  '${localizedUnitSymbol(event.unit, l)}'
              .trimRight()
        : '';

    return ListTile(
      dense: true,
      leading: Icon(icon, color: color),
      title: Text(event.name,
          style: TextStyle(fontSize: 15, color: tokens.ink)),
      subtitle: Text('$actionLabel$qtyLabel · $time',
          style: TextStyle(fontSize: 12, color: tokens.inkMuted)),
    );
  }
}
