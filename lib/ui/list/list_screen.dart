import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/diacritics.dart';
import '../../core/display_name.dart';
import '../../core/list_view.dart';
import '../../core/qty_format.dart';
import '../../core/seed_name_resolver.dart';
import '../../data/database.dart';
import '../../data/repositories/ingredient_repository.dart';
import '../../data/repositories/list_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import '../widgets/ingredient_picker.dart';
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
  const ListScreen({super.key});

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  late ListRepository _repo;
  bool _generating = false;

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
    }
    // After regeneration completes, re-check in case the plan changed
    // while regeneration was in progress.
    if (old.generating && !widget.generating) {
      _autoRegenIfNeeded();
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
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(suffixText: ingredient.unit),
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
            listId: widget.list.id,
            repo: widget.repo,
            onTapRow: _editGenerated,
            showChecked: _showChecked,
          ),
          _ManualSection(
            repo: widget.repo,
            listId: widget.list.id,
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
    required this.listId,
    required this.repo,
    required this.onTapRow,
    required this.showChecked,
  });

  final Stream<List<GeneratedItemView>> stream;
  final String listId;
  final ListRepository repo;
  final ValueChanged<GeneratedItemView> onTapRow;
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
              onCheck: (v) => repo.setIngredientChecked(
                  listId, item.ingredientId, v),
              onTap: () => onTapRow(item),
            );
          },
        );
      },
    );
  }
}

class _GeneratedRow extends StatelessWidget {
  const _GeneratedRow({
    required this.item,
    required this.onCheck,
    required this.onTap,
  });

  final GeneratedItemView item;
  final ValueChanged<bool> onCheck;
  final VoidCallback onTap;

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

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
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
      '${formatQty(qty, locale: locale)} ${item.unit}',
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
    required this.showChecked,
  });

  final ListRepository repo;
  final String listId;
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
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  child: Row(
                    children: [
                      Checkbox(
                        value: checked,
                        onChanged: (v) => repo.setManualChecked(
                            listId, item.id, v ?? false),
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
                          '${formatQty(item.qty!, locale: locale)} ${item.unit ?? ''}'.trim(),
                          style: TextStyle(
                            fontSize: 13,
                            color: checked
                                ? tokens.inkMuted.withValues(alpha: 0.5)
                                : tokens.inkMuted,
                            decoration:
                                checked ? TextDecoration.lineThrough : null,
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
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(suffixText: item.unit),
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
