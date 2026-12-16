// Mapping per-sorgente (FR-37.1): i dati curati che dicono come leggere le
// ricette di UN sito.
//
// Schema di base: aliases, new_ingredients, measures, piece_weights,
// categories, difficulties, time_thresholds, bare_number_grams_threshold,
// qb_fallback. Campi OPZIONALI:
//
//   language          "it" (default) | "da": sceglie la grammatica delle
//                     quantità e la lingua in cui si confrontano i nomi con il
//                     catalogo (per "da": i nomi danesi di
//                     seed_translations.json, FR-37.3)
//   extends           altro file di mapping da cui ereditare (una base
//                     condivisa da più siti nella stessa lingua)
//   inherit           chiavi prese da un altro mapping (vedi `_loadMerged`)
//   descriptor_words  parole di preparazione da ignorare nel nome ("hakket",
//                     "friskkværnet"…)
//   descriptor_guards parola → reparti in cui ignorarla CAMBIEREBBE prodotto
//                     ("hakket" davanti a una carne = macinato)
//   require_density   da volume a peso solo con una densità dichiarata
//   densities         nome di catalogo → g/ml
//   skip_names        nomi da saltare perché non si comprano (l'acqua)
//   measures.*.ml     equivalente in ml di una misura, per le voci a volume
//   unprefixed_seed_keys  true: seed_key = slug del titolo, senza il prefisso
//                     della sorgente (solo per una sorgente le cui chiavi sono
//                     state spedite così prima di FR-37.8: vedi
//                     `recipeSeedKey`)
//   shipped_minimum   quante ricette di questa sorgente il batch locale deve
//                     contenere almeno (guardia per una sorgente i cui dump
//                     non esistono più: le sue righe si possono solo
//                     conservare, vedi `PreservedRows`)
//   crawl             come il crawler legge il sito (vedi `sites.dart`)
//
// Dove sta il file: `tool/mappings/<sorgente>.json`. **Non è versionato**
// (.gitignore): quali siti leggere e come è una scelta di chi fa il deploy.
// `tool/mappings/example.json` è il modello documentato, ed è l'unico file
// della cartella nel repository.

import 'dart:convert';
import 'dart:io';

import 'package:forkast/core/diacritics.dart';
import 'package:path/path.dart' as p;

String mappingPathFor(String source) => 'tool/mappings/$source.json';

class NewIngredient {
  NewIngredient(this.nome, this.reparto, this.unita, this.qb, this.seedKey,
      this.en, this.da, {this.declaredIn});

  final String nome;
  final String reparto;
  final String unita;
  final bool qb;
  final String seedKey;
  final String en;
  final String da;

  /// Il file di mapping che la dichiara (solo report).
  final String? declaredIn;

  static NewIngredient fromJson(Map<String, dynamic> j) => NewIngredient(
        j['nome'] as String,
        j['reparto'] as String,
        j['unita'] as String,
        (j['qb'] as bool?) ?? false,
        j['seed_key'] as String,
        j['en'] as String,
        j['da'] as String,
        declaredIn: j['__declared_in'] as String?,
      );

  bool sameAs(NewIngredient o) =>
      nome == o.nome &&
      reparto == o.reparto &&
      unita == o.unita &&
      qb == o.qb &&
      seedKey == o.seedKey &&
      en == o.en &&
      da == o.da;
}

/// Una misura non metrica. `grams` è l'equivalente in g/ml per un ingrediente
/// di catalogo metrico; `ml`, se c'è, lo sostituisce per le voci a volume
/// (un cucchiaio è 12 g di farina ma 15 ml di latte); `pieces` dice se la
/// misura conta pezzi (2 spicchi = 2) per un ingrediente in `pz`; `qb` la
/// degrada a "quanto basta" quando una quantità numerica sarebbe finta (un
/// pizzico, un filo d'olio).
class Measure {
  Measure(this.grams, this.pieces, this.qb, {this.ml});

  final double? grams;
  final double? ml;
  final bool pieces;
  final bool qb;

