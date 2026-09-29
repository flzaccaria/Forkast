// Quantità: parsing (italiano) e conversione nell'unità del catalogo.
//
// Estratto da tool/gz_import.dart SENZA cambiare la logica del percorso
// GialloZafferano (è il gate di regressione dello Step 1 FR-37): il parser
// italiano è copiato com'era, e la conversione fa gli stessi passi nello
// stesso ordine. Le aggiunte per le fonti danesi scattano solo su campi che il
// parser italiano non imposta mai (peso indicato fra parentesi, `stk`) o su
// opzioni del mapping che il mapping GZ non ha (`require_density`, `ml` di una
// misura).

import 'package:forkast/core/unit.dart';

import 'mapping.dart';

class ParsedQty {
  const ParsedQty({
    this.metricGrams,
    this.metricIsVolume = false,
    this.measure,
    this.count,
    this.qb = false,
    this.pieceUnit = false,
    this.hintGrams,
    this.hintIsVolume = false,
    this.hintPerUnit = false,
  });

  /// Quantità già in g/ml.
  final double? metricGrams;

  /// [metricGrams] viene da un volume (ml/cl/dl/l)? Conta solo quando il
  /// mapping chiede una densità per passare da volume a peso.
  final bool metricIsVolume;

  /// Misura da cucina riconosciuta (singolare normalizzato).
  final String? measure;

  /// Numero associato (a `measure`, o nudo).
  final double? count;

  final bool qb;

  /// Conteggio ESPLICITO di pezzi (`2 stk`): non passa dalla soglia dei
  /// "grammi persi" del numero nudo.
  final bool pieceUnit;

  /// Peso/volume indicato fra parentesi (`1 dåse (ca. 140 g)`), in g/ml.
  final double? hintGrams;
  final bool hintIsVolume;

  /// Il peso indicato è PER unità (`2 dåser (à 400 g)`), non della riga.
  final bool hintPerUnit;
}

/// Esito della conversione di una quantità. Tre stati distinti, non due:
/// convertita, "q.b." (assenza VOLUTA di quantità) e non convertibile — che
/// scarta la ricetta. Un `double?` solo non basterebbe a distinguere gli
/// ultimi due, ed è esattamente la confusione che porterebbe a importare
/// silenziosamente una riga senza quantità al posto di scartarla.
class QtyResult {
  const QtyResult(this.value, [this.how = '']) : ok = true;
  const QtyResult._unresolved(this.how)
      : value = null,
        ok = false;

  static const unresolved = QtyResult._unresolved('');
  factory QtyResult.fail(String why) => QtyResult._unresolved(why);

  /// `null` = q.b. (valido solo quando [ok]).
  final double? value;
  final bool ok;

  /// Come si è arrivati al valore (o perché no): solo per il report.
  final String how;
}

// ---------------------------------------------------------------------------
// Parsing della quantità testuale (italiano, GialloZafferano) — invariato
// ---------------------------------------------------------------------------

const _metricUnits = <String, double>{
  'g': 1, 'gr': 1, 'grammi': 1, 'grammo': 1,
  'kg': 1000, 'chilogrammi': 1000, 'chilo': 1000, 'chili': 1000,
  'ml': 1, 'millilitri': 1,
  'cl': 10, 'dl': 100,
  'l': 1000, 'lt': 1000, 'litri': 1000, 'litro': 1000,
};

