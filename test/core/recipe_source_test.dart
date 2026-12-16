import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/recipe_source.dart';

/// FR-35: `dish.recipe_source` is a controlled-but-extensible vocabulary.
/// These tests pin both halves of that promise — known sources canonicalize and
/// get a curated label, unknown ones are accepted and rendered readably — so a
/// new site never needs a migration or a code change.
void main() {
  group('recipeSourceKey', () {
    test('slugifies and folds spelling variants onto a source already there',
        () {
      for (final raw in [
        'RicetteDiMamma',
        'Ricette di Mamma',
        'ricette-di-mamma',
        '  ricettedimamma  ',
        'Ricette  di  Mamma!',
      ]) {
        expect(recipeSourceKey(raw, existing: const ['ricettedimamma']),
            'ricettedimamma',
            reason: 'from "$raw"');
      }
    });

    test('the fold works the other way round too', () {
      expect(recipeSourceKey('RicetteDiMamma', existing: const ['ricette-di-mamma']),
          'ricette-di-mamma');
    });

    test('folds onto the known family source by key or by label', () {
      for (final raw in ['famiglia', 'Famiglia', 'Ricetta di famiglia',
          'ricetta di famiglia', 'RicettaDiFamiglia']) {
        expect(recipeSourceKey(raw), 'famiglia', reason: 'from "$raw"');
      }
    });

    test('strips accents like the rest of the slug convention', () {
      expect(recipeSourceKey('Ricettè della Nonna'), 'ricette-della-nonna');
    });

    test('keeps an unknown source as its own slug (extensible, no allowlist)', () {
      expect(recipeSourceKey('Ricette di mamma'), 'ricette-di-mamma');
      expect(recipeSourceKey('Some New Site'), 'some-new-site');
      expect(recipeSourceKey('Some New Site', existing: const ['other-site']),
          'some-new-site');
    });

    test('null/empty/punctuation-only input yields null', () {
      expect(recipeSourceKey(null), isNull);
      expect(recipeSourceKey(''), isNull);
      expect(recipeSourceKey('   '), isNull);
      expect(recipeSourceKey('---'), isNull);
    });

    test('is idempotent — re-keying a stored key is a no-op', () {
      for (final raw in ['Ricetta di famiglia', 'Ricette di mamma', 'Blog']) {
        final key = recipeSourceKey(raw)!;
        expect(recipeSourceKey(key), key);
        expect(recipeSourceKey(key, existing: [key]), key);
      }
    });
  });

  group('recipeSourceLabel', () {
    test('known keys get the curated label', () {
      expect(recipeSourceLabel('famiglia'), 'Ricetta di famiglia');
    });

    test('unknown keys are humanized, never shown as a raw slug', () {
      expect(recipeSourceLabel('ricette-di-mamma'), 'Ricette Di Mamma');
      expect(recipeSourceLabel('newsite'), 'Newsite');
    });
  });

  group('compareRecipeSources', () {
    test('curated sources first (declaration order), then alphabetical', () {
      final sources = ['zzz-blog', 'famiglia', 'aaa-blog', 'mamma'];
      sources.sort(compareRecipeSources);
      expect(sources, ['famiglia', 'aaa-blog', 'mamma', 'zzz-blog']);
    });
  });

  group('round-trip editor (label → key)', () {
    // L'editor mostra la label e al salvataggio ri-normalizza quel testo. Per
    // 'famiglia' la label ("Ricetta di famiglia") non coincide con la chiave:
    // senza il fold label→key, riaprire e salvare un piatto senza toccare
    // nulla ne corrompeva la sorgente in `ricetta-di-famiglia` e il filtro si
    // sdoppiava in due chip per la stessa fonte.
    test('recipeSourceKey(recipeSourceLabel(k)) == k per OGNI sorgente nota',
        () {
      for (final key in knownRecipeSources.keys) {
        expect(recipeSourceKey(recipeSourceLabel(key)), key,
            reason: 'round-trip rotto per "$key"');
      }
    });

    test('anche per una sorgente sconosciuta (label umanizzata)', () {
      for (final key in ['ricette-di-mamma', 'sitoricette', 'sito-b']) {
        expect(recipeSourceKey(recipeSourceLabel(key), existing: [key]), key,
            reason: 'round-trip rotto per "$key"');
        expect(recipeSourceKey(recipeSourceLabel(key)), key,
            reason: 'round-trip rotto per "$key" senza sorgenti note');
      }
    });
  });
}
