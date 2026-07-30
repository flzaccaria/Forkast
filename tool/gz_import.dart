// ignore_for_file: avoid_print
//
// Generatore del batch di import ricette (FR-36) dai dump JSON di
// GialloZafferano.
//
//   dart run tool/gz_import.dart --source <dir> [--apply] [--report-only]
//
// COSA FA. Legge una cartella di file JSON nel formato
//   {"title","category","ingredients":[["nome","quantità"],…],"url",
//    "difficulty","time","people"}
// e produce i due asset di import (`assets/import_ricette.csv`,
// `assets/import_ricette_ingredienti.csv`) più le righe nuove per
// `assets/seed_ingredienti.csv` e `assets/seed_translations.json`.
//
// PERCHÉ È IN DART E NON UNO SCRIPT USA-E-GETTA. Riusa direttamente `Unit`,
// `reparti`, `Difficulty`/`TimeEstimate` e `slugify` di `lib/core/`: le
// invarianti dell'app (unità dall'enum chiuso FR-5, reparto da lista fissa,
// slug del seed_key) sono le stesse che valida l'import a runtime, quindi il
// generatore non può produrre un batch che l'app poi rifiuta. È anche
// ri-eseguibile: un secondo batch è una ri-esecuzione, non un lavoro manuale.
//
// REGOLA DI FONDO: **scartare, non indovinare.** Una ricetta entra solo se
// TUTTI i suoi ingredienti si risolvono e TUTTE le sue quantità si convertono.
// Una ricetta importata a metà è peggio di una assente: la lista della spesa
// sarebbe silenziosamente incompleta. Ogni scarto è contato e spiegato nel
// report, che è il documento da leggere per decidere cosa aggiungere a
// `tool/gz_mapping.json`.

import 'dart:convert';
import 'dart:io';

import 'package:forkast/core/diacritics.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/reparto.dart';
import 'package:forkast/core/unit.dart';

void main(List<String> args) {
  final opts = _Options.parse(args);
  final mapping = _Mapping.load(File('tool/gz_mapping.json'));
  final catalog = _Catalog.load(File('assets/seed_ingredienti.csv'), mapping);

  final recipes = _loadRecipes(Directory(opts.source));
  print('Ricette lette: ${recipes.length}');

  // I piatti del seed run-once (`assets/seed_piatti_template.csv`) hanno la
  // stessa convenzione di slug: una ricetta che collide verrebbe SALTATA
  // dall'import ("seed_key già presente") e sparirebbe in silenzio. Meglio
  // escluderla qui, contandola.
  final seededDishKeys = _seededDishKeys();
  final report = _Report();
  final resolver = _Resolver(
      catalog: catalog,
      mapping: mapping,
      report: report,
      seededDishKeys: seededDishKeys);

  var kept = <_Recipe>[];
  final seenKeys = <String, String>{}; // seed_key -> titolo che l'ha preso
  for (final raw in recipes) {
    final r = resolver.resolve(raw, seenKeys);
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
  final newlyUsed =
      mapping.newIngredients.where((i) => used.contains(i.nome)).toList();

  report.print(kept, mapping, newlyUsed);

  if (opts.reportOnly) {
    print('\n(--report-only: nessun file scritto)');
    return;
  }
  if (!opts.apply) {
    print('\nNessun file scritto. Rilancia con --apply per generare gli asset.');
    return;
  }

  _writeRecipesCsv(kept);
  _writeIngredientsCsv(kept);
  _extendSeedCatalog(newlyUsed);
  _extendTranslations(newlyUsed);
  print('\nScritti:');
  print('  assets/import_ricette.csv                (${kept.length} ricette)');
  print('  assets/import_ricette_ingredienti.csv');
  print('  assets/seed_ingredienti.csv              (+${newlyUsed.length})');
  print('  assets/seed_translations.json            (+${newlyUsed.length})');
}

// ---------------------------------------------------------------------------
// Opzioni
// ---------------------------------------------------------------------------

class _Options {
  _Options(this.source, this.apply, this.reportOnly, this.maxPerPortata);

  final String source;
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

  static _Options parse(List<String> args) {
    var source = r'C:\Users\flzac\Projects\GialloZafferano\Recipes';
    var apply = false;
    var reportOnly = false;
    var maxPerPortata = 0;
    for (var i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--source':
          source = args[++i];
        case '--apply':
          apply = true;
        case '--report-only':
          reportOnly = true;
        case '--max-per-portata':
          maxPerPortata = int.parse(args[++i]);
      }
    }
    return _Options(source, apply, reportOnly, maxPerPortata);
  }
}

