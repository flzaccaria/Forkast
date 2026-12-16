import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/diacritics.dart';
import '../../core/display_name.dart';
import '../../core/list_view.dart';
import '../../core/qty_format.dart';
import '../../core/screen_wakelock.dart';
import '../../core/seed_name_resolver.dart';
import '../../data/database.dart';
import '../../data/repositories/ingredient_repository.dart';
import '../../data/repositories/list_repository.dart';
import '../../core/l10n_enums.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../haptics.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import '../widgets/ingredient_picker.dart';
import '../widgets/qty_field.dart';
import '../widgets/reparto_header.dart';
import 'list_history_screen.dart';

String _resolvedName(GeneratedItemView item, String locale) {
  return SeedNameResolver.instance.resolve(
    storedName: item.name,
    seedKey: item.seedKey,
    nameModified: item.nameModified,
    locale: locale,
  );
}

/// The shopping list is a single global list per household (FR-10 v0.7.1),
/// aggregating every future planned dinner. No week navigation: past dinners
/// drop out on their own as the horizon advances.
class ListScreen extends StatefulWidget {
  const ListScreen({super.key, required this.isCurrentTab, this.wakeLock});

  /// Whether Lista is the tab on screen, told by `AppShell` (FR-45): the
  /// `IndexedStack` keeps a hidden tab alive and tells it nothing, so this is
  /// the only way to know — the same channel `DishesScreen` uses (FR-38.6).
  /// Required on purpose: a default would let a refactor of the shell back to
  /// a `const` list silently hold the screen awake from every tab.
  final bool isCurrentTab;

  /// Injected by widget tests; null = the platform wake lock.
  final ScreenWakeLock? wakeLock;

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> with WidgetsBindingObserver {
  late ListRepository _repo;
  bool _generating = false;

  /// FR-45 — the screen stays awake while shopping. Held only while this tab
  /// is on screen AND the app is in the foreground (policy in
  /// `shouldHoldScreenAwake`, pure + tested); released on tab switch, on
  /// background and in `dispose`. The OS may drop the lock in background on
  /// its own: the resume transition re-acquires it. No setting, no UI.
  late final ScreenWakeLock _wakeLock =
      widget.wakeLock ?? ScreenWakeLock.platform;
  AppLifecycleState? _lifecycle;
  bool _holdingWakeLock = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    _syncWakeLock();
  }

  @override
  void didUpdateWidget(ListScreen old) {
    super.didUpdateWidget(old);
    if (old.isCurrentTab != widget.isCurrentTab) _syncWakeLock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    _syncWakeLock();
  }

  void _syncWakeLock() {
    final hold = shouldHoldScreenAwake(
      isCurrentTab: widget.isCurrentTab,
      lifecycle: _lifecycle,
    );
    if (hold == _holdingWakeLock) return;
    _holdingWakeLock = hold;
    unawaited(hold ? _wakeLock.enable() : _wakeLock.disable());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_holdingWakeLock) {
      _holdingWakeLock = false;
      unawaited(_wakeLock.disable());
    }
    super.dispose();
  }

  /// Creato una volta sola, NON dentro `build()`: `_generate()` fa due
  /// `setState` (spinner on/off) e ognuno rigenerava lo stream. `StreamBuilder`
  /// su uno stream nuovo scarta lo snapshot precedente, quindi a ogni
  /// rigenerazione la spesa spariva e tornava lo spinner — proprio mentre il
  /// worker SQLite è occupato a rigenerare, cioè quando l'attesa è più lunga.
  late Stream<ShoppingList?> _listStream;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = ListRepository(scope.database, scope.householdId);
    _listStream = _repo.watchList();
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    try {
      await _repo.generate();
    } catch (e, st) {
      // Senza questo catch un errore qui era un'eccezione asincrona non
      // gestita e, al primo avvio (lista ancora inesistente), la schermata
      // restava sullo spinner per sempre — la stessa classe di guasto muto
      // di DayScreen._ensureDay. L'errore va a schermo, con riprova.
      debugPrint('ListScreen._generate fallita: $e\n$st');
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${l.listGenerateError}: $e'),
          action: SnackBarAction(label: l.retry, onPressed: _generate),
        ));
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  void _scheduleGenerate() {
    if (_generating) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_generating) _generate();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: forkastAppBar(context),
      body: StreamBuilder<ShoppingList?>(
        stream: _listStream,
        builder: (context, listSnap) {
          if (!listSnap.hasData && listSnap.connectionState != ConnectionState.active) {
            return const Center(child: CircularProgressIndicator());
          }
          final list = listSnap.data;
          if (list == null) {
            // First open: create + generate the global list, then it streams in.
            _scheduleGenerate();
            return const Center(child: CircularProgressIndicator());
          }
          return _ListContent(
            repo: _repo,
            list: list,
            generating: _generating,
            onRegenerate: _generate,
          );
        },
      ),
    );
  }
}

