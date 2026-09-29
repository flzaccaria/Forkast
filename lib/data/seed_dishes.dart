import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../core/diacritics.dart';
import 'database.dart';
import 'repositories/tag_repository.dart';

const _uuid = Uuid();

/// Preferred display order for the portata vocabulary the seed creates.
/// Unknown portate sort after these. Shared with the CSV recipe import
/// (`import_recipes.dart`), which find-or-creates the same portata tags.
const portataOrder = [
  'Antipasto',
  'Primo',
  'Secondo',
  'Contorno',
  'Unico',
  'Dolce',
];

/// The `seed_key`s of the household's dishes, reading that column alone.
///
/// Both seed paths ask "which of these already exist?" on every launch. Reading
/// whole dish rows to answer it (~4k rows × every column, each a `json_extract`
/// on PowerSync) was the heaviest read of an ordinary startup.
Future<Set<String>> existingDishSeedKeys(
    AppDatabase db, String householdId) async {
  final seedKey = db.dishes.seedKey;
  final rows = await (db.selectOnly(db.dishes)
        ..addColumns([seedKey])
        ..where(db.dishes.householdId.equals(householdId) & seedKey.isNotNull()))
      .get();
  return {for (final r in rows) r.read(seedKey)!};
}

/// Seeds the dish catalog and its ingredient rows from
/// [assets/seed_piatti_template.csv] + [assets/seed_piatti_ingredienti_template.csv].
///
/// Runs after [seedCatalogIfNeeded] because dishes reference ingredients by
/// name and must resolve them against the local catalog.
///
/// Idempotency is **per dish**, keyed by a slug `seed_key` derived from the
/// dish name (see [dishSeedKey]): a dish already present — seeded here on a
/// previous launch or arrived from another device via sync — is skipped, so the
/// importer is safe to run on every startup. Portata tags are find-or-created
/// by name (unique per household). Consistent with the project's best-effort
/// cross-device stance (ADR §6): no global transaction guards a concurrent
/// seed on a freshly paired device, but the pairing flow normally delivers the
/// dishes via sync-down before this would run.
///
/// Pass the CSV overrides in tests to avoid [rootBundle].
Future<void> seedDishesIfNeeded(
  AppDatabase db,
  String householdId, {
  String? dishesCsvOverride,
  String? mappingCsvOverride,
}) async {
  final dishCsv = dishesCsvOverride ??
      await rootBundle.loadString('assets/seed_piatti_template.csv');
  final dishRows = parseDishSeedCsv(dishCsv);
  if (dishRows.isEmpty) return;

  // Every launch after the first lands here with nothing to do: answer that
  // from the seed keys alone, before reading the catalog or opening a write
  // transaction (which holds the SQLite worker against the tabs' first reads).
  final alreadySeeded = await existingDishSeedKeys(db, householdId);
  if (dishRows.every((d) => alreadySeeded.contains(dishSeedKey(d.name)))) {
    return;
  }

  // Resolve the local ingredient catalog first. Without it (e.g. a paired
  // device before the initial sync-down) there is nothing to map dishes onto,
  // so skip and retry on the next launch.
  final ingredients = await (db.select(db.ingredients)
        ..where((i) => i.householdId.equals(householdId)))
      .get();
  if (ingredients.isEmpty) return;

  final byName = <String, String>{};
  final byNorm = <String, String>{};
  for (final ing in ingredients) {
    byName[ing.name] = ing.id;
    byNorm.putIfAbsent(_norm(ing.name), () => ing.id);
  }
  String? resolveIngredient(String name) => byName[name] ?? byNorm[_norm(name)];

  final mappingCsv = mappingCsvOverride ??
      await rootBundle.loadString('assets/seed_piatti_ingredienti_template.csv');

  final ingredientRowsByDish = <String, List<DishIngredientSeedRow>>{};
  for (final row in parseDishIngredientSeedCsv(mappingCsv)) {
    (ingredientRowsByDish[row.dish] ??= []).add(row);
  }

  final now = DateTime.now().toUtc();

  await db.transaction(() async {
    // Per-dish idempotency: skip dishes whose seed_key already exists.
    final existingKeys = await existingDishSeedKeys(db, householdId);

    // Find-or-create portata tags (unique by household + name).
    final tagIdByName = {
      for (final t in await (db.select(db.tags)
            ..where((t) =>
                t.householdId.equals(householdId) &
                t.tagGroup.equals(TagGroup.portata)))
          .get())
        t.name: t.id,
    };

    Future<String?> ensurePortataTag(String? name) async {
      if (name == null || name.isEmpty) return null;
      final existing = tagIdByName[name];
      if (existing != null) return existing;
      final id = _uuid.v4();
      await db.into(db.tags).insert(TagsCompanion.insert(
            id: id,
            householdId: householdId,
            name: name,
            tagGroup: TagGroup.portata,
            sortOrder: Value(portataSort(name)),
            createdAt: now,
            updatedAt: now,
          ));
      tagIdByName[name] = id;
      return id;
    }

    for (final dish in dishRows) {
      final key = dishSeedKey(dish.name);
      if (!existingKeys.add(key)) continue; // already seeded / synced

      final dishId = _uuid.v4();
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: dishId,
            householdId: householdId,
            name: dish.name,
            difficulty: Value(dish.difficulty),
            timeEstimate: Value(dish.timeEstimate),
            recipeUrl: Value(dish.recipeUrl),
            seedKey: Value(key),
            nameModified: const Value(false),
            createdAt: now,
            updatedAt: now,
          ));

      final tagId = await ensurePortataTag(dish.portata);
      if (tagId != null) {
        await db.into(db.dishTags).insert(DishTagsCompanion.insert(
              id: _uuid.v4(),
              dishId: dishId,
              tagId: tagId,
              householdId: householdId,
              createdAt: now,
            ));
      }

      for (final row in ingredientRowsByDish[dish.name] ?? const []) {
        final ingredientId = resolveIngredient(row.ingredient);
        if (ingredientId == null) {
          debugPrint(
              'seedDishes: unknown ingredient "${row.ingredient}" for "${dish.name}"');
          continue;
        }
        await db.into(db.dishIngredients).insert(
              DishIngredientsCompanion.insert(
                id: _uuid.v4(),
                dishId: dishId,
                ingredientId: ingredientId,
                householdId: householdId,
                qtyBase4: Value(row.qtyBase4),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
    }
  });
}

String _norm(String s) => removeDiacritics(s).toLowerCase().trim();

/// Sort index of a portata name within [portataOrder]; unknown names sort last.
int portataSort(String name) {
  final i = portataOrder.indexOf(name);
  return i < 0 ? portataOrder.length : i;
}

/// Slug used as the dish `seed_key`: lowercase, accent-stripped, non-alnum runs
/// collapsed to single hyphens, edges trimmed. E.g. `Pasta al ragu'` →
/// `pasta-al-ragu`. Mirrors the ingredient seed_key convention (L2).
String dishSeedKey(String name) => slugify(name);

/// A parsed row of [assets/seed_piatti_template.csv].
class DishSeedRow {
  DishSeedRow({
    required this.name,
    this.portata,
    this.difficulty,
    this.timeEstimate,
    this.recipeUrl,
  });

  final String name;
  final String? portata;
  final String? difficulty;
  final String? timeEstimate;
  final String? recipeUrl;
}

List<DishSeedRow> parseDishSeedCsv(String csv) {
  final rows = <DishSeedRow>[];
  for (final parts in _dataRows(csv)) {
    if (parts.isEmpty || parts[0].isEmpty) continue;
    rows.add(DishSeedRow(
      name: parts[0],
      portata: _cell(parts, 1),
      difficulty: _cell(parts, 2),
      timeEstimate: _cell(parts, 3),
      // The URL is the last column and may itself contain commas.
      recipeUrl: parts.length > 4
          ? (parts.sublist(4).join(',').trim().isEmpty
              ? null
              : parts.sublist(4).join(',').trim())
          : null,
    ));
  }
  return rows;
}

/// A parsed row of [assets/seed_piatti_ingredienti_template.csv].
class DishIngredientSeedRow {
  DishIngredientSeedRow({
    required this.dish,
    required this.ingredient,
    this.qtyBase4,
  });

  final String dish;
  final String ingredient;
  final double? qtyBase4;
}

List<DishIngredientSeedRow> parseDishIngredientSeedCsv(String csv) {
  final rows = <DishIngredientSeedRow>[];
  for (final parts in _dataRows(csv)) {
    if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) continue;
    final qtyRaw = _cell(parts, 2);
    rows.add(DishIngredientSeedRow(
      dish: parts[0],
      ingredient: parts[1],
      qtyBase4: qtyRaw == null ? null : double.tryParse(qtyRaw),
    ));
  }
  return rows;
}

String? _cell(List<String> parts, int i) {
  if (i >= parts.length) return null;
  final v = parts[i].trim();
  return v.isEmpty ? null : v;
}

/// Splits a CSV into trimmed cell lists, skipping the header and blank lines.
List<List<String>> _dataRows(String csv) {
  final lines = csv.split('\n').where((l) => l.trim().isNotEmpty).toList();
  return [
    for (var i = 1; i < lines.length; i++)
      lines[i].split(',').map((c) => c.trim()).toList(),
  ];
}
