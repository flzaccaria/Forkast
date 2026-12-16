import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/recipe_source.dart';
import 'package:forkast/core/reparto.dart';
import 'package:forkast/core/unit.dart';
import 'package:forkast/data/import_recipes.dart';
import 'package:forkast/data/seed_catalog.dart';
import 'package:forkast/data/seed_dishes.dart' show dishSeedKey;

/// Cross-checks the committed seed assets against each other and against the
/// app's enums, so a broken seed can never reach a device.
///
/// This is the automated version of the ad-hoc validation run when the
/// ingredient/dish/mapping seeds were first authored. Every feature that edits
/// `assets/seed_*.csv` or `assets/seed_translations.json` must keep it green.
///
/// The real asset files are read straight from disk (`flutter test` runs with
/// the package root as the working directory), so this validates exactly what
/// ships — not a fixture. The one exception is the FR-36 recipe batch, which is
/// not in the repository: its checks run on the committed synthetic fixture,
/// and on a real batch only when one is present locally.
void main() {
  final ingredients = parseSeedCsv(_read('assets/seed_ingredienti.csv'));
  final dishes = _parseDishes(_read('assets/seed_piatti_template.csv'));
  final mapping = _parseMapping(_read('assets/seed_piatti_ingredienti_template.csv'));
  final translations =
      jsonDecode(_read('assets/seed_translations.json')) as Map<String, dynamic>;

  final ingredientNames = ingredients.map((r) => r.name).toSet();
  final ingredientKeys =
      ingredients.map((r) => r.seedKey).whereType<String>().toSet();
  final dishNames = dishes.map((d) => d.nome).toSet();

  group('seed integrity — ingredients', () {
    test('every ingredient has a valid unit', () {
      final bad = ingredients
          .where((r) => Unit.tryParse(r.unit) == null)
          .map((r) => '${r.name} -> "${r.unit}"')
          .toList();
      expect(bad, isEmpty, reason: 'invalid units: $bad');
    });

    test('every ingredient reparto is a known department', () {
      final bad = ingredients
          .where((r) => r.category != null && !reparti.contains(r.category))
          .map((r) => '${r.name} -> "${r.category}"')
          .toList();
      expect(bad, isEmpty, reason: 'unknown reparti: $bad');
    });

    test('no duplicate ingredient names', () {
      expect(ingredientNames.length, ingredients.length,
          reason: 'duplicate ingredient names: ${_dupes(ingredients.map((r) => r.name))}');
    });

    test('no duplicate ingredient seed_keys', () {
      final keys = ingredients.map((r) => r.seedKey).whereType<String>().toList();
      expect(keys.toSet().length, keys.length,
          reason: 'duplicate seed_keys: ${_dupes(keys)}');
    });
  });

  group('seed integrity — translations', () {
    test('translations JSON has non-empty it/en/da for every entry', () {
      final bad = <String>[];
      for (final e in translations.entries) {
        final v = e.value as Map<String, dynamic>;
        for (final loc in const ['it', 'en', 'da']) {
          final s = v[loc];
          if (s is! String || s.trim().isEmpty) bad.add('${e.key}.$loc');
        }
      }
      expect(bad, isEmpty, reason: 'missing/empty translations: $bad');
    });

    test('every ingredient seed_key has a translation (all languages)', () {
      final missing = ingredientKeys.where((k) => !translations.containsKey(k)).toList()
        ..sort();
      expect(missing, isEmpty, reason: 'seed_keys without translation: $missing');
    });
  });

  group('seed integrity — dishes', () {
    test('dish difficolta/tempo are valid enum values', () {
      final bad = <String>[];
      for (final d in dishes) {
        if (d.difficolta.isNotEmpty && Difficulty.tryParse(d.difficolta) == null) {
          bad.add('${d.nome}: difficolta "${d.difficolta}"');
        }
        if (d.tempo.isNotEmpty && TimeEstimate.tryParse(d.tempo) == null) {
          bad.add('${d.nome}: tempo "${d.tempo}"');
        }
      }
      expect(bad, isEmpty, reason: 'invalid dish enums: $bad');
    });

    test('no duplicate dish names', () {
      expect(dishNames.length, dishes.length,
          reason: 'duplicate dish names: ${_dupes(dishes.map((d) => d.nome))}');
    });
  });

  // Evenings with nothing to buy: they can be planned but add no list rows. An
  // explicit list, so a dish merely forgotten in the mapping is still an error.
  const dishesWithoutIngredients = {'Leftovers'};

  group('seed integrity — dish/ingredient mapping', () {
    test('every mapping dish exists in the dish template', () {
      final unknown =
          mapping.map((m) => m.dish).where((d) => !dishNames.contains(d)).toSet();
      expect(unknown, isEmpty, reason: 'mapping references unknown dishes: $unknown');
    });

    test('every template dish has at least one ingredient', () {
      final mapped = mapping.map((m) => m.dish).toSet();
      final orphan = dishNames
          .where((d) =>
              !mapped.contains(d) && !dishesWithoutIngredients.contains(d))
          .toSet();
      expect(orphan, isEmpty, reason: 'dishes without ingredients: $orphan');
    });

    test('dishes declared without ingredients exist and really have none', () {
      final mapped = mapping.map((m) => m.dish).toSet();
      expect(dishNames, containsAll(dishesWithoutIngredients));
      expect(mapped.intersection(dishesWithoutIngredients), isEmpty);
    });

    test('every mapping ingredient exists in the catalog (exact name match)', () {
      final unknown = mapping
          .where((m) => !ingredientNames.contains(m.ingredient))
          .map((m) => '${m.dish} -> ${m.ingredient}')
          .toSet();
      expect(unknown, isEmpty, reason: 'mapping references unknown ingredients: $unknown');
    });
  });

  // Difetto segnalato l'08/08/2026: il piatto "Barbeque" portava
  // `Peperoni,250` — 250 **grammi** scritti addosso a un ingrediente che il
  // catalogo conta a **pezzi**. Nulla lo intercettava: unità e ingrediente
  // erano entrambi validi, e il numero è plausibile finché non lo si legge
  // insieme all'unità. In lista diventava "250 pz di peperoni", e la stessa
  // svista era su Zucchine, Melanzane e Lasagne.
  //
  // La sentinella guarda solo il verso `pz`, ed è deliberata: nell'altro verso
  // (una quantità piccola su un ingrediente in grammi — `Carote,2` per dire
  // "2 carote") nessuna soglia separa l'errore dal legittimo, perché 2 g di
  // zenzero grattugiato è una quantità vera. Quei casi si trovano a occhio;
  // questo no, e infatti è sopravvissuto.
  final unitByName = {for (final r in ingredients) r.name: r.unit};

  // Soglia volutamente LARGA: separa l'errore di unità (250, 500) dal
  // conteggio grande ma vero. Margine misurato sugli asset committati — il
  // massimo legittimo è 8 nel seed piatti e 40 nel batch FR-36 (40 fiori di
  // zucca). Non è un limite di ricetta: se un batch futuro ne supera 50 per
  // davvero, si alza la soglia dopo aver *guardato* la riga.
  const maxPezzi = 50;

  List<String> troppiPezzi(
    Iterable<({String dish, String ingredient, String qty})> rows,
  ) {
    final bad = <String>[];
    for (final r in rows) {
      if (unitByName[r.ingredient] != Unit.pezzo.dbValue) continue;
      final q = double.tryParse(r.qty);
      if (q != null && q > maxPezzi) {
        bad.add('${r.dish} -> ${r.ingredient}: ${r.qty} pz');
      }
    }
    return bad;
  }

  group('seed integrity — quantità coerenti con l\'unità', () {
    test('seed piatti: nessuna quantità in grammi su un ingrediente a pezzi', () {
      final bad = troppiPezzi(mapping.map(
          (m) => (dish: m.dish, ingredient: m.ingredient, qty: m.qty)));
      expect(bad, isEmpty,
          reason: 'quantità incompatibili con unità "pz" '
              '(probabilmente grammi): $bad');
    });
  });

  // FR-36: a recipe-import batch (a *separate* asset pair from the run-once
  // seed above) must be valid before it can reach a device. The importer's own
  // validator is the oracle, so these checks can never drift from the rules the
  // import actually enforces — units in the enum, reparto present, dosi_per > 0,
  // difficoltà/tempo in their enums, http(s) URL, every referenced ingredient
  // resolvable, unique slug seed_keys, no q.b. with a quantity.
  //
  // They run on the committed synthetic fixture always, and on the real batch
  // only when it is present locally: it is not in the repository (each
  // deployer generates their own with tool/recipe_import.dart).
  void recipeBatchChecks(String label, String dir, {Object? skip}) {
    group('seed integrity — CSV recipe import (FR-36), $label', () {
      List<RecipeImportRow> recipes() =>
          parseRecipeImportCsv(_read('$dir/import_ricette.csv'));
      List<RecipeImportIngredientRow> ingredientRows() =>
          parseRecipeImportIngredientsCsv(
              _read('$dir/import_ricette_ingredienti.csv'));

      test('the batch passes the importer validator', () {
        final rows = recipes();
        final plan = buildRecipeImportPlan(
          householdId: 'integrity-check',
          recipes: rows,
          ingredientRows: ingredientRows(),
          // Deliberately an EMPTY local catalog: every ingredient a recipe
          // references must be resolvable from `seed_ingredienti.csv` alone,
          // which is the stricter check and the one that holds on a fresh
          // device.
          catalog: const [],
          seedCatalog: ingredients,
        );
        expect(plan.problems, isEmpty,
            reason: '$dir/import_ricette*.csv is invalid:\n'
                '${plan.problems.join("\n")}');
        expect(plan.dishes, hasLength(rows.length));
      }, skip: skip);

      test('nessuna quantità in grammi su un ingrediente a pezzi', () {
        // `quantita_origine` è nelle dosi della ricetta, non in base 4: il
        // riscalo divide per `dosi_per`, quindi il grezzo è il valore più alto
        // possibile e il controllo qui è il più severo dei due.
        final bad = troppiPezzi(ingredientRows().map((r) =>
            (dish: r.recipeSeedKey, ingredient: r.ingredient, qty: r.rawQty)));
        expect(bad, isEmpty,
            reason: 'quantità incompatibili con unità "pz" '
                '(rivedi piece_weights nel mapping locale della sorgente): $bad');
      }, skip: skip);

      test('recipe seed_keys do not collide with the seeded dish catalog', () {
        // A collision is not corruption — the import would skip the recipe as
        // "already present" — but it silently drops a curated recipe, so it
        // must be deliberate, never accidental.
        final seededKeys = dishNames.map(dishSeedKey).toSet();
        final clashing =
            recipes().map((r) => r.seedKey).where(seededKeys.contains).toSet();
        expect(clashing, isEmpty,
            reason: 'import recipes shadowed by seeded dishes: $clashing');
      }, skip: skip);

      test('no recipe seed_key collides with an INGREDIENT seed_key', () {
        // `SeedNameResolver` resolves both ingredients and dishes out of ONE
        // shared seed_key map (assets/seed_translations.json has no type
        // dimension). A recipe sharing a key with an ingredient would therefore
        // render the *ingredient's* translated name in en/da — the dish
        // "Brodo vegetale" would display as "Vegetable stock". Caught here
        // because it is invisible in Italian, where stored name and translation
        // coincide.
        final clashing = recipes()
            .map((r) => r.seedKey)
            .where(ingredientKeys.contains)
            .toSet();
        expect(clashing, isEmpty,
            reason: 'recipe seed_keys shadowed by ingredient translations: '
                '$clashing');
      }, skip: skip);

      test('every recipe source normalizes to a stable key', () {
        final bad = <String>[];
        for (final r in recipes()) {
          final source = r.recipeSource;
          if (source == null) continue;
          final key = recipeSourceKey(source);
          if (key == null) bad.add('${r.seedKey} -> "$source"');
        }
        expect(bad, isEmpty, reason: 'unusable recipe_source values: $bad');
      }, skip: skip);
    });
  }

  recipeBatchChecks('synthetic fixture', 'test/fixtures/recipe_batch');
  recipeBatchChecks(
    'local real batch',
    'assets',
    skip: File(kRecipeBatchAsset).existsSync() &&
            File(kRecipeBatchIngredientsAsset).existsSync()
        ? null
        : 'no real recipe batch in assets/ (it is not in the repository; '
            'generate one with tool/recipe_import.dart to check it)',
  );
}

