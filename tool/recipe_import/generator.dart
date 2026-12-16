// ignore_for_file: avoid_print
//
// Generatore del batch di import ricette (FR-36), indipendente dalla sorgente
// (FR-37.1). Punto d'ingresso: `tool/recipe_import.dart`.
//
//   dart run tool/recipe_import.dart --source <dir> [--source <dir>]...
//        [--default-source <key>] [--report-only] [--apply]
//        [--max-per-portata N] [--report-md <file>]
//
// COSA FA. Legge una o più cartelle di dump JSON nel formato normalizzato
//   {"source","title","category","ingredients":[["nome","quantità"],…],
//    "url","difficulty","time","people"}
// (`source` facoltativo solo con `--default-source <chiave>`, che lo assegna
// ai dump che non lo dichiarano; `category` può essere una stringa o una
// lista), risolve ogni ricetta con il mapping DELLA SUA
// sorgente e produce i due asset di import (`assets/import_ricette.csv`,
// `assets/import_ricette_ingredienti.csv`) più le righe nuove per
// `assets/seed_ingredienti.csv` e `assets/seed_translations.json`.
//
// PERCHÉ È IN DART E NON UNO SCRIPT USA-E-GETTA. Riusa direttamente `Unit`,
// `reparti`, `Difficulty`/`TimeEstimate`, `slugify` e `recipeSourceKey` di
// `lib/core/`: le invarianti dell'app (unità dall'enum chiuso FR-5, reparto da
// lista fissa, slug del seed_key, chiave della sorgente FR-35) sono le stesse
// che valida l'import a runtime, quindi il generatore non può produrre un
// batch che l'app poi rifiuta. È anche ri-eseguibile: un secondo batch è una
// ri-esecuzione, non un lavoro manuale.
//
// REGOLA DI FONDO: **scartare, non indovinare.** Una ricetta entra solo se
// TUTTI i suoi ingredienti si risolvono e TUTTE le sue quantità si convertono.
// Una ricetta importata a metà è peggio di una assente: la lista della spesa
// sarebbe silenziosamente incompleta. Ogni scarto è contato e spiegato nel
// report, che è il documento da leggere per decidere cosa aggiungere al
// mapping della sorgente.

import 'dart:convert';
import 'dart:io';

import 'package:forkast/core/diacritics.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/recipe_source.dart';
import 'package:forkast/core/reparto.dart';

import 'catalog.dart';
import 'mapping.dart';
import 'report.dart';
import 'report_md.dart';
import 'resolver.dart';

