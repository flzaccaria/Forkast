import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/dish_enums.dart';
import '../../core/diacritics.dart';
import '../../core/dish_filter.dart';
import '../../core/display_name.dart';
import '../../core/l10n_enums.dart';
import '../../core/last_planned.dart';
import '../../core/recipe_source.dart';
import '../../core/what_can_i_make.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/ingredient_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/forkast_app_bar.dart';
import '../widgets/group_tag_chip.dart';
import '../widgets/ingredient_picker.dart';
import 'confirm_delete_dish.dart';
import 'dish_editor_screen.dart';

class DishesScreen extends StatefulWidget {
  const DishesScreen({super.key, required this.isCurrentTab});

  /// Whether Piatti is the tab on screen. The tabs live in an `IndexedStack`
  /// (`app_shell`) that keeps a hidden tab fully alive — no ticker, focus or
  /// visibility signal reaches it — so this flag is the only way the screen
  /// learns it was left. "Cosa posso fare?" ends there (FR-38.6). Required on
  /// purpose: a default would let a refactor of the shell drop it silently.
  final bool isCurrentTab;

  @override
  State<DishesScreen> createState() => _DishesScreenState();
}

class _DishesScreenState extends State<DishesScreen> {
  late DishRepository _repo;
  late TagRepository _tagRepo;
  late IngredientRepository _ingredientRepo;
  late Stream<List<DishWithLastPlanned>> _stream;
  final _searchController = TextEditingController();
  String _query = '';
  DishFilterState _filter = const DishFilterState();
  String? _householdId;

