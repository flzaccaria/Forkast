/// Curated **CSV recipe import** (FR-36).
///
/// A second, deliberately separate path from the run-once seed
/// ([seedCatalogIfNeeded] / [seedDishesIfNeeded], both gated by
/// `household.seeded_at`): this one injects a batch of curated recipes into an
/// **already-seeded** household and is **repeatable and idempotent per row**,
/// so shipping a new batch is just shipping new CSV rows.
///
/// Properties (FR-36):
///  * **No runtime integration.** It reads bundled assets only — never fetches
///    a site, never scrapes. Provenance is data (`recipe_source`, FR-35) plus
///    the existing `recipe_url` link.
///  * **Idempotent per recipe**, keyed by `(household_id, seed_key)`, with
///    **deterministic ids** ([deterministicId]) so a re-run at startup and two
///    devices importing the same batch converge on one row.
///  * **Rescales** each recipe's source servings (`dosi_per`) to the base-4
///    storage convention (FR-2) through the centralized rounding rule
///    ([scaleToBase4]).
///  * **Creates missing catalog ingredients** (idempotently, by `seed_key`)
///    from `assets/seed_ingredienti.csv`.
///  * Imported dishes are **ordinary, editable** dishes — no special flag.
///
/// **Incoherent data fails loudly** ([RecipeImportException]) instead of being
/// guessed at: an out-of-enum unit, a missing reparto, a non-positive
/// `dosi_per`, an unresolvable ingredient, a quantity on a q.b. entry. All
/// problems are collected and reported at once, and validation runs **before**
/// the transaction, so a bad batch changes nothing.
library;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/deterministic_id.dart';
import '../core/diacritics.dart';
import '../core/dish_enums.dart';
import '../core/recipe_source.dart';
import '../core/recipe_url.dart';
import '../core/scaling.dart';
import '../core/unit.dart';
import 'database.dart';
import 'repositories/tag_repository.dart';
import 'seed_catalog.dart' show SeedRow, parseSeedCsv;
// `seed_key` values in the CSV follow the same slug convention as the seeded
// dishes (`dishSeedKey`), so a recipe named like an already-seeded dish resolves
// onto that row instead of duplicating it — enforced by the slug check in
// [buildRecipeImportPlan] and cross-checked in seed_integrity_test.
import 'seed_dishes.dart' show existingDishSeedKeys, portataSort;

/// Raised when the import CSVs are internally inconsistent or reference data
/// that cannot be resolved. Carries every problem found, not just the first.
class RecipeImportException implements Exception {
  RecipeImportException(this.problems);

  final List<String> problems;

  @override
  String toString() => 'Import ricette non valido '
      '(${problems.length} ${problems.length == 1 ? "problema" : "problemi"}):\n'
      '${problems.map((p) => '  - $p').join('\n')}';
}

/// The two batch assets. They are **not in the repository**: each deployer
/// generates their own with `tool/recipe_import.dart` (third-party recipe
/// content is never redistributed), so a build may legitimately ship without
/// them — see [importRecipesFromCsv].
const kRecipeBatchAsset = 'assets/import_ricette.csv';
const kRecipeBatchIngredientsAsset = 'assets/import_ricette_ingredienti.csv';

/// Outcome of a successful import run.
class RecipeImportResult {
  const RecipeImportResult({
    required this.dishesCreated,
    required this.dishesSkipped,
    required this.ingredientsCreated,
    this.batchBundled = true,
  });

  /// The build carries no recipe batch: nothing was read or written.
  static const noBatch = RecipeImportResult(
    dishesCreated: 0,
    dishesSkipped: 0,
    ingredientsCreated: 0,
    batchBundled: false,
  );

  /// False when this build ships without [kRecipeBatchAsset]. A normal state,
  /// not an error.
  final bool batchBundled;

  /// Recipes inserted by this run.
  final int dishesCreated;

  /// Recipes already present for `(household_id, seed_key)` — the idempotent
  /// no-op path (a previous run, another device's sync-down, or a dish the user
  /// has since edited).
  final int dishesSkipped;