// ---------------------------------------------------------------------------
// Dati curati (tool/gz_mapping.json)
// ---------------------------------------------------------------------------

class _NewIngredient {
  _NewIngredient(this.nome, this.reparto, this.unita, this.qb, this.seedKey,
      this.en, this.da);

  final String nome;
  final String reparto;
  final String unita;
  final bool qb;
  final String seedKey;
  final String en;
  final String da;

  static _NewIngredient fromJson(Map<String, dynamic> j) => _NewIngredient(
        j['nome'] as String,
        j['reparto'] as String,
        j['unita'] as String,
        (j['qb'] as bool?) ?? false,
        j['seed_key'] as String,
        j['en'] as String,
        j['da'] as String,
      );
}

class _Mapping {
  _Mapping({
    required this.aliases,
    required this.newIngredients,
    required this.measures,
    required this.pieceWeights,
    required this.categories,
    required this.difficulties,
    required this.timeThresholds,
    required this.bareNumberGramsThreshold,
    required this.qbFallback,
  });

  /// Nome GialloZafferano (normalizzato) → nome nel catalogo dell'app.
  final Map<String, String> aliases;

  /// Voci da aggiungere al catalogo, già curate con reparto/unità/qb/traduzioni.
  final List<_NewIngredient> newIngredients;

  /// Misure "da cucina" → grammi/ml equivalenti (per ingredienti metrici) e/o
  /// conteggio di pezzi (per ingredienti in `pz`).
  final Map<String, _Measure> measures;

  /// Peso medio di un pezzo, in grammi: serve nei due sensi — un ingrediente di
  /// catalogo in `pz` con quantità in grammi, e viceversa.
  final Map<String, double> pieceWeights;

  final Map<String, String> categories;
  final Map<String, String> difficulties;
  final List<int> timeThresholds;

  /// Vedi `_Resolver._quantity`, caso 3.
  final double bareNumberGramsThreshold;

  /// Quantità di ripiego, **nell'unità del catalogo**, per gli ingredienti che
  /// GialloZafferano marca "q.b." ma che il catalogo pesa.
  ///
  /// Serve perché i due modelli non coincidono: per l'app "q.b." è una
  /// proprietà dell'INGREDIENTE (FR-6, `is_qb`), per una ricetta è una
  /// proprietà dell'USO — zucchero a velo per spolverare, burro per ungere,
  /// farina per infarinare. Senza ripiego resterebbero due sole strade, e sono
  /// entrambe peggiori: emettere una riga senza quantità (che `aggregateList`
  /// somma come 0, quindi "Farina 00: 0 g" in lista) o scartare ~760 ricette.
  /// I valori sono approssimazioni DICHIARATE — stanno in gz_mapping.json,
  /// dove si rileggono e si correggono.
  final Map<String, double> qbFallback;

  static _Mapping load(File f) {
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    return _Mapping(
      aliases: {
        for (final e in (j['aliases'] as Map).entries)
          _norm(e.key as String): e.value as String,
      },
      newIngredients: [
        for (final i in (j['new_ingredients'] as List))
          _NewIngredient.fromJson(i as Map<String, dynamic>),
      ],
      measures: {
        for (final e in (j['measures'] as Map).entries)
          e.key as String: _Measure.fromJson(e.value as Map<String, dynamic>),
      },
      pieceWeights: {
        for (final e in (j['piece_weights'] as Map).entries)
          _norm(e.key as String): (e.value as num).toDouble(),
      },
      categories: {
        for (final e in (j['categories'] as Map).entries)
          e.key as String: e.value as String,
      },
      difficulties: {
        for (final e in (j['difficulties'] as Map).entries)
          e.key as String: e.value as String,
      },
      timeThresholds: [
        for (final t in (j['time_thresholds'] as List)) (t as num).toInt(),
      ],
      bareNumberGramsThreshold:
          (j['bare_number_grams_threshold'] as num).toDouble(),
      qbFallback: {
        for (final e in (j['qb_fallback'] as Map).entries)
          _norm(e.key as String): (e.value as num).toDouble(),
      },
    );
  }
}

