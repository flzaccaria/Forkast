import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/diacritics.dart';
import '../../core/dish_enums.dart';
import '../../core/display_name.dart';
import '../../core/l10n_enums.dart';
import '../../core/last_planned.dart';
import '../../core/qty_format.dart';
import '../../core/recipe_source.dart';
import '../../core/recipe_url.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../plan/plan_day_sheet.dart';
import '../theme.dart';
import '../widgets/group_tag_chip.dart';
import 'dish_editor_screen.dart';
import 'dish_scope_bar.dart';

/// Read-only dish card (FR-40): where a tap on a catalog row lands. With ~4k
/// recipes the landing surface is consultation — what it is, what goes in,
/// where the original recipe lives — and editing is a deliberate action
/// ("Modifica"). FR-38.7 already called this "the dish detail".
///
/// A route above the shell, like the editor: opening it is not a tab switch,
/// so the "Cosa posso fare?" selection survives it (FR-38.6).
class DishDetailScreen extends StatefulWidget {
  const DishDetailScreen({
    super.key,
    required this.dishId,
    this.ownedIngredientIds,
  });

  final String dishId;

  /// The "Cosa posso fare?" selection, when opened from there (FR-43): the
  /// rows it covers are marked, and "Pianifica…" checks them on the list.
  /// Passed by value and never stored (FR-38.6).
  final Set<String>? ownedIngredientIds;

  @override
  State<DishDetailScreen> createState() => _DishDetailScreenState();
}

class _DishDetailScreenState extends State<DishDetailScreen> {
  late DishRepository _dishRepo;
  late TagRepository _tagRepo;
  String? _householdId;

  // Manual subscriptions, not StreamBuilders: re-subscribing (after the
  // editor, see [_openEditor]) keeps the last values on screen until the new
  // ones arrive, instead of flashing the card back to a spinner.
  final _subs = <StreamSubscription<Object?>>[];
  Dish? _dish;
  bool _dishLoaded = false;
  List<Tag> _tags = const [];
  List<DishIngredientLine>? _lines;
  DateTime? _lastPlanned;

