// Risoluzione di una ricetta (dump normalizzato) contro il catalogo.
//
// Il percorso italiano ("it") è quello del primo generatore, con gli stessi
// controlli nello stesso ordine: una ricetta si scarta al PRIMO
// problema e i contatori del report vedono solo quello. In più ogni riga
// lascia una traccia (come si è risolto il nome, come si è convertita la
// quantità), che serve al report Markdown del PoC FR-37: per costruirla si
// valutano anche le righe dopo il primo errore, senza che contino.
//
// Il percorso danese ("da", FR-37.3) confronta i nomi con i nomi DANESI del
// catalogo, poi con gli alias curati; le parole di preparazione non bloccano
// il confronto; le righe composte ("salt og peber") si dividono.

import 'package:forkast/core/diacritics.dart';
import 'package:forkast/core/dish_enums.dart';
import 'package:forkast/core/recipe_source.dart';

import 'catalog.dart';
import 'danish.dart';
import 'mapping.dart';
import 'quantity.dart';
import 'report.dart';

/// seed_key di una ricetta importata (FR-37.8). Ogni sorgente è nel proprio
/// spazio di nomi, così lo stesso titolo su due siti non collide:
/// `sito-a-lasagne`, `sito-b-lasagne`.
///
/// Eccezione, [prefixed] falso: una sorgente le cui chiavi sono già state
/// spedite come slug nudo del titolo, prima che esistesse il prefisso. Il suo
/// mapping lo dichiara (`unprefixed_seed_keys`): cambiarle romperebbe
/// l'idempotenza di FR-36, e ogni ricetta rientrerebbe come nuova.
String recipeSeedKey(String source, String title, {bool prefixed = true}) {
  final slug = slugify(title);
  if (slug.isEmpty) return '';
  return prefixed ? '$source-$slug' : slug;
}

class Line {
  Line(this.catalogName, this.qty);

  final String catalogName;

  /// `null` = q.b.
  final double? qty;
}

class Recipe {
  Recipe({
    required this.seedKey,
    required this.title,
    required this.portata,
    required this.difficulty,
    required this.time,
    required this.url,
    required this.people,
    required this.source,
    required this.lines,
  });

  final String seedKey;
  final String title;
  final String portata;
  final String? difficulty;
  final String? time;
  final String url;
  final int people;
  final String source;
  final List<Line> lines;
}

// ---------------------------------------------------------------------------
// Tracce (solo report)
// ---------------------------------------------------------------------------

enum MatchMethod { catalogName, danishName, alias }

class TargetTrace {
  TargetTrace(this.hit, this.qty);
  final Hit hit;
  final QtyResult qty;

  CatalogEntry get entry => hit.entry;
  MatchMethod get method => hit.method;
  List<String> get notes => hit.notes;
}

class LineTrace {
  LineTrace(this.rawName, this.rawQty, this.section);
  final String rawName;
  final String rawQty;
  final String? section;
  final targets = <TargetTrace>[];
  final notes = <String>[];

  /// `null` = riga risolta.
  String? failure;

  /// Riga saltata di proposito (`skip_names`: l'acqua del rubinetto).
  bool skipped = false;
}

class RecipeTrace {
  RecipeTrace(this.raw, this.source);
  final Map<String, dynamic> raw;
  final String source;
  final lines = <LineTrace>[];
  String? seedKey;
  String? portata;
  String? dropReason;
  String? dropDetail;
  Recipe? kept;

  String get title => ((raw['title'] as String?) ?? '').trim();
  String get url => ((raw['url'] as String?) ?? '').trim();
}

// ---------------------------------------------------------------------------
// Risoluzione dei nomi
// ---------------------------------------------------------------------------

/// Una voce di catalogo trovata per (una parte di) una riga.
class Hit {
  Hit(this.entry, this.method, this.key, [List<String>? notes])
      : notes = notes ?? const [];
  final CatalogEntry entry;
  final MatchMethod method;