/// Una misura non metrica. `grams` è l'equivalente in g/ml per un ingrediente
/// di catalogo metrico; `pieces` dice se la misura conta pezzi (2 spicchi = 2)
/// per un ingrediente in `pz`; `qb` la degrada a "quanto basta" quando una
/// quantità numerica sarebbe finta (un pizzico, un filo d'olio).
class _Measure {
  _Measure(this.grams, this.pieces, this.qb);

  final double? grams;
  final bool pieces;
  final bool qb;

  static _Measure fromJson(Map<String, dynamic> j) => _Measure(
        (j['grams'] as num?)?.toDouble(),
        (j['pieces'] as bool?) ?? false,
        (j['qb'] as bool?) ?? false,
      );
}

// ---------------------------------------------------------------------------
// Catalogo
// ---------------------------------------------------------------------------

class _CatalogEntry {
  _CatalogEntry(this.nome, this.reparto, this.unita, this.qb, this.seedKey);

  final String nome;
  final String? reparto;
  final String unita;
  final bool qb;
  final String? seedKey;
}

class _Catalog {
  _Catalog(this.byNorm);

  final Map<String, _CatalogEntry> byNorm;

  _CatalogEntry? lookup(String name) => byNorm[_norm(name)];

  static _Catalog load(File f, _Mapping mapping) {
    final byNorm = <String, _CatalogEntry>{};
    void add(_CatalogEntry e) => byNorm.putIfAbsent(_norm(e.nome), () => e);

    final lines = const LineSplitter().convert(f.readAsStringSync());
    for (var i = 1; i < lines.length; i++) {
      final c = lines[i].split(',').map((s) => s.trim()).toList();
      if (c.length < 4 || c[0].isEmpty) continue;
      add(_CatalogEntry(c[0], c[1].isEmpty ? null : c[1], c[2],
          c[3].toLowerCase() == 'true', c.length > 4 ? c[4] : null));
    }
    // Le voci curate si comportano come catalogo a tutti gli effetti: se una
    // ricetta le usa vengono create dall'import (FR-36 crea gli ingredienti
    // mancanti), quindi qui vanno risolte esattamente come le esistenti.
    for (final n in mapping.newIngredients) {
      add(_CatalogEntry(n.nome, n.reparto, n.unita, n.qb, n.seedKey));
    }
    return _Catalog(byNorm);
  }
}

// ---------------------------------------------------------------------------
// Risoluzione di una ricetta
// ---------------------------------------------------------------------------

class _Line {
  _Line(this.catalogName, this.qty);

  final String catalogName;

  /// `null` = q.b.
  final double? qty;
}

class _Recipe {
  _Recipe({
    required this.seedKey,
    required this.title,
    required this.portata,
    required this.difficulty,
    required this.time,
    required this.url,
    required this.people,
    required this.lines,
  });

  final String seedKey;
  final String title;
  final String portata;
  final String? difficulty;
  final String? time;
  final String url;
  final int people;
  final List<_Line> lines;
}

class _Resolver {
  _Resolver({
    required this.catalog,
    required this.mapping,
    required this.report,
    required this.seededDishKeys,
  });

  final _Catalog catalog;
  final _Mapping mapping;
  final _Report report;
  final Set<String> seededDishKeys;