class _ListContent extends StatefulWidget {
  const _ListContent({
    required this.repo,
    required this.list,
    required this.generating,
    required this.onRegenerate,
  });

  final ListRepository repo;
  final ShoppingList list;
  final bool generating;
  final VoidCallback onRegenerate;

  @override
  State<_ListContent> createState() => _ListContentState();
}

class _ListContentState extends State<_ListContent> {
  StreamSubscription<String>? _planHashSub;
  StreamSubscription<bool>? _duplicatesSub;
  Timer? _midnightTimer;
  late Stream<List<GeneratedItemView>> _generatedStream;

  /// FR-32/33: view-only "hide checked" funnel. Default hidden; per-device
  /// (shared_preferences), not synced. Does not touch `list_check`.
  bool _showChecked = false;
  SharedPreferences? _prefs;

  @override
  void initState() {
    super.initState();
    _generatedStream = widget.repo.watchGeneratedItems(widget.list.id);
    _subscribePlanHash();
    _subscribeDuplicates();
    _scheduleMidnightCheck();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _showChecked = prefs.getBool(kShowCheckedPrefKey) ?? false;
      });
    });
  }

  void _toggleShowChecked() {
    setState(() => _showChecked = !_showChecked);
    _prefs?.setBool(kShowCheckedPrefKey, _showChecked);
  }

  void _openHistory() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ListHistoryScreen(listId: widget.list.id),
    ));
  }

  @override
  void didUpdateWidget(_ListContent old) {
    super.didUpdateWidget(old);
    if (old.list.id != widget.list.id) {
      _generatedStream = widget.repo.watchGeneratedItems(widget.list.id);
      _planHashSub?.cancel();
      _subscribePlanHash();
      _duplicatesSub?.cancel();
      _subscribeDuplicates();
    }
    // After regeneration completes, re-check in case the plan changed
    // while regeneration was in progress.
    if (old.generating && !widget.generating) {
      _autoRegenIfNeeded();
      _repairDuplicatesIfNeeded();
    }
  }

  void _subscribePlanHash() {
    // L'hash emesso dallo stream È il fingerprint corrente (stesso insieme di
    // righe di currentPlanHash, esclusioni comprese): si confronta quello.
    // Prima veniva scartato e _autoRegenIfNeeded ricalcolava tutto da capo —
    // l'intera pipeline di gather girava DUE volte per ogni notifica, proprio
    // nei momenti in cui il worker SQLite è già sotto carico.
    _planHashSub = widget.repo
        .watchPlanHash(listId: widget.list.id)
        .listen((hash) => _autoRegenIfNeeded(emittedHash: hash));
  }

  /// Una lista con due righe per lo stesso ingrediente arriva solo dal sync
  /// (vedi [ListRepository.watchHasDuplicateGeneratedRows]) e ha l'impronta
  /// "giusta": il confronto dell'impronta non la vedrebbe mai. Si rigenera,
  /// in silenzio come ogni rigenerazione (FR-21).
  void _subscribeDuplicates() {
    _duplicatesSub = widget.repo
        .watchHasDuplicateGeneratedRows(widget.list.id)
        .listen((hasDuplicates) {
      if (hasDuplicates && mounted && !widget.generating) {
        widget.onRegenerate();
      }
    });
  }

  /// Riletta fresca a fine rigenerazione: doppioni arrivati dal sync MENTRE
  /// si rigenerava sono stati ignorati dal listener qui sopra, e lo stream
  /// non li riannuncerebbe più. Una lista appena rigenerata non ne ha, quindi
  /// non c'è ciclo.
  Future<void> _repairDuplicatesIfNeeded() async {
    final hasDuplicates = await widget.repo
        .watchHasDuplicateGeneratedRows(widget.list.id)
        .first;
    if (hasDuplicates && mounted && !widget.generating) {
      widget.onRegenerate();
    }
  }

  /// The horizon depends on the wall clock: at the next local midnight a
  /// dinner may drop out of the list even though no table changed, so we
  /// re-check the fingerprint then (and reschedule) — FR-10/FR-21 v0.7.1.
  void _scheduleMidnightCheck() {
    final now = DateTime.now();
    final nextMidnight =
        DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final delay = nextMidnight.difference(now) + const Duration(seconds: 1);
    _midnightTimer = Timer(delay, () {
      _autoRegenIfNeeded();
      if (mounted) _scheduleMidnightCheck();
    });
  }

  /// [emittedHash]: fingerprint già calcolato dallo stream reattivo — evita di
  /// rifare il gather. I chiamanti senza stream (timer di mezzanotte,
  /// didUpdateWidget) lo omettono e si ricalcola, perché lì l'orizzonte può
  /// essere cambiato senza alcuna notifica di tabella.
  Future<void> _autoRegenIfNeeded({String? emittedHash}) async {
    if (widget.generating) return;
    final current = emittedHash ??
        await widget.repo.currentPlanHash(listId: widget.list.id);
    if (!mounted) return;
    if (current != widget.list.planHash) {
      widget.onRegenerate();
    }
  }

  @override
  void dispose() {
    _planHashSub?.cancel();
    _duplicatesSub?.cancel();
    _midnightTimer?.cancel();
    super.dispose();
  }

  Future<void> _addManual() async {
    final scope = AppScope.of(context);
    final ingredientRepo =
        IngredientRepository(scope.database, scope.householdId);
    final catalog = await ingredientRepo.watchAll().first;
    if (!mounted) return;

    // FR-13: manual adds are chosen from the catalog (reuses the dish
    // editor's autocomplete primitive). A brand-new ingredient is created
    // deliberately, with an anti-duplicate warning, inside the picker.
    final ingredient = await showIngredientPicker(
      context,
      ingredients: catalog,
      repo: ingredientRepo,
    );
    if (ingredient == null || !mounted) return;

    double? qty;
    if (!ingredient.isQb) {
      qty = await _askQty(ingredient);
      if (qty == null) return; // cancelled
    }

    // Referencing an ingredient_id folds the item into the aggregation, so it
    // inherits the reparto/unit and sums with any existing row (FR-12/FR-22).
    await widget.repo.addManualItem(
      widget.list.id,
      name: ingredient.name,
      qty: qty,
      unit: ingredient.unit,
      ingredientId: ingredient.id,
    );
    widget.onRegenerate();
  }

  Future<double?> _askQty(Ingredient ingredient) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final controller = TextEditingController();
    return showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.listQtyDialogTitle(
            ingredientDisplayName(ingredient, locale))),
        content: QtyField(
          controller: controller,
          autofocus: true,
          suffixText: localizedUnitSymbol(ingredient.unit, l),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(controller.text.replaceAll(',', '.'));
              if (v == null || v <= 0) return;
              Navigator.of(ctx).pop(v);
            },
            child: Text(l.listManualAdd),
          ),
        ],
      ),
    );
  }

  /// FR-44: checking is the list's most frequent gesture, so the whole row
  /// toggles it (the checkbox stays as the visible state and does the same).
  /// With hide-checked on — the default, FR-32 — a checked row *vanishes*, so
  /// the undo SnackBar is load-bearing, not polish: an accidental tap at the
  /// supermarket must be reversible in one tap. With "show checked" the row
  /// stays visible, struck through and un-checkable, so no SnackBar.
  Future<void> _setGeneratedChecked(GeneratedItemView item, bool value) async {
    Haptics.selection();
    await widget.repo
        .setIngredientChecked(widget.list.id, item.ingredientId, value);
    if (!mounted || !value || _showChecked) return;
    final locale = Localizations.localeOf(context).toString();
    _showUndoCheck(
      name: _resolvedName(item, locale),
      undo: () => widget.repo
          .setIngredientChecked(widget.list.id, item.ingredientId, false),
    );
  }

  Future<void> _setManualChecked(ManualItemView item, bool value) async {
    Haptics.selection();
    await widget.repo.setManualChecked(widget.list.id, item.id, value);
    if (!mounted || !value || _showChecked) return;
    _showUndoCheck(
      name: item.name,
      undo: () => widget.repo.setManualChecked(widget.list.id, item.id, false),
    );
  }

  void _showUndoCheck({
    required String name,
    required Future<void> Function() undo,
  }) {
    final l = AppLocalizations.of(context);
    // Always the LATEST check: at the supermarket taps come in bursts, and a
    // queue would show the undo of the first item while you are on the fifth.
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(l.listCheckedSnack(name)),
        action: SnackBarAction(
          label: l.listUndoCheck,
          onPressed: () {
            Haptics.selection();
            undo();
          },
        ),
      ));
  }

  Future<void> _editGenerated(GeneratedItemView item) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => _GeneratedRowActions(
        item: item,
        onEditQty: (qty) =>
            widget.repo.setOverrideQty(widget.list.id, item.ingredientId, qty),
        onRemove: () =>
            widget.repo.removeGeneratedRow(widget.list.id, item.ingredientId),
        onRestore: () => widget.repo
            .restoreGeneratedRow(widget.list.id, item.ingredientId),
        onExcludeRecurring: item.isRecurring
            ? () async {
                await widget.repo
                    .excludeRecurring(widget.list.id, item.ingredientId);
                widget.onRegenerate();
              }
            : null,
      ),
    );
  }

  Future<void> _resetChecks() async {
    final l = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.listResetChecks),
        content: Text(l.listResetConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.confirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      Haptics.destructive();
      await widget.repo.resetChecks(widget.list.id);
      if (mounted) {
        // FR-29/31: il reset cancella anche le esclusioni ricorrenti, quindi
        // gli ingredienti esclusi devono RIENTRARE in lista — serve una
        // rigenerazione. Lo stream sull'hash la innescherebbe comunque, ma
        // qui è l'azione diretta dell'utente: si rigenera subito, non "poi".
        widget.onRegenerate();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.listResetDone)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    icon: Icon(_showChecked
                        ? Icons.filter_alt_off_outlined
                        : Icons.filter_alt_outlined),
                    tooltip: _showChecked
                        ? l.listHideChecked
                        : l.listShowChecked,
                    onPressed: _toggleShowChecked,
                  ),
                  IconButton(
                    icon: const Icon(Icons.visibility_outlined),
                    tooltip: l.listHistoryTitle,
                    onPressed: _openHistory,
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert),
                    onSelected: (v) {
                      if (v == 'reset') _resetChecks();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'reset',
                        child: Text(l.listResetChecks),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          _GeneratedSection(
            stream: _generatedStream,
            onCheck: _setGeneratedChecked,
            onEditRow: _editGenerated,
            showChecked: _showChecked,
          ),
          _ManualSection(
            repo: widget.repo,
            listId: widget.list.id,
            onCheck: _setManualChecked,
            showChecked: _showChecked,
          ),
          const SliverToBoxAdapter(
              child: SizedBox(height: kListFabClearance)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addManual,
        icon: const Icon(Icons.add),
        label: Text(l.listManualTitle),
      ),
    );
  }
}