  /// Catalog ingredients created because a recipe referenced them.
  final int ingredientsCreated;

  bool get isEmpty =>
      dishesCreated == 0 && dishesSkipped == 0 && ingredientsCreated == 0;

  @override
  String toString() => !batchBundled
      ? 'RecipeImportResult(no recipe batch bundled in this build)'
      : 'RecipeImportResult(created: $dishesCreated, '
          'skipped: $dishesSkipped, newIngredients: $ingredientsCreated)';
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

/// Imports [kRecipeBatchAsset] + [kRecipeBatchIngredientsAsset] into
/// [householdId]. Safe to call on every launch.
///
/// Returns [RecipeImportResult.noBatch] when the build ships without the batch
/// (the repository default). Absence is read from the build's asset manifest,
/// never inferred from a failed load. On the web the Worker answers a missing
/// asset with `index.html` and HTTP 200 (`not_found_handling =
/// "single-page-application"` in `wrangler.toml`), so a load "succeeds" and
/// returns HTML.
///
/// Returns early (empty result) when the batch is empty or the local ingredient
/// catalog has not synced yet — the same guard [seedDishesIfNeeded] uses, since
/// recipes resolve ingredients by name.
///
/// Throws [RecipeImportException] if the batch is inconsistent (including a
/// build that bundles the recipe file without its ingredient file); nothing is
/// written in that case.
///
/// Pass the CSV overrides in tests to avoid [rootBundle], or [bundle] to
/// exercise the asset path itself.
Future<RecipeImportResult> importRecipesFromCsv(
  AppDatabase db,
  String householdId, {
  String? recipesCsvOverride,
  String? ingredientsCsvOverride,
  String? catalogCsvOverride,
  AssetBundle? bundle,
}) async {
  final assets = bundle ?? rootBundle;
  if (recipesCsvOverride == null) {
    final manifest = (await AssetManifest.loadFromAssetBundle(assets))
        .listAssets()
        .toSet();
    if (!manifest.contains(kRecipeBatchAsset)) {
      return RecipeImportResult.noBatch;
    }
    if (ingredientsCsvOverride == null &&
        !manifest.contains(kRecipeBatchIngredientsAsset)) {
      throw RecipeImportException([
        '$kRecipeBatchAsset is bundled but $kRecipeBatchIngredientsAsset is '
            'not: the two files of a batch ship together.',
      ]);
    }
  }
  final recipesCsv =
      recipesCsvOverride ?? await assets.loadString(kRecipeBatchAsset);
  final recipes = parseRecipeImportCsv(recipesCsv);
  if (recipes.isEmpty) {
    return const RecipeImportResult(
        dishesCreated: 0, dishesSkipped: 0, ingredientsCreated: 0);
  }

  // Fast path of EVERY launch after the first: the batch is already imported.
  // Only the seed keys are read (not whole dish rows), and the ~42k-line
  // ingredient CSV is neither loaded nor planned — building the full plan just
  // to find nothing to do cost ~350 ms natively, i.e. a second or two of main
  // thread on the web a few seconds after every launch.
  final existingDishKeys = await existingDishSeedKeys(db, householdId);
  if (recipes.every((r) => existingDishKeys.contains(r.seedKey))) {
    return RecipeImportResult(
        dishesCreated: 0, dishesSkipped: recipes.length, ingredientsCreated: 0);
  }

  final ingredientsCsv = ingredientsCsvOverride ??
      await assets.loadString(kRecipeBatchIngredientsAsset);
  final catalogCsv = catalogCsvOverride ??
      await assets.loadString('assets/seed_ingredienti.csv');

  final catalog = await (db.select(db.ingredients)
        ..where((i) => i.householdId.equals(householdId)))
      .get();
  if (catalog.isEmpty) {
    // Paired device before the first sync-down: nothing to resolve against.
    // Retries on the next launch.
    return const RecipeImportResult(
        dishesCreated: 0, dishesSkipped: 0, ingredientsCreated: 0);
  }

  final plan = buildRecipeImportPlan(
    householdId: householdId,
    recipes: recipes,
    ingredientRows: parseRecipeImportIngredientsCsv(ingredientsCsv),
    catalog: [for (final i in catalog) CatalogIngredient.fromRow(i)],
    seedCatalog: parseSeedCsv(catalogCsv),
    existingDishSeedKeys: existingDishKeys,
  );
  if (plan.problems.isNotEmpty) throw RecipeImportException(plan.problems);

  return _applyPlan(db, householdId, plan);
}

/// Dimensione del blocco di ricette per transazione.
///
/// Compromesso fra due costi reali sul web: transazioni troppo piccole moltiplicano
/// i round-trip verso il worker SQLite, una sola transazione enorme blocca ogni
/// lettura per tutta la sua durata. 200 ricette (~2.000 righe) tengono ogni
/// blocco nell'ordine delle decine di millisecondi, così la UI resta viva e i
/// piatti compaiono progressivamente invece che tutti insieme alla fine.
const int _dishChunkSize = 200;

Future<RecipeImportResult> _applyPlan(
  AppDatabase db,
  String householdId,
  RecipeImportPlan plan,
) async {
  final toCreate = plan.dishes.where((d) => !d.alreadyExists).toList();
  if (toCreate.isEmpty && plan.newIngredients.isEmpty) {
    return RecipeImportResult(
      dishesCreated: 0,
      dishesSkipped: plan.dishes.length,
      ingredientsCreated: 0,
    );
  }

  final now = DateTime.now().toUtc();
  var ingredientsCreated = 0;
  final tagIdByDish = <String, String>{};

  // Fase 1 — catalogo e vocabolario: poche righe, una transazione sola.
  await db.transaction(() async {
    // Ingredienti mancanti. L'id è deterministico, quindi basta il controllo di
    // esistenza: un dispositivo concorrente inserisce lo stesso id e il suo
    // upload viene rifiutato e revertito lato server (classe 23), esattamente
    // come un ingrediente seedato duplicato.
    for (final ing in plan.newIngredients) {
      final exists = await (db.select(db.ingredients)
            ..where((i) => i.id.equals(ing.id)))
          .getSingleOrNull();
      if (exists != null) continue;
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: ing.id,
            householdId: householdId,
            name: ing.name,
            unit: ing.unit,
            isQb: Value(ing.isQb),
            category: Value(ing.category),
            roundingKind: Value(ing.roundingKind),
            seedKey: Value(ing.seedKey),
            nameModified: const Value(false),
            createdAt: now,
            updatedAt: now,
          ));
      ingredientsCreated++;
    }

    // Tag portata: find-or-create per nome (UNIQUE(household_id, name)).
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
      final id = deterministicId(
        kind: 'tag',
        householdId: householdId,
        key: 'portata|${slugify(name)}',
      );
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

    // Risolti PRIMA dei batch: `ensurePortataTag` legge e scrive, e non può
    // stare dentro `batch()`.
    for (final dish in toCreate) {
      final id = await ensurePortataTag(dish.portata);
      if (id != null) tagIdByDish[dish.id] = id;
    }
  });

  // Fase 2 — le ricette, a BLOCCHI, una transazione per blocco.
  //
  // Non è un dettaglio di performance: è ciò che tiene viva l'app durante
  // l'import. Una singola transazione da ~33.000 righe occupa il worker SQLite
  // per tutta la sua durata e sul web OGNI lettura resta in coda dietro di essa
  // — la ricerca nel catalogo Piatti smetteva di filtrare e le schermate
  // mostravano dati vecchi, senza nessun errore: l'app sembrava rotta. È così
  // che SM-7 ha iniziato a fallire quando il batch è diventato grande.
  //
  // Spezzarla è sicuro **per costruzione**, non per fortuna: l'import è
  // idempotente per `seed_key` con id deterministici (FR-36), quindi un import
  // interrotto a metà non lascia nulla di incoerente — al giro successivo
  // riprende da dove si era fermato. L'atomicità totale non comprava niente.
  //
  // Dentro il blocco `batch()` è obbligatorio: inserire riga per riga
  // significherebbe decine di migliaia di round-trip. Ed è sicuro, a differenza
  // di `DishRepository.update`, dove `batch()` perdeva le insert perché seguiva
  // una DELETE sulla stessa tabella nella stessa transazione: qui si inserisce
  // e basta.
  for (var i = 0; i < toCreate.length; i += _dishChunkSize) {
    final end = i + _dishChunkSize;
    final chunk =
        toCreate.sublist(i, end > toCreate.length ? toCreate.length : end);
    await db.transaction(() async {
      await db.batch((b) {
        for (final dish in chunk) {
          b.insert(
            db.dishes,
            DishesCompanion.insert(
              id: dish.id,
              householdId: householdId,
              name: dish.name,
              difficulty: Value(dish.difficulty),
              timeEstimate: Value(dish.timeEstimate),
              recipeUrl: Value(dish.recipeUrl),
              recipeSource: Value(dish.recipeSource),
              seedKey: Value(dish.seedKey),
              nameModified: const Value(false),
              createdAt: now,
              updatedAt: now,
            ),
          );

          final tagId = tagIdByDish[dish.id];
          if (tagId != null) {
            b.insert(
              db.dishTags,
              DishTagsCompanion.insert(
                id: deterministicId(
                  kind: 'dish_tag',
                  householdId: householdId,
                  key: '${dish.id}|$tagId',
                ),
                dishId: dish.id,
                tagId: tagId,
                householdId: householdId,
                createdAt: now,
              ),
            );
          }

          for (final line in dish.lines) {
            b.insert(
              db.dishIngredients,
              DishIngredientsCompanion.insert(
                id: deterministicId(
                  kind: 'dish_ingredient',
                  householdId: householdId,
                  key: '${dish.id}|${line.ingredientId}',
                ),
                dishId: dish.id,
                ingredientId: line.ingredientId,
                householdId: householdId,
                qtyBase4: Value(line.qtyBase4),
                createdAt: now,
                updatedAt: now,
              ),
            );
          }
        }
      });
    });
    // Cede il controllo fra un blocco e l'altro: senza, il ciclo terrebbe
    // comunque occupato l'event loop e la UI non ridisegnerebbe.
    await Future<void>.delayed(Duration.zero);
  }

  return RecipeImportResult(
    dishesCreated: toCreate.length,
    dishesSkipped: plan.dishes.length - toCreate.length,
    ingredientsCreated: ingredientsCreated,
  );
}