  /// Il testo che ha trovato la voce — la chiave dell'alias o il nome — come
  /// scritto nella ricetta (minuscolo, accenti intatti).
  final String key;

  /// Come ci si è arrivati (parole ignorate, alternativa scelta…).
  final List<String> notes;

  Hit note(String n) => Hit(entry, method, key, [n, ...notes]);
}

class Resolver {
  Resolver({
    required this.catalog,
    required this.mapping,
    required this.report,
    required this.seededDishKeys,
    this.existingKeys = const {},
    this.traces,
  });

  final Catalog catalog;
  final SourceMapping mapping;
  final Report report;
  final Set<String> seededDishKeys;

  /// seed_key già spediti in `assets/import_ricette.csv` → loro sorgente.
  final Map<String, String> existingKeys;

  /// Se non `null`, ogni ricetta vi lascia la propria traccia.
  final List<RecipeTrace>? traces;

  bool get _danish => mapping.language == 'da';

  Recipe? resolve(Map<String, dynamic> raw, Map<String, String> seenKeys) {
    final source =
        recipeSourceKey(raw['source'] as String?) ?? mapping.source;
    final t = RecipeTrace(raw, source);
    traces?.add(t);
    Null drop(String reason, String title, {String? detail}) {
      t.dropReason = reason;
      t.dropDetail = detail;
      if (reason == 'categoria fuori ambito') {
        report.countCategory(source, raw['category']);
      }
      return report.drop(reason, title, detail: detail);
    }

    final title = t.title;
    if (title.isEmpty) return drop('titolo mancante', '(senza titolo)');

    final portata = _portata(raw['category']);
    t.portata = portata;
    if (portata == null) {
      return drop('categoria fuori ambito', title);
    }

    final people = (raw['people'] as num?)?.toInt() ?? 0;
    if (people <= 0) return drop('dosi_per mancante (people: 0)', title);

    final url = t.url;
    if (!url.startsWith('http')) return drop('url assente o non http', title);

    final seedKey = recipeSeedKey(source, title,
        prefixed: !mapping.unprefixedSeedKeys);
    t.seedKey = seedKey;
    if (seedKey.isEmpty) return drop('seed_key vuoto dopo slugify', title);
    final clash = seenKeys[seedKey];
    if (clash != null) {
      return drop('seed_key duplicato (già preso da "$clash")', title);
    }
    if (seededDishKeys.contains(seedKey)) {
      return drop('seed_key già usato da un piatto del seed', title,
          detail: title);
    }
    // `SeedNameResolver` cerca in UNA SOLA mappa seed_key, condivisa fra
    // ingredienti e piatti: una ricetta con lo stesso seed_key di un
    // ingrediente ne erediterebbe la traduzione e in EN/DA mostrerebbe il nome
    // dell'ingrediente al posto del proprio. Vedi CLAUDE.md (L2).
    if (catalog.byNorm.values
        .any((i) => i.seedKey != null && i.seedKey == seedKey)) {
      return drop('seed_key già usato da un ingrediente', title,
          detail: title);
    }
    // Una chiave già spedita da un'ALTRA sorgente: l'import la salterebbe
    // ("già presente") e la ricetta sparirebbe in silenzio. La stessa sorgente
    // che rigenera le proprie chiavi è invece il caso normale.
    final shippedBy = existingKeys[seedKey];
    if (shippedBy != null && shippedBy != source) {
      return drop('seed_key già spedito da un\'altra sorgente', title,
          detail: '$seedKey ($shippedBy)');
    }

    final rawIngredients = (raw['ingredients'] as List?) ?? const [];
    if (rawIngredients.isEmpty) return drop('nessun ingrediente', title);

    // La sorgente ripete lo stesso ingrediente in sezioni diverse della
    // stessa ricetta (es. l'olio nel soffritto e quello a crudo). L'import
    // rifiuta due righe per lo stesso ingrediente (UNIQUE(dish_id,
    // ingredient_id)), quindi qui si sommano — che è anche la quantità giusta
    // da comprare.
    final merged = <String, double?>{};
    final order = <String>[];
    (String, String?)? firstFailure; // (motivo, dettaglio)
    for (final item in rawIngredients) {
      if (item is! List || item.length < 2) continue;
      final srcName = (item[0] as String).trim();
      final srcQty = (item[1] as String).trim();
      if (srcName.isEmpty) continue;
      final lt = LineTrace(
          srcName, srcQty, item.length > 2 ? item[2] as String? : null);
      t.lines.add(lt);

      // (danese) Una misura scritta nel nome ("Små hakkede fed hvidløg")
      // appartiene alla quantità.
      var name = srcName;
      var qtyText = srcQty;
      if (_danish) {
        final moved = unitFromName(SplitLine(srcQty, srcName), _isDescriptor);
        if (moved.qty != srcQty) lt.notes.add('quantity read as "${moved.qty}"');
        name = moved.name;
        qtyText = moved.qty;
      }

      List<Hit>? match;
      try {
        match = _danish ? _resolveDanish(name, lt) : _resolveItalian(srcName);
      } on StateError catch (e) {
        // Un alias rotto: fuori dalla prima riga che fallisce resta un errore
        // di dati, come nel primo generatore. Dopo, è solo una nota di traccia.
        if (firstFailure == null) rethrow;
        lt.failure = '$e';
        continue;
      }
      if (match == null) {
        lt.failure = 'unresolved name';
        firstFailure ??= ('ingrediente non mappato', srcName);
        continue;
      }
      if (match.isEmpty) {
        lt.skipped = true; // acqua: non è un acquisto, non è un errore
        continue;
      }

      final parsed =
          _danish ? parseDanishQty(qtyText) : parseItalianQty(srcQty);
      // Una quantità vera condivisa da più ingredienti ("200 g ost og
      // skinke") non si divide a occhio: scartare, non indovinare. Una
      // quantità "q.b." (o un tsk, che lo è) vale invece per ognuno.
      if (match.length > 1 &&
          parsed != null &&
          _isRealAmount(parsed) &&
          match.any((h) => !h.entry.qb)) {
        lt.failure = 'compound line with a shared quantity';
        firstFailure ??= ('quantità non convertibile',
            '$srcName → "$srcQty" (riga composta)');
        continue;
      }

      var lineOk = true;
      for (final hit in match) {
        final entry = hit.entry;
        final qty = convertQuantity(entry, parsed, mapping);
        lt.targets.add(TargetTrace(hit, qty));
        if (!qty.ok) {
          lineOk = false;
          firstFailure ??= ('quantità non convertibile',
              '$srcName → "$srcQty" (${entry.unita})');
          continue;
        }
        if (firstFailure != null) continue;
        if (!order.contains(entry.nome)) {
          order.add(entry.nome);
          merged[entry.nome] = qty.value;
        } else if (qty.value != null) {
          merged[entry.nome] = (merged[entry.nome] ?? 0) + qty.value!;
        }
      }
      if (!lineOk) lt.failure = 'quantity not convertible';
    }
    if (firstFailure != null) {
      return drop(firstFailure.$1, title, detail: firstFailure.$2);
    }
    if (order.isEmpty) return drop('nessun ingrediente risolto', title);

    seenKeys[seedKey] = title;
    report.kept++;
    final r = Recipe(
      seedKey: seedKey,
      title: title,
      portata: portata,
      difficulty: mapping.difficulties[raw['difficulty'] as String? ?? ''],
      time: _time((raw['time'] as num?)?.toInt()),
      url: url,
      people: people,
      source: source,
      lines: [for (final n in order) Line(n, merged[n])],
    );
    t.kept = r;
    return r;
  }