  // "Cosa posso fare?" (FR-38). Tutto stato di UI effimero (FR-38.6): mai
  // persistito, mai sincronizzato, perso all'uscita dalla modalità — e il
  // cambio tab È un'uscita. Non è una dispensa: la gestione dispensa resta
  // fuori ambito, e salvare "cosa ho in casa" sarebbe il primo passo per
  // diventarlo.
  bool _whatCanIMake = false;
  final _have = <String>{}; // id ingredienti scelti, nell'ordine di aggiunta
  CoverageIndex? _coverageIndex;
  Map<String, Ingredient>? _ingredientsById;
  StreamSubscription<CoverageIndex>? _coverageSub;
  StreamSubscription<List<Ingredient>>? _ingredientsSub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _repo = DishRepository(scope.database, scope.householdId);
    _tagRepo = TagRepository(scope.database, scope.householdId);
    _ingredientRepo = IngredientRepository(scope.database, scope.householdId);
    // Household cambiato (pairing): selezione e indice appartengono al
    // catalogo di quello vecchio. Qui niente setState: il build segue comunque.
    if (_householdId != null && _householdId != scope.householdId) {
      _resetWhatCanIMake();
    }
    _householdId = scope.householdId;
    _refreshStream();
  }

  @override
  void didUpdateWidget(DishesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cambio tab = fine del lavoro con la selezione (FR-38.6, deciso col PO
    // il 28/09/2026): si esce dalla modalità, e l'indice smette di
    // riqueryare su una tab nascosta. Aprire un piatto o le Impostazioni NON
    // è un cambio tab (sono route sopra la shell): lì la selezione resta.
    // Niente setState: dopo didUpdateWidget il build segue comunque.
    if (oldWidget.isCurrentTab && !widget.isCurrentTab && _whatCanIMake) {
      _resetWhatCanIMake();
    }
  }

  /// Lo stream si crea UNA VOLTA, senza query: la ricerca filtra in memoria.
  ///
  /// Ricrearlo a ogni tasto (com'era) rifà tre query su tutto il catalogo —
  /// piatti, tag, ultima pianificazione — e con le ~2.800 ricette del batch
  /// FR-36 il risultato nuovo non arrivava più entro tempi utili: la lista
  /// restava sul contenuto precedente mentre l'intestazione mostrava già il
  /// conteggio nuovo, e sembrava che la ricerca non filtrasse affatto.
  ///
  /// Filtrare in memoria è anche ciò che la schermata Ingredienti fa da sempre
  /// (ed è il motivo per cui la SUA ricerca non ha mai avuto il problema), è
  /// istantaneo su qualche migliaio di righe, e in più rende la ricerca
  /// insensibile agli accenti come richiede FR-23 — cosa che il `LIKE` di
  /// SQLite non faceva.
  void _refreshStream() {
    _stream = _repo.watchAllWithTagsAndLastPlanned();
  }

  /// I filtri del catalogo (FR-15/25/35), condivisi tra la lista normale e
  /// "Cosa posso fare?", che li applica in AND alla copertura (FR-38.5).
  bool _matchesFilter(DishWithLastPlanned d) => _filter.matches(
        tagIds: d.tags.map((t) => t.id),
        difficulty: d.dish.difficulty,
        timeEstimate: d.dish.timeEstimate,
        lastPlannedDate: d.lastPlannedDate,
        recipeSource: d.dish.recipeSource,
      );

  List<DishWithLastPlanned> _applyFilterAndSort(
      List<DishWithLastPlanned> items) {
    final needle =
        _query.trim().isEmpty ? null : normalizeForSearch(_query.trim());
    var result = items
        .where((d) =>
            (needle == null ||
                normalizeForSearch(d.dish.name).contains(needle)) &&
            _matchesFilter(d))
        .toList();
    if (_filter.sort == DishSort.leastRecent) {
      result = [...result]..sort((a, b) {
        final aw = a.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        final bw = b.lastPlannedDate?.millisecondsSinceEpoch ?? 0;
        return aw.compareTo(bw);
      });
    }
    return result;
  }

  void _resetFilters() {
    setState(() => _filter = const DishFilterState());
  }

  Future<void> _openFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DishFilterSheet(
        tagRepo: _tagRepo,
        dishRepo: _repo,
        initial: _filter,
        // In "Cosa posso fare?" l'ordine è la copertura (FR-38.4): un
        // "ordina per" lì non farebbe nulla, quindi non si mostra.
        showSort: !_whatCanIMake,
        onApply: (f) => setState(() => _filter = f),
      ),
    );
  }

  /// Entra in "Cosa posso fare?". Indice e nomi degli ingredienti si leggono
  /// SOLO adesso, mai all'avvio: la tab Piatti è montata in ritardo apposta
  /// (`app_shell`), e il join su ~27.6k righe di `dish_ingredient` non deve
  /// vanificarlo. Entrambi gli stream si sottoscrivono qui, una volta: un
  /// cambio di selezione non rifà query, riordina in memoria.
  void _openWhatCanIMake() {
    setState(() {
      _whatCanIMake = true;
      _subscribeCoverage();
      _ingredientsSub?.cancel();
      _ingredientsSub = _ingredientRepo.watchAll().listen((ingredients) {
        if (!mounted) return;
        setState(() {
          final byId = {for (final i in ingredients) i.id: i};
          _ingredientsById = byId;
          // Un ingrediente eliminato o fuso (magari dall'altro device) esce
          // anche dalla selezione.
          _have.removeWhere((id) => !byId.containsKey(id));
        });
      });
    });
    _addHaveIngredients(); // la selezione è vuota: dritti al picker
  }

  void _subscribeCoverage() {
    _coverageSub?.cancel();
    _coverageSub = _repo.watchCoverageIndex().listen((index) {
      if (mounted) setState(() => _coverageIndex = index);
    });
  }

  /// Esce dalla modalità e dimentica la selezione (FR-38.6).
  void _closeWhatCanIMake() => setState(_resetWhatCanIMake);

  void _resetWhatCanIMake() {
    _coverageSub?.cancel();
    _ingredientsSub?.cancel();
    _coverageSub = null;
    _ingredientsSub = null;
    _coverageIndex = null;
    _ingredientsById = null;
    _have.clear();
    _whatCanIMake = false;
  }

  /// Picker condiviso in selezione multipla, senza "crea nuovo": si può
  /// avere solo ciò che il catalogo conosce (FR-38.1). Chi è già scelto non
  /// si ripropone, come nell'editor piatto.
  Future<void> _addHaveIngredients() async {
    final catalog = await _ingredientRepo.watchAll().first;
    if (!mounted || !_whatCanIMake) return;
    final picked = await showIngredientMultiPicker(
      context,
      ingredients: [
        for (final i in catalog)
          if (!_have.contains(i.id)) i,
      ],
    );
    if (picked == null || picked.isEmpty || !mounted || !_whatCanIMake) return;
    setState(() => _have.addAll(picked.map((i) => i.id)));
  }

  @override
  void dispose() {
    _coverageSub?.cancel();
    _ingredientsSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Ricrea lo stream al rientro dall'editor.
  ///
  /// ⚠️ Non è una precauzione: lo stream combinato del catalogo
  /// (`watchAllWithTagsAndLastPlanned`) **non riemette** quando un piatto viene
  /// creato o eliminato in locale sul backend web di PowerSync — verificato:
  /// dopo il salvataggio il piatto non compare, ma dopo un reload della pagina
  /// c'è. Prima questo difetto era invisibile perché la schermata ricreava lo
  /// stream a ogni tasto della ricerca, quindi cercare il piatto appena creato
  /// lo faceva riapparire per effetto collaterale — ed è anche il motivo per
  /// cui SM-7 passava senza in realtà verificare la reattività.
  ///
  /// Qui il punto di rientro è deterministico e non costa nulla. La causa
  /// profonda (il combineLatest scritto a mano in `DishRepository`) resta da
  /// affrontare a parte.
  ///
  /// In "Cosa posso fare?" si riaggancia anche l'indice, per la stessa
  /// ragione: dall'editor si può tornare con gli ingredienti del piatto
  /// cambiati. Una query sola, e l'indice vecchio resta a schermo finché il
  /// nuovo non arriva.
  Future<void> _reloadAfter(Future<void> action) async {
    await action;
    if (!mounted) return;
    setState(() {
      _refreshStream();
      if (_whatCanIMake) _subscribeCoverage();
    });
  }

  Future<void> _openEditor() async {
    await _reloadAfter(Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DishEditorScreen()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Scaffold(
      appBar: forkastAppBar(context),
      body: Column(
        children: [
          // In "Cosa posso fare?" la ricerca per nome lascia il posto agli
          // ingredienti scelti: due campi di ricerca uno sopra l'altro
          // sarebbero ambigui, e un filtro per nome invisibile peggio.
          if (_whatCanIMake)
            _HaveBar(
              ingredients: [
                for (final id in _have)
                  if (_ingredientsById?[id] case final ing?) ing,
              ],
              onAdd: _addHaveIngredients,
              onRemove: (id) => setState(() => _have.remove(id)),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: SearchBar(
                controller: _searchController,
                hintText: l.dishesSearchHint,
                leading: Icon(Icons.search, color: tokens.inkMuted),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          _DishToolbar(
            hasFilters: _filter.hasActiveFilters,
            onOpenFilters: _openFilters,
            onResetFilters: _resetFilters,
            whatCanIMake: _whatCanIMake,
            onWhatCanIMakeChanged: (on) =>
                on ? _openWhatCanIMake() : _closeWhatCanIMake(),
          ),
          Expanded(
            child: StreamBuilder<List<DishWithLastPlanned>>(
              stream: _stream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final raw = snapshot.data!;
                if (_whatCanIMake) return _whatCanIMakeResults(context, raw);
                if (raw.isEmpty) {
                  return _EmptyMessage(
                    text: _query.isEmpty ? l.dishesEmptyState : l.dishesNoResults,
                  );
                }
                final dishes = _applyFilterAndSort(raw);
                if (dishes.isEmpty) {
                  return _EmptyMessage(
                    text: l.dishesNoResults,
                    onResetFilters:
                        _filter.hasActiveFilters ? _resetFilters : null,
                  );
                }
                return _dishList(
                  context,
                  dishes: dishes,
                  showCount: _query.isNotEmpty || _filter.hasActiveFilters,
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _openEditor,
        child: const Icon(Icons.add),
      ),
    );
  }

  /// Risultati di "Cosa posso fare?" (FR-38.4/5): lo stesso snapshot del
  /// catalogo, ordinato in memoria per copertura — con i filtri del catalogo
  /// in AND, senza la ricerca per nome (la sua barra è nascosta).
  Widget _whatCanIMakeResults(
      BuildContext context, List<DishWithLastPlanned> raw) {
    final l = AppLocalizations.of(context);
    final prompt = _EmptyMessage(
      text: l.whatCanIMakePrompt,
      detail: l.whatCanIMakeQbNote,
    );
    // Selezione vuota: l'invito non dipende dall'indice, quindi compare
    // subito (sotto il picker che si apre all'ingresso) invece di uno spinner.
    if (_have.isEmpty) return prompt;
    final index = _coverageIndex;
    final ingredients = _ingredientsById;
    if (index == null || ingredients == null) {
      return const Center(child: CircularProgressIndicator());
    }
    // Solo q.b.: non c'è niente da confrontare (FR-38.3), quindi si continua
    // a chiedere invece di dire "nessun piatto".
    if (!hasComparableSelection(
        _have, (id) => ingredients[id]?.isQb ?? false)) {
      return prompt;
    }
    final locale = Localizations.localeOf(context).toString();
    final results = rankByCoverage<DishWithLastPlanned>(
      raw,
      index: index,
      selectedIngredientIds: _have,
      idOf: (d) => d.dish.id,
      nameOf: (d) => dishDisplayName(d.dish, locale),
      where: _matchesFilter,
    );
    if (results.isEmpty) {
      final filtered = _filter.hasActiveFilters;
      return _EmptyMessage(
        text: filtered
            ? l.whatCanIMakeNoResultsFiltered
            : l.whatCanIMakeNoResults,
        onResetFilters: filtered ? _resetFilters : null,
      );
    }
    return _dishList(
      context,
      dishes: [for (final r in results) r.dish],
      showCount: true,
      // Nomi dei mancanti risolti solo per le righe costruite (la ListView è
      // lazy), nella lingua corrente e in ordine alfabetico.
      coverageAt: (i) {
        final c = results[i];
        final missing = [
          for (final id in c.missingIngredientIds)
            if (ingredients[id] case final ing?)
              ingredientDisplayName(ing, locale),
        ]..sort(
            (a, b) => normalizeForSearch(a).compareTo(normalizeForSearch(b)));
        return _CoverageLine(
          haveCount: c.haveCount,
          requiredCount: c.requiredCount,
          missingNames: missing,
        );
      },
    );
  }

  Widget _dishList(
    BuildContext context, {
    required List<DishWithLastPlanned> dishes,
    required bool showCount,
    Widget Function(int index)? coverageAt,
  }) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Column(
      children: [
        if (showCount)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l.dishesResultCount(dishes.length),
                style: TextStyle(
                  fontSize: 12,
                  color: tokens.inkMuted,
                ),
              ),
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: kListFabClearance),
            itemCount: dishes.length,
            separatorBuilder: (_, __) => Divider(
              height: 0.5,
              indent: 20,
              endIndent: 20,
              color: tokens.border,
            ),
            itemBuilder: (context, i) {
              final item = dishes[i];
              return _DishRow(
                dish: item.dish,
                tags: item.tags,
                lastPlannedDate: item.lastPlannedDate,
                coverage: coverageAt?.call(i),
                onTap: () => _reloadAfter(
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DishEditorScreen(dishId: item.dish.id),
                    ),
                  ),
                ),
                onDismiss: () async {
                  final ok = await confirmAndDeleteDish(
                    context,
                    repo: _repo,
                    dishId: item.dish.id,
                  );
                  if (mounted) setState(_refreshStream);
                  return ok;
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({
    required this.dish,
    required this.tags,
    this.lastPlannedDate,
    this.coverage,
    required this.onTap,
    required this.onDismiss,
  });

  final Dish dish;
  final List<Tag> tags;
  final DateTime? lastPlannedDate;

  /// "Cosa posso fare?" only: the dish's coverage line (FR-38.4).
  final Widget? coverage;
  final VoidCallback onTap;
  final Future<bool?> Function() onDismiss;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final chips = <Widget>[];
    for (final tag in tags) {
      chips.add(GroupTagChip(kind: TagGroupKind.portata, label: tag.name));
    }
    final diff = Difficulty.tryParse(dish.difficulty);
    if (diff != null) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.difficolta,
        label: diff.localizedLabel(l),
      ));
    }
    final time = TimeEstimate.tryParse(dish.timeEstimate);
    if (time != null) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.tempo,
        label: time.localizedLabel(l),
      ));
    }
    // Recipe provenance (FR-35): the label is not translated — it is the name
    // of a site/collection.
    final source = dish.recipeSource;
    if (source != null && source.isNotEmpty) {
      chips.add(GroupTagChip(
        kind: TagGroupKind.sorgente,
        label: recipeSourceLabel(source),
      ));
    }

    return Dismissible(
      key: ValueKey(dish.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Theme.of(context).colorScheme.error,
        child: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.onError,
        ),
      ),
      confirmDismiss: (_) => onDismiss(),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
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
                    const SizedBox(height: 2),
                    Text(
                      formatLastPlanned(lastPlannedDate, l),
                      style: TextStyle(
                        fontSize: 12,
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
    );
  }
}

// ---------------------------------------------------------------------------
// Toolbar: filter icon (badge when active) + reset, and the "Cosa posso
// fare?" toggle (FR-38) on the right
// ---------------------------------------------------------------------------

class _DishToolbar extends StatelessWidget {
  const _DishToolbar({
    required this.hasFilters,
    required this.onOpenFilters,
    required this.onResetFilters,
    required this.whatCanIMake,
    required this.onWhatCanIMakeChanged,
  });

  final bool hasFilters;
  final VoidCallback onOpenFilters;
  final VoidCallback onResetFilters;
  final bool whatCanIMake;
  final ValueChanged<bool> onWhatCanIMakeChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Badge(
            isLabelVisible: hasFilters,
            child: IconButton(
              icon: Icon(
                hasFilters ? Icons.filter_alt : Icons.filter_alt_outlined,
                size: 20,
              ),
              tooltip: l.dishesFilterTitle,
              onPressed: onOpenFilters,
            ),
          ),
          if (hasFilters)
            IconButton(
              icon: const Icon(Icons.filter_alt_off, size: 18),
              tooltip: l.dishesFilterReset,
              onPressed: onResetFilters,
            ),
          // One control to enter and leave the mode: selected = mode on
          // (coral fill + checkmark, the app-wide selected look), and
          // unselecting it is what clears the selection (FR-38.6).
          // Expanded + ellipsis: on a 320 px phone, with both filter icons
          // showing, the Danish label would not fit otherwise.
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  avatar: whatCanIMake
                      ? null
                      : const Icon(Icons.soup_kitchen_outlined, size: 18),
                  label: Text(
                    l.whatCanIMake,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: whatCanIMake,
                  onSelected: onWhatCanIMakeChanged,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// "Cosa posso fare?" (FR-38): the selection bar and the coverage line
// ---------------------------------------------------------------------------

/// The ingredients the user has (FR-38.1): one removable chip each, after
/// the action that opens the shared picker. Takes the place of the name
/// search bar while the mode is open.
class _HaveBar extends StatelessWidget {
  const _HaveBar({
    required this.ingredients,
    required this.onAdd,
    required this.onRemove,
  });

  final List<Ingredient> ingredients;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: ConstrainedBox(
        // A long selection scrolls inside the bar instead of pushing the
        // results off the screen.
        constraints: const BoxConstraints(maxHeight: 132),
        child: SingleChildScrollView(
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: Text(l.whatCanIMakeAddIngredient),
                  onPressed: onAdd,
                ),
                for (final ing in ingredients)
                  InputChip(
                    label: Text(ingredientDisplayName(ing, locale)),
                    onDeleted: () => onRemove(ing.id),
                    // A q.b. entry never changes the ranking (FR-38.3): tenue
                    // like the q.b. pill, with the reason on long-press.
                    tooltip: ing.isQb ? l.whatCanIMakeQbNote : null,
                    backgroundColor: ing.isQb
                        ? tokens.border.withValues(alpha: 0.5)
                        : null,
                    labelStyle:
                        ing.isQb ? TextStyle(color: tokens.inkMuted) : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A dish's coverage (FR-38.4): "Hai tutto", or "3 di 4 ingredienti ·
/// Manca 1", which expands to the missing ingredients' names. The expansion
/// is local state, so toggling it does not re-rank the list.
class _CoverageLine extends StatefulWidget {
  const _CoverageLine({
    required this.haveCount,
    required this.requiredCount,
    required this.missingNames,
  });

  final int haveCount;
  final int requiredCount;

  /// Localized and sorted; empty when the dish is fully covered.
  final List<String> missingNames;

  @override
  State<_CoverageLine> createState() => _CoverageLineState();
}

class _CoverageLineState extends State<_CoverageLine> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final missingCount = widget.requiredCount - widget.haveCount;
    if (missingCount == 0) {
      // The one place the mode spends the accent colour: a dish you can
      // make right now is what the whole feature is looking for.
      final primary = Theme.of(context).colorScheme.primary;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_outline, size: 16, color: primary),
          const SizedBox(width: 4),
          Text(
            l.whatCanIMakeHaveAll,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: primary,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            // Taller than the text, so the toggle is a fair target inside
            // the row (whose own tap opens the dish).
            padding: const EdgeInsets.symmetric(vertical: 6),
            // One paragraph, not a Row: it wraps instead of overflowing with
            // a large text scale or a longer translation.
            child: Text.rich(
              TextSpan(
                style: TextStyle(fontSize: 13, color: tokens.inkMuted),
                children: [
                  TextSpan(
                    text: '${l.whatCanIMakeCoverage(widget.haveCount, widget.requiredCount)} · ',
                  ),
                  TextSpan(
                    text: l.whatCanIMakeMissing(missingCount),
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: tokens.ink,
                    ),
                  ),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: tokens.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              widget.missingNames.join(', '),
              style: TextStyle(fontSize: 13, color: tokens.inkMuted),
            ),
          ),
      ],
    );
  }
}

/// Centered message for the catalog's empty states, with an optional detail
/// line and the "clear filters" action when filters are what emptied it.
class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage({required this.text, this.detail, this.onResetFilters});

  final String text;
  final String? detail;
  final VoidCallback? onResetFilters;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.inkMuted),
            ),
            if (detail != null) ...[
              const SizedBox(height: 8),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.inkMuted),
              ),
            ],
            if (onResetFilters != null) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: onResetFilters,
                icon: const Icon(Icons.filter_alt_off, size: 18),
                label: Text(l.dishesFilterReset),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Filter bottom sheet (FR-15, FR-25): Portata/Difficoltà/Tempo multi-select