/// Fire-and-forget wrapper for the startup chain: logs a bad batch instead of
/// killing the launch. A build without a batch is a logged no-op
/// ([RecipeImportResult.noBatch]). A batch that is bundled is guarded by
/// `seed_integrity_test` when present locally, so an exception here means a
/// broken release — loud in the console and in tests, but never a blank screen
/// for the user.
Future<void> importRecipesSafely(AppDatabase db, String householdId) async {
  final sw = Stopwatch()..start();
  try {
    final result = await importRecipesFromCsv(db, householdId);
    // Si logga SEMPRE, anche il no-op. Un import che non fa nulla è
    // indistinguibile da un import che non è mai partito, e sono due bug
    // diversi: il primo è un batch vuoto o un catalogo non ancora sincronizzato,
    // il secondo è un anello della catena di seed che ha sollevato prima di
    // arrivare qui, o un asset non impacchettato. Senza questa riga, l'unico
    // sintomo di entrambi è "non vedo le ricette".
    debugPrint('importRecipes: $result in ${sw.elapsedMilliseconds} ms');
  } on RecipeImportException catch (e) {
    debugPrint('importRecipes: batch non valido, import saltato.\n$e');
  } catch (e, st) {
    debugPrint('importRecipes: import saltato ($e)\n$st');
  }
}