  _Recipe? resolve(Map<String, dynamic> raw, Map<String, String> seenKeys) {
    final title = ((raw['title'] as String?) ?? '').trim();
    if (title.isEmpty) return report.drop('titolo mancante', '(senza titolo)');

    final portata = mapping.categories[raw['category'] as String? ?? ''];
    if (portata == null) {
      return report.drop('categoria fuori ambito', title);
    }

    final people = (raw['people'] as num?)?.toInt() ?? 0;
    if (people <= 0) return report.drop('dosi_per mancante (people: 0)', title);

    final url = ((raw['url'] as String?) ?? '').trim();
    if (!url.startsWith('http')) return report.drop('url assente o non http', title);

    final seedKey = slugify(title);
    if (seedKey.isEmpty) return report.drop('seed_key vuoto dopo slugify', title);
    final clash = seenKeys[seedKey];
    if (clash != null) {
      return report.drop('seed_key duplicato (già preso da "$clash")', title);
    }
    if (seededDishKeys.contains(seedKey)) {
      return report.drop('seed_key già usato da un piatto del seed', title,
          detail: title);
    }
    // `SeedNameResolver` cerca in UNA SOLA mappa seed_key, condivisa fra
    // ingredienti e piatti: una ricetta con lo stesso seed_key di un
    // ingrediente ne erediterebbe la traduzione e in EN/DA mostrerebbe il nome
    // dell'ingrediente al posto del proprio. Vedi CLAUDE.md (L2).
    if (catalog.byNorm.values
        .any((i) => i.seedKey != null && i.seedKey == seedKey)) {
      return report.drop('seed_key già usato da un ingrediente', title,
          detail: title);
    }

    final rawIngredients = (raw['ingredients'] as List?) ?? const [];
    if (rawIngredients.isEmpty) return report.drop('nessun ingrediente', title);

    // GialloZafferano ripete lo stesso ingrediente in sezioni diverse della
    // stessa ricetta (es. l'olio nel soffritto e quello a crudo). L'import
    // rifiuta due righe per lo stesso ingrediente (UNIQUE(dish_id,
    // ingredient_id)), quindi qui si sommano — che è anche la quantità giusta
    // da comprare.
    final merged = <String, double?>{};
    final order = <String>[];
    for (final item in rawIngredients) {
      if (item is! List || item.length < 2) continue;
      final gzName = (item[0] as String).trim();
      final gzQty = (item[1] as String).trim();
      if (gzName.isEmpty) continue;

      final entry = _lookup(gzName);
      if (entry == null) {
        return report.drop('ingrediente non mappato', title, detail: gzName);
      }

      final qty = _quantity(entry, gzQty);
      if (!qty.ok) {
        return report.drop('quantità non convertibile', title,
            detail: '$gzName → "$gzQty" (${entry.unita})');
      }

      if (!order.contains(entry.nome)) {
        order.add(entry.nome);
        merged[entry.nome] = qty.value;
      } else if (qty.value != null) {
        merged[entry.nome] = (merged[entry.nome] ?? 0) + qty.value!;
      }
    }
    if (order.isEmpty) return report.drop('nessun ingrediente risolto', title);

    seenKeys[seedKey] = title;
    report.kept++;
    return _Recipe(
      seedKey: seedKey,
      title: title,
      portata: portata,
      difficulty: mapping.difficulties[raw['difficulty'] as String? ?? ''],
      time: _time((raw['time'] as num?)?.toInt()),
      url: url,
      people: people,
      lines: [for (final n in order) _Line(n, merged[n])],
    );
  }

  _CatalogEntry? _lookup(String gzName) {
    final alias = mapping.aliases[_norm(gzName)];
    if (alias != null) {
      final e = catalog.lookup(alias);
      if (e == null) {
        throw StateError('alias "$gzName" punta a "$alias", che non è in '
            'catalogo né tra i new_ingredients — correggi tool/gz_mapping.json');
      }
      return e;
    }
    return catalog.lookup(gzName);
  }

  String? _time(int? minutes) {
    if (minutes == null || minutes <= 0) return null;
    final t = mapping.timeThresholds;
    if (minutes <= t[0]) return TimeEstimate.veloce.dbValue;
    if (minutes <= t[1]) return TimeEstimate.medio.dbValue;
    return TimeEstimate.lento.dbValue;
  }

