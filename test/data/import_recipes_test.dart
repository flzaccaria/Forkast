import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/import_recipes.dart';
import 'package:forkast/data/repositories/tag_repository.dart';
import 'package:forkast/data/seed_catalog.dart';

/// CSV recipe import (FR-36) against a "PowerSync-style" schema (no DEFAULTs).
///
/// Covers the four acceptance cases from the addendum — (a) import twice → no
/// duplicates, (b) a recipe "per 6" → quantities × 4/6 in base 4, (c) a missing
/// ingredient is created exactly once, (d) two devices importing the same batch
/// converge on one copy — plus the explicit-failure contract for incoherent data
/// and the "existing recipes are never overwritten" rule that keeps imported
/// dishes editable (FR-36(e)).
void main() {
  late AppDatabase db;
  late _BatchRuns batchRuns;
  const householdId = 'hh-1';

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    batchRuns = _BatchRuns();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(batchRuns));
    await exec('''CREATE TABLE ingredient (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, unit TEXT,
      is_qb INTEGER, category TEXT, rounding_kind TEXT,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      always_in_list INTEGER DEFAULT 0, default_qty REAL,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT,
      difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_ingredient (
      id TEXT PRIMARY KEY, dish_id TEXT, ingredient_id TEXT, household_id TEXT,
      qty_base4 REAL, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE tag (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, "group" TEXT,
      color TEXT, sort_order INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_tag (
      id TEXT PRIMARY KEY, dish_id TEXT, tag_id TEXT, household_id TEXT,
      created_at TEXT)''');
  });

  tearDown(() async => db.close());

  Future<void> addIngredient(
    String name, {
    String unit = 'g',
    bool isQb = false,
    String? seedKey,
    String category = 'Dispensa',
  }) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: 'ing-${seedKey ?? name}',
          householdId: householdId,
          name: name,
          unit: isQb ? 'q.b.' : unit,
          isQb: Value(isQb),
          category: Value(category),
          roundingKind: Value(unit == 'pz' ? 'whole' : 'weight'),
          seedKey: Value(seedKey),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<int> count(TableInfo table) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS c FROM ${table.actualTableName}')
        .getSingle();
    return row.read<int>('c');
  }

  // A recipe stated "per 6" so every acceptance test exercises the rescale.
  const recipesCsv =
      'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
      'lasagne-gz,Lasagne alla bolognese,Primo,medio,lento,'
      'https://example.com/lasagne,GialloZafferano,6';

  const mappingCsv = 'ricetta_seed_key,ingrediente,quantita_origine\n'
      'lasagne-gz,Carne macinata,300\n'
      'lasagne-gz,Sale fino,';

  /// Minimal seed catalog the importer resolves *new* ingredients against.
  const catalogCsv = 'nome,reparto,unita,qb,seed_key\n'
      'Carne macinata,Macelleria,g,false,carne-macinata\n'
      'Sale fino,Dispensa,g,true,sale-fino\n'
      'Besciamella,Latticini e uova,ml,false,besciamella';

  Future<RecipeImportResult> import({
    String recipes = recipesCsv,
    String mapping = mappingCsv,
    String catalog = catalogCsv,
  }) =>
      importRecipesFromCsv(
        db,
        householdId,
        recipesCsvOverride: recipes,
        ingredientsCsvOverride: mapping,
        catalogCsvOverride: catalog,
      );

  group('guards and no-ops', () {
    test('an empty batch does nothing', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      final result = await import(
          recipes:
              'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per');
      expect(result.isEmpty, isTrue);
      expect(await count(db.dishes), 0);
    });

    test('an empty local catalog defers the import to the next launch', () async {
      // A freshly paired device before the first sync-down: nothing to resolve
      // names against, so the run is a no-op instead of creating a parallel
      // catalog.
      final result = await import();
      expect(result.isEmpty, isTrue);
      expect(await count(db.dishes), 0);
      expect(await count(db.ingredients), 0);
    });
  });

  group('(a) re-running the import never duplicates', () {
    test('two runs produce one dish, one tag and one set of rows', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');

      final first = await import();
      expect(first.dishesCreated, 1);
      expect(first.dishesSkipped, 0);

      final second = await import();
      expect(second.dishesCreated, 0);
      expect(second.dishesSkipped, 1);

      expect(await count(db.dishes), 1);
      expect(await count(db.dishTags), 1);
      expect(await count(db.tags), 1);
      expect(await count(db.dishIngredients), 2);
    });

    test('an already-seeded dish with the same seed_key is left alone', () async {
      // The regular dish seed (seed_dishes.dart) may have created this recipe
      // already; the import must not add a second row for it.
      final now = DateTime.now().toUtc();
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: 'pre-existing',
            householdId: householdId,
            name: 'Lasagne alla bolognese',
            seedKey: const Value('lasagne-gz'),
            createdAt: now,
            updatedAt: now,
          ));

      final result = await import();
      expect(result.dishesCreated, 0);
      expect(result.dishesSkipped, 1);
      expect(await count(db.dishes), 1);
      expect((await db.select(db.dishes).getSingle()).id, 'pre-existing');
    });

    test('a user edit to an imported dish survives the next import', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();

      // FR-36(e): imported dishes are ordinary and editable.
      await (db.update(db.dishes)
            ..where((d) => d.seedKey.equals('lasagne-gz')))
          .write(const DishesCompanion(name: Value('Lasagne della nonna')));

      await import();
      final dish = await db.select(db.dishes).getSingle();
      expect(dish.name, 'Lasagne della nonna');
    });
  });

  group('(b) source servings are rescaled to base 4', () {
    test('a recipe "per 6" stores qty × 4/6, rounded centrally', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();

      final rows = await db.select(db.dishIngredients).get();
      final meat = rows.firstWhere((r) => r.ingredientId == 'ing-carne-macinata');
      expect(meat.qtyBase4, 200); // 300 × 4/6

      // q.b. entries carry no quantity (FR-2).
      final salt = rows.firstWhere((r) => r.ingredientId == 'ing-sale-fino');
      expect(salt.qtyBase4, isNull);
    });

    test('a recipe already "per 4" is stored verbatim', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await import(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'polpette,Polpette,Secondo,facile,medio,,giallozafferano,4',
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'polpette,Carne macinata,500',
      );
      final row = await db.select(db.dishIngredients).getSingle();
      expect(row.qtyBase4, 500);
    });
  });

  group('(c) missing catalog ingredients are created once', () {
    test('a referenced ingredient absent from the catalog is added', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');

      final result = await import(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Carne macinata,300\n'
            'lasagne-gz,Besciamella,600',
      );
      expect(result.ingredientsCreated, 1);

      final created = await (db.select(db.ingredients)
            ..where((i) => i.seedKey.equals('besciamella')))
          .getSingle();
      // Reparto / unit / q.b. come from the seed catalog, not guessed (FR-5).
      expect(created.name, 'Besciamella');
      expect(created.unit, 'ml');
      expect(created.category, 'Latticini e uova');
      expect(created.isQb, isFalse);
      expect(created.roundingKind, 'volume');

      // 600 ml × 4/6 = 400 ml, rounded by the volume rule.
      final row = await (db.select(db.dishIngredients)
            ..where((r) => r.ingredientId.equals(created.id)))
          .getSingle();
      expect(row.qtyBase4, 400);
    });

    test('re-running does not create the ingredient a second time', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      const mapping = 'ricetta_seed_key,ingrediente,quantita_origine\n'
          'lasagne-gz,Carne macinata,300\n'
          'lasagne-gz,Besciamella,600';

      final first = await import(mapping: mapping);
      expect(first.ingredientsCreated, 1);
      final second = await import(mapping: mapping);
      expect(second.ingredientsCreated, 0);

      expect(
        await (db.select(db.ingredients)
              ..where((i) => i.seedKey.equals('besciamella')))
            .get(),
        hasLength(1),
      );
    });

    test('a RENAMED seeded ingredient is reused via its seed_key', () async {
      // Lo scenario di un household reale: l'utente ha rinominato una voce
      // seedata, quindi la ricerca per nome fallisce. Il seed_key resta la sua
      // identità stabile (L2) — senza questo aggancio l'import creerebbe un
      // doppione accanto alla voce personalizzata.
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale in fiocchi', isQb: true, seedKey: 'sale-fino');

      final result = await import();
      expect(result.ingredientsCreated, 0);
      expect(await count(db.ingredients), 2);
      expect(
        (await db.select(db.dishIngredients).get())
            .map((r) => r.ingredientId)
            .toSet(),
        {'ing-carne-macinata', 'ing-sale-fino'},
      );
    });

    test('resolution is accent- and case-insensitive against the catalog', () async {
      // An existing catalog entry must be reused, never shadowed by a new row.
      await addIngredient('Besciamella', unit: 'ml', seedKey: 'besciamella');
      final result = await import(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,BESCIAMÉLLA,600',
      );
      expect(result.ingredientsCreated, 0);
      expect(await count(db.ingredients), 1);
      expect(
        (await db.select(db.dishIngredients).getSingle()).ingredientId,
        'ing-besciamella',
      );
    });
  });

  group('(d) two devices importing the same batch converge', () {
    test('the ids are deterministic per (household, seed_key)', () async {
      // Device A.
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();
      final aDish = await db.select(db.dishes).getSingle();
      final aRows = await db.select(db.dishIngredients).get();
      final aTag = await db.select(db.tags).getSingle();

      // Device B: a second, independent local database for the same household —
      // no sync, no shared state, only the same CSV batch.
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await exec('''CREATE TABLE ingredient (
        id TEXT PRIMARY KEY, household_id TEXT, name TEXT, unit TEXT,
        is_qb INTEGER, category TEXT, rounding_kind TEXT,
        seed_key TEXT, name_modified INTEGER DEFAULT 0,
        always_in_list INTEGER DEFAULT 0, default_qty REAL,
        created_at TEXT, updated_at TEXT)''');
      await exec('''CREATE TABLE dish (
        id TEXT PRIMARY KEY, household_id TEXT, name TEXT,
        difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT,
        seed_key TEXT, name_modified INTEGER DEFAULT 0,
        created_at TEXT, updated_at TEXT)''');
      await exec('''CREATE TABLE dish_ingredient (
        id TEXT PRIMARY KEY, dish_id TEXT, ingredient_id TEXT, household_id TEXT,
        qty_base4 REAL, created_at TEXT, updated_at TEXT)''');
      await exec('''CREATE TABLE tag (
        id TEXT PRIMARY KEY, household_id TEXT, name TEXT, "group" TEXT,
        color TEXT, sort_order INTEGER, created_at TEXT, updated_at TEXT)''');
      await exec('''CREATE TABLE dish_tag (
        id TEXT PRIMARY KEY, dish_id TEXT, tag_id TEXT, household_id TEXT,
        created_at TEXT)''');
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();

      final bDish = await db.select(db.dishes).getSingle();
      final bRows = await db.select(db.dishIngredients).get();
      final bTag = await db.select(db.tags).getSingle();

      // Same primary keys on both devices → the second upload collides on the
      // PK (class 23, skipped by the connector) and the sync-down leaves ONE row.
      expect(bDish.id, aDish.id);
      expect(bTag.id, aTag.id);
      expect(
        bRows.map((r) => r.id).toSet(),
        aRows.map((r) => r.id).toSet(),
      );
    });

    test('a different household yields different ids', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();
      final first = (await db.select(db.dishes).getSingle()).id;

      await importRecipesFromCsv(db, 'hh-2',
          recipesCsvOverride: recipesCsv,
          ingredientsCsvOverride: mappingCsv,
          catalogCsvOverride: catalogCsv);
      // hh-2's catalog is empty, so that call is a no-op; assert the id function
      // itself is household-scoped via the plan instead.
      final plan = buildRecipeImportPlan(
        householdId: 'hh-2',
        recipes: parseRecipeImportCsv(recipesCsv),
        ingredientRows: parseRecipeImportIngredientsCsv(mappingCsv),
        catalog: const [
          CatalogIngredient(
              id: 'x', name: 'Carne macinata', unit: 'g', isQb: false),
          CatalogIngredient(id: 'y', name: 'Sale fino', unit: 'q.b.', isQb: true),
        ],
        seedCatalog: parseSeedCsv(catalogCsv),
      );
      expect(plan.problems, isEmpty);
      expect(plan.dishes.single.id, isNot(first));
    });
  });

  group('recipe fields are mapped', () {
    test('portata, difficoltà, tempo, url and source land on the dish', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();

      final dish = await db.select(db.dishes).getSingle();
      expect(dish.name, 'Lasagne alla bolognese');
      expect(dish.difficulty, 'medio');
      expect(dish.timeEstimate, 'lento');
      expect(dish.recipeUrl, 'https://example.com/lasagne');
      // Canonicalized to the slug, not stored as typed (FR-35).
      expect(dish.recipeSource, 'giallozafferano');
      expect(dish.seedKey, 'lasagne-gz');
      expect(dish.nameModified, isFalse);

      final tag = await db.select(db.tags).getSingle();
      expect(tag.name, 'Primo');
      expect(tag.tagGroup, TagGroup.portata);
    });

    test('an existing portata tag is reused, not duplicated', () async {
      final now = DateTime.now().toUtc();
      await db.into(db.tags).insert(TagsCompanion.insert(
            id: 'tag-primo',
            householdId: householdId,
            name: 'Primo',
            tagGroup: TagGroup.portata,
            sortOrder: const Value(1),
            createdAt: now,
            updatedAt: now,
          ));
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      await import();

      final tags = await db.select(db.tags).get();
      expect(tags, hasLength(1));
      expect(tags.single.id, 'tag-primo');
      expect((await db.select(db.dishTags).getSingle()).tagId, 'tag-primo');
    });

    test('a URL containing commas survives quoting', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await import(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'x,X,Primo,facile,veloce,'
            '"https://example.com/r?a=1,2&b=3",giallozafferano,4',
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'x,Carne macinata,100',
      );
      expect((await db.select(db.dishes).getSingle()).recipeUrl,
          'https://example.com/r?a=1,2&b=3');
    });
  });

  // On the web every run of consecutive rows sharing one SQL statement is a
  // request to the SQLite worker (`drift_sqlite_async`). Written recipe by
  // recipe the runs broke at every recipe: ~3 requests per recipe instead of 3
  // per block of 200.
  group('rows are written table by table', () {
    test('one run per table in each batch, however many recipes', () async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
      batchRuns.runsPerBatch.clear();

      final result = await import(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'ragu-a,Ragù A,Primo,,,,,4\n'
            'ragu-b,Ragù B,Primo,,,,,4\n'
            'ragu-c,Ragù C,Secondo,,,,,4',
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'ragu-a,Carne macinata,300\n'
            'ragu-a,Sale fino,\n'
            'ragu-b,Carne macinata,200\n'
            'ragu-b,Sale fino,\n'
            'ragu-c,Carne macinata,100\n'
            'ragu-c,Sale fino,',
      );

      expect(result.dishesCreated, 3);
      expect(await count(db.dishIngredients), 6);
      // dish, dish_tag, dish_ingredient. Interleaved per recipe it was 9.
      expect(batchRuns.runsPerBatch, [3]);
    });
  });

  group('incoherent data fails loudly and writes nothing', () {
    setUp(() async {
      await addIngredient('Carne macinata', seedKey: 'carne-macinata');
      await addIngredient('Sale fino', isQb: true, seedKey: 'sale-fino');
    });

    Future<List<String>> problemsOf({
      String recipes = recipesCsv,
      String mapping = mappingCsv,
      String catalog = catalogCsv,
    }) async {
      try {
        await import(recipes: recipes, mapping: mapping, catalog: catalog);
        fail('expected RecipeImportException');
      } on RecipeImportException catch (e) {
        return e.problems;
      }
    }

    test('NaN e Infinity sono respinti, non memorizzati', () async {
      // `double.parse` accetta "NaN" e "Infinity", e NaN è falso in OGNI
      // confronto: passava il cancello `<= 0` e finiva in qty_base4, da dove
      // l'aggregazione lo propagava a tutta la riga della lista.
      for (final bad in ['NaN', 'Infinity', '-Infinity']) {
        final problems = await problemsOf(
          mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
              'lasagne-gz,Carne macinata,$bad',
        );
        expect(problems, hasLength(1), reason: bad);
        expect(await count(db.dishes), 0, reason: bad);
      }
    });

    test('an unresolvable ingredient names itself in the error', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Ingrediente Fantasma,100',
      );
      expect(problems, hasLength(1));
      expect(problems.single, contains('Ingrediente Fantasma'));
      expect(problems.single, contains('seed_ingredienti.csv'));
      // Nothing was written.
      expect(await count(db.dishes), 0);
      expect(await count(db.dishIngredients), 0);
    });

    test('a unit outside the enum is rejected, not coerced (FR-5)', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Farina di riso,100',
        catalog: 'nome,reparto,unita,qb,seed_key\n'
            'Farina di riso,Dispensa,once,false,farina-di-riso',
      );
      expect(problems.single, contains('unità "once"'));
      expect(await count(db.ingredients), 2); // only the two fixtures
    });

    test('a missing reparto is rejected, not guessed', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Farina di riso,100',
        catalog: 'nome,reparto,unita,qb,seed_key\n'
            'Farina di riso,,g,false,farina-di-riso',
      );
      expect(problems.single, contains('senza reparto'));
    });

    test('a non-positive dosi_per is rejected', () async {
      for (final bad in ['0', '-2', '', 'sei']) {
        final problems = await problemsOf(
          recipes:
              'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
              'lasagne-gz,Lasagne,Primo,medio,lento,,giallozafferano,$bad',
        );
        expect(problems.any((p) => p.contains('dosi_per')), isTrue,
            reason: 'dosi_per="$bad" must be reported');
      }
    });

    test('difficoltà / tempo outside their enums are rejected', () async {
      final problems = await problemsOf(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'lasagne-gz,Lasagne,Primo,impossibile,eterno,,giallozafferano,6',
      );
      expect(problems.any((p) => p.contains('difficolta "impossibile"')), isTrue);
      expect(problems.any((p) => p.contains('tempo "eterno"')), isTrue);
    });

    test('a non-http(s) recipe_url is rejected (P2.3 allowlist)', () async {
      final problems = await problemsOf(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'lasagne-gz,Lasagne,Primo,medio,lento,javascript:alert(1),gz,6',
      );
      expect(problems.single, contains('recipe_url'));
    });

    test('a quantity on a q.b. entry is contradictory data', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Carne macinata,300\n'
            'lasagne-gz,Sale fino,10',
      );
      expect(problems.single, contains('è q.b.'));
    });

    test('an empty quantity on a non-q.b. entry is contradictory data', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Carne macinata,',
      );
      expect(problems.single, contains('non è q.b.'));
    });

    test('a duplicate seed_key in the batch is rejected', () async {
      final problems = await problemsOf(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'lasagne-gz,Lasagne,Primo,medio,lento,,gz,6\n'
            'lasagne-gz,Lasagne bis,Primo,medio,lento,,gz,6',
      );
      expect(problems.single, contains('duplicato'));
    });

    test('a mapping row for an unknown recipe is rejected', () async {
      final problems = await problemsOf(
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'lasagne-gz,Carne macinata,300\n'
            'ricetta-inesistente,Carne macinata,300',
      );
      expect(problems.single, contains('ricetta sconosciuta'));
    });

    test('a recipe with no ingredients is rejected', () async {
      final problems = await problemsOf(
          mapping: 'ricetta_seed_key,ingrediente,quantita_origine');
      expect(problems.single, contains('nessun ingrediente'));
    });

    test('a seed_key that is not a slug is rejected', () async {
      final problems = await problemsOf(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'Lasagne GZ!,Lasagne,Primo,medio,lento,,gz,6',
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'Lasagne GZ!,Carne macinata,300',
      );
      expect(problems.any((p) => p.contains('slug')), isTrue);
    });

    test('every problem is reported at once, not just the first', () async {
      final problems = await problemsOf(
        recipes:
            'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
            'a,A,Primo,impossibile,eterno,,gz,0',
        mapping: 'ricetta_seed_key,ingrediente,quantita_origine\n'
            'a,Ingrediente Fantasma,100',
      );
      expect(problems.length, greaterThanOrEqualTo(4));
      expect(RecipeImportException(problems).toString(), contains('problemi'));
    });
  });

  group('splitCsvLine', () {
    test('handles quotes, embedded commas and escaped quotes', () {
      expect(splitCsvLine('a,b,c'), ['a', 'b', 'c']);
      expect(splitCsvLine('a,"b,c",d'), ['a', 'b,c', 'd']);
      expect(splitCsvLine('a,"say ""hi""",c'), ['a', 'say "hi"', 'c']);
      expect(splitCsvLine('a,,c'), ['a', '', 'c']);
      expect(splitCsvLine('  a  , b '), ['a', 'b']);
    });
  });

  // The committed batch's *data* is validated in seed_integrity_test (it runs
  // the same validator over the real assets). This group instead runs the real
  // batch all the way into a database: it is the only place that exercises the
  // deterministic ids at the shipped scale, where a collision would surface as
  // a primary-key failure rather than as a validation problem.
  group('real import assets import cleanly', () {
    test('the whole shipped batch inserts, with no id collisions', () async {
      final catalogCsv = _read('assets/seed_ingredienti.csv');
      final recipesCsv = _read('assets/import_ricette.csv');
      final mappingCsv = _read('assets/import_ricette_ingredienti.csv');

      // Populate the catalog from the real seed so name resolution exercises
      // the shipped data. Ingredients the batch adds itself are left out on
      // purpose — creating them is part of what is under test.
      final now = DateTime.now().toUtc();
      await db.batch((b) {
        for (final r in parseSeedCsv(catalogCsv)) {
          b.insert(
            db.ingredients,
            IngredientsCompanion.insert(
              id: 'ing-${r.seedKey ?? r.name}',
              householdId: householdId,
              name: r.name,
              unit: r.isQb ? 'q.b.' : r.unit,
              isQb: Value(r.isQb),
              category: Value(r.category),
              seedKey: Value(r.seedKey),
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      });

      batchRuns.runsPerBatch.clear();
      final result = await import(
          recipes: recipesCsv, mapping: mappingCsv, catalog: catalogCsv);

      final expected = parseRecipeImportCsv(recipesCsv).length;
      expect(result.dishesCreated, expected);
      expect(await count(db.dishes), expected);

      // At the shipped scale: one batch per block of 200 recipes, and at most
      // one worker request per table in each.
      expect(batchRuns.runsPerBatch, hasLength((expected / 200).ceil()));
      expect(batchRuns.runsPerBatch, everyElement(lessThanOrEqualTo(3)));

      // Equality, not >=: a lost row would mean a silently incomplete recipe.
      expect(await count(db.dishIngredients),
          parseRecipeImportIngredientsCsv(mappingCsv).length);

      // Every dish carries its portata, and the vocabulary stays small.
      expect(await count(db.dishTags), expected);
      expect(await count(db.tags), lessThanOrEqualTo(6));

      // A second run is a no-op: the ids are recomputed, not regenerated.
      final again = await import(
          recipes: recipesCsv, mapping: mappingCsv, catalog: catalogCsv);
      expect(again.dishesCreated, 0);
      expect(again.dishesSkipped, expected);
      expect(await count(db.dishes), expected);
    });
  });
}

String _read(String relativePath) => File(relativePath).readAsStringSync();

/// Records, for every `batch()`, how many runs of consecutive rows share the
/// same SQL. On `drift_sqlite_async` each run is one request to the SQLite
/// worker, which on the web is the expensive part.
class _BatchRuns extends QueryInterceptor {
  final runsPerBatch = <int>[];

  @override
  Future<void> runBatched(
      QueryExecutor executor, BatchedStatements statements) {
    var runs = 0;
    int? previous;
    for (final args in statements.arguments) {
      if (args.statementIndex != previous) runs++;
      previous = args.statementIndex;
    }
    runsPerBatch.add(runs);
    return super.runBatched(executor, statements);
  }
}