  /// La categoria della sorgente → portata. Un sito può darne una stringa
  /// sola, un altro più d'una ("Hovedretter, Aftensmad"): vale
  /// la prima che il mapping conosce. Nessuna = fuori ambito (FR-37.6).
  String? _portata(Object? category) {
    if (category is List) {
      for (final c in category) {
        final p = mapping.categories[c];
        if (p != null) return p;
      }
      return null;
    }
    return mapping.categories[category as String? ?? ''];
  }

  bool _isRealAmount(ParsedQty p) {
    if (p.qb) return false;
    if (p.measure != null) return !(mapping.measures[p.measure!]?.qb ?? false);
    return p.metricGrams != null || p.count != null || p.hintGrams != null;
  }

  List<Hit>? _resolveItalian(String srcName) {
    final alias = mapping.aliases[normItalian(srcName)];
    if (alias != null) {
      final e = catalog.lookup(alias);
      if (e == null) {
        throw StateError('alias "$srcName" punta a "$alias", che non è in '
            'catalogo né tra i new_ingredients — correggi ${mapping.path}');
      }
      return [Hit(e, MatchMethod.alias, srcName)];
    }
    final e = catalog.lookup(srcName);
    return e == null ? null : [Hit(e, MatchMethod.catalogName, srcName)];
  }