// ---------------------------------------------------------------------------
// Plan (pure)
// ---------------------------------------------------------------------------

/// The subset of a catalog `ingredient` row the planner needs. Keeps
/// [buildRecipeImportPlan] free of drift types so it is unit-testable on its own.
class CatalogIngredient {
  const CatalogIngredient({
    required this.id,
    required this.name,
    required this.unit,
    required this.isQb,
    this.seedKey,
    this.roundingKind,
  });

  factory CatalogIngredient.fromRow(Ingredient row) => CatalogIngredient(
        id: row.id,
        name: row.name,
        unit: row.unit,
        isQb: row.isQb,
        seedKey: row.seedKey,
        roundingKind: row.roundingKind,
      );

  final String id;
  final String name;
  final String unit;
  final bool isQb;
  final String? seedKey;
  final String? roundingKind;
}

/// An ingredient the import must add to the catalog before it can reference it.
class PlannedIngredient {
  const PlannedIngredient({
    required this.id,
    required this.name,
    required this.unit,
    required this.isQb,
    required this.seedKey,
    this.category,
    this.roundingKind,
  });

  final String id;
  final String name;
  final String unit;
  final bool isQb;
  final String seedKey;
  final String? category;
  final String? roundingKind;
}

/// One `dish_ingredient` row, already rescaled to base 4.
class PlannedDishLine {
  const PlannedDishLine({required this.ingredientId, required this.qtyBase4});