  /// The star as just tapped, until the write completes (optimistic).
  bool? _favoriteOverride;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _dishRepo = DishRepository(scope.database, scope.householdId);
    _tagRepo = TagRepository(scope.database, scope.householdId);
    // Only on first build or a household switch: this callback also re-fires
    // on theme/locale changes, which must not re-query.
    if (_householdId != scope.householdId) {
      _householdId = scope.householdId;
      _subscribe();
    }
  }

  void _subscribe() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      ..add(_dishRepo.watchDish(widget.dishId).listen((d) {
        if (mounted) {
          setState(() {
            _dish = d;
            _dishLoaded = true;
          });
        }
      }))
      ..add(_tagRepo.watchDishTags(widget.dishId).listen((t) {
        if (mounted) setState(() => _tags = t);
      }))
      ..add(_dishRepo.watchIngredientLines(widget.dishId).listen((rows) {
        if (mounted) setState(() => _lines = rows);
      }))
      ..add(_dishRepo.watchLastPlannedDate(widget.dishId).listen((d) {
        if (mounted) setState(() => _lastPlanned = d);
      }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// The star (FR-41). Optimistic, then confirmed by a direct read — NOT by
  /// waiting for [watchDish] to re-emit: an UPDATE through a PowerSync view
  /// reports 0 changed rows (the write happens in its INSTEAD OF trigger),
  /// and drift only notifies when rows changed. In the app the PowerSync →
  /// drift bridge re-emits later; relying on it, the star would flick back
  /// to its old state in between.
  Future<void> _toggleFavorite(bool next) async {
    setState(() => _favoriteOverride = next);
    try {
      await _dishRepo.setFavorite(widget.dishId, next);
      final fresh = await _dishRepo.getDish(widget.dishId);
      if (mounted) setState(() => _dish = fresh ?? _dish);
    } finally {
      if (mounted) setState(() => _favoriteOverride = null);
    }
  }

  /// "Modifica" (FR-40): the editor is a deliberate action now. On return the
  /// card re-subscribes — the same deterministic re-entry point the catalog
  /// uses (`_reloadAfter`), because the PowerSync web backend does not always
  /// re-emit a local write — and closes itself if the dish was deleted there.
  Future<void> _openEditor() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DishEditorScreen(dishId: widget.dishId),
    ));
    if (!mounted) return;
    final stillThere = await _dishRepo.getDish(widget.dishId);
    if (!mounted) return;
    if (stillThere == null) {
      Navigator.of(context).pop();
      return;
    }
    _subscribe();
  }

  Future<void> _openRecipe(Uri uri) async {
    // P2.3: only what parseRecipeUri accepted reaches launchUrl.
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final dish = _dish;
    if (!_dishLoaded) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (dish == null) {
      // Deleted meanwhile (here or on the other device).
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Text(l.dishDetailNotFound,
              style: TextStyle(color: tokens.inkMuted)),
        ),
      );
    }
    final isFavorite = _favoriteOverride ?? (dish.isFavorite ?? false);
    return Scaffold(
      appBar: AppBar(
        actions: [
          FavoriteStarButton(
            isFavorite: isFavorite,
            onChanged: _toggleFavorite,
          ),
          TextButton(onPressed: _openEditor, child: Text(l.edit)),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
        children: [
          ..._header(context, dish),
          if (parseRecipeUri(dish.recipeUrl ?? '') case final uri?) ...[
            const SizedBox(height: 16),
            _RecipeLink(uri: uri, onOpen: () => _openRecipe(uri)),
          ],
          const SizedBox(height: 24),
          Divider(color: tokens.border, height: 0.5),
          const SizedBox(height: 20),
          Text(l.dishEditorIngredients,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(
            l.dishEditorQuantitiesNote,
            style: TextStyle(fontSize: 13, color: tokens.inkMuted),
          ),
          const SizedBox(height: 8),
          ..._ingredients(context),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => planDishFromCatalog(
          context,
          dishId: widget.dishId,
          ownedIngredientIds: widget.ownedIngredientIds,
        ),
        icon: const Icon(Icons.event_outlined),
        label: Text(l.dishDetailPlan),
      ),
    );
  }

  List<Widget> _header(BuildContext context, Dish dish) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final source = dish.recipeSource;
    final chips = <Widget>[
      for (final tag in _tags)
        if (tag.tagGroup == TagGroup.portata)
          GroupTagChip(kind: TagGroupKind.portata, label: tag.name),
      if (Difficulty.tryParse(dish.difficulty) case final diff?)
        GroupTagChip(
          kind: TagGroupKind.difficolta,
          label: diff.localizedLabel(l),
        ),
      if (TimeEstimate.tryParse(dish.timeEstimate) case final time?)
        GroupTagChip(kind: TagGroupKind.tempo, label: time.localizedLabel(l)),
      // Provenance lives here, not on the catalog row (FR-39).
      if (source != null && source.isNotEmpty)
        GroupTagChip(
          kind: TagGroupKind.sorgente,
          label: recipeSourceLabel(source),
        ),
    ];
    return [
      Text(
        dishDisplayName(dish, locale),
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w500,
          color: tokens.ink,
        ),
      ),
      if (chips.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: chips),
      ],
      if (_lastPlanned != null) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            Icon(Icons.history, size: 16, color: tokens.inkMuted),
            const SizedBox(width: 6),
            Text(
              formatLastPlanned(_lastPlanned, l),
              style: TextStyle(fontSize: 13, color: tokens.inkMuted),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _ingredients(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final lines = _lines;
    if (lines == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (lines.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(l.dishEditorNoIngredients,
              style: TextStyle(color: tokens.inkMuted)),
        ),
      ];
    }
    // Quantities first, then the q.b. seasonings; alphabetical within each
    // (the import keeps no source order, so this is the stable order).
    String name(DishIngredientLine x) =>
        ingredientDisplayName(x.ingredient, locale);
    final sorted = [...lines]..sort((a, b) {
        if (a.ingredient.isQb != b.ingredient.isQb) {
          return a.ingredient.isQb ? 1 : -1;
        }
        return normalizeForSearch(name(a)).compareTo(normalizeForSearch(name(b)));
      });
    final owned = widget.ownedIngredientIds;
    return [
      for (final line in sorted)
        _IngredientLineRow(
          name: name(line),
          qty: line.ingredient.isQb || line.qtyBase4 == null
              ? null
              : '${formatQty(line.qtyBase4!, locale: locale)} '
                  '${localizedUnitSymbol(line.ingredient.unit, l)}',
          owned: owned?.contains(line.ingredient.id),
        ),
    ];
  }
}

/// The original recipe, one tap away (FR-40): a prominent row, not an icon
/// buried in a form field. Only a URL [parseRecipeUri] accepted gets here.
class _RecipeLink extends StatelessWidget {
  const _RecipeLink({required this.uri, required this.onOpen});

  final Uri uri;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final primary = Theme.of(context).colorScheme.primary;
    final host = uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.border),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(Icons.menu_book_outlined, color: primary),
        title: Text(l.dishDetailOpenRecipe),
        subtitle: Text(host),
        trailing: Icon(Icons.open_in_new, size: 20, color: tokens.inkMuted),
        onTap: onOpen,
      ),
    );
  }
}

class _IngredientLineRow extends StatelessWidget {
  const _IngredientLineRow({
    required this.name,
    required this.qty,
    required this.owned,
  });

  final String name;

  /// Formatted base-4 quantity with its unit; null for q.b.
  final String? qty;

  /// Null outside "Cosa posso fare?"; otherwise whether the user has it.
  final bool? owned;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          if (owned != null)
            SizedBox(
              width: 28,
              child: owned!
                  ? Icon(Icons.check_circle_outline,
                      size: 18,
                      color: primary,
                      semanticLabel: l.dishDetailOwned)
                  : null,
            ),
          Expanded(
            child: Text(
              name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: tokens.ink,
              ),
            ),
          ),
          if (qty != null)
            Text(qty!, style: TextStyle(fontSize: 15, color: tokens.ink))
          else
            // The tenue q.b. pill, same look as the editor and the list.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: tokens.border.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                l.qb,
                style: TextStyle(fontSize: 13, color: tokens.inkMuted),
              ),
            ),
        ],
      ),
    );
  }
}