  String? _time(int? minutes) {
    if (minutes == null || minutes <= 0) return null;
    final t = mapping.timeThresholds;
    if (minutes <= t[0]) return TimeEstimate.veloce.dbValue;
    if (minutes <= t[1]) return TimeEstimate.medio.dbValue;
    return TimeEstimate.lento.dbValue;
  }

  // -------------------------------------------------------------------------
  // Nomi danesi
  // -------------------------------------------------------------------------

  /// Pipeline, in ordine — il primo passo che trova vince, e ogni passo
  /// lascia una nota nella traccia:
  ///   1. nome intero: alias, poi nome danese del catalogo;
  ///   2. senza parole di preparazione (`hakket`, `friskkværnet`…), con la
  ///      guardia di `descriptor_guards`;
  ///   3. riga composta (`salt og peber`): ogni parte per conto suo, TUTTE
  ///      devono risolversi;
  ///   4. alternative (`piskefløde eller madlavningsfløde`): la prima, che è
  ///      quella che la ricetta propone per prima;
  ///   5. via le parole in coda una alla volta (`gulerødder i tynde stave`
  ///      → `gulerødder`): in danese la testa del sintagma sta davanti.
  /// Il passo 3 viene PRIMA del 5, altrimenti `salt og peber` diventerebbe
  /// `salt` e il pepe sparirebbe in silenzio.
  ///
  /// Si lavora sulle parole COME SCRITTE (minuscolo, æ/ø/å intatte), così la
  /// traccia si legge in danese; la normalizzazione serve solo al confronto.
  List<Hit>? _resolveDanish(String rawName, LineTrace lt) {
    final clean = cleanDanishName(rawName, isFiller: _isDescriptor);
    if (clean != rawName.trim()) lt.notes.add('cleaned to "$clean"');
    final text = clean
        .toLowerCase()
        .replaceAll(RegExp(r'og\s*/\s*eller'), 'eller')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    if (text.isEmpty) return null;
    // Lista vuota = riga saltata di proposito (non un errore).
    if (_isSkipped(text)) {
      lt.notes.add('skipped: "$text" is not bought');
      return const [];
    }

    return _resolveText(text, lt);
  }