class _GeneratedSection extends StatelessWidget {
  const _GeneratedSection({
    required this.stream,
    required this.onCheck,
    required this.onEditRow,
    required this.showChecked,
  });

  final Stream<List<GeneratedItemView>> stream;
  final void Function(GeneratedItemView item, bool checked) onCheck;
  final ValueChanged<GeneratedItemView> onEditRow;
  final bool showChecked;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return StreamBuilder<List<GeneratedItemView>>(
      stream: stream,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const SliverToBoxAdapter(
            child: Center(child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            )),
          );
        }
        final items = snapshot.data!;
        if (items.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                l.listGeneratedEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.inkMuted),
              ),
            ),
          );
        }
        final locale = Localizations.localeOf(context).toString();
        // FR-32/33: hide checked rows so the list shortens as you shop;
        // grouping runs on the filtered set, so fully-checked departments
        // lose their header naturally.
        final visible = applyCheckedFilter(
          items,
          showChecked: showChecked,
          isChecked: (x) => x.checked,
        );
        final entries = groupByReparto<GeneratedItemView>(
          items: visible,
          categoryOf: (x) => x.category,
          nameOf: (x) => normalizeForSearch(_resolvedName(x, locale)),
        );
        return SliverList.builder(
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final entry = entries[i];
            if (entry is RepartoHeaderEntry<GeneratedItemView>) {
              return RepartoDepartmentHeader(dbKey: entry.dbKey);
            }
            final item = (entry as RepartoItemEntry<GeneratedItemView>).item;
            return _GeneratedRow(
              item: item,
              onCheck: (v) => onCheck(item, v),
              onEdit: () => onEditRow(item),
            );
          },
        );
      },
    );
  }
}

