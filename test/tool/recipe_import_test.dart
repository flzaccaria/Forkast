import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/recipe_import/catalog.dart';
import '../../tool/recipe_import/generator.dart' show PreservedRows, splitCsv;
import '../../tool/recipe_import/mapping.dart';
import '../../tool/recipe_import/quantity.dart';
import '../../tool/recipe_import/report.dart';
import '../../tool/recipe_import/resolver.dart';

/// The source-agnostic recipe batch generator (FR-37.1/37.3/37.4/37.8):
/// seed-key namespacing, Danish name resolution and Danish unit conversion.
///
/// Uses a small temporary mapping + catalog so each rule is tested on its
/// own, independent of the curated data in tool/mappings/. The GialloZafferano
/// path is pinned by [recipeSeedKey] over every shipped key and by a few
/// Italian conversions whose values predate the refactor.
void main() {
  late Directory tmp;
  late SourceMapping da;
  late Catalog catalog;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('forkast_recipe_import_test');
    File('${tmp.path}/catalog.csv').writeAsStringSync('''
nome,reparto,unita,qb,seed_key
Farina 00,Dispensa,g,false,farina-00
Latte,Latticini e uova,l,false,latte
Burro,Latticini e uova,g,false,burro
Cipolle,Ortofrutta,pz,false,cipolle
Aglio,Ortofrutta,pz,false,aglio
Carote,Ortofrutta,g,false,carote
Limoni,Ortofrutta,pz,false,limoni
Sale fino,Dispensa,g,true,sale-fino
Pepe nero,Dispensa,g,true,pepe-nero
Coriandolo,Ortofrutta,pz,true,coriandolo
Carne di maiale,Macelleria,g,false,carne-di-maiale
Carne macinata mista,Macelleria,g,false,carne-macinata-mista
Concentrato di pomodoro,Dispensa,g,false,concentrato-di-pomodoro
Fiocchi di avena,Dispensa,g,false,fiocchi-di-avena
Panna fresca,Latticini e uova,ml,false,panna-fresca
Pere,Ortofrutta,pz,false,pere
Lampadine,Altro,pz,false,lampadine
Spugne,Cura della casa,pz,false,spugne
Fagioli in scatola,Dispensa,g,false,fagioli-in-scatola
Fagiolini,Ortofrutta,g,false,fagiolini
''');
    File('${tmp.path}/translations.json').writeAsStringSync(jsonEncode({
      'farina-00': {'da': 'Hvedemel'},
      'latte': {'da': 'Mælk'},
      'burro': {'da': 'Smør'},
      'cipolle': {'da': 'Løg'},
      'aglio': {'da': 'Hvidløg'},
      'carote': {'da': 'Gulerødder'},
      'limoni': {'da': 'Citroner'},
      'sale-fino': {'da': 'Fint salt'},
      'pepe-nero': {'da': 'Sort peber'},
      'coriandolo': {'da': 'Koriander'},
      'carne-di-maiale': {'da': 'Svinekød'},
      'carne-macinata-mista': {'da': 'Blandingsfars'},
      'concentrato-di-pomodoro': {'da': 'Tomatpuré'},
      'fiocchi-di-avena': {'da': 'Havregryn'},
      'panna-fresca': {'da': 'Piskefløde'},
      'pere': {'da': 'Pærer'},
      'lampadine': {'da': 'Pærer'},
      'spugne': {'da': 'Svampe'},
      'fagioli-in-scatola': {'da': 'Bønner på dåse'},
      'fagiolini': {'da': 'Grønne bønner'},
    }));
    File('${tmp.path}/base.json').writeAsStringSync(jsonEncode({
      'piece_weights': {'Cipolle': 150, 'Aglio': 60, 'Limoni': 120},
      'qb_fallback': {'Limoni': 1, 'Farina 00': 50},
    }));
    final daJson = {
      'language': 'da',
      'inherit': {
        'from': 'base.json',
        'keys': ['piece_weights', 'qb_fallback'],
      },
      'categories': {'Aftensmad': 'Unico', 'Hovedretter': 'Unico'},
      'difficulties': <String, String>{},
      'time_thresholds': [30, 60],
      'bare_number_grams_threshold': 50,
      'skip_names': ['vand'],
      'require_density': true,
      'densities': {'Fiocchi di avena': 0.4},
      'measures': {
        'spsk': {'grams': 12, 'ml': 15},
        'tsk': {'qb': true},
        'fed': {'grams': 5},
        'dåse': {'grams': 400},
      },
      'piece_weights': <String, num>{},
      'qb_fallback': <String, num>{},
      'descriptor_words': ['hakket', 'hakkede', 'finthakket', 'friskkværnet',
          'stødt', 'tørret', 'kogende', 'koncentreret', 'små', 'dampede',
          'grønne'],
      'descriptor_guards': {
        'hakket': ['Macelleria'],
      },
      'aliases': {
        'salt': 'Sale fino',
        'peber': 'Pepe nero',
        'citronsaft': 'Limoni',
        'hakket svinekød': 'Carne macinata mista',
        'kidneybønner': 'Fagioli in scatola',
        'bønner': 'Fagioli in scatola',
      },
      'new_ingredients': [
        {
          'nome': 'Cumino',
          'reparto': 'Dispensa',
          'unita': 'g',
          'qb': true,
          'seed_key': 'cumino',
          'en': 'Cumin',
          'da': 'Spidskommen',
        },
      ],
    };
    File('${tmp.path}/da.json').writeAsStringSync(jsonEncode(daJson));
    // Same mapping without the minced-pork alias: exercises the guard.
    File('${tmp.path}/da_no_mince_alias.json').writeAsStringSync(jsonEncode({
      ...daJson,
      'aliases': {...(daJson['aliases'] as Map)}..remove('hakket svinekød'),
    }));
    da = SourceMapping.load('testsite', path: '${tmp.path}/da.json');
    catalog = Catalog.load(File('${tmp.path}/catalog.csv'), da,
        translations: File('${tmp.path}/translations.json'));
  });

  tearDownAll(() => tmp.deleteSync(recursive: true));

  /// Resolves a one-line Danish recipe and returns its trace.
  RecipeTrace resolveLines(List<List<String>> lines,
      {int people = 4, Object category = 'Aftensmad'}) {
    final traces = <RecipeTrace>[];
    Resolver(
      catalog: catalog,
      mapping: da,
      report: Report(),
      seededDishKeys: const {},
      traces: traces,
    ).resolve({
      'source': 'testsite',
      'title': 'Test ${lines.hashCode}',
      'category': category,
      'ingredients': lines,
      'url': 'https://example.dk/x/',
      'people': people,
      'time': 40,
    }, {});
    return traces.single;
  }

  List<String> targetsOf(RecipeTrace t) =>
      [for (final l in t.lines) for (final g in l.targets) g.entry.nome];

  double? qtyOf(RecipeTrace t, String name) =>
      t.kept!.lines.firstWhere((l) => l.catalogName == name).qty;

  group('seed keys (FR-37.8)', () {
    test('every new source is namespaced', () {
      expect(recipeSeedKey('arla', 'Lasagne'), 'arla-lasagne');
      expect(recipeSeedKey('valdemarsro', 'Bøf stroganoff'),
          'valdemarsro-boef-stroganoff');
    });

    test('an empty title stays empty (the recipe is discarded)', () {
      expect(recipeSeedKey('arla', '!!!'), '');
    });

    test('GialloZafferano keys are unchanged for every shipped recipe', () {
      // FR-36 idempotency depends on these: a changed key re-imports the
      // recipe as new content on every device.
      final lines = const LineSplitter()
          .convert(File('assets/import_ricette.csv').readAsStringSync());
      var checked = 0;
      for (final line in lines.skip(1)) {
        final c = splitCsv(line);
        if (c[6] != 'giallozafferano') continue;
        expect(recipeSeedKey(defaultSource, c[1]), c[0], reason: c[1]);
        checked++;
      }
      expect(checked, greaterThan(2000));
    }, skip: _localBatchSkip);

    test('a dump without "source" is GialloZafferano', () {
      final traces = <RecipeTrace>[];
      Resolver(
        catalog: catalog,
        mapping: da,
        report: Report(),
        seededDishKeys: const {},
        traces: traces,
      ).resolve({
        'title': 'Pasta al forno',
        'category': 'Aftensmad',
        'ingredients': [
          ['smør', '10 g'],
        ],
        'url': 'https://x/',
        'people': 4,
      }, {});
      expect(traces.single.source, 'giallozafferano');
      expect(traces.single.seedKey, 'pasta-al-forno');
    });

    test('a key shipped by another source is refused', () {
      final report = Report();
      final r = Resolver(
        catalog: catalog,
        mapping: da,
        report: report,
        seededDishKeys: const {},
        existingKeys: const {'testsite-lasagne': 'giallozafferano'},
      ).resolve({
        'source': 'testsite',
        'title': 'Lasagne',
        'category': 'Aftensmad',
        'ingredients': [
          ['smør', '10 g'],
        ],
        'url': 'https://x/',
        'people': 4,
      }, {});
      expect(r, isNull);
      expect(report.reasons.keys.single, contains("un'altra sorgente"));
    });
  });

  group('categories (FR-37.6)', () {
    test('the first mapped category of a list wins', () {
      final t = resolveLines([
        ['smør', '10 g'],
      ], category: ['Kager', 'Hovedretter']);
      expect(t.portata, 'Unico');
    });

    test('an unmapped category is discarded and counted', () {
      final report = Report();
      Resolver(
        catalog: catalog,
        mapping: da,
        report: report,
        seededDishKeys: const {},
      ).resolve({
        'source': 'testsite',
        'title': 'Kage',
        'category': ['Kager', 'Desserter'],
        'ingredients': [
          ['smør', '10 g'],
        ],
        'url': 'https://x/',
        'people': 4,
      }, {});
      expect(report.discardedCategories['testsite'], {'Kager, Desserter': 1});
    });
  });

  group('Danish names (FR-37.3)', () {
    test('exact Danish catalog name, accent- and case-insensitive', () {
      expect(targetsOf(resolveLines([
        ['HVEDEMEL', '100 g'],
        ['mælk', '1 dl'],
      ])), ['Farina 00', 'Latte']);
    });

    test('preparation words do not block a match', () {
      final t = resolveLines([
        ['kogende mælk', '1 dl'],
        ['løg, finthakket', '1'],
        ['koncentreret tomatpuré', '100 g'],
      ]);
      expect(targetsOf(t), ['Latte', 'Cipolle', 'Concentrato di pomodoro']);
      expect(t.lines.first.targets.single.notes, contains('ignored: kogende'));
    });

    test('an alias is tried before stripping descriptors', () {
      // "hakket svinekød" is MINCED pork: stripping "hakket" would give
      // generic pork meat, a different purchase.
      expect(targetsOf(resolveLines([
        ['hakket svinekød', '500 g'],
      ])), ['Carne macinata mista']);
    });

    test('a guarded descriptor never turns mince into generic meat', () {
      // Without the alias, stripping "hakket" would land on "svinekød" =
      // Carne di maiale (generic pork). The guard refuses: the line stays
      // unresolved and the trace says an alias is needed.
      final m = SourceMapping.load('testsite',
          path: '${tmp.path}/da_no_mince_alias.json');
      final c = Catalog.load(File('${tmp.path}/catalog.csv'), m,
          translations: File('${tmp.path}/translations.json'));
      final traces = <RecipeTrace>[];
      Resolver(
              catalog: c,
              mapping: m,
              report: Report(),
              seededDishKeys: const {},
              traces: traces)
          .resolve({
        'source': 'testsite',
        'title': 'Guard',
        'category': 'Aftensmad',
        'ingredients': [
          ['hakket svinekød', '500 g'],
          ['hakket løg', '1'],
        ],
        'url': 'https://x/',
        'people': 4,
      }, {});
      final t = traces.single;
      expect(t.kept, isNull);
      expect(t.lines.first.failure, 'unresolved name');
      expect(t.lines.first.notes.single, contains('needs an alias'));
      // The same word before a vegetable is only preparation.
      expect(t.lines.last.targets.single.entry.nome, 'Cipolle');
    });

    test('a compound line is split and every part must resolve', () {
      final t = resolveLines([
        ['salt og friskkværnet peber', ''],
      ]);
      expect(targetsOf(t), ['Sale fino', 'Pepe nero']);
    });

    test('an adjective-only part qualifies the next one ("dampede og grønne bønner")',
        () {
      final t = resolveLines([
        ['dampede og kogende mælk', '1 dl'],
      ]);
      expect(targetsOf(t), ['Latte']);
    });

    test('a compound with an unknown part is NOT shortened to its first part',
        () {
      final t = resolveLines([
        ['salt og cayennepeber', ''],
      ]);
      expect(t.kept, isNull);
      expect(t.lines.single.notes.last, contains('"cayennepeber" unresolved'));
    });

    test('a real quantity shared by two non-q.b. items is discarded', () {
      final t = resolveLines([
        ['smør og hvedemel', '100 g'],
      ]);
      expect(t.kept, isNull);
      expect(t.lines.single.failure, 'compound line with a shared quantity');
    });

    test('alternatives take the first option', () {
      final t = resolveLines([
        ['piskefløde eller madlavningsfløde', '2 dl'],
      ]);
      expect(targetsOf(t), ['Panna fresca']);
    });

    test('an "og" inside a preparation tail does not split the line', () {
      final t = resolveLines([
        ['gulerødder i skiver og stave', '300 g'],
      ]);
      expect(targetsOf(t), ['Carote']);
    });

    test('leading adjectives go one at a time before all of them', () {
      // Stripping ALL descriptors would leave "bønner" = canned beans; the
      // leading-first order finds "grønne bønner" = green beans.
      final t = resolveLines([
        ['dampede grønne bønner', '200 g'],
      ]);
      expect(targetsOf(t), ['Fagiolini']);
    });

    test('when the first alternative is only an adjective, the last one names it',
        () {
      final t = resolveLines([
        ['friske eller kogende mælk', '1 dl'],
      ]);
      expect(targetsOf(t), ['Latte']);
      expect(t.lines.single.targets.single.notes.first,
          startsWith('last alternative of'));
    });

    test('a "part" suffix in a compound word is read off', () {
      final t = resolveLines([
        ['løgtoppe', '1'],
      ]);
      expect(targetsOf(t), ['Cipolle']);
      expect(t.lines.single.targets.single.notes,
          contains('"løgtoppe" read as "løg"'));
    });

    test('trailing words are dropped one at a time', () {
      final t = resolveLines([
        ['gulerødder i tynde stave', '300 g'],
      ]);
      expect(targetsOf(t), ['Carote']);
      expect(t.lines.single.targets.single.notes,
          contains('ignored trailing: "i tynde stave"'));
    });

    test('non-food Danish names never match a recipe line', () {
      // "svampe" = mushrooms AND sponges; the sponges must never be found.
      final t = resolveLines([
        ['svampe', '200 g'],
      ]);
      expect(t.kept, isNull);
      // "pærer" = pears AND light bulbs: only the food entry is indexed.
      expect(catalog.lookupDanish('pærer')?.nome, 'Pere');
    });

    test('a proposed new ingredient resolves by its Danish name', () {
      final t = resolveLines([
        ['stødt spidskommen', '1 tsk'],
      ]);
      final hit = t.lines.single.targets.single;
      expect((hit.entry.nome, hit.entry.isNew), ('Cumino', true));
    });

    test('a regular singular finds the plural catalog name', () {
      final t = resolveLines([
        ['citron', '1'],
      ]);
      expect(targetsOf(t), ['Limoni']);
      expect(t.lines.single.targets.single.notes,
          contains('"citron" read as "citroner"'));
    });

    test('a measure written in the name is read as the quantity', () {
      final t = resolveLines([
        ['Små hakkede fed hvidløg', '2'],
      ]);
      expect(qtyOf(t, 'Aglio'), closeTo(10 / 60, 1e-9)); // 2 cloves, not 2 heads
    });

    test('unresolved = the whole recipe is discarded (never guess)', () {
      final t = resolveLines([
        ['smør', '10 g'],
        ['drageblod', '1 spsk'],
      ]);
      expect(t.kept, isNull);
      expect(t.dropReason, 'ingrediente non mappato');
    });
  });

  group('water is skipped, not bought (PO decision after the PoC)', () {
    test('"vand" and its prepared forms are skipped; the recipe is kept', () {
      final t = resolveLines([
        ['smør', '25 g'],
        ['vand', '1½ liter'],
        ['kogende vand', '2 dl'],
      ]);
      expect(t.kept, isNotNull);
      expect(t.kept!.lines.map((l) => l.catalogName), ['Burro']);
      expect(t.lines.where((l) => l.skipped).length, 2);
      expect(t.lines.every((l) => l.failure == null), isTrue);
    });

    test('water before a preposition is still water', () {
      final t = resolveLines([
        ['smør', '10 g'],
        ['vand til at fylde bradepanden halvt op', ''],
      ]);
      expect(t.kept, isNotNull);
      expect(t.lines.last.skipped, isTrue);
    });

    test('in a compound, only the water part is skipped', () {
      final t = resolveLines([
        ['salt og vand', ''],
      ]);
      expect(targetsOf(t), ['Sale fino']);
    });

    test('a mapping without skip_names skips nothing', () {
      expect(SourceMapping.load('giallozafferano').skipNames, isEmpty);
    });
  });

  group('--apply keeps the shipped rows of sources not in the run', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('forkast_preserve_test');
      File('${dir.path}/import_ricette.csv').writeAsStringSync(
          'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n'
          'pasta-al-forno,Pasta al forno,Primo,facile,medio,https://gz/1,giallozafferano,4\n'
          'pane-burro-e-alici,"Pane, burro e alici",Antipasto,,,https://gz/2,giallozafferano,2\n'
          'arla-lasagne,Lasagne,Unico,,medio,https://arla/1,arla,4\n');
      File('${dir.path}/import_ricette_ingredienti.csv').writeAsStringSync(
          'ricetta_seed_key,ingrediente,quantita_origine\n'
          'pasta-al-forno,Pasta penne,320\n'
          'pane-burro-e-alici,Burro,40\n'
          'arla-lasagne,Burro,75\n');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('a Danish-only run keeps every GZ row, byte for byte', () {
      final p = PreservedRows.read({'arla', 'valdemarsro'}, dir: dir.path);
      expect(p.recipeLines, [
        'pasta-al-forno,Pasta al forno,Primo,facile,medio,https://gz/1,giallozafferano,4',
        'pane-burro-e-alici,"Pane, burro e alici",Antipasto,,,https://gz/2,giallozafferano,2',
      ]);
      expect(p.ingredientLines,
          ['pasta-al-forno,Pasta penne,320', 'pane-burro-e-alici,Burro,40']);
      expect(p.perSource, {'giallozafferano': 2});
    });

    test('a GZ-only run keeps nothing of GZ (it regenerates it) but keeps Arla',
        () {
      final p = PreservedRows.read({'giallozafferano'}, dir: dir.path);
      expect(p.perSource, {'arla': 1});
      expect(p.ingredientLines, ['arla-lasagne,Burro,75']);
    });
  });

  group('the local batch', () {
    test('still carries every GialloZafferano recipe (their dumps are gone)',
        () {
      // The GZ JSON dumps no longer exist, so the 2.810 GZ rows can only be
      // carried over, never regenerated: a Danish-only `--apply` must keep
      // them (PreservedRows). If this drops, a new device would lose them.
      final rows = const LineSplitter()
          .convert(File('assets/import_ricette.csv').readAsStringSync())
          .skip(1)
          .map(splitCsv);
      expect(rows.where((c) => c[6] == 'giallozafferano').length,
          greaterThanOrEqualTo(2810));
    }, skip: _localBatchSkip);
  });

  group('Danish units (FR-37.4)', () {
    test('spsk: 12 g for a weighed item, 15 ml for a volume item', () {
      final t = resolveLines([
        ['hvedemel', '2 spsk'],
        ['piskefløde', '2 spsk'],
      ]);
      expect(qtyOf(t, 'Farina 00'), 24);
      expect(qtyOf(t, 'Panna fresca'), 30);
    });

    test('tsk on a q.b. item is q.b.', () {
      final t = resolveLines([
        ['salt', '1 tsk'],
      ]);
      expect(qtyOf(t, 'Sale fino'), isNull);
    });

    test('tsk on a weighed item uses the (inherited) qb_fallback', () {
      final t = resolveLines([
        ['citronsaft', '2 tsk'],
      ]);
      expect(qtyOf(t, 'Limoni'), 1);
      expect(da.inheritedQbFallback, contains('Limoni'));
    });

    test('tsk on a weighed item WITHOUT fallback discards the recipe', () {
      final t = resolveLines([
        ['smør', '1 tsk'],
      ]);
      expect(t.kept, isNull);
      expect(t.dropReason, 'quantità non convertibile');
    });

    test('dl of a liquid → l of the catalog', () {
      final t = resolveLines([
        ['mælk', '1½ dl'],
      ]);
      expect(qtyOf(t, 'Latte'), closeTo(0.15, 1e-9));
    });

    test('dl of a solid needs a declared density', () {
      final t = resolveLines([
        ['havregryn', '1 dl'],
      ]);
      expect(qtyOf(t, 'Fiocchi di avena'), closeTo(40, 1e-9));
      final u = resolveLines([
        ['hvedemel', '1 dl'],
      ]);
      expect(u.kept, isNull, reason: 'no density for Farina 00 → discard');
    });

    test('fed counts as a clove, like "spicchio"', () {
      final t = resolveLines([
        ['hvidløg', '2 fed'],
      ]);
      expect(qtyOf(t, 'Aglio'), closeTo(10 / 60, 1e-9));
    });

    test('dåse without a hint is a standard can', () {
      final t = resolveLines([
        ['kidneybønner', '2 dåser'],
      ]);
      expect(qtyOf(t, 'Fagioli in scatola'), 800);
    });

    test('a weight hint beats the container and a volume', () {
      final t = resolveLines([
        ['tomatpuré', '1 dåse (ca. 140 g)'],
      ]);
      expect(qtyOf(t, 'Concentrato di pomodoro'), 140);
      final u = resolveLines([
        ['tomatpuré', '1 dl (ca. 120 g)'],
      ]);
      expect(qtyOf(u, 'Concentrato di pomodoro'), 120);
    });

    test('an explicit weight beats its own hint', () {
      final t = resolveLines([
        ['hvedemel', '60 g (ca. 1 dl)'],
      ]);
      expect(qtyOf(t, 'Farina 00'), 60);
    });

    test('pieces: a counted item keeps the count, a weighed one takes the hint',
        () {
      final t = resolveLines([
        ['løg', '3 (ca. 225 g)'],
        ['gulerødder', '5 (ca. 300 g)'],
      ]);
      expect(qtyOf(t, 'Cipolle'), 3);
      expect(qtyOf(t, 'Carote'), 300);
    });

    test('"à" makes the hint per unit', () {
      final t = resolveLines([
        ['kidneybønner', '2 dåser (à 250 g)'],
      ]);
      expect(qtyOf(t, 'Fagioli in scatola'), 500);
    });

    test('stk is a piece count even above the grams-lost threshold', () {
      final t = resolveLines([
        ['løg', '60 stk'],
      ]);
      expect(qtyOf(t, 'Cipolle'), 60);
    });

    test('the same ingredient in two sections is summed', () {
      final t = resolveLines([
        ['smør', '25 g', 'Kødsauce'],
        ['smør', '25 g', 'Mornaysauce'],
      ]);
      expect(qtyOf(t, 'Burro'), 50);
      expect(t.lines.first.section, 'Kødsauce');
    });
  });

  group('Italian path (GialloZafferano) — pinned values', () {
    // Values produced by tool/gz_import.dart before the FR-37 refactor, for
    // the same inputs. The full differential check against the old generator
    // is documented in the PoC report.
    late SourceMapping gz;
    late Catalog gzCatalog;
    setUpAll(() {
      gz = SourceMapping.load('giallozafferano');
      gzCatalog = Catalog.load(File('assets/seed_ingredienti.csv'), gz);
    });

    QtyResult convert(String name, String qty) => convertQuantity(
        gzCatalog.lookup(name)!, parseItalianQty(qty), gz);

    test('the GZ mapping is still found at its historic path', () {
      expect(gz.path, 'tool/gz_mapping.json');
      expect(gz.language, 'it');
      expect(gz.requireDensity, isFalse);
    });

    test('measures, bare numbers and q.b. fallback', () {
      expect(convert('Farina 00', '2 cucchiai').value, 24);
      expect(convert('Aglio', '3 spicchi').value, closeTo(15 / 60, 1e-9));
      expect(convert('Patate', '800').value, 800); // grams lost, not 800 potatoes
      expect(convert('Uova', '2 medie').value, 2);
      expect(convert('Farina 00', 'q.b.').value, 50);
      expect(convert('Latte', '1/2 bicchiere').value, closeTo(0.1, 1e-9));
      expect(convert('Latte', '(circa) 1,5 l').value, 1.5);
      expect(convert('Pomodori pelati', 'q.b.').ok, isFalse);
    });

    test('1 dl stays 100 g for a weighed item (no density on the GZ path)', () {
      expect(convert('Riso', '1 dl').value, 100);
    });
  });
}

/// The generated batch is not in the repository: the tests that guard a real
/// one run only where it exists locally, and say so when skipped.
final Object? _localBatchSkip = File('assets/import_ricette.csv').existsSync()
    ? null
    : 'no recipe batch in assets/ (it is not in the repository; generate one '
        'with tool/recipe_import.dart to run this)';