// in OR per group, recency threshold, sort — batch-applied via Confirm,
// same pattern as the Ingredienti filter sheet.
// ---------------------------------------------------------------------------

class _DishFilterSheet extends StatefulWidget {
  const _DishFilterSheet({
    required this.tagRepo,
    required this.dishRepo,
    required this.initial,
    required this.onApply,
    this.showSort = true,
  });

  final TagRepository tagRepo;
  final DishRepository dishRepo;
  final DishFilterState initial;
  final ValueChanged<DishFilterState> onApply;

  /// False in "Cosa posso fare?", where the order is the coverage (FR-38.4).
  /// The sort in [initial] is kept as it is, for when the mode is left.
  final bool showSort;

  @override
  State<_DishFilterSheet> createState() => _DishFilterSheetState();
}

class _DishFilterSheetState extends State<_DishFilterSheet> {
  late final Set<String> _portataIds = Set.of(widget.initial.portataIds);
  late final Set<Difficulty> _difficulties = Set.of(widget.initial.difficulties);
  late final Set<TimeEstimate> _times = Set.of(widget.initial.times);
  late final Set<String> _sources = Set.of(widget.initial.sources);
  late int? _notMadeSinceWeeks = widget.initial.notMadeSinceWeeks;
  late DishSort _sort = widget.initial.sort;