void runGenerator(List<String> args) {
  final opts = GeneratorOptions.parse(args);
  if (opts.sources.isEmpty) {
    stderr.writeln('Missing --source <dir>: a directory of normalized recipe '
        'dumps (e.g. tool/.cache/dumps/<site>, written by '
        'tool/recipe_crawl.dart). Repeat --source for several sources.\n'
        'Usage: dart run tool/recipe_import.dart --source <dir> '
        '[--source <dir>]... [--default-source <key>] [--report-only] '
        '[--apply] [--max-per-portata N] [--report-md <file>]');
    exitCode = 64; // EX_USAGE
    return;
  }

  final recipes = <Map<String, dynamic>>[];
  for (final s in opts.sources) {
    recipes.addAll(loadRecipes(Directory(s)));
  }
  // Un dump senza `source` prende quella di --default-source; senza, è un
  // errore: il mapping si sceglie per sorgente, e indovinarla vorrebbe dire
  // leggere una ricetta con il vocabolario di un altro sito.
  final withoutSource =
      recipes.where((r) => recipeSourceKey(r['source'] as String?) == null);
  if (withoutSource.isNotEmpty) {
    if (opts.defaultSource == null) {
      stderr.writeln('${withoutSource.length} dump senza "source": '
          'aggiungilo ai dump o passa --default-source <chiave>.');
      exitCode = 65; // EX_DATAERR
      return;
    }
    for (final r in withoutSource) {
      r['source'] = opts.defaultSource;
    }
  }
  recipes.sort((a, b) => ((a['title'] as String?) ?? '')
      .compareTo((b['title'] as String?) ?? ''));
  print('Ricette lette: ${recipes.length}');

  // I piatti del seed run-once (`assets/seed_piatti_template.csv`) hanno la
  // stessa convenzione di slug: una ricetta che collide verrebbe SALTATA
  // dall'import ("seed_key già presente") e sparirebbe in silenzio. Meglio
  // escluderla qui, contandola.
  final seededDishKeys = _seededDishKeys();
  final existingKeys = _shippedRecipeKeys();
  final report = Report();
  final traces = opts.reportMd == null ? null : <RecipeTrace>[];

  // Un mapping e un catalogo per sorgente, caricati alla prima ricetta che
  // li chiede. Il catalogo di una sorgente = catalogo committato + le SUE voci
  // nuove: una voce proposta per un sito non cambia come si risolvono le
  // ricette di un altro (è ciò che tiene fermo il gate di regressione).
  final mappings = <String, SourceMapping>{};
  final resolvers = <String, Resolver>{};
  Resolver resolverFor(String source) => resolvers.putIfAbsent(source, () {
        final m = mappings[source] = SourceMapping.load(source);
        return Resolver(
          catalog: Catalog.load(File('assets/seed_ingredienti.csv'), m,
              translations: File('assets/seed_translations.json')),
          mapping: m,
          report: report,
          seededDishKeys: seededDishKeys,
          existingKeys: existingKeys,
          traces: traces,
        );
      });

  var kept = <Recipe>[];
  final seenKeys = <String, String>{}; // seed_key -> titolo che l'ha preso
  for (final raw in recipes) {
    final source = recipeSourceKey(raw['source'] as String?)!;
    final r = resolverFor(source).resolve(raw, seenKeys);
    if (r != null) kept.add(r);
  }

  if (opts.maxPerPortata > 0) {
    final perPortata = <String, int>{};
    final before = kept.length;
    kept = kept.where((r) {
      final n = (perPortata[r.portata] ?? 0) + 1;
      perPortata[r.portata] = n;
      return n <= opts.maxPerPortata;
    }).toList();
    print('Tetto --max-per-portata ${opts.maxPerPortata}: '
        '${before - kept.length} ricette scartate dopo la risoluzione.');
  }

  // Un ingrediente "nuovo" curato che alla fine nessuna ricetta usa non deve
  // finire in catalogo: sporcherebbe il tab Ingredienti senza servire a nulla.
  final used = <String>{for (final r in kept) ...r.lines.map((l) => l.catalogName)};
  final newlyUsed = <NewIngredient>[];
  for (final m in mappings.values) {
    for (final i in m.newIngredients.where((i) => used.contains(i.nome))) {
      final prev = newlyUsed.where((n) => n.nome == i.nome);
      if (prev.isEmpty) {
        newlyUsed.add(i);
      } else if (!prev.first.sameAs(i)) {
        throw StateError('"${i.nome}" è definito in due mapping con dati '
            'diversi: allineali (reparto/unità/qb/seed_key/traduzioni).');
      }
    }
  }

  report.print(kept, mappings.values.toList(), newlyUsed);

  if (opts.reportMd != null) {
    final f = File(opts.reportMd!);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(
        buildMarkdownReport(traces: traces!, mappings: mappings));
    print('\nReport Markdown: ${f.path}');
  }

  if (opts.reportOnly) {
    print('\n(--report-only: nessun file scritto)');
    return;
  }
  if (!opts.apply) {
    print('\nNessun file scritto. Rilancia con --apply per generare gli asset.');
    return;
  }

  // Le sorgenti di QUESTA esecuzione sostituiscono le proprie righe; quelle
  // delle altre sorgenti restano come sono state spedite. Senza, un batch
  // con una sola sorgente riscriverebbe `import_ricette.csv` senza le
  // ricette delle altre — e i dump da cui rigenerarle possono non esserci più.
  final runSources = <String>{
    for (final raw in recipes) recipeSourceKey(raw['source'] as String?)!,
  };
  final preserved = PreservedRows.read(runSources);
  _writeRecipesCsv(kept, preserved);
  _writeIngredientsCsv(kept, preserved);
  _extendSeedCatalog(newlyUsed);
  _extendTranslations(newlyUsed);
  print('\nScritti:');
  print('  assets/import_ricette.csv                (${kept.length} ricette)');
  if (preserved.recipeLines.isNotEmpty) {
    print('    + ${preserved.recipeLines.length} ricette mantenute dal batch '
        'già spedito (${preserved.perSource.entries.map((e) => '${e.key} ${e.value}').join(', ')})');
  }
  print('  assets/import_ricette_ingredienti.csv');
  print('  assets/seed_ingredienti.csv              (+${newlyUsed.length})');
  print('  assets/seed_translations.json            (+${newlyUsed.length})');
}

// ---------------------------------------------------------------------------
// Opzioni
// ---------------------------------------------------------------------------

class GeneratorOptions {
  GeneratorOptions(this.sources, this.apply, this.reportOnly,
      this.maxPerPortata, this.reportMd, {this.defaultSource});

  /// Cartelle di dump. Ripetibile: un batch multi-sorgente è UNA esecuzione,
  /// così le collisioni di seed_key fra sorgenti si vedono qui.
  final List<String> sources;
  final bool apply;
  final bool reportOnly;

