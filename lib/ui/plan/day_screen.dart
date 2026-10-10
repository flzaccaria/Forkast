import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/display_name.dart';
import '../../data/repositories/plan_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../haptics.dart';
import '../theme.dart';
import 'dish_picker_screen.dart';

class DayScreen extends StatefulWidget {
  const DayScreen({
    super.key,
    required this.year,
    required this.week,
    required this.dayOfWeek,
    required this.date,
  });

  final int year;
  final int week;
  final int dayOfWeek;
  final DateTime date;

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  /// Non `final`: `didChangeDependencies` rigira a ogni cambio di dipendenza
  /// ereditata (tema, locale, household), e su un campo `late final` la seconda
  /// assegnazione solleverebbe `LateInitializationError` — un'eccezione che
  /// lascerebbe la schermata montata a metà, senza niente a schermo che lo dica.
  late PlanRepository _repo;

  String? _planDayId;
  int _guests = 4;
  bool _loading = true;
  Object? _error;
  Stream<List<PlanDishEntry>>? _dishesStream;
  String? _dishesStreamDayId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = PlanRepository(scope.database, scope.householdId);
    // Una sola volta: la cena è già stata risolta, un secondo giro
    // riscriverebbe `_guests` sopra una modifica appena fatta dall'utente.
    if (_planDayId == null) _ensureDay();
  }

  String _dayTitle() {
    final locale = Localizations.localeOf(context).toString();
    final dayName = DateFormat.EEEE(locale).format(widget.date);
    final capitalized = dayName[0].toUpperCase() + dayName.substring(1);
    return '$capitalized ${widget.date.day}';
  }

  /// Risolve (o crea) la cena. **Il try/catch non è difensivo per abitudine**:
  /// senza, un throw qui lascia `_loading` a true per sempre e la schermata
  /// resta uno spinner infinito senza via d'uscita — l'utente vede l'app
  /// bloccata e non ha nulla su cui agire, e chi guarda non sa nemmeno che
  /// c'è stato un errore. Con il catch, l'errore è a schermo e riprovabile.
  Future<void> _ensureDay() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final day = await _repo.ensurePlanDay(
        widget.year,
        widget.week,
        widget.dayOfWeek,
      );
      if (!mounted) return;
      setState(() {
        _planDayId = day.id;
        _guests = day.guests;
        _loading = false;
      });
    } catch (e, st) {
      debugPrint('DayScreen.ensurePlanDay fallita: $e\n$st');
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _editGuests() async {
    final result = await showDialog<int>(
      context: context,
      builder: (_) => _GuestsDialog(initial: _guests),
    );
    if (!mounted) return; // il dialog attraversa un gap asincrono
    if (result != null && result != _guests && _planDayId != null) {
      setState(() => _guests = result);
      await _repo.setGuests(_planDayId!, result);
    }
  }

  Future<void> _addDishes() async {
    final id = _planDayId;
    if (id == null) return;
    final current = await _repo.watchDayDishes(id).first;
    final alreadyIds = current.map((e) => e.dishId).toList();
    if (!mounted) return;

    final selected = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        builder: (_) => DishPickerScreen(alreadySelected: alreadyIds),
      ),
    );
    if (selected != null && selected.isNotEmpty) {
      await _repo.addDishes(id, selected);
    }
  }

  Widget _buildError(Object error) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l.dayLoadError,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '$error',
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.inkMuted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _ensureDay, child: Text(l.retry)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: Text(_dayTitle())),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? _buildError(error)
          : Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.people_outlined),
                  title: Text(l.dayGuests),
                  trailing: Text(
                    '$_guests',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  onTap: _editGuests,
                ),
                const Divider(height: 1),
                Expanded(child: _buildDishes()),
              ],
            ),
      floatingActionButton: _loading || error != null
          ? null
          : FloatingActionButton.extended(
              onPressed: _addDishes,
              icon: const Icon(Icons.add),
              label: Text(l.dayAddDish),
            ),
    );
  }

  /// Stream dei piatti della cena, creato **una volta sola** per `planDayId`.
  ///
  /// Crearlo dentro `build()` lo rendeva un'istanza nuova a ogni `setState`
  /// (per esempio al cambio commensali): `StreamBuilder` su uno stream diverso
  /// scarta lo snapshot precedente e torna a `hasData == false`, quindi la
  /// lista dei piatti tornava a mostrare lo spinner e rifaceva la query.
  Stream<List<PlanDishEntry>> _ensureDishesStream(String planDayId) {
    if (_dishesStream == null || _dishesStreamDayId != planDayId) {
      _dishesStreamDayId = planDayId;
      _dishesStream = _repo.watchDayDishes(planDayId);
    }
    return _dishesStream!;
  }

  Widget _buildDishes() {
    final l = AppLocalizations.of(context);
    final id = _planDayId;
    if (id == null) return const SizedBox.shrink();
    return StreamBuilder<List<PlanDishEntry>>(
      stream: _ensureDishesStream(id),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final dishes = snapshot.data!;
        if (dishes.isEmpty) {
          final tokens = Theme.of(context).extension<ForkastTokens>()!;
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                l.dayEmptyState,
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.inkMuted, fontSize: 15),
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.only(bottom: kListFabClearance),
          itemCount: dishes.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, i) {
            final d = dishes[i];
            final locale = Localizations.localeOf(context).toString();
            return ListTile(
              title: Text(localizedSeedName(
                storedName: d.dishName,
                seedKey: d.seedKey,
                nameModified: d.nameModified,
                locale: locale,
              )),
              trailing: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => _repo.removeDish(d.planDayDishId),
              ),
            );
          },
        );
      },
    );
  }
}

class _GuestsDialog extends StatefulWidget {
  const _GuestsDialog({required this.initial});

  final int initial;

  @override
  State<_GuestsDialog> createState() => _GuestsDialogState();
}

class _GuestsDialogState extends State<_GuestsDialog> {
  late int _value = widget.initial;

  /// Each stepper tap clicks (where the platform vibrates).
  void _step(int delta) {
    Haptics.selection();
    setState(() => _value += delta);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.dayGuests),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton.filledTonal(
            icon: const Icon(Icons.remove),
            onPressed: _value > 1 ? () => _step(-1) : null,
          ),
          Text('$_value',
              style: Theme.of(context).textTheme.headlineMedium),
          IconButton.filledTonal(
            icon: const Icon(Icons.add),
            onPressed: () => _step(1),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_value),
          child: Text(l.confirm),
        ),
      ],
    );
  }
}