  /// Converte la quantità GialloZafferano nell'unità del catalogo.
  ///
  /// La regola è guidata dall'unità di catalogo (FR-5: l'unità la decide sempre
  /// il catalogo, mai la ricetta):
  ///   · ingrediente q.b.            → nessuna quantità, punto;
  ///   · unità metrica (g/ml/l)      → si converte, usando il peso medio del
  ///                                   pezzo quando la ricetta conta pezzi;
  ///   · unità `pz`                  → si conta, usando il peso medio del pezzo
  ///                                   quando la ricetta è in grammi.
  _QtyResult _quantity(_CatalogEntry entry, String rawQty) {
    if (entry.qb) return const _QtyResult(null);

    final parsed = _parseQty(rawQty);
    if (parsed == null) return _QtyResult.unresolved;
    // La sorgente dice "q.b." ma il catalogo pesa questo ingrediente (es.
    // "farina q.b." per infarinare, mentre Farina 00 è in grammi): si usa il
    // ripiego curato, o si scarta la ricetta. Vedi `_Mapping.qbFallback`.
    if (parsed.qb) return _fallback(entry);

    final unit = Unit.tryParse(entry.unita);
    if (unit == null) return _QtyResult.unresolved;
    final wantsPieces = unit == Unit.pezzo;

    // 1. La ricetta usa un'unità metrica.
    if (parsed.metricGrams != null) {
      final g = parsed.metricGrams!;
      if (!wantsPieces) return _QtyResult(_toCatalogUnit(g, unit));
      final w = mapping.pieceWeights[_norm(entry.nome)];
      if (w == null || w <= 0) return _QtyResult.unresolved;
      return _QtyResult(g / w);
    }

    // 2. La ricetta usa una misura da cucina (cucchiaio, spicchio, fetta…).
    if (parsed.measure != null) {
      final m = mapping.measures[parsed.measure!];
      if (m == null) return _QtyResult.unresolved;
      if (m.qb) return _fallback(entry); // "1 pizzico", "un filo di…"
      if (wantsPieces) {
        if (m.pieces) return _QtyResult(parsed.count!);
        final w = mapping.pieceWeights[_norm(entry.nome)];
        if (m.grams == null || w == null || w <= 0) return _QtyResult.unresolved;
        return _QtyResult(parsed.count! * m.grams! / w);
      }
      if (m.grams == null) return _QtyResult.unresolved;
      return _QtyResult(_toCatalogUnit(parsed.count! * m.grams!, unit));
    }

    // 3. Numero nudo: "4" uova, "2" cipolle, "500" (grammi, unità persa).
    //
    // È l'unico caso ambiguo del formato GialloZafferano: "500" per il pesce
    // spada sono 500 g, "12" per i gamberi sono 12 gamberi. La soglia
    // `bare_number_grams_threshold` scioglie l'ambiguità con una regola
    // dichiarata invece che caso per caso — nessuno compra 50+ PEZZI di un
    // ingrediente che si vende a peso. Sopra soglia vince sempre la lettura
    // metrica, anche quando un peso-pezzo esiste: senza questa precedenza
    // "Patate 800" diventerebbe 800 patate.
    if (parsed.count != null) {
      final n = parsed.count!;
      final w = mapping.pieceWeights[_norm(entry.nome)];
      if (n >= mapping.bareNumberGramsThreshold) {
        if (!wantsPieces) return _QtyResult(_toCatalogUnit(n, unit));
        if (w != null && w > 0) return _QtyResult(n / w);
        // Sopra soglia il numero sono grammi, ma senza peso-pezzo non si sa in
        // quanti pezzi convertirli. Tenerlo come conteggio darebbe "500 ananas".
        return _QtyResult.unresolved;
      }
      if (wantsPieces) return _QtyResult(n);
      if (w == null || w <= 0) return _QtyResult.unresolved;
      return _QtyResult(_toCatalogUnit(n * w, unit));
    }

    return _QtyResult.unresolved;
  }

  /// Quantità di ripiego per un "q.b." che il catalogo pesa. Assente dalla
  /// tabella = si scarta la ricetta: meglio nessuna ricetta che una quantità
  /// inventata a caso.
  _QtyResult _fallback(_CatalogEntry entry) {
    final v = mapping.qbFallback[_norm(entry.nome)];
    return v == null ? _QtyResult.unresolved : _QtyResult(v);
  }

