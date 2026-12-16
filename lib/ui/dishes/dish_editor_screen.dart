import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/dish_enums.dart';
import '../../core/display_name.dart';
import '../../core/l10n_enums.dart';
import '../../core/qty_format.dart';
import '../../core/recipe_source.dart';
import '../../core/recipe_url.dart';
import '../../data/database.dart';
import '../../data/repositories/dish_repository.dart';
import '../../data/repositories/ingredient_repository.dart';
import '../../data/repositories/tag_repository.dart';
import '../../l10n/generated/app_localizations.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/group_tag_chip.dart';
import '../widgets/ingredient_picker.dart';
import '../widgets/qty_field.dart';
import 'confirm_delete_dish.dart';

class DishEditorScreen extends StatefulWidget {
  const DishEditorScreen({super.key, this.dishId});

  final String? dishId;

  @override
  State<DishEditorScreen> createState() => _DishEditorScreenState();
}

class _DishEditorScreenState extends State<DishEditorScreen> {
  // Non `final`: sono assegnati in `didChangeDependencies`, che rigira a ogni
  // cambio di dipendenza ereditata (tema, locale, household). Su un campo
  // `late final` la seconda assegnazione solleva `LateInitializationError`.
  late DishRepository _dishRepo;
  late IngredientRepository _ingredientRepo;
  late TagRepository _tagRepo;

  final _nameController = TextEditingController();
  final _recipeUrlController = TextEditingController();
  final _recipeSourceController = TextEditingController();
  final _rows = <_IngredientRow>[];
  String? _portataId;
  Difficulty? _difficulty;
  TimeEstimate? _timeEstimate;
  bool _saving = false;
  bool _loading = false;
  bool _loaded = false;