  /// Tetto per portata (`--max-per-portata N`, 0 = nessun tetto).
  ///
  /// Il batch completo è dell'ordine delle migliaia di ricette e delle decine
  /// di migliaia di righe `dish_ingredient`, che al primo avvio finiscono tutte
  /// nella coda di upload PowerSync e poi in sync-down su ogni dispositivo. Il
  /// tetto è PER PORTATA e non globale perché un taglio in testa alla lista
  /// alfabetica svuoterebbe le portate meno numerose.
  final int maxPerPortata;

  /// Dove scrivere il report Markdown riga-per-riga (FR-37 PoC), se richiesto.
  final String? reportMd;

  /// Sorgente dei dump che non la dichiarano (`--default-source`).
  final String? defaultSource;

  static GeneratorOptions parse(List<String> args) {
    final sources = <String>[];
    var apply = false;
    var reportOnly = false;
    var maxPerPortata = 0;
    String? reportMd;
    String? defaultSource;
    for (var i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--source':
          sources.add(args[++i]);
        case '--apply':
          apply = true;
        case '--report-only':
          reportOnly = true;
        case '--max-per-portata':
          maxPerPortata = int.parse(args[++i]);
        case '--report-md':
          reportMd = args[++i];
        case '--default-source':
          defaultSource = recipeSourceKey(args[++i]);
      }
    }
    return GeneratorOptions(sources, apply, reportOnly, maxPerPortata, reportMd,
        defaultSource: defaultSource);
  }
}

// ---------------------------------------------------------------------------
// Input
// ---------------------------------------------------------------------------

/// I dump JSON di una cartella, NON ordinati (l'ordinamento per titolo lo fa
/// il chiamante sull'insieme di tutte le sorgenti).
List<Map<String, dynamic>> loadRecipes(Directory dir) {
  if (!dir.existsSync()) {
    throw StateError('Cartella sorgente inesistente: ${dir.path}');
  }
  final out = <Map<String, dynamic>>[];
  for (final f in dir.listSync()) {
    if (f is! File || !f.path.toLowerCase().endsWith('.json')) continue;
    try {
      final j = jsonDecode(f.readAsStringSync());
      if (j is Map<String, dynamic>) out.add(j);
    } on FormatException {
      stderr.writeln('JSON illeggibile, saltato: ${f.path}');
    }
  }
  return out;
}

/// Slug dei piatti creati dal seed run-once, da non ri-usare.
Set<String> _seededDishKeys() {
  final f = File('assets/seed_piatti_template.csv');
  if (!f.existsSync()) return {};
  final lines = const LineSplitter().convert(f.readAsStringSync());
  return {
    for (var i = 1; i < lines.length; i++)
      if (lines[i].split(',').first.trim().isNotEmpty)
        slugify(lines[i].split(',').first.trim()),
  };
}

/// seed_key già spediti → la loro `recipe_source`. Colonna 0 e 6 di
/// `assets/import_ricette.csv` (il nome, colonna 1, può essere fra virgolette
/// e contenere virgole: si legge con [splitCsv]).
Map<String, String> _shippedRecipeKeys() {
  final f = File('assets/import_ricette.csv');
  if (!f.existsSync()) return {};
  final lines = const LineSplitter().convert(f.readAsStringSync());
  final out = <String, String>{};
  for (var i = 1; i < lines.length; i++) {
    final c = splitCsv(lines[i]);
    if (c.length > 6 && c[0].isNotEmpty) out[c[0]] = c[6];
  }
  return out;
}

/// Una riga CSV con le virgolette RFC 4180 (`""` = virgoletta letterale).
List<String> splitCsv(String line) {
  final out = <String>[];
  final cur = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (quoted) {
      if (ch == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          cur.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cur.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == ',') {
      out.add(cur.toString());
      cur.clear();
    } else {
      cur.write(ch);
    }
  }
  out.add(cur.toString());
  return out;
}

// ---------------------------------------------------------------------------
// Output
// ---------------------------------------------------------------------------

/// Le righe già spedite in `assets/import_ricette*.csv` delle sorgenti che
/// questa esecuzione NON rigenera, copiate così come sono (byte per byte).
class PreservedRows {
  PreservedRows(this.recipeLines, this.ingredientLines, this.perSource);

  final List<String> recipeLines;
  final List<String> ingredientLines;
  final Map<String, int> perSource;