  /// Passi 1–5 su un testo già pulito. [cut]: prima di dividere una riga
  /// composta si prova la TESTA senza la coda preposizionale — `champignoner
  /// i halve og kvarte`, `tigerrejer med halevifte`: l'"og" sta dentro la
  /// preparazione, non fra due ingredienti. Un nome che la coda la contiene
  /// davvero (`soltørrede tomater i olie`, `bønner på dåse`) è già stato
  /// trovato intero al passo 1.
  List<Hit>? _resolveText(String text, LineTrace lt, {bool cut = true}) {
    final whole = _level1(text, lt);
    if (whole != null) return [whole];

    if (cut) {
      final m = RegExp(r' (i|med|til|uden|fra|på) ').firstMatch(text);
      if (m != null && m.start > 0) {
        final r = _resolveText(text.substring(0, m.start), lt, cut: false);
        if (r != null) {
          final tail = text.substring(m.start + 1);
          return [for (final h in r) h.note('ignored trailing: "$tail"')];
        }
      }
    }

    if (text.contains(' og ')) {
      // Composta: o si risolvono TUTTE le parti, o la riga non si risolve.
      // Niente ripiego "via le parole in coda" sulla riga intera: su
      // `salt og cayennepeber` (pepe di Caienna ignoto) darebbe `salt`, e il
      // secondo ingrediente sparirebbe senza che nessuno lo veda.
      final hits = <Hit>[];
      for (final p in text.split(' og ').where((p) => p.isNotEmpty)) {
        if (_isSkipped(p)) {
          lt.notes.add('skipped part: "$p" is not bought');
          continue;
        }
        // "røde og gule peberfrugter": una parte fatta solo di aggettivi
        // descrive il nome che segue, non è un ingrediente.
        if (p.split(' ').every(_isDescriptor)) {
          lt.notes.add('"$p" qualifies the next part');
          continue;
        }
        final h = _level1(p, lt) ?? _alternative(p, lt) ?? _trailing(p, lt);
        if (h == null) {
          lt.notes.add('compound part "$p" unresolved');
          return null;
        }
        hits.add(h.note('compound part "$p"'));
      }
      return hits;
    }
    final alt = _alternative(text, lt);
    if (alt != null) return [alt];
    final tail = _trailing(text, lt);
    if (tail != null) return [tail];
    return null;
  }

  Hit? _exact(String text) {
    final hit = _exactForm(text);
    if (hit != null) return hit;
    // Singolare/plurale dell'ultima parola (la testa del sintagma danese):
    // `citron` trova `Citroner`, `avocadoer` trova `Avocado`.
    final words = text.split(' ');
    final head = words.removeLast();
    for (final v in danishInflections(head)) {
      final h = _exactForm([...words, v].join(' '));
      if (h != null) return h.note('"$head" read as "$v"');
    }
    // Parola composta con una parte "di misura": basilikum|blade,
    // dild|kviste, broccoli|buketter, grønkål|s|blade (la "s" di legame).
    for (final suffix in _partSuffixes) {
      if (!head.endsWith(suffix) || head.length <= suffix.length + 2) continue;
      var stem = head.substring(0, head.length - suffix.length);
      for (final candidate in [stem, if (stem.endsWith('s')) stem.substring(0, stem.length - 1)]) {
        final h = _exactForm([...words, candidate].join(' ')) ??
            danishInflections(candidate)
                .map((v) => _exactForm([...words, v].join(' ')))
                .whereType<Hit>()
                .firstOrNull;
        if (h != null) return h.note('"$head" read as "$candidate"');
      }
    }
    // Prefisso che non cambia l'acquisto: fuldkorns|pasta, fuldkorns|durummel.
    for (final prefix in _partPrefixes) {
      if (!head.startsWith(prefix) || head.length <= prefix.length + 2) continue;
      final stem = head.substring(prefix.length);
      final h = _exactForm([...words, stem].join(' ')) ??
          danishInflections(stem)
              .map((v) => _exactForm([...words, v].join(' ')))
              .whereType<Hit>()
              .firstOrNull;
      if (h != null) return h.note('"$head" read as "$stem"');
    }
    return null;
  }

  static const _partPrefixes = ['fuldkorns'];

