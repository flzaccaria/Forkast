import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/reparto.dart';
import 'package:forkast/core/unit.dart';
import 'package:forkast/data/seed_catalog.dart';

/// Cross-checks the committed seed assets against each other and against the
/// app's enums, so a broken seed can never reach a device.
///
/// This is the automated version of the ad-hoc validation run when the
/// ingredient/dish/mapping seeds were first authored. Every feature that edits
/// `assets/seed_*.csv` or `assets/seed_translations.json` must keep it green.
///
/// The real asset files are read straight from disk (`flutter test` runs with
/// the package root as the working directory), so this validates exactly what
/// ships — not a fixture.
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

  group('seed integrity — dish/ingredient mapping', () {
    test('every mapping dish exists in the dish template', () {
      final unknown =
          mapping.map((m) => m.dish).where((d) => !dishNames.contains(d)).toSet();
      expect(unknown, isEmpty, reason: 'mapping references unknown dishes: $unknown');
    });

    test('every template dish has at least one ingredient', () {
      final mapped = mapping.map((m) => m.dish).toSet();
      final orphan = dishNames.where((d) => !mapped.contains(d)).toSet();
      expect(orphan, isEmpty, reason: 'dishes without ingredients: $orphan');
    });

    test('every mapping ingredient exists in the catalog (exact name match)', () {
      final unknown = mapping
          .where((m) => !ingredientNames.contains(m.ingredient))
          .map((m) => '${m.dish} -> ${m.ingredient}')
          .toSet();
      expect(unknown, isEmpty, reason: 'mapping references unknown ingredients: $unknown');
    });
  });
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
  _Mapping(this.dish, this.ingredient);
  final String dish;
  final String ingredient;
}

List<_Mapping> _parseMapping(String csv) {
  final rows = _dataRows(csv);
  return [
    for (final parts in rows)
      if (parts.length >= 2) _Mapping(parts[0], parts[1]),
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
