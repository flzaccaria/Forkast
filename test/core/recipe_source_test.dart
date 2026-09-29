import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/recipe_source.dart';

/// FR-35: `dish.recipe_source` is a controlled-but-extensible vocabulary.
/// These tests pin both halves of that promise — known sources canonicalize and
/// get a curated label, unknown ones are accepted and rendered readably — so a
/// new site never needs a migration or a code change.
void main() {
  group('recipeSourceKey', () {
    test('slugifies and folds spelling variants onto one known key', () {
      for (final raw in [
        'GialloZafferano',
        'Giallo Zafferano',
        'giallo-zafferano',
        '  giallozafferano  ',
        'Giallo  Zafferano!',
      ]) {
        expect(recipeSourceKey(raw), 'giallozafferano', reason: 'from "$raw"');
      }
    });

    test('strips accents like the rest of the slug convention', () {
      expect(recipeSourceKey("Cucchiaio d'Argento"), 'cucchiaiodargento');
      expect(recipeSourceKey('Ricettè della Nonna'), 'ricettedellanonna');
    });

    test('keeps an unknown source as its own slug (extensible, no allowlist)', () {
      expect(recipeSourceKey('Ricette di mamma'), 'ricette-di-mamma');
      expect(recipeSourceKey('Some New Site'), 'some-new-site');
    });

    test('null/empty/punctuation-only input yields null', () {
      expect(recipeSourceKey(null), isNull);
      expect(recipeSourceKey(''), isNull);
      expect(recipeSourceKey('   '), isNull);
      expect(recipeSourceKey('---'), isNull);
    });

    test('is idempotent — re-keying a stored key is a no-op', () {
      for (final raw in ['GialloZafferano', 'Ricette di mamma', 'Misya']) {
        final key = recipeSourceKey(raw)!;
        expect(recipeSourceKey(key), key);
      }
    });
  });

  group('recipeSourceLabel', () {
    test('known keys get the curated label', () {
      expect(recipeSourceLabel('giallozafferano'), 'GialloZafferano');
      expect(recipeSourceLabel('cucchiaiodargento'), "Cucchiaio d'Argento");
      // FR-37.9: the Danish sources of the import.
      expect(recipeSourceLabel('valdemarsro'), 'Valdemarsro');
      expect(recipeSourceLabel('arla'), 'Arla');
    });

    test('unknown keys are humanized, never shown as a raw slug', () {
      expect(recipeSourceLabel('ricette-di-mamma'), 'Ricette Di Mamma');
      expect(recipeSourceLabel('newsite'), 'Newsite');
    });
  });

  group('compareRecipeSources', () {
    test('curated sources first (declaration order), then alphabetical', () {
      final sources = ['zzz-blog', 'misya', 'aaa-blog', 'giallozafferano'];
      sources.sort(compareRecipeSources);
      expect(sources, ['giallozafferano', 'misya', 'aaa-blog', 'zzz-blog']);
    });
  });

  group('round-trip editor (label → key)', () {
    // L'editor mostra la label curata e al salvataggio ri-normalizza quel
    // testo. Per 'famiglia' la label ("Ricetta di famiglia") non coincide con
    // la chiave: senza il fold label→key, riaprire e salvare un piatto senza
    // toccare nulla ne corrompeva la sorgente in `ricetta-di-famiglia` e il
    // filtro si sdoppiava in due chip per la stessa fonte.
    test('recipeSourceKey(recipeSourceLabel(k)) == k per OGNI sorgente nota',
        () {
      for (final key in knownRecipeSources.keys) {
        expect(recipeSourceKey(recipeSourceLabel(key)), key,
            reason: 'round-trip rotto per "$key"');
      }
    });
  });
}
