import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/diacritics.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/reparto.dart';
import 'package:forkast/core/unit.dart';

import '../../tool/recipe_import/catalog.dart';
import '../../tool/recipe_import/mapping.dart';

/// Cross-checks the per-source mappings (tool/mappings/*.json: the committed
/// template, and the local ones where present)
/// against the catalog and the app's enums, the way seed_integrity_test does
/// for the assets: a broken mapping must fail here, not in a batch run.
void main() {
  final sources = [
    for (final f in Directory('tool/mappings').listSync().whereType<File>())
      if (f.path.endsWith('.json') && !f.path.endsWith('_base.json'))
        f.uri.pathSegments.last.replaceAll('.json', ''),
  ]..sort();
  final translations = jsonDecode(
          File('assets/seed_translations.json').readAsStringSync())
      as Map<String, dynamic>;
  const portate = {'Antipasto', 'Primo', 'Secondo', 'Contorno', 'Unico', 'Dolce'};

  test('the committed template is among the mappings checked', () {
    // The real per-site mappings are local (git-ignored); when present they
    // are checked too, by the same rules.
    expect(sources, contains('example'));
  });

  for (final source in sources) {
    group('mapping $source', () {
      final m = SourceMapping.load(source);
      final catalog = Catalog.load(File('assets/seed_ingredienti.csv'), m,
          translations: File('assets/seed_translations.json'));

      test('every alias points to a catalog entry or a proposed one', () {
        final bad = m.rawAliases.entries
            .where((e) => catalog.lookup(e.value) == null)
            .map((e) => '${e.key} -> ${e.value}')
            .toList();
        expect(bad, isEmpty);
      });

      test('an alias never shadows an exact Danish catalog name', () {
        // Only a Danish mapping matches by Danish catalog name.
        if (m.language != 'da') return;
        // If "løg" were aliased, the alias would silently override the
        // catalog's own Danish name — curation that looks like a fix but
        // changes a correct match.
        final shadowing = m.rawAliases.entries
            .where((e) => catalog.lookupDanish(e.key) != null &&
                catalog.lookupDanish(e.key)!.nome != e.value)
            .map((e) => '${e.key}: alias ${e.value}, '
                'catalog ${catalog.lookupDanish(e.key)!.nome}')
            .toList();
        expect(shadowing, isEmpty);
      });

      test('proposed ingredients are complete and valid', () {
        for (final n in m.newIngredients) {
          expect(Unit.tryParse(n.unita), isNotNull, reason: n.nome);
          expect(reparti, contains(n.reparto), reason: n.nome);
          expect([n.nome, n.en, n.da].every((s) => s.trim().isNotEmpty), isTrue,
              reason: '${n.nome}: it/en/da required');
          expect(n.seedKey, slugify(n.seedKey), reason: '${n.nome}: slug');
          final existing = translations[n.seedKey] as Map?;
          expect(existing == null || existing['it'] == n.nome, isTrue,
              reason: '${n.seedKey} already names "${existing?['it']}"');
        }
      });

      test('categories map to real portate', () {
        for (final e in m.categories.entries) {
          expect(portate, contains(e.value), reason: e.key);
        }
      });

      test('difficulties map to the enum', () {
        for (final e in m.difficulties.entries) {
          expect(Difficulty.values.map((d) => d.dbValue), contains(e.value),
              reason: e.key);
        }
      });

      test('densities, piece weights and fallbacks name catalog entries', () {
        final bad = [
          ...m.rawDensities.keys,
          ...m.rawQbFallback.keys
              .where((k) => !m.inheritedQbFallback.contains(k)),
        ].where((k) => catalog.lookup(k) == null).toList();
        expect(bad, isEmpty);
      });

      test('Danish mappings measure volume→weight only with a density', () {
        if (m.language == 'da') expect(m.requireDensity, isTrue);
      });
    });
  }
}