  static Measure fromJson(Map<String, dynamic> j) => Measure(
        (j['grams'] as num?)?.toDouble(),
        (j['pieces'] as bool?) ?? false,
        (j['qb'] as bool?) ?? false,
        ml: (j['ml'] as num?)?.toDouble(),
      );
}

class SourceMapping {
  SourceMapping({
    required this.source,
    required this.path,
    required this.language,
    required this.aliases,
    required this.rawAliases,
    required this.newIngredients,
    required this.measures,
    required Map<String, double> pieceWeights,
    required this.categories,
    required this.difficulties,
    required this.timeThresholds,
    required this.bareNumberGramsThreshold,
    required Map<String, double> qbFallback,
    required this.descriptorWords,
    required this.descriptorGuards,
    required this.requireDensity,
    required Map<String, double> densities,
    this.unprefixedSeedKeys = false,
    this.shippedMinimum,
  })  : _pieceWeights = pieceWeights,
        _qbFallback = qbFallback,
        _densities = densities;

  final String source;
  final String path;

  /// "it" | "da".
  final String language;

  /// Nome nella lingua della sorgente (normalizzato) → nome nel catalogo.
  final Map<String, String> aliases;

  /// Gli alias come scritti nel file: servono al report (quali alias ha usato
  /// una ricetta) e al conteggio della curatela.
  final Map<String, String> rawAliases;

  /// Voci da aggiungere al catalogo, già curate con reparto/unità/qb/traduzioni.
  final List<NewIngredient> newIngredients;

  /// Misure "da cucina" → grammi/ml equivalenti (per ingredienti metrici) e/o
  /// conteggio di pezzi (per ingredienti in `pz`).
  final Map<String, Measure> measures;

  /// Peso medio di un pezzo, in grammi: serve nei due sensi — un ingrediente di
  /// catalogo in `pz` con quantità in grammi, e viceversa.
  final Map<String, double> _pieceWeights;

  final Map<String, String> categories;
  final Map<String, String> difficulties;
  final List<int> timeThresholds;

  /// Vedi `convertQuantity`, caso 3.
  final double bareNumberGramsThreshold;

  /// Quantità di ripiego, **nell'unità del catalogo**, per gli ingredienti che
  /// la sorgente marca "q.b." ma che il catalogo pesa.
  ///
  /// Serve perché i due modelli non coincidono: per l'app "q.b." è una
  /// proprietà dell'INGREDIENTE (FR-6, `is_qb`), per una ricetta è una
  /// proprietà dell'USO — zucchero a velo per spolverare, burro per ungere,
  /// farina per infarinare. Senza ripiego resterebbero due sole strade, e sono
  /// entrambe peggiori: emettere una riga senza quantità (che `aggregateList`
  /// somma come 0, quindi "Farina 00: 0 g" in lista) o scartare la ricetta.
  /// I valori sono approssimazioni DICHIARATE — stanno nel mapping, dove si
  /// rileggono e si correggono.
  final Map<String, double> _qbFallback;

  /// Parole di preparazione da ignorare nei nomi (solo "da").
  final Set<String> descriptorWords;

  /// Parola → reparti in cui ignorarla cambierebbe il prodotto comprato.
  final Map<String, Set<String>> descriptorGuards;

  /// Da volume a peso solo con una densità dichiarata in [density]. Le
  /// ricette danesi misurano a dl anche farina, riso e fiocchi d'avena, e
  /// "1 dl = 100 g" per i fiocchi d'avena è il 250% del vero: un errore muto
  /// della stessa famiglia di "250 pz di peperoni". Un mapping che non lo
  /// chiede mantiene l'approssimazione storica 1 g ≈ 1 ml.
  final bool requireDensity;
  final Map<String, double> _densities;

  /// Vedi `unprefixed_seed_keys` nell'intestazione e `recipeSeedKey`.
  final bool unprefixedSeedKeys;

  /// Vedi `shipped_minimum` nell'intestazione.
  final int? shippedMinimum;

