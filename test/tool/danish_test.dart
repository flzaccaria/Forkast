import 'package:flutter_test/flutter_test.dart';

import '../../tool/recipe_import/danish.dart';

/// The Danish grammar of ingredient lines (FR-37.2/37.4/37.5): splitting
/// "500 g hakket svinekød" into quantity and name, reading "1½ dl" and
/// "1 dåse (ca. 140 g)", recognizing accompaniment sections. What the
/// measures MEAN (spsk = 12 g…) lives in the per-source mapping and is tested
/// in recipe_import_test.dart.
void main() {
  group('normalizeDanishNumbers', () {
    test('mixed fractions are summed, not read as two numbers', () {
      // The Italian parser keeps the LAST number: "1 0.5 dl" would be 50 ml.
      expect(normalizeDanishNumbers('1½ dl'), '1.5 dl');
      expect(normalizeDanishNumbers('3½ spsk'), '3.5 spsk');
      expect(normalizeDanishNumbers('1 ½ tsk'), '1.5 tsk');
    });

    test('lone fractions, slashes and decimal commas', () {
      expect(normalizeDanishNumbers('½ tsk'), '0.5 tsk');
      expect(normalizeDanishNumbers('¾ tsk'), '0.75 tsk');
      expect(normalizeDanishNumbers('1/2 dl'), '0.5 dl');
      expect(normalizeDanishNumbers('1,5 kg'), '1.5 kg');
    });
  });

  group('splitDanishLine', () {
    void expectSplit(String line, String qty, String name) {
      final s = splitDanishLine(line);
      expect((s.qty, s.name), (qty, name), reason: line);
    }

    test('number + unit + name', () {
      expectSplit('500 g hakket svinekød', '500 g', 'hakket svinekød');
      expectSplit('2 spsk hvedemel', '2 spsk', 'hvedemel');
      expectSplit('½ tsk stødt spidskommen', '½ tsk', 'stødt spidskommen');
      expectSplit('1½ dl oksebouillon', '1½ dl', 'oksebouillon');
      expectSplit('2 fed hvidløg, finthakket', '2 fed', 'hvidløg, finthakket');
      expectSplit('2 dåser kidneybønner', '2 dåser', 'kidneybønner');
      expectSplit('2 stk. gulerødder', '2 stk.', 'gulerødder');
    });

    test('a word after the number is part of the name unless it is a unit', () {
      expectSplit('1 løg, finthakket', '1', 'løg, finthakket');
      expectSplit('1 rød chili', '1', 'rød chili');
    });

    test('no quantity at all', () {
      expectSplit('salt og friskkværnet peber', '', 'salt og friskkværnet peber');
    });

    test('an article counts as 1 only before a unit', () {
      expectSplit('en håndfuld persille', 'en håndfuld', 'persille');
      expectSplit('et æble', '', 'et æble');
    });

    test('a weight hint in the name moves to the quantity', () {
      expectSplit('1 dåse hakkede tomater (à 400 g)', '1 dåse (à 400 g)',
          'hakkede tomater');
    });
  });

  group('moveWeightHint', () {
    test('Arla writes the hint in the name: it moves to the quantity', () {
      final s = moveWeightHint(
          const SplitLine('1 dåse', 'Koncentreret tomatpuré (ca. 140 g)'));
      expect((s.qty, s.name), ('1 dåse (ca. 140 g)', 'Koncentreret tomatpuré'));
    });

    test('a bare count gains the hint', () {
      final s = moveWeightHint(const SplitLine('1', 'Hakket løg (ca. 100 g)'));
      expect((s.qty, s.name), ('1 (ca. 100 g)', 'Hakket løg'));
    });

    test('parentheses without a unit stay in the name (they are notes)', () {
      for (final name in ['Strimlet savojkål (ca. 300)', 'Citronskal (usprøjtet)']) {
        final s = moveWeightHint(SplitLine('300 g', name));
        expect(s.name, name);
        expect(s.qty, '300 g');
      }
    });
  });

  group('parseDanishQty', () {
    test('metric weight and volume', () {
      final g = parseDanishQty('500 g')!;
      expect((g.metricGrams, g.metricIsVolume), (500, false));
      final dl = parseDanishQty('1½ dl')!;
      expect((dl.metricGrams, dl.metricIsVolume), (150, true));
      final l = parseDanishQty('½ liter')!;
      expect((l.metricGrams, l.metricIsVolume), (500, true));
      expect(parseDanishQty('1 kg')!.metricGrams, 1000);
    });

    test('kitchen measures keep their count', () {
      final p = parseDanishQty('3½ spsk')!;
      expect((p.measure, p.count), ('spsk', 3.5));
      expect(parseDanishQty('½ tsk')!.measure, 'tsk');
      expect(parseDanishQty('2 fed')!.measure, 'fed');
      expect(parseDanishQty('2 dåser')!.measure, 'dåse');
      expect(parseDanishQty('1 håndfuld')!.measure, 'håndfuld');
    });

    test('stk is an explicit piece count, never "grams lost"', () {
      final p = parseDanishQty('2 stk.')!;
      expect((p.count, p.pieceUnit, p.measure), (2, true, null));
    });

    test('a bare number is a count', () {
      final p = parseDanishQty('15')!;
      expect((p.count, p.pieceUnit), (15, false));
    });

    test('weight hint: total of the line by default', () {
      final p = parseDanishQty('1 dåse (ca. 140 g)')!;
      expect((p.measure, p.count, p.hintGrams, p.hintPerUnit),
          ('dåse', 1, 140, false));
      final q = parseDanishQty('5 (ca. 300 g)')!;
      expect((q.count, q.hintGrams), (5, 300));
    });

    test('weight hint with "à" is per unit', () {
      final p = parseDanishQty('2 dåser (à 400 g)')!;
      expect((p.count, p.hintGrams, p.hintPerUnit), (2, 400, true));
    });

    test('a hint next to an explicit weight is kept as secondary data', () {
      final p = parseDanishQty('60 g (ca. 1 dl)')!;
      expect((p.metricGrams, p.metricIsVolume), (60, false));
      expect((p.hintGrams, p.hintIsVolume), (100, true));
    });

    test('a pinch ("nip", "drys", "knivspids") is a q.b. measure', () {
      for (final q in ['1 nip', 'et drys', '1 knivspids']) {
        expect(parseDanishQty(q)!.measure, 'knivspids', reason: q);
      }
    });

    test('empty or vague reads as q.b.', () {
      expect(parseDanishQty('')!.qb, isTrue);
      expect(parseDanishQty('lidt')!.qb, isTrue);
      expect(parseDanishQty('evt.')!.qb, isTrue);
    });

    test('size words between the number and the unit are skipped', () {
      final p = parseDanishQty('1 lille dåse')!;
      expect((p.measure, p.count), ('dåse', 1));
      expect(parseDanishQty('2 store fed')!.measure, 'fed');
    });

    test('"saft af ½" is half a piece: the use is not the quantity', () {
      final p = parseDanishQty('saft af ½')!;
      expect((p.count, p.measure), (0.5, null));
      expect(parseDanishQty('fintrevet skal af 1')!.count, 1);
      expect(parseDanishQty('skallen af ½')!.count, 0.5); // definite form
    });

    test('"ca." in front of the number is not a word', () {
      final p = parseDanishQty('ca. 300 g')!;
      expect((p.metricGrams, p.metricIsVolume), (300, false));
    });

    test('"saften fra ½" reads like "saft af ½"', () {
      expect(parseDanishQty('saften fra ½')!.count, 0.5);
      expect(parseDanishQty('fintrevet skal og saft fra 1')!.count, 1);
    });

    test('a range takes the upper bound', () {
      expect(parseDanishQty('2-3 spsk')!.count, 3);
    });

    test('unreadable is null (the recipe will be discarded)', () {
      expect(parseDanishQty('nogle stykker'), isNull);
    });
  });

  group('isAccompanimentSection (FR-37.5)', () {
    test('explicit accompaniment headings', () {
      for (final t in ['Tilbehør', 'tilbehør:', 'Til servering', 'Server med',
          'Forslag til tilbehør']) {
        expect(isAccompanimentSection(t), isTrue, reason: t);
      }
    });

    test('named parts of the dish are kept', () {
      for (final t in [null, '', 'Kødsauce', 'Mornaysauce', 'Karrysauce',
          'Grov selleri-kartoffelmos']) {
        expect(isAccompanimentSection(t), isFalse, reason: '$t');
      }
    });
  });

  group('unitFromName (Arla writes the measure in the name)', () {
    bool filler(String w) => {'små', 'hakkede', 'store'}.contains(w);

    test('a measure after adjectives moves to the quantity', () {
      final s = unitFromName(const SplitLine('2', 'Små hakkede fed hvidløg'), filler);
      expect((s.qty, s.name), ('2 fed', 'Små hakkede hvidløg'));
    });

    test('no count means one', () {
      final s = unitFromName(const SplitLine('', 'Fed hvidløg'), filler);
      expect((s.qty, s.name), ('1 Fed', 'hvidløg'));
    });

    test('a quantity that already has a unit is left alone', () {
      final s = unitFromName(const SplitLine('2 spsk', 'fed ost'), filler);
      expect((s.qty, s.name), ('2 spsk', 'fed ost'));
    });

    test('a whole line in the name with no quantity is split first', () {
      final s = unitFromName(
          const SplitLine('', '1 lille dåse kokosmælk'), (w) => w == 'lille');
      expect((s.qty, s.name), ('1 dåse', 'lille kokosmælk'));
    });

    test('a quantity with only a size word still gets the measure', () {
      // "2 store" has letters but no unit: the "fed" in the name is the unit.
      final s = unitFromName(const SplitLine('2 store', 'Fed hvidløg'), filler);
      expect((s.qty, s.name), ('2 store Fed', 'hvidløg'));
      expect(parseDanishQty(s.qty)!.measure, 'fed');
    });

    test('a hint-only quantity does not stop the name from being split', () {
      final s = unitFromName(
          const SplitLine('(ca. 165 ml)', '1 lille dåse kokosmælk'),
          (w) => w == 'lille');
      expect((s.qty, s.name), ('1 dåse (ca. 165 ml)', 'lille kokosmælk'));
    });

    test('an article before the measure in the name ("evt. et nip groft salt")',
        () {
      // The filler test sees tokens without their dot ("evt"), as in the
      // resolver, where it is `_isDescriptor`.
      final s = unitFromName(
          const SplitLine('', 'evt. et nip groft salt'), (w) => w == 'evt');
      expect((s.qty, s.name), ('1 nip', 'evt. groft salt'));
      expect(parseDanishQty(s.qty)!.measure, 'knivspids');
    });

    test('"<measure> af" is dropped when the quantity has its own unit', () {
      final s = unitFromName(
          const SplitLine('1 håndfuld', 'blade af bredbladet persille'), filler);
      expect((s.qty, s.name), ('1 håndfuld', 'bredbladet persille'));
    });

    test('"kviste af persille" with a bare count: measure moves, "af" goes', () {
      final s = unitFromName(const SplitLine('3', 'kviste af persille'), filler);
      expect((s.qty, s.name), ('3 kviste', 'persille'));
    });

    test('a measure word after the noun is not a measure', () {
      for (final l in [const SplitLine('1', 'løg'),
          const SplitLine('', 'salt og peber'),
          const SplitLine('3', 'tomater i skiver')]) {
        final s = unitFromName(l, filler);
        expect((s.qty, s.name), (l.qty, l.name));
      }
    });
  });

  group('danishInflections', () {
    test('regular singular ↔ plural', () {
      expect(danishInflections('citron'), contains('citroner'));
      expect(danishInflections('porre'), contains('porrer'));
      expect(danishInflections('avocadoer'), contains('avocado'));
      expect(danishInflections('æbler'), contains('æble'));
    });

    test('never the word itself, never a stub', () {
      expect(danishInflections('løg'), isNot(contains('løg')));
      expect(danishInflections('ris').every((v) => v.length >= 3), isTrue);
    });
  });

  group('cleanDanishName', () {
    test('a comma after adjectives only does not cut the name away', () {
      bool filler(String w) => {'kolde', 'kogte'}.contains(w);
      expect(cleanDanishName('Kolde, kogte kartofler i skiver', isFiller: filler),
          'kogte kartofler i skiver');
    });

    test('a hyphenated pair is one adjective, not two ingredients', () {
      expect(cleanDanishName('Skind- og benfri laksefileter'), 'benfri laksefileter');
      expect(cleanDanishName('Fint- eller groftrevne radiser'), 'groftrevne radiser');
    });

    test('a URL pasted into the name is removed', () {
      expect(
          cleanDanishName(
              'Piskefløde https://www.arla.dk/opskrifter/fiskefileter-og-gronsager/'),
          'Piskefløde');
    });

    test('a decimal comma in a percentage does not cut the name', () {
      expect(cleanDanishName('Hytteost eller kvark 0,3%'), 'Hytteost eller kvark');
    });

    test('drops notes, preparation after a comma, and percentages', () {
      expect(cleanDanishName('løg, finthakket'), 'løg');
      expect(cleanDanishName('kidneybønner, drænede og skyllede'), 'kidneybønner');
      expect(cleanDanishName('Fintrevet citronskal (usprøjtet)'),
          'Fintrevet citronskal');
      expect(cleanDanishName('Fuldkornsris - koges'), 'Fuldkornsris');
      expect(cleanDanishName('cremefraiche 18 %'), 'cremefraiche');
    });
  });
}