  bool get _isEditing => widget.dishId != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _dishRepo = DishRepository(scope.database, scope.householdId);
    _ingredientRepo = IngredientRepository(scope.database, scope.householdId);
    _tagRepo = TagRepository(scope.database, scope.householdId);
    if (_isEditing && !_loaded) {
      _loaded = true;
      _load();
    }
  }

  String get _qtyLocale => Localizations.localeOf(context).toString();

  Future<void> _load() async {
    setState(() => _loading = true);
    final dishId = widget.dishId!;
    final Dish? dish;
    final List<DishIngredient> rows;
    final Map<String, Ingredient> catalog;
    final List<Tag> tags;
    try {
      dish = await _dishRepo.getDish(dishId);
      rows = await _dishRepo.getIngredients(dishId);
      catalog = {
        for (final i in await _ingredientRepo.watchAll().first) i.id: i
      };
      tags = await _tagRepo.watchDishTags(dishId).first;
    } catch (e, st) {
      // Senza catch, un throw qui lasciava _loading a true per sempre: editor
      // su spinner infinito, nessun errore visibile (la classe di guasto di
      // DayScreen._ensureDay). L'errore va mostrato e la schermata chiusa.
      debugPrint('DishEditor._load fallita: $e\n$st');
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l.dishEditorSaveError}: $e')),
        );
        Navigator.of(context).pop();
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _nameController.text = dish?.name ?? '';
      _recipeUrlController.text = dish?.recipeUrl ?? '';
      // Show the label ("Ricetta di famiglia"), not the stored slug; it is
      // re-normalized to the slug on save (FR-35).
      final source = dish?.recipeSource;
      _recipeSourceController.text =
          source == null || source.isEmpty ? '' : recipeSourceLabel(source);
      _difficulty = Difficulty.tryParse(dish?.difficulty);
      _timeEstimate = TimeEstimate.tryParse(dish?.timeEstimate);
      for (final r in rows) {
        final ing = catalog[r.ingredientId];
        if (ing == null) continue;
        _rows.add(_IngredientRow(
          ingredient: ing,
          qtyController: TextEditingController(
            text: r.qtyBase4 == null ? '' : formatQty(r.qtyBase4!, locale: _qtyLocale),
          ),
        ));
      }
      for (final t in tags) {
        if (t.tagGroup == TagGroup.portata) {
          _portataId = t.id;
        }
      }
      _loading = false;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _recipeUrlController.dispose();
    _recipeSourceController.dispose();
    for (final r in _rows) {
      r.qtyController.dispose();
    }
    super.dispose();
  }

  Future<void> _openRecipeUrl() async {
    // P2.3: only http/https URLs with a host are ever opened. parseRecipeUri
    // rejects javascript:/data:/file:/… so launchUrl never sees them.
    final uri = parseRecipeUri(_recipeUrlController.text);
    if (uri == null) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.dishEditorInvalidRecipeUrl)),
        );
      }
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _pickIngredient() async {
    final catalog = await _ingredientRepo.watchAll().first;
    final alreadyUsed = _rows.map((r) => r.ingredient.id).toSet();
    final available =
        catalog.where((i) => !alreadyUsed.contains(i.id)).toList();

    if (!mounted) return;

    final selected = await showIngredientPicker(
      context,
      ingredients: available,
      repo: _ingredientRepo,
    );
    if (selected != null) {
      setState(() {
        _rows.add(_IngredientRow(
          ingredient: selected,
          qtyController: TextEditingController(),
        ));
      });
    }
  }

  Future<void> _save() async {
    final l = AppLocalizations.of(context);
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.dishEditorNameRequired)),
      );
      return;
    }

    final drafts = <DishIngredientDraft>[];
    for (final r in _rows) {
      if (r.ingredient.isQb) {
        drafts.add(DishIngredientDraft(
          ingredientId: r.ingredient.id,
          qtyBase4: null,
        ));
      } else {
        final qty = double.tryParse(r.qtyController.text.replaceAll(',', '.'));
        if (qty == null || qty <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l.dishEditorInvalidQty(ingredientDisplayName(r.ingredient, Localizations.localeOf(context).toString())))),
          );
          return;
        }
        drafts.add(DishIngredientDraft(
          ingredientId: r.ingredient.id,
          qtyBase4: qty,
        ));
      }
    }

    final tagIds = <String>[
      if (_portataId != null) _portataId!,
    ];

    final rawUrl = _recipeUrlController.text.trim();
    final recipeUrl = rawUrl.isEmpty ? null : rawUrl;
    // Stored as a canonical slug, folded onto a source the household already
    // has when only the spelling differs ("Ricette di Mamma" onto a stored
    // `ricettedimamma`), so they land on one filter value (FR-35).
    List<String> existingSources;
    try {
      existingSources = await _dishRepo.watchDistinctSources().first;
    } catch (_) {
      existingSources = const [];
    }
    final recipeSource = recipeSourceKey(_recipeSourceController.text,
        existing: existingSources);
    if (!mounted) return;

    setState(() => _saving = true);
    try {
      if (_isEditing) {
        await _dishRepo.update(widget.dishId!,
            name: name,
            ingredients: drafts,
            tagIds: tagIds,
            difficulty: Value(_difficulty?.dbValue),
            timeEstimate: Value(_timeEstimate?.dbValue),
            recipeUrl: Value(recipeUrl),
            recipeSource: Value(recipeSource));
      } else {
        await _dishRepo.create(
            name: name,
            ingredients: drafts,
            tagIds: tagIds,
            difficulty: _difficulty?.dbValue,
            timeEstimate: _timeEstimate?.dbValue,
            recipeUrl: recipeUrl,
            recipeSource: recipeSource);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.dishEditorSaveError)),
        );
      }
    }
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      final deleted = await confirmAndDeleteDish(
        context,
        repo: _dishRepo,
        dishId: widget.dishId!,
      );
      if (deleted && mounted) {
        Navigator.of(context).pop();
        return;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.dishEditorDeleteError)),
        );
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: Text(l.dishEditorEditTitle)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? l.dishEditorEditTitle : l.dishEditorNewTitle),
        actions: [
          if (_isEditing)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
              tooltip: l.delete,
            ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(l.save),
          ),
        ],
      ),
      // T4 reachability: after scrolling a long ingredient list the thumb is
      // at the bottom, and "Salva" lived only in the top-right app bar. The
      // app-bar action stays; this bar is in the thumb zone, SafeArea-aware
      // (the home-indicator inset comes through the SafeAreaMediaQuery
      // chain) and the Scaffold keeps it above the keyboard.
      bottomNavigationBar: _SaveBar(onSave: _saving ? null : _save),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        children: [
          TextField(
            controller: _nameController,
            decoration: InputDecoration(labelText: l.dishEditorNameLabel),
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),

          TextField(
            controller: _recipeUrlController,
            decoration: InputDecoration(
              labelText: l.dishEditorRecipeUrl,
              hintText: 'https://...',
              suffixIcon: _recipeUrlController.text.trim().isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.open_in_new, size: 20),
                      onPressed: () => _openRecipeUrl(),
                    )
                  : null,
            ),
            keyboardType: TextInputType.url,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),

          // Recipe provenance (FR-35). Free text on purpose: the vocabulary is
          // controlled but extensible, so a new site never needs a migration.
          // The value is slugified on save and rendered back as its label.
          TextField(
            controller: _recipeSourceController,
            decoration: InputDecoration(
              labelText: l.dishEditorRecipeSource,
              helperText: l.dishEditorRecipeSourceHelper,
              hintText: knownRecipeSources.values.first,
            ),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 24),

          _PortataSection(
            tagRepo: _tagRepo,
            portataId: _portataId,
            onPortataChanged: (id) => setState(() => _portataId = id),
          ),
          const SizedBox(height: 16),

          Text(l.dishEditorDifficulty, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final d in Difficulty.values)
                GroupTagChip(
                  kind: TagGroupKind.difficolta,
                  label: d.localizedLabel(l),
                  selected: _difficulty == d,
                  onSelected: (sel) =>
                      setState(() => _difficulty = sel ? d : null),
                ),
            ],
          ),
          const SizedBox(height: 16),

          Text(l.dishEditorTime, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              for (final t in TimeEstimate.values)
                GroupTagChip(
                  kind: TagGroupKind.tempo,
                  label: t.localizedLabel(l),
                  selected: _timeEstimate == t,
                  onSelected: (sel) =>
                      setState(() => _timeEstimate = sel ? t : null),
                ),
            ],
          ),

          const SizedBox(height: 32),
          Divider(color: tokens.border, height: 0.5),
          const SizedBox(height: 24),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l.dishEditorIngredients,
                  style: Theme.of(context).textTheme.titleMedium),
              TextButton.icon(
                onPressed: _pickIngredient,
                icon: const Icon(Icons.add, size: 18),
                label: Text(l.add),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              l.dishEditorQuantitiesNote,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w400,
                color: tokens.inkMuted,
              ),
            ),
          ),
          if (_rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                l.dishEditorNoIngredients,
                style: TextStyle(color: tokens.inkMuted),
              ),
            ),
          for (final row in _rows) _buildRow(row, tokens),
        ],
      ),
    );
  }

  Widget _buildRow(_IngredientRow row, ForkastTokens tokens) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              ingredientDisplayName(row.ingredient, locale),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: tokens.ink,
              ),
            ),
          ),
          if (row.ingredient.isQb)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: tokens.border.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                l.qb,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: tokens.inkMuted,
                ),
              ),
            )
          else
            SizedBox(
              width: 110,
              // T5: decimal keyboard + select-all on focus, so "600" is
              // overwritten, not backspaced.
              child: QtyField(
                controller: row.qtyController,
                isDense: true,
                suffixText: localizedUnitSymbol(
                  row.ingredient.unit,
                  AppLocalizations.of(context),
                ),
              ),
            ),
          IconButton(
            icon: Icon(Icons.close, size: 18, color: tokens.inkMuted),
            onPressed: () => setState(() {
              row.qtyController.dispose();
              _rows.remove(row);
            }),
          ),
        ],
      ),
    );
  }
}