  double? pieceWeight(String catalogName) =>
      _pieceWeights[normItalian(catalogName)];
  double? qbFallbackFor(String catalogName) =>
      _qbFallback[normItalian(catalogName)];
  double? density(String catalogName) => _densities[normItalian(catalogName)];

  bool hasQbFallback(String catalogName) =>
      _qbFallback.containsKey(normItalian(catalogName));

  /// Le voci di `qb_fallback` come scritte nel file (per il report).
  final rawQbFallback = <String, double>{};
  final rawDensities = <String, double>{};

  /// Voci di `qb_fallback` prese con `inherit` da un altro mapping (non
  /// dichiarate da questo), e il file da cui vengono.
  final inheritedQbFallback = <String>{};
  String? inheritedFrom;

  /// Nomi (lingua della sorgente, normalizzati) di ciò che una ricetta chiede
  /// ma nessuno compra: l'acqua del rubinetto. La riga si SALTA — non è un
  /// ingrediente non risolto, e la ricetta resta (decisione del PO sul PoC
  /// FR-37: "drop water lines"). Si confronta anche senza parole di
  /// preparazione, così "kogende vand" e "koldt vand" sono acqua come "vand".
  final skipNames = <String>{};

  /// Normalizzazione dei nomi nella lingua della sorgente.
  String normSource(String s) =>
      language == 'da' ? normDanishName(s) : normItalian(s);

  static SourceMapping load(String source, {String? path}) {
    final p = path ?? mappingPathFor(source);
    final j = _loadMerged(File(p));
    final language = (j['language'] as String?) ?? 'it';
    String norm(String s) =>
        language == 'da' ? normDanishName(s) : normItalian(s);

    final m = SourceMapping(
      source: source,
      path: p,
      language: language,
      aliases: {
        for (final e in (j['aliases'] as Map).entries)
          norm(e.key as String): e.value as String,
      },
      rawAliases: {
        for (final e in (j['aliases'] as Map).entries)
          e.key as String: e.value as String,
      },
      newIngredients: [
        for (final i in (j['new_ingredients'] as List))
          NewIngredient.fromJson(i as Map<String, dynamic>),
      ],
      measures: {
        for (final e in (j['measures'] as Map).entries)
          e.key as String: Measure.fromJson(e.value as Map<String, dynamic>),
      },
      pieceWeights: {
        for (final e in (j['piece_weights'] as Map).entries)
          normItalian(e.key as String): (e.value as num).toDouble(),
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
          normItalian(e.key as String): (e.value as num).toDouble(),
      },
      descriptorWords: {
        for (final w in (j['descriptor_words'] as List?) ?? const [])
          normDanishName(w as String),
      },
      descriptorGuards: {
        for (final e in ((j['descriptor_guards'] as Map?) ?? const {}).entries)
          normDanishName(e.key as String): {
            for (final r in e.value as List) r as String,
          },
      },
      requireDensity: (j['require_density'] as bool?) ?? false,
      densities: {
        for (final e in ((j['densities'] as Map?) ?? const {}).entries)
          normItalian(e.key as String): (e.value as num).toDouble(),
      },
      unprefixedSeedKeys: (j['unprefixed_seed_keys'] as bool?) ?? false,
      shippedMinimum: (j['shipped_minimum'] as num?)?.toInt(),
    );
    for (final e in (j['qb_fallback'] as Map).entries) {
      m.rawQbFallback[e.key as String] = (e.value as num).toDouble();
    }
    for (final e in ((j['densities'] as Map?) ?? const {}).entries) {
      m.rawDensities[e.key as String] = (e.value as num).toDouble();
    }
    m.skipNames.addAll([
      for (final n in (j['skip_names'] as List?) ?? const []) norm(n as String),
    ]);
    final inherited = (j['__inherited'] as Map?) ?? const {};
    m.inheritedQbFallback
        .addAll(((inherited['qb_fallback'] as List?) ?? const []).cast<String>());
    m.inheritedFrom = j['__inherited_from'] as String?;
    return m;
  }