String _read(String relativePath) => File(relativePath).readAsStringSync();

Iterable<String> _dupes(Iterable<String> values) {
  final seen = <String>{};
  final dupes = <String>{};
  for (final v in values) {
    if (!seen.add(v)) dupes.add(v);
  }
  return dupes;
}

class _Dish {
  _Dish(this.nome, this.difficolta, this.tempo);
  final String nome;
  final String difficolta;
  final String tempo;
}

List<_Dish> _parseDishes(String csv) {
  final rows = _dataRows(csv);
  return [
    for (final parts in rows)
      if (parts.length >= 4) _Dish(parts[0], parts[2], parts[3]),
  ];
}

class _Mapping {
  _Mapping(this.dish, this.ingredient, this.qty);
  final String dish;
  final String ingredient;

  /// Quantità grezza (vuota = q.b.), tenuta com'è per poterla citare nell'errore.
  final String qty;
}

List<_Mapping> _parseMapping(String csv) {
  final rows = _dataRows(csv);
  return [
    for (final parts in rows)
      if (parts.length >= 2)
        _Mapping(parts[0], parts[1], parts.length >= 3 ? parts[2] : ''),
  ];
}

/// Splits a CSV into trimmed cell lists, skipping the header and blank lines.
/// Seed cells never contain commas, so a plain split is sufficient.
List<List<String>> _dataRows(String csv) {
  final lines = csv.split('\n').where((l) => l.trim().isNotEmpty).toList();
  return [
    for (var i = 1; i < lines.length; i++)
      lines[i].split(',').map((c) => c.trim()).toList(),
  ];
}