  final String ingredientId;

  /// Null for q.b. entries (FR-2: ignored for `is_qb`).
  final double? qtyBase4;
}

class PlannedDish {
  const PlannedDish({
    required this.id,
    required this.seedKey,
    required this.name,
    required this.alreadyExists,
    required this.lines,
    this.portata,
    this.difficulty,
    this.timeEstimate,
    this.recipeUrl,
    this.recipeSource,
  });

  final String id;
  final String seedKey;
  final String name;

  /// True when `(household_id, seed_key)` is already in the catalog. The row is
  /// then left completely alone — see [buildRecipeImportPlan].
  final bool alreadyExists;
  final List<PlannedDishLine> lines;
  final String? portata;
  final String? difficulty;
  final String? timeEstimate;
  final String? recipeUrl;
  final String? recipeSource;
}

class RecipeImportPlan {
  const RecipeImportPlan({
    required this.problems,
    required this.newIngredients,
    required this.dishes,
  });

  final List<String> problems;
  final List<PlannedIngredient> newIngredients;
  final List<PlannedDish> dishes;
}

/// Validates a batch and resolves it into a plan. Pure: no I/O, no DB.
///
/// **Existing recipes are skipped, not overwritten.** FR-36(b) asks for
/// idempotency keyed by `(household_id, seed_key)` so re-runs and concurrent
/// devices converge on one row; FR-36(e) says imported dishes are ordinary and
/// **editable**. Refreshing fields on every launch would satisfy the first and
/// silently undo the second (a renamed or re-costed recipe would snap back), so
/// the existence check wins — the explicitly allowed variant in the addendum.
/// Correcting a shipped recipe therefore means shipping it under a new
/// `seed_key`, not editing the old row from the CSV.
RecipeImportPlan buildRecipeImportPlan({
  required String householdId,
  required List<RecipeImportRow> recipes,
  required List<RecipeImportIngredientRow> ingredientRows,
  required List<CatalogIngredient> catalog,
  required List<SeedRow> seedCatalog,
  Set<String> existingDishSeedKeys = const {},
}) {
  final problems = <String>[];

  // --- catalog lookup tables -----------------------------------------------
  final catalogByName = <String, CatalogIngredient>{};
  final catalogByNorm = <String, CatalogIngredient>{};
  final catalogBySeedKey = <String, CatalogIngredient>{};
  for (final ing in catalog) {
    catalogByName[ing.name] = ing;
    catalogByNorm.putIfAbsent(_norm(ing.name), () => ing);
    final k = ing.seedKey;
    if (k != null && k.isNotEmpty) catalogBySeedKey.putIfAbsent(k, () => ing);
  }
  final seedByName = <String, SeedRow>{};
  final seedByNorm = <String, SeedRow>{};
  for (final row in seedCatalog) {
    seedByName[row.name] = row;
    seedByNorm.putIfAbsent(_norm(row.name), () => row);
  }

  // --- recipe rows ---------------------------------------------------------
  final byKey = <String, RecipeImportRow>{};
  for (final r in recipes) {
    final where = 'riga "${r.name.isEmpty ? r.seedKey : r.name}"';
    if (r.seedKey.isEmpty) {
      problems.add('$where: seed_key mancante (è la chiave di idempotenza).');
      continue;
    }
    if (r.seedKey != slugify(r.seedKey)) {
      problems.add('${r.seedKey}: seed_key non è uno slug valido '
          '(atteso "${slugify(r.seedKey)}").');
    }
    if (r.name.isEmpty) {
      problems.add('${r.seedKey}: nome mancante.');
    }
    if (byKey.containsKey(r.seedKey)) {
      problems.add('${r.seedKey}: seed_key duplicato nel batch.');
      continue;
    }
    byKey[r.seedKey] = r;

    if (r.servings == null || r.servings! <= 0) {
      problems.add('${r.seedKey}: dosi_per non valido '
          '("${r.rawServings}"): serve un intero > 0.');
    }
    if (r.difficulty != null && Difficulty.tryParse(r.difficulty) == null) {
      problems.add('${r.seedKey}: difficolta "${r.difficulty}" fuori enum '
          '(${Difficulty.values.map((d) => d.dbValue).join("/")}).');
    }
    if (r.timeEstimate != null &&
        TimeEstimate.tryParse(r.timeEstimate) == null) {
      problems.add('${r.seedKey}: tempo "${r.timeEstimate}" fuori enum '
          '(${TimeEstimate.values.map((t) => t.dbValue).join("/")}).');
    }
    if (r.recipeUrl != null && parseRecipeUri(r.recipeUrl!) == null) {
      problems.add('${r.seedKey}: recipe_url "${r.recipeUrl}" non è un '
          'indirizzo http(s) valido.');
    }
  }

  // --- ingredient rows, grouped by recipe ----------------------------------
  final linesByRecipe = <String, List<RecipeImportIngredientRow>>{};
  for (final row in ingredientRows) {
    if (!byKey.containsKey(row.recipeSeedKey)) {
      problems.add('ingrediente "${row.ingredient}": ricetta sconosciuta '
          '"${row.recipeSeedKey}".');
      continue;
    }
    final list = linesByRecipe[row.recipeSeedKey] ??= [];
    if (list.any((l) => _norm(l.ingredient) == _norm(row.ingredient))) {
      problems.add('${row.recipeSeedKey}: ingrediente "${row.ingredient}" '
          'ripetuto nella stessa ricetta.');
      continue;
    }
    list.add(row);
  }
  for (final key in byKey.keys) {
    if ((linesByRecipe[key] ?? const []).isEmpty) {
      problems.add('$key: nessun ingrediente nel mapping.');
    }
  }

  // --- resolve ingredients -------------------------------------------------
  final newIngredients = <String, PlannedIngredient>{};

  /// Resolves a referenced ingredient name to (id, unit, isQb, roundingKind),
  /// planning its creation from the seed catalog when it is missing.
  ({String id, String unit, bool isQb, String? roundingKind})? resolve(
      String recipeKey, String name) {
    final existing = catalogByName[name] ?? catalogByNorm[_norm(name)];
    if (existing != null) {
      return (
        id: existing.id,
        unit: existing.unit,
        isQb: existing.isQb,
        roundingKind: existing.roundingKind,
      );
    }

    final seed = seedByName[name] ?? seedByNorm[_norm(name)];
    if (seed == null) {
      problems.add('$recipeKey: ingrediente "$name" non è in catalogo né in '
          'assets/seed_ingredienti.csv — aggiungilo al seed prima di '
          'importare la ricetta.');
      return null;
    }
    final seedKey = seed.seedKey;
    if (seedKey == null || seedKey.isEmpty) {
      problems.add('$recipeKey: ingrediente "$name" non ha seed_key nel seed '
          'catalogo (serve come chiave di idempotenza).');
      return null;
    }

    // Ultimo tentativo prima di creare: la voce può già esserci sotto un ALTRO
    // nome. Succede su un household reale, dove l'utente ha rinominato un
    // ingrediente seedato ("Aglio" → "Aglio dell'orto"): la ricerca per nome
    // fallisce, ma il `seed_key` è rimasto ed è la sua identità stabile (L2).
    // Senza questo passo l'import creerebbe un doppione accanto alla voce che
    // l'utente ha appena personalizzato.
    final renamed = catalogBySeedKey[seedKey];
    if (renamed != null) {
      return (
        id: renamed.id,
        unit: renamed.unit,
        isQb: renamed.isQb,
        roundingKind: renamed.roundingKind,
      );
    }
    if (seed.category == null || seed.category!.isEmpty) {
      problems.add('$recipeKey: ingrediente "$name" senza reparto nel seed '
          'catalogo.');
      return null;
    }
    final unit = Unit.tryParse(seed.unit);
    if (unit == null) {
      problems.add('$recipeKey: ingrediente "$name" con unità "${seed.unit}" '
          'fuori enum (${Unit.values.map((u) => u.dbValue).join("/")}).');
      return null;
    }

    final planned = newIngredients.putIfAbsent(
      seedKey,
      () => PlannedIngredient(
        id: deterministicId(
            kind: 'ingredient', householdId: householdId, key: seedKey),
        name: seed.name,
        unit: seed.isQb ? 'q.b.' : unit.dbValue,
        isQb: seed.isQb,
        seedKey: seedKey,
        category: seed.category,
        roundingKind: unit.roundingKind,
      ),
    );
    return (
      id: planned.id,
      unit: planned.unit,
      isQb: planned.isQb,
      roundingKind: planned.roundingKind,
    );
  }

  // --- build the dishes ----------------------------------------------------
  final dishes = <PlannedDish>[];
  for (final entry in byKey.entries) {
    final key = entry.key;
    final r = entry.value;
    final servings = r.servings;
    final lines = <PlannedDishLine>[];

    for (final row in linesByRecipe[key] ?? const <RecipeImportIngredientRow>[]) {
      final resolved = resolve(key, row.ingredient);
      if (resolved == null) continue;

      if (resolved.isQb) {
        if (row.qtySource != null) {
          problems.add('$key: "${row.ingredient}" è q.b. ma il CSV porta una '
              'quantità (${row.rawQty}).');
          continue;
        }
        lines.add(PlannedDishLine(ingredientId: resolved.id, qtyBase4: null));
        continue;
      }

      if (row.qtySource == null) {
        problems.add('$key: "${row.ingredient}" non è q.b. ma la '
            'quantita_origine è vuota o non numerica ("${row.rawQty}").');
        continue;
      }
      // `!isFinite`, non solo `<= 0`: `double.parse` accetta "NaN" e
      // "Infinity", e NaN in particolare è falso in OGNI confronto — passava
      // il cancello e finiva memorizzato come qty_base4, da cui l'aggregazione
      // lo propaga a tutta la riga della lista.
      if (!row.qtySource!.isFinite || row.qtySource! <= 0) {
        problems.add('$key: "${row.ingredient}" ha quantita_origine '
            '${row.rawQty} (serve un numero finito > 0).');
        continue;
      }
      if (servings == null || servings <= 0) continue; // already reported

      lines.add(PlannedDishLine(
        ingredientId: resolved.id,
        qtyBase4: scaleToBase4(
          qtySource: row.qtySource!,
          servings: servings,
          roundingKind: resolved.roundingKind,
          unit: resolved.unit,
        ),
      ));
    }

    dishes.add(PlannedDish(
      id: deterministicId(
          kind: 'dish', householdId: householdId, key: key),
      seedKey: key,
      name: r.name,
      alreadyExists: existingDishSeedKeys.contains(key),
      lines: lines,
      portata: r.portata,
      difficulty: r.difficulty,
      timeEstimate: r.timeEstimate,
      recipeUrl: r.recipeUrl,
      recipeSource: recipeSourceKey(r.recipeSource),
    ));
  }

  return RecipeImportPlan(
    problems: problems,
    newIngredients: newIngredients.values.toList(),
    dishes: dishes,
  );
}