/// Minimum height of a list row (FR-44): supermarket conditions — motion,
/// gloves, divided attention — deserve more than the 48 px guideline.
const kListRowMinHeight = 56.0;

class _GeneratedRow extends StatelessWidget {
  const _GeneratedRow({
    required this.item,
    required this.onCheck,
    required this.onEdit,
  });

  final GeneratedItemView item;
  final ValueChanged<bool> onCheck;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final checked = item.checked;
    final removed = item.removed;
    final dimmed = checked || removed;
    final nameColor = dimmed ? tokens.inkMuted : tokens.ink;
    final nameDecoration =
        checked ? TextDecoration.lineThrough : TextDecoration.none;

    // FR-44: tap = check, the whole row; editing (quantity, remove, exclude,
    // restore) is behind a deliberate long-press, never by accident. A
    // removed row cannot be checked, so its tap falls back to the sheet —
    // that is where "restore" lives. The InkWell is the ripple (T3).
    return InkWell(
      onTap: removed ? onEdit : () => onCheck(!checked),
      onLongPress: onEdit,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kListRowMinHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Checkbox(
                value: checked,
                onChanged: removed ? null : (v) => onCheck(v ?? false),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _resolvedName(item, locale),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: nameColor,
                        decoration: nameDecoration,
                      ),
                    ),
                    if (item.isRecurring && !removed && !item.hasOverride)
                      Text(l.listRecurringLabel,
                          style: TextStyle(
                              fontSize: 12, color: tokens.inkMuted)),
                    if (item.hasOverride && !removed)
                      Text(l.listModified,
                          style: TextStyle(
                              fontSize: 12, color: tokens.inkMuted)),
                    if (removed)
                      Text(l.listRemoved,
                          style: TextStyle(
                              fontSize: 12, color: tokens.inkMuted)),
                  ],
                ),
              ),
              _QtyLabel(item: item, dimmed: dimmed),
            ],
          ),
        ),
      ),
    );
  }
}