  static PreservedRows read(Set<String> runSources, {String dir = 'assets'}) {
    final recipes = File('$dir/import_ricette.csv');
    final ingredients = File('$dir/import_ricette_ingredienti.csv');
    if (!recipes.existsSync()) return PreservedRows([], [], {});
    final keep = <String>{};
    final recipeLines = <String>[];
    final perSource = <String, int>{};
    for (final line
        in const LineSplitter().convert(recipes.readAsStringSync()).skip(1)) {
      final c = splitCsv(line);
      if (c.length < 7 || c[0].isEmpty || runSources.contains(c[6])) continue;
      keep.add(c[0]);
      recipeLines.add(line);
      perSource[c[6]] = (perSource[c[6]] ?? 0) + 1;
    }
    final ingredientLines = !ingredients.existsSync()
        ? <String>[]
        : [
            for (final line in const LineSplitter()
                .convert(ingredients.readAsStringSync())
                .skip(1))
              if (keep.contains(splitCsv(line).first)) line,
          ];
    return PreservedRows(recipeLines, ingredientLines, perSource);
  }
}

void _writeRecipesCsv(List<Recipe> recipes, PreservedRows preserved) {
  final b = StringBuffer(
      'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n');
  for (final line in preserved.recipeLines) {
    b.writeln(line);
  }
  for (final r in recipes) {
    b.writeln([
      r.seedKey,
      _csv(r.title),
      r.portata,
      r.difficulty ?? '',
      r.time ?? '',
      _csv(r.url),
      r.source,
      r.people,
    ].join(','));
  }
  File('assets/import_ricette.csv').writeAsStringSync(b.toString());
}

void _writeIngredientsCsv(List<Recipe> recipes, PreservedRows preserved) {
  final b = StringBuffer('ricetta_seed_key,ingrediente,quantita_origine\n');
  for (final line in preserved.ingredientLines) {
    b.writeln(line);
  }
  for (final r in recipes) {
    for (final l in r.lines) {
      b.writeln('${r.seedKey},${_csv(l.catalogName)},${formatCsvQty(l.qty)}');
    }
  }
  File('assets/import_ricette_ingredienti.csv').writeAsStringSync(b.toString());
}

/// Le quantità nel CSV sono nelle dosi di origine (`dosi_per`); il riscalo a
/// base 4 e l'arrotondamento li fa l'app (FR-36), non questo generatore.
String formatCsvQty(double? q) {
  if (q == null) return '';
  // Sotto i due decimali si scriverebbe "0", che l'import rifiuta (serve > 0).
  // Il minimo positivo è corretto anche nel merito: l'app riscala a base 4 e
  // poi arrotonda PER ECCESSO, quindi 0.01 pezzi diventa comunque 1 pezzo.
  var r = (q * 100).round() / 100;
  if (r <= 0) r = 0.01;
  return r == r.roundToDouble() ? r.round().toString() : r.toString();
}

String _csv(String s) =>
    s.contains(',') || s.contains('"') ? '"${s.replaceAll('"', '""')}"' : s;

void _extendSeedCatalog(List<NewIngredient> add) {
  if (add.isEmpty) return;
  final f = File('assets/seed_ingredienti.csv');
  var text = f.readAsStringSync();
  final existing = const LineSplitter()
      .convert(text)
      .skip(1)
      .map((l) => normItalian(l.split(',').first))
      .toSet();
  if (!text.endsWith('\n')) text += '\n';
  final b = StringBuffer(text);
  for (final i in add) {
    if (existing.contains(normItalian(i.nome))) continue;
    b.writeln('${i.nome},${i.reparto},${i.unita},${i.qb},${i.seedKey}');
  }
  f.writeAsStringSync(b.toString());
}

void _extendTranslations(List<NewIngredient> add) {
  if (add.isEmpty) return;
  final f = File('assets/seed_translations.json');
  final map = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  for (final i in add) {
    map[i.seedKey] = {'it': i.nome, 'en': i.en, 'da': i.da};
  }
  final keys = map.keys.toList()..sort();
  final b = StringBuffer('{\n');
  for (var k = 0; k < keys.length; k++) {
    final v = map[keys[k]] as Map;
    b.write('  ${jsonEncode(keys[k])}: {"it": ${jsonEncode(v['it'])}, '
        '"en": ${jsonEncode(v['en'])}, "da": ${jsonEncode(v['da'])}}');
    b.writeln(k == keys.length - 1 ? '' : ',');
  }
  b.writeln('}');
  f.writeAsStringSync(b.toString());
}

// Riferimenti usati solo per far fallire la compilazione se un'invariante
// dell'app cambia: le liste vivono in lib/core e sono la fonte di verità.
// ignore: unused_element
void _invariants() {
  assert(reparti.isNotEmpty);
  assert(Difficulty.values.isNotEmpty);
}