String _norm(String s) => normalizeForSearch(s).trim();

// ---------------------------------------------------------------------------
// CSV parsing
// ---------------------------------------------------------------------------

/// A parsed row of `assets/import_ricette.csv`
/// (`seed_key, nome, portata, difficolta, tempo, recipe_url, recipe_source, dosi_per`).
class RecipeImportRow {
  RecipeImportRow({
    required this.seedKey,
    required this.name,
    required this.rawServings,
    this.portata,
    this.difficulty,
    this.timeEstimate,
    this.recipeUrl,
    this.recipeSource,
  });

  final String seedKey;
  final String name;
  final String? portata;
  final String? difficulty;
  final String? timeEstimate;
  final String? recipeUrl;
  final String? recipeSource;

  /// Kept verbatim so a malformed value can be quoted back in the error.
  final String rawServings;

  /// Source servings (`dosi_per`); null when unparseable.
  int? get servings => int.tryParse(rawServings);
}

/// A parsed row of `assets/import_ricette_ingredienti.csv`
/// (`ricetta_seed_key, ingrediente, quantita_origine`; empty quantity = q.b.).
class RecipeImportIngredientRow {
  RecipeImportIngredientRow({
    required this.recipeSeedKey,
    required this.ingredient,
    required this.rawQty,
  });