/// Sticky bottom "Salva" (T4). A button, not an input: the browser smoke
/// set's positional input locators (SM-7, 3 → 4 inputs) are unaffected, and
/// `getByRole('button', { name: 'Salva' }).first()` still resolves to the
/// app-bar action, which comes first in the semantics tree.
class _SaveBar extends StatelessWidget {
  const _SaveBar({required this.onSave});

  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = Theme.of(context).extension<ForkastTokens>()!;
    return Material(
      color: tokens.surfacePage,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.border, width: 0.5)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: onSave, child: Text(l.save)),
            ),
          ),
        ),
      ),
    );
  }
}

class _IngredientRow {
  _IngredientRow({required this.ingredient, required this.qtyController});

  final Ingredient ingredient;
  final TextEditingController qtyController;
}

class _PortataSection extends StatelessWidget {
  const _PortataSection({
    required this.tagRepo,
    required this.portataId,
    required this.onPortataChanged,
  });

  final TagRepository tagRepo;
  final String? portataId;
  final ValueChanged<String?> onPortataChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.dishEditorCourse, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        StreamBuilder<List<Tag>>(
          stream: tagRepo.watchByGroup(TagGroup.portata),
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
              children: [
                for (final tag in tags)
                  GroupTagChip(
                    kind: TagGroupKind.portata,
                    label: tag.name,
                    selected: portataId == tag.id,
                    onSelected: (sel) =>
                        onPortataChanged(sel ? tag.id : null),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