  /// Carica un mapping risolvendo `extends` e `inherit`.
  ///
  /// `extends`: la base prima, poi il figlio sopra. Mappe fuse (vince il
  /// figlio), liste concatenate, scalari sovrascritti. Così un sito danese
  /// dichiara solo ciò che ha di suo.
  ///
  /// `inherit: {"from": <file>, "keys": [...]}`: prende da un ALTRO mapping
  /// solo le chiavi elencate, come base sotto le proprie. Serve ai dati che
  /// descrivono il CATALOGO e non la sorgente — il peso di una cipolla
  /// (`piece_weights`), quanto comprare di un "q.b." pesato (`qb_fallback`) —
  /// e che un altro mapping ha già curato: copiarli li farebbe divergere.
  /// Le voci ereditate restano riconoscibili (vedi [inheritedQbFallback]),
  /// perché il report distingue le voci nuove da quelle riusate.
  static Map<String, dynamic> _loadMerged(File f, [int depth = 0]) {
    if (depth > 4) throw StateError('extends troppo annidato: ${f.path}');
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    for (final n in (j['new_ingredients'] as List?) ?? const []) {
      (n as Map)['__declared_in'] ??= _clean(f.path);
    }
    final parent = j['extends'] as String?;
    var out = <String, dynamic>{};
    if (parent != null) {
      final base = _loadMerged(File('${f.parent.path}/$parent'), depth + 1);
      out = Map<String, dynamic>.from(base);
      for (final e in j.entries) {
        if (e.key == 'extends' || e.key == '_comment') continue;
        final b = base[e.key];
        if (b is Map && e.value is Map) {
          out[e.key] = {...b, ...(e.value as Map)};
        } else if (b is List && e.value is List) {
          out[e.key] = [...b, ...(e.value as List)];
        } else {
          out[e.key] = e.value;
        }
      }
    } else {
      out = Map<String, dynamic>.from(j);
    }
    final inherit = j['inherit'] as Map?;
    if (inherit != null) {
      final other = _loadMerged(
          File('${f.parent.path}/${inherit['from']}'), depth + 1);
      final inherited = <String, List<String>>{
        ...((out['__inherited'] as Map?)?.cast<String, List<String>>() ?? {}),
      };
      for (final k in (inherit['keys'] as List).cast<String>()) {
        final theirs = (other[k] as Map?) ?? const {};
        final ours = (out[k] as Map?) ?? const {};
        out[k] = {...theirs, ...ours};
        inherited[k] = [
          for (final name in theirs.keys)
            if (!ours.containsKey(name)) name as String,
        ];
      }
      out['__inherited'] = inherited;
      out['__inherited_from'] = _clean('${f.parent.path}/${inherit['from']}');
    }
    return out;
  }
}

/// Percorso leggibile e stabile per il report: `/` come separatore, `..`
/// risolti (`tool/mappings/../x.json` → `tool/x.json`).
String _clean(String path) => p.posix.normalize(path.replaceAll('\\', '/'));

/// Normalizzazione per il confronto dei nomi italiani: accenti via, minuscolo,
/// apostrofi e punteggiatura a spazio, e le particelle che i siti italiani
/// usano e il catalogo no (`di`, `d'`, `DOP`, `IGP`) rimosse — così
/// "Parmigiano Reggiano DOP" trova "Parmigiano Reggiano" senza bisogno di un
/// alias.
String normItalian(String s) {
  var t = removeDiacritics(s).toLowerCase().replaceAll(RegExp("['’]"), ' ');
  t = t.replaceAll(RegExp(r'\b(di|d|dop|igp)\b'), ' ');
  return t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// Chiave di confronto per un nome danese (æ→ae, ø→oe, å→aa come nel resto
/// dell'app). Nessuna particella rimossa: in danese non ce ne sono di inerti.
String normDanishName(String s) => removeDiacritics(s)
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