  final String recipeSeedKey;
  final String ingredient;
  final String rawQty;

  /// Quantity in the recipe's own servings; null when empty (q.b.) or
  /// unparseable — the two cases are told apart by [rawQty].
  double? get qtySource =>
      rawQty.isEmpty ? null : double.tryParse(rawQty.replaceAll(',', '.'));
}

List<RecipeImportRow> parseRecipeImportCsv(String csv) {
  final rows = <RecipeImportRow>[];
  for (final parts in _dataRows(csv)) {
    if (parts.every((c) => c.isEmpty)) continue;
    rows.add(RecipeImportRow(
      seedKey: _cellOr(parts, 0, ''),
      name: _cellOr(parts, 1, ''),
      portata: _cell(parts, 2),
      difficulty: _cell(parts, 3),
      timeEstimate: _cell(parts, 4),
      recipeUrl: _cell(parts, 5),
      recipeSource: _cell(parts, 6),
      rawServings: _cellOr(parts, 7, ''),
    ));
  }
  return rows;
}

List<RecipeImportIngredientRow> parseRecipeImportIngredientsCsv(String csv) {
  final rows = <RecipeImportIngredientRow>[];
  for (final parts in _dataRows(csv)) {
    if (parts.every((c) => c.isEmpty)) continue;
    rows.add(RecipeImportIngredientRow(
      recipeSeedKey: _cellOr(parts, 0, ''),
      ingredient: _cellOr(parts, 1, ''),
      rawQty: _cellOr(parts, 2, ''),
    ));
  }
  return rows;
}

String? _cell(List<String> parts, int i) {
  final v = _cellOr(parts, i, '');
  return v.isEmpty ? null : v;
}

String _cellOr(List<String> parts, int i, String fallback) =>
    i < parts.length ? parts[i] : fallback;

/// Splits a CSV into trimmed cell lists, skipping the header and blank lines.
/// Unlike the seed parsers this understands `"…"` quoting, because
/// `recipe_url` is a middle column and a URL may contain commas.
List<List<String>> _dataRows(String csv) {
  final lines = csv.split('\n').where((l) => l.trim().isNotEmpty).toList();
  return [
    for (var i = 1; i < lines.length; i++) splitCsvLine(lines[i]),
  ];
}

/// Minimal RFC-4180 line splitter: comma-separated, `"` quotes a field, `""`
/// escapes a quote inside one. Cells are trimmed.
@visibleForTesting
List<String> splitCsvLine(String line) {
  final cells = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        buf.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == ',') {
      cells.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  cells.add(buf.toString().trim());
  return cells;
}