  /// g/ml sono la base comune (in cucina 1 g ≈ 1 ml è un'approssimazione
  /// accettabile e già implicita nel catalogo, che usa g per i solidi e ml per
  /// i liquidi); qui si scende solo verso l'unità che il catalogo dichiara.
  double _toCatalogUnit(double gramsOrMl, Unit unit) => switch (unit) {
        Unit.grammi || Unit.millilitri => gramsOrMl,
        Unit.chilogrammi || Unit.litri => gramsOrMl / 1000,
        Unit.pezzo => gramsOrMl,
      };
}

/// Esito della conversione di una quantità. Tre stati distinti, non due:
/// convertita, "q.b." (assenza VOLUTA di quantità) e non convertibile — che
/// scarta la ricetta. Un `double?` solo non basterebbe a distinguere gli
/// ultimi due, ed è esattamente la confusione che porterebbe a importare
/// silenziosamente una riga senza quantità al posto di scartarla.
class _QtyResult {
  const _QtyResult(this.value) : ok = true;
  const _QtyResult._unresolved()
      : value = null,
        ok = false;

  static const unresolved = _QtyResult._unresolved();

  /// `null` = q.b. (valido solo quando [ok]).
  final double? value;
  final bool ok;
}

// ---------------------------------------------------------------------------
// Parsing della quantità testuale
// ---------------------------------------------------------------------------

class _ParsedQty {
  const _ParsedQty({this.metricGrams, this.measure, this.count, this.qb = false});

  /// Quantità già in g/ml.
  final double? metricGrams;

  /// Misura da cucina riconosciuta (singolare normalizzato).
  final String? measure;

  /// Numero associato (a `measure`, o nudo).
  final double? count;

  final bool qb;
}

const _metricUnits = <String, double>{
  'g': 1, 'gr': 1, 'grammi': 1, 'grammo': 1,
  'kg': 1000, 'chilogrammi': 1000, 'chilo': 1000, 'chili': 1000,
  'ml': 1, 'millilitri': 1,
  'cl': 10, 'dl': 100,
  'l': 1000, 'lt': 1000, 'litri': 1000, 'litro': 1000,
};

/// Plurali/varianti → forma canonica usata in `measures` di gz_mapping.json.
const _measureAliases = <String, String>{
  'cucchiai': 'cucchiaio', 'cucchiaino': 'cucchiaino', 'cucchiaini': 'cucchiaino',
  'spicchi': 'spicchio', 'foglie': 'foglia', 'rametti': 'rametto',
  'ciuffi': 'ciuffo', 'mazzetti': 'mazzetto', 'coste': 'costa',
  'fette': 'fetta', 'pizzichi': 'pizzico', 'bustine': 'bustina',
  'bicchieri': 'bicchiere', 'manciate': 'manciata', 'noci': 'noce',
  'barattoli': 'barattolo', 'vasetti': 'vasetto', 'lattine': 'lattina',
  'confezioni': 'confezione', 'scatole': 'scatola', 'teste': 'testa',
  'gambi': 'gambo', 'falde': 'falda', 'fili': 'filo', 'grani': 'grano',
  'stecche': 'stecca', 'baccelli': 'baccello', 'fogli': 'foglio',
  'pezzi': 'pezzo', 'tazze': 'tazza', 'goccie': 'goccia', 'gocce': 'goccia',
  'rotoli': 'rotolo', 'mestoli': 'mestolo', 'tuorli': 'tuorlo',
  'albumi': 'albume', 'cucchiaiate': 'cucchiaio', 'spicchietti': 'spicchio',
  'cubetti': 'cubetto', 'bicchierini': 'bicchierino', 'sfoglie': 'foglio',
};