class _QtyLabel extends StatelessWidget {
  const _QtyLabel({required this.item, required this.dimmed});

  final GeneratedItemView item;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    if (item.isQb) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: tokens.border.withValues(alpha: dimmed ? 0.3 : 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          l.qb,
          style: TextStyle(
            fontSize: 13,
            color: dimmed
                ? tokens.inkMuted.withValues(alpha: 0.5)
                : tokens.inkMuted,
          ),
        ),
      );
    }
    final qty = item.displayQty;
    if (qty == null) return const SizedBox.shrink();
    return Text(
      '${formatQty(qty, locale: locale)} '
      '${localizedUnitSymbol(item.unit, l)}',
      style: TextStyle(
        fontSize: 13,
        color: dimmed ? tokens.inkMuted.withValues(alpha: 0.5) : tokens.inkMuted,
        decoration: item.checked ? TextDecoration.lineThrough : null,
      ),
    );
  }
}

class _ManualSection extends StatefulWidget {
  const _ManualSection({
    required this.repo,
    required this.listId,
    required this.onCheck,
    required this.showChecked,
  });

  final ListRepository repo;
  final String listId;
  final void Function(ManualItemView item, bool checked) onCheck;
  final bool showChecked;

  @override
  State<_ManualSection> createState() => _ManualSectionState();
}