  static const _partSuffixes = [
    'blade', 'kviste', 'stængler', 'buketter', 'toppe', 'top',
  ];

  Hit? _exactForm(String text) {
    final alias = mapping.aliases[normDanishName(text)];
    if (alias != null) {
      final e = catalog.lookup(alias);
      if (e == null) {
        throw StateError('alias "$text" punta a "$alias", che non è in '
            'catalogo né tra i new_ingredients — correggi ${mapping.path}');
      }
      return Hit(e, MatchMethod.alias, text);
    }
    final e = catalog.lookupDanish(text);
    return e == null ? null : Hit(e, MatchMethod.danishName, text);
  }

  bool _isDescriptor(String w) =>
      mapping.descriptorWords.contains(normDanishName(w));

  /// `vand`, e anche `kogende vand` / `koldt vand` (senza le parole di
  /// preparazione).
  bool _isSkipped(String text) {
    if (mapping.skipNames.isEmpty) return false;
    // Anche la sola testa prima di una preposizione: "vand til at fylde
    // bradepanden halvt op" è acqua.
    final head = text.split(RegExp(r' (i|med|til|uden|fra|på|af) ')).first;
    for (final t in {text, head}) {
      if (mapping.skipNames.contains(normDanishName(t))) return true;
      final rest = t.split(' ').where((w) => !_isDescriptor(w)).join(' ');
      if (rest.isNotEmpty && mapping.skipNames.contains(normDanishName(rest))) {
        return true;
      }
    }
    return false;
  }

  /// Passi 1 e 2.
  Hit? _level1(String text, LineTrace lt) {
    final hit = _exact(text);
    if (hit != null) return hit;
    final words = text.split(' ');
    if (!words.any(_isDescriptor) || words.every(_isDescriptor)) return null;
    // Prima gli aggettivi IN TESTA, uno alla volta ("dampede grønne bønner"
    // → "grønne bønner", che il catalogo conosce), poi tutti insieme.
    final candidates = <List<String>>[];
    for (var k = 1; k < words.length && _isDescriptor(words[k - 1]); k++) {
      candidates.add(words.sublist(k));
    }
    candidates.add(words.where((w) => !_isDescriptor(w)).toList());
    for (final rest in candidates) {
      final h = _exact(rest.join(' '));
      if (h == null) continue;
      final removed = [...words]..removeWhere(rest.contains);
      String? blocked;
      for (final w in removed) {
        final guarded = mapping.descriptorGuards[normDanishName(w)];
        if (guarded != null && guarded.contains(h.entry.reparto)) blocked = w;
      }
      if (blocked != null) {
        lt.notes.add('"$text" not matched to "${h.entry.nome}": "$blocked" '
            'changes the product in ${h.entry.reparto} — needs an alias');
        return null;
      }
      return h.note('ignored: ${removed.join(', ')}');
    }
    return null;
  }

  /// Passo 4. La prima alternativa è quella che la ricetta propone per
  /// prima; se da sola non è un ingrediente ("friske eller optøede ærter":
  /// "friske" è un aggettivo) si prova l'ultima, che porta il nome.
  Hit? _alternative(String text, LineTrace lt) {
    if (!text.contains(' eller ')) return null;
    final options = text.split(' eller ');
    final first = options.first;
    final h = _level1(first, lt) ?? _trailing(first, lt);
    if (h != null) return h.note('first alternative of "$text"');
    final last = options.last;
    final t = _resolveText(last, lt);
    if (t == null || t.length != 1) return null;
    return t.single.note('last alternative of "$text"');
  }

  /// Passo 5.
  Hit? _trailing(String text, LineTrace lt) {
    final words = text.split(' ');
    for (var k = words.length - 1; k >= 1; k--) {
      final h = _level1(words.take(k).join(' '), lt);
      if (h != null) {
        return h.note('ignored trailing: "${words.skip(k).join(' ')}"');
      }
    }
    return null;
  }
}