/// Aggettivi che GialloZafferano attacca al numero ("1 piccola", "2 medie",
/// "4 intere"): non sono unita' di misura, vanno ignorati e il numero letto
/// come conteggio nudo. Senza questa lista finirebbero in `measures` come
/// misure sconosciute e scarterebbero la ricetta.
const _ignoredWords = <String>{
  'piccolo', 'piccola', 'piccoli', 'piccole',
  'medio', 'media', 'medi', 'medie',
  'grande', 'grandi', 'grosso', 'grossa', 'grossi', 'grosse',
  'intero', 'intera', 'interi', 'intere',
  'fresco', 'fresca', 'freschi', 'fresche',
  'secco', 'secca', 'secchi', 'secche',
  'circa', 'abbondante', 'colmo', 'colmi', 'colma', 'colme',
  'maturo', 'matura', 'maturi', 'mature', 'rasa', 'raso',
};

final _numberRe = RegExp(r'(\d+(?:[.,]\d+)?)\s*([a-zà-ù]+\.?)?');

_ParsedQty? _parseQty(String raw) {
  var s = raw.toLowerCase().trim();
  if (s.isEmpty) return const _ParsedQty(qb: true);

  // Frazioni tipografiche: GialloZafferano usa ½ come quantità a sé stante.
  s = s
      .replaceAll('½', ' 0.5 ')
      .replaceAll('¼', ' 0.25 ')
      .replaceAll('¾', ' 0.75 ')
      .replaceAll('⅓', ' 0.33 ')
      .replaceAll('⅔', ' 0.67 ');

  // Note fra parentesi: "(da pulire) 500 g", "(circa 2 medie) 110 g".
  // Vanno via PRIMA di cercare il numero, altrimenti "circa 2" vince su "110 g".
  s = s.replaceAll(RegExp(r'\([^)]*\)'), ' ');

  // "mezzo limone", "metà cipolla", "1/2 bicchiere". Niente `\b` finale: in
  // Dart il word boundary è ASCII, e dopo la `à` di "metà" non scatta.
  s = s.replaceAll(RegExp(r'\b(mezz[oaie]|met[aà])'), ' 0.5 ');
  s = s.replaceAll(RegExp(r'\b1\s*/\s*2\b'), ' 0.5 ');

  if (RegExp(r'\bq\.?\s?b\.?').hasMatch(s)) return const _ParsedQty(qb: true);
  // "qualche goccia", "un po' di": quantità dichiaratamente vaghe. Meglio q.b.
  // che un numero inventato — è la stessa scelta di FR-6.
  if (RegExp(r'\b(qualche|un po|quanto basta)').hasMatch(s)) {
    return const _ParsedQty(qb: true);
  }

  // Si prende l'ULTIMA coppia numero+parola: le note sono anteposte
  // ("da grattugiare 50 g", "raffermo 4 fette", "medie 2"), la quantità vera
  // sta in fondo.
  _ParsedQty? best;
  for (final m in _numberRe.allMatches(s)) {
    final n = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    if (n == null) continue;
    final word = (m.group(2) ?? '').replaceAll('.', '').trim();
    if (word.isEmpty || _ignoredWords.contains(word)) {
      best = _ParsedQty(count: n);
      continue;
    }
    final metric = _metricUnits[word];
    if (metric != null) {
      best = _ParsedQty(metricGrams: n * metric);
      continue;
    }
    final measure = _measureAliases[word] ?? word;
    best = _ParsedQty(measure: measure, count: n);
  }
  return best;
}

// ---------------------------------------------------------------------------
// Report
// ---------------------------------------------------------------------------

class _Report {
  int kept = 0;
  final reasons = <String, int>{};
  final details = <String, Map<String, int>>{};

  Null drop(String reason, String title, {String? detail}) {
    reasons[reason] = (reasons[reason] ?? 0) + 1;
    if (detail != null) {
      final m = details.putIfAbsent(reason, () => <String, int>{});
      m[detail] = (m[detail] ?? 0) + 1;
    }
    return null;
  }