class _ManualSectionState extends State<_ManualSection> {
  // Stream creato una volta per listId, NON dentro build(): il genitore fa
  // setState a ogni toggle spinner/imbuto, e uno stream nuovo a ogni rebuild
  // faceva ripartire lo StreamBuilder da hasData == false (la classe di
  // difetto documentata in CLAUDE.md, "Streams belong in didChangeDependencies").
  late Stream<List<ManualItemView>> _stream =
      widget.repo.watchManualItems(widget.listId);

  @override
  void didUpdateWidget(_ManualSection old) {
    super.didUpdateWidget(old);
    if (old.listId != widget.listId) {
      _stream = widget.repo.watchManualItems(widget.listId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final showChecked = widget.showChecked;
    final repo = widget.repo;
    final listId = widget.listId;
    final onCheck = widget.onCheck;
    return StreamBuilder<List<ManualItemView>>(
      stream: _stream,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return const SliverToBoxAdapter();
        }
        // FR-32/33: hide checked manual items too.
        final items = applyCheckedFilter(
          snapshot.data!,
          showChecked: showChecked,
          isChecked: (x) => x.checked,
        );
        if (items.isEmpty) {
          return const SliverToBoxAdapter();
        }
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
                color: tokens.surfacePage,
                child: Row(
                  children: [
                    Text(
                      l.listManualAdds,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.8,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        l.listManualBadge,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverList.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => Divider(
                height: 0.5,
                indent: 20,
                endIndent: 20,
                color: tokens.border,
              ),
              itemBuilder: (context, i) {
                final item = items[i];
                final checked = item.checked;
                // FR-44, same gesture as the generated rows: tap = check.
                // The ✕ keeps removing; there is no edit sheet here.
                return InkWell(
                  onTap: () => onCheck(item, !checked),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(minHeight: kListRowMinHeight),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      child: Row(
                        children: [
                          Checkbox(
                            value: checked,
                            onChanged: (v) => onCheck(item, v ?? false),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.5),
                              shape: BoxShape.circle,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              item.name,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                color: checked ? tokens.inkMuted : tokens.ink,
                                decoration: checked
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                          if (item.qty != null)
                            Text(
                              '${formatQty(item.qty!, locale: locale)} '
                                      '${localizedUnitSymbol(item.unit, AppLocalizations.of(context))}'
                                  .trim(),
                              style: TextStyle(
                                fontSize: 13,
                                color: checked
                                    ? tokens.inkMuted.withValues(alpha: 0.5)
                                    : tokens.inkMuted,
                                decoration: checked
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          IconButton(
                            icon: Icon(Icons.close,
                                size: 18, color: tokens.inkMuted),
                            onPressed: () =>
                                repo.removeManualItem(listId, item.id),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _GeneratedRowActions extends StatelessWidget {
  const _GeneratedRowActions({
    required this.item,
    required this.onEditQty,
    required this.onRemove,
    required this.onRestore,
    this.onExcludeRecurring,
  });

  final GeneratedItemView item;
  final ValueChanged<double> onEditQty;
  final VoidCallback onRemove;
  final VoidCallback onRestore;
  final VoidCallback? onExcludeRecurring;

  Future<void> _editQty(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final controller = TextEditingController(
      text: item.displayQty != null ? formatQty(item.displayQty!, locale: locale) : '',
    );
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.listQtyDialogTitle(_resolvedName(item, locale))),
        content: QtyField(
          controller: controller,
          autofocus: true,
          suffixText: localizedUnitSymbol(item.unit, l),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(
                  controller.text.replaceAll(',', '.'));
              Navigator.of(ctx).pop(v);
            },
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (value != null && value >= 0 && context.mounted) {
      onEditQty(value);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!item.isQb && !item.removed)
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(l.listEditQty),
              onTap: () => _editQty(context),
            ),
          if (!item.removed)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(l.listRemoveFromList),
              onTap: () {
                onRemove();
                Navigator.of(context).pop();
              },
            ),
          if (item.hasOverride)
            ListTile(
              leading: const Icon(Icons.restart_alt_outlined),
              title: Text(l.listRestoreCalculated),
              onTap: () {
                onRestore();
                Navigator.of(context).pop();
              },
            ),
          if (onExcludeRecurring != null)
            ListTile(
              leading: const Icon(Icons.block_outlined),
              title: Text(l.listExcludeFromList),
              onTap: () {
                onExcludeRecurring!();
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}