const _volumeUnits = <String>{
  'ml', 'millilitri', 'cl', 'dl', 'l', 'lt', 'litri', 'litro',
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

ParsedQty? parseItalianQty(String raw) {
  var s = raw.toLowerCase().trim();
  if (s.isEmpty) return const ParsedQty(qb: true);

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

  if (RegExp(r'\bq\.?\s?b\.?').hasMatch(s)) return const ParsedQty(qb: true);
  // "qualche goccia", "un po' di": quantità dichiaratamente vaghe. Meglio q.b.
  // che un numero inventato — è la stessa scelta di FR-6.
  if (RegExp(r'\b(qualche|un po|quanto basta)').hasMatch(s)) {
    return const ParsedQty(qb: true);
  }

  // Si prende l'ULTIMA coppia numero+parola: le note sono anteposte
  // ("da grattugiare 50 g", "raffermo 4 fette", "medie 2"), la quantità vera
  // sta in fondo.
  ParsedQty? best;
  for (final m in _numberRe.allMatches(s)) {
    final n = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    if (n == null) continue;
    final word = (m.group(2) ?? '').replaceAll('.', '').trim();
    if (word.isEmpty || _ignoredWords.contains(word)) {
      best = ParsedQty(count: n);
      continue;
    }
    final metric = _metricUnits[word];
    if (metric != null) {
      best = ParsedQty(
          metricGrams: n * metric, metricIsVolume: _volumeUnits.contains(word));
      continue;
    }
    final measure = _measureAliases[word] ?? word;
    best = ParsedQty(measure: measure, count: n);
  }
  return best;
}

// ---------------------------------------------------------------------------
// Conversione nell'unità del catalogo
// ---------------------------------------------------------------------------

/// Il minimo che la conversione deve sapere di una voce di catalogo.
abstract interface class QtyTarget {
  String get nome;
  String get unita;
  bool get qb;
}

/// Converte una quantità già letta nell'unità del catalogo.
///
/// La regola è guidata dall'unità di catalogo (FR-5: l'unità la decide sempre
/// il catalogo, mai la ricetta):
///   · ingrediente q.b.            → nessuna quantità, punto;
///   · unità metrica (g/ml/l)      → si converte, usando il peso medio del
///                                   pezzo quando la ricetta conta pezzi;
///   · unità `pz`                  → si conta, usando il peso medio del pezzo
///                                   quando la ricetta è in grammi.
QtyResult convertQuantity(
    QtyTarget entry, ParsedQty? parsed, SourceMapping mapping,
    {String Function(String)? norm}) {
  if (entry.qb) return const QtyResult(null, 'q.b. in catalog');

  if (parsed == null) return QtyResult.fail('quantity not readable');
  // La sorgente dice "q.b." ma il catalogo pesa questo ingrediente (es.
  // "farina q.b." per infarinare, mentre Farina 00 è in grammi): si usa il
  // ripiego curato, o si scarta la ricetta. Vedi `SourceMapping.qbFallback`.
  if (parsed.qb) return _fallback(entry, mapping, 'q.b. in recipe');

  final unit = Unit.tryParse(entry.unita);
  if (unit == null) return QtyResult.fail('catalog unit "${entry.unita}"');
  final wantsPieces = unit == Unit.pezzo;
  final pieceWeight = mapping.pieceWeight(entry.nome);

  // 0. (fonti danesi) Peso indicato fra parentesi. Il parser italiano non lo
  //    imposta mai, quindi GialloZafferano non passa di qui.
  if (parsed.hintGrams != null) {
    final r = _withHint(entry, parsed, unit, wantsPieces, pieceWeight, mapping);
    if (r != null) return r;
  }

  // 1. La ricetta usa un'unità metrica.
  if (parsed.metricGrams != null) {
    final g = parsed.metricGrams!;
    if (!wantsPieces) {
      if (parsed.metricIsVolume && _isWeight(unit) && mapping.requireDensity) {
        final d = mapping.density(entry.nome);
        if (d == null) {
          return QtyResult.fail(
              'volume → weight needs a density for "${entry.nome}"');
        }
        return QtyResult(_toCatalogUnit(g * d, unit),
            '${_n(g)} ml × ${_n(d)} g/ml');
      }
      return QtyResult(_toCatalogUnit(g, unit), 'metric ${_n(g)}');
    }
    final w = pieceWeight;
    if (w == null || w <= 0) {
      return QtyResult.fail('no piece weight for "${entry.nome}"');
    }
    return QtyResult(g / w, '${_n(g)} ÷ ${_n(w)} per piece');
  }

  // 2. La ricetta usa una misura da cucina (cucchiaio, spicchio, fetta…).
  if (parsed.measure != null) {
    final m = mapping.measures[parsed.measure!];
    if (m == null) return QtyResult.fail('unknown measure "${parsed.measure}"');
    if (m.qb) {
      return _fallback(entry, mapping, '"${parsed.measure}" reads as q.b.');
    }
    if (wantsPieces) {
      if (m.pieces) return QtyResult(parsed.count!, 'counted pieces');
      final w = pieceWeight;
      if (m.grams == null || w == null || w <= 0) {
        return QtyResult.fail(
            '"${parsed.measure}" on a pz item without piece weight');
      }
      return QtyResult(parsed.count! * m.grams! / w,
          '${_n(parsed.count!)} × ${_n(m.grams!)} g ÷ ${_n(w)} per piece');
    }
    // Un cucchiaio di un liquido si misura in ml, non in g (FR-37.4): la
    // misura può dichiarare entrambi. Senza `ml` vale `grams`, come sempre.
    final perUnit = (!_isWeight(unit) && m.ml != null) ? m.ml : m.grams;
    if (perUnit == null) {
      return QtyResult.fail('"${parsed.measure}" has no metric equivalent');
    }
    return QtyResult(_toCatalogUnit(parsed.count! * perUnit, unit),
        '${_n(parsed.count!)} × ${_n(perUnit)} ${_isWeight(unit) ? 'g' : 'ml'}');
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
    final w = pieceWeight;
    if (n >= mapping.bareNumberGramsThreshold && !parsed.pieceUnit) {
      if (!wantsPieces) {
        return QtyResult(_toCatalogUnit(n, unit), 'bare number read as grams');
      }
      if (w != null && w > 0) {
        return QtyResult(n / w, 'bare number read as grams ÷ ${_n(w)}');
      }
      // Sopra soglia il numero sono grammi, ma senza peso-pezzo non si sa in
      // quanti pezzi convertirli. Tenerlo come conteggio darebbe "500 ananas".
      return QtyResult.fail('bare number ≥ threshold, no piece weight');
    }
    if (wantsPieces) return QtyResult(n, 'counted pieces');
    if (w == null || w <= 0) {
      return QtyResult.fail('pieces of "${entry.nome}" without piece weight');
    }
    return QtyResult(_toCatalogUnit(n * w, unit),
        '${_n(n)} pieces × ${_n(w)} g');
  }

  return QtyResult.fail('no number, unit or measure');
}

/// Peso/volume indicato fra parentesi (fonti danesi). `null` = l'indicazione
/// non serve a questa voce e la conversione prosegue come senza.
///
/// Precedenza: per una voce METRICA l'indicazione è il dato più preciso che
/// la ricetta dà — più di "1 dåse" (misura generica) e di "1 dl" di un solido
/// (volume senza densità) — ma NON più di un peso già esplicito (`60 g (ca. 1
/// dl)`: 60 g resta 60 g). Per una voce in PEZZI conta il numero di pezzi
/// (`3 løg (ca. 225 g)` = 3 cipolle): l'indicazione si usa solo se la riga
/// non conta pezzi (`1 dåse`), passando dal peso medio del pezzo.
QtyResult? _withHint(QtyTarget entry, ParsedQty p, Unit unit, bool wantsPieces,
    double? pieceWeight, SourceMapping mapping) {
  final count = p.count ?? 1;
  final total = p.hintPerUnit ? p.hintGrams! * count : p.hintGrams!;
  final how = p.hintPerUnit
      ? 'hint ${_n(count)} × ${_n(p.hintGrams!)}'
      : 'weight hint ${_n(total)}';
  if (!wantsPieces) {
    // Un peso esplicito resta il dato primario.
    if (p.metricGrams != null && !p.metricIsVolume) return null;
    if (p.metricGrams != null && p.metricIsVolume && !_isWeight(unit)) {
      return null; // un volume per una voce a volume: già esatto
    }
    if (p.hintIsVolume && _isWeight(unit) && mapping.requireDensity) {
      final d = mapping.density(entry.nome);
      if (d == null) return null;
      return QtyResult(_toCatalogUnit(total * d, unit), '$how ml × ${_n(d)}');
    }
    return QtyResult(_toCatalogUnit(total, unit), how);
  }
  if (p.metricGrams != null || p.measure == null || p.pieceUnit) return null;
  if (pieceWeight == null || pieceWeight <= 0) return null;
  return QtyResult(total / pieceWeight, '$how ÷ ${_n(pieceWeight)} per piece');
}

/// Quantità di ripiego per un "q.b." che il catalogo pesa. Assente dalla
/// tabella = si scarta la ricetta: meglio nessuna ricetta che una quantità
/// inventata a caso.
QtyResult _fallback(QtyTarget entry, SourceMapping mapping, String why) {
  final v = mapping.qbFallbackFor(entry.nome);
  return v == null
      ? QtyResult.fail('$why, no qb_fallback for "${entry.nome}"')
      : QtyResult(v, '$why → qb_fallback ${_n(v)}');
}

bool _isWeight(Unit u) => u == Unit.grammi || u == Unit.chilogrammi;

/// g/ml sono la base comune (in cucina 1 g ≈ 1 ml è un'approssimazione
/// accettabile e già implicita nel catalogo, che usa g per i solidi e ml per
/// i liquidi); qui si scende solo verso l'unità che il catalogo dichiara.
double _toCatalogUnit(double gramsOrMl, Unit unit) => switch (unit) {
      Unit.grammi || Unit.millilitri => gramsOrMl,
      Unit.chilogrammi || Unit.litri => gramsOrMl / 1000,
      Unit.pezzo => gramsOrMl,
    };

String _n(double v) {
  final r = (v * 100).round() / 100;
  return r == r.roundToDouble() ? r.round().toString() : r.toString();
}