  void print(List<_Recipe> kept, _Mapping mapping, List<_NewIngredient> used) {
    final out = StringBuffer();
    out.writeln('\n═══ REPORT ═══');
    out.writeln('Ricette importate: ${kept.length}');
    final byPortata = <String, int>{};
    for (final r in kept) {
      byPortata[r.portata] = (byPortata[r.portata] ?? 0) + 1;
    }
    out.writeln('  per portata: ${byPortata.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
    out.writeln('Ingredienti nuovi effettivamente usati: ${used.length}'
        ' (curati: ${mapping.newIngredients.length})');
    final unused = mapping.newIngredients
        .where((i) => !used.any((u) => u.nome == i.nome))
        .map((i) => i.nome)
        .toList();
    if (unused.isNotEmpty) {
      out.writeln('  MAI usati (rimuovili da gz_mapping.json): ${unused.join(', ')}');
    }

    out.writeln('\nScarti per motivo:');
    final sorted = reasons.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final e in sorted) {
      out.writeln('  ${e.value.toString().padLeft(6)}  ${e.key}');
    }

    for (final reason in ['ingrediente non mappato', 'quantità non convertibile']) {
      final d = details[reason];
      if (d == null) continue;
      final top = d.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      out.writeln('\nTop 60 — $reason:');
      for (final e in top.take(60)) {
        out.writeln('  ${e.value.toString().padLeft(5)}  ${e.key}');
      }
    }
    stdout.write(out.toString());
  }
}

// ---------------------------------------------------------------------------
// Output
// ---------------------------------------------------------------------------

void _writeRecipesCsv(List<_Recipe> recipes) {
  final b = StringBuffer(
      'seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per\n');
  for (final r in recipes) {
    b.writeln([
      r.seedKey,
      _csv(r.title),
      r.portata,
      r.difficulty ?? '',
      r.time ?? '',
      _csv(r.url),
      'giallozafferano',
      r.people,
    ].join(','));
  }
  File('assets/import_ricette.csv').writeAsStringSync(b.toString());
}

void _writeIngredientsCsv(List<_Recipe> recipes) {
  final b = StringBuffer('ricetta_seed_key,ingrediente,quantita_origine\n');
  for (final r in recipes) {
    for (final l in r.lines) {
      b.writeln('${r.seedKey},${_csv(l.catalogName)},${_qty(l.qty)}');
    }
  }
  File('assets/import_ricette_ingredienti.csv').writeAsStringSync(b.toString());
}

/// Le quantità nel CSV sono nelle dosi di origine (`dosi_per`); il riscalo a
/// base 4 e l'arrotondamento li fa l'app (FR-36), non questo generatore.
String _qty(double? q) {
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

void _extendSeedCatalog(List<_NewIngredient> add) {
  if (add.isEmpty) return;
  final f = File('assets/seed_ingredienti.csv');
  var text = f.readAsStringSync();
  final existing = const LineSplitter()
      .convert(text)
      .skip(1)
      .map((l) => _norm(l.split(',').first))
      .toSet();
  if (!text.endsWith('\n')) text += '\n';
  final b = StringBuffer(text);
  for (final i in add) {
    if (existing.contains(_norm(i.nome))) continue;
    b.writeln('${i.nome},${i.reparto},${i.unita},${i.qb},${i.seedKey}');
  }
  f.writeAsStringSync(b.toString());
}

void _extendTranslations(List<_NewIngredient> add) {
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

// ---------------------------------------------------------------------------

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

List<Map<String, dynamic>> _loadRecipes(Directory dir) {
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
  out.sort((a, b) => ((a['title'] as String?) ?? '')
      .compareTo((b['title'] as String?) ?? ''));
  return out;
}

/// Normalizzazione per il confronto dei nomi: accenti via, minuscolo,
/// apostrofi e punteggiatura a spazio, e le particelle che GialloZafferano usa
/// e il catalogo no (`di`, `d'`, `DOP`, `IGP`) rimosse — così "Parmigiano
/// Reggiano DOP" trova "Parmigiano Reggiano" senza bisogno di un alias.
String _norm(String s) {
  var t = removeDiacritics(s).toLowerCase().replaceAll(RegExp("['’]"), ' ');
  t = t.replaceAll(RegExp(r'\b(di|d|dop|igp)\b'), ' ');
  return t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

// Riferimenti usati solo per far fallire la compilazione se un'invariante
// dell'app cambia: le liste vivono in lib/core e sono la fonte di verità.
// ignore: unused_element
void _invariants() {
  assert(reparti.isNotEmpty);
  assert(Difficulty.values.isNotEmpty);
}