  // Subscribed once, NOT inside build(): every chip tap calls setState, and a
  // stream recreated per rebuild hands back a data-less first snapshot — which
  // would make the section it feeds blink out from under the finger that just
  // tapped it.
  late final Stream<List<Tag>> _portate =
      widget.tagRepo.watchByGroup(TagGroup.portata);
  late final Stream<List<String>> _sourceOptions =
      widget.dishRepo.watchDistinctSources();

  void _apply() {
    widget.onApply(DishFilterState(
      portataIds: _portataIds,
      difficulties: _difficulties,
      times: _times,
      sources: _sources,
      notMadeSinceWeeks: _notMadeSinceWeeks,
      sort: _sort,
    ));
    Navigator.of(context).pop();
  }

  void _reset() {
    setState(() {
      _portataIds.clear();
      _difficulties.clear();
      _times.clear();
      _sources.clear();
      _notMadeSinceWeeks = null;
      _sort = DishSort.name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: ListView(
          shrinkWrap: true,
          children: [
            Row(
              children: [
                Text(l.dishesFilterTitle,
                    style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                TextButton(onPressed: _reset, child: Text(l.dishesFilterReset)),
              ],
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorCourse,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            StreamBuilder<List<Tag>>(
              stream: _portate,
              builder: (context, snapshot) {
                final tags = snapshot.data ?? const [];
                if (tags.isEmpty) {
                  return Text(
                    l.dishEditorNoCoursesDefined,
                    style: Theme.of(context).textTheme.bodySmall,
                  );
                }
                return Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final tag in tags)
                      GroupTagChip(
                        kind: TagGroupKind.portata,
                        label: tag.name,
                        selected: _portataIds.contains(tag.id),
                        onSelected: (sel) => setState(() {
                          if (sel) {
                            _portataIds.add(tag.id);
                          } else {
                            _portataIds.remove(tag.id);
                          }
                        }),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorDifficulty,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final d in Difficulty.values)
                  GroupTagChip(
                    kind: TagGroupKind.difficolta,
                    label: d.localizedLabel(l),
                    selected: _difficulties.contains(d),
                    onSelected: (sel) => setState(() {
                      if (sel) {
                        _difficulties.add(d);
                      } else {
                        _difficulties.remove(d);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            Text(l.dishEditorTime,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final t in TimeEstimate.values)
                  GroupTagChip(
                    kind: TagGroupKind.tempo,
                    label: t.localizedLabel(l),
                    selected: _times.contains(t),
                    onSelected: (sel) => setState(() {
                      if (sel) {
                        _times.add(t);
                      } else {
                        _times.remove(t);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // Recipe source (FR-35). Options come from the catalog itself
            // (watchDistinctSources), so an unlisted site is filterable as soon
            // as one dish carries it — the section hides when nothing has one.
            StreamBuilder<List<String>>(
              stream: _sourceOptions,
              builder: (context, snapshot) {
                final sources = snapshot.data ?? const <String>[];
                if (sources.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.dishEditorRecipeSource,
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final s in sources)
                          GroupTagChip(
                            kind: TagGroupKind.sorgente,
                            label: recipeSourceLabel(s),
                            selected: _sources.contains(s),
                            onSelected: (sel) => setState(() {
                              if (sel) {
                                _sources.add(s);
                              } else {
                                _sources.remove(s);
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                );
              },
            ),

            Text(l.dishLastPlannedLabel,
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final w in [2, 4, 8])
                  ChoiceChip(
                    label: Text('${l.dishFilterNotMadeSince} ${l.dishFilterWeeks(w)}'),
                    selected: _notMadeSinceWeeks == w,
                    onSelected: (sel) =>
                        setState(() => _notMadeSinceWeeks = sel ? w : null),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            if (widget.showSort) ...[
              Text(l.dishesSortLabel,
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text(l.ingredientsSortName),
                    selected: _sort == DishSort.name,
                    onSelected: (_) => setState(() => _sort = DishSort.name),
                  ),
                  ChoiceChip(
                    label: Text(l.dishSortLeastRecent),
                    selected: _sort == DishSort.leastRecent,
                    onSelected: (_) =>
                        setState(() => _sort = DishSort.leastRecent),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),

            FilledButton(onPressed: _apply, child: Text(l.confirm)),
          ],
        ),
      ),
    );
  }
}
