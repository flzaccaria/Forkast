// Grammatica danese delle righe ingrediente (FR-37.2, FR-37.4, FR-37.5).
//
// Qui sta SOLO la lingua: come si separa "500 g hakket svinekød" in quantità
// e nome, come si legge "1½ dl" o "1 dåse (ca. 140 g)", quali sezioni sono
// contorni da scartare. COSA significhino le misure (spsk = 12 g, tsk = q.b.,
// dåse = 400 g…) non sta qui: sta nel mapping per-sorgente
// (`tool/mappings/*.json`), come per GialloZafferano. Così un terzo sito
// danese è un mapping e un crawler, non una modifica al codice (FR-37.1).
//
// Tutto puro e testato (`test/tool/danish_test.dart`).

import 'quantity.dart';

/// Parole-unità che possono seguire il numero nella parte "quantità" di una
/// riga, con la loro forma canonica (la chiave usata in `measures` del
/// mapping, o un'unità metrica).
const danishUnitWords = <String, String>{
  // metriche
  'g': 'g', 'gr': 'g', 'gram': 'g',
  'kg': 'kg', 'kilo': 'kg',
  'ml': 'ml', 'cl': 'cl', 'dl': 'dl',
  'l': 'l', 'liter': 'l',
  // misure da cucina
  'spsk': 'spsk', 'tsk': 'tsk',
  'fed': 'fed',
  'dåse': 'dåse', 'dåser': 'dåse', 'ds': 'dåse',
  'stk': 'stk',
  'håndfuld': 'håndfuld', 'håndfulde': 'håndfuld',
  'knivspids': 'knivspids', 'knivspidser': 'knivspids',
  'bundt': 'bundt', 'bdt': 'bundt',
  'skive': 'skive', 'skiver': 'skive',
  'pakke': 'pakke', 'pakker': 'pakke',
  'glas': 'glas',
  // misure delle erbe e delle verdure a gambo ("2 stængler bladselleri",
  // "3 kviste timian", "10 blade basilikum")
  'kvist': 'kvist', 'kviste': 'kvist',
  'stængel': 'stængel', 'stængler': 'stængel', 'stilk': 'stængel', 'stilke': 'stængel',
  'blad': 'blad', 'blade': 'blad',
  // confezioni: una vaschetta (di germogli, crescione), una bottiglia (di vino)
  'bakke': 'bakke', 'bakker': 'bakke',
  'flaske': 'flaske', 'flasker': 'flaske',
  // un pizzico / una spolverata / qualche goccia: quantità da q.b.
  'nip': 'knivspids', 'drys': 'knivspids',
  'dråbe': 'knivspids', 'dråber': 'knivspids',
};

/// Metriche: forma canonica → grammi/ml per unità, e se è un volume.
const _metric = <String, (double, bool)>{
  'g': (1, false),
  'kg': (1000, false),
  'ml': (1, true),
  'cl': (10, true),
  'dl': (100, true),
  'l': (1000, true),
};

/// Quantità dichiaratamente vaghe: si leggono come "q.b." (FR-6), mai come un
/// numero inventato — la stessa scelta del parser italiano per "qualche".
const _vagueWords = <String>{'lidt', 'evt', 'efter', 'smag', 'eventuelt'};

/// Aggettivi di taglia fra il numero e l'unità ("1 lille dåse").
const _sizeWords = <String>{
  'lille', 'små', 'stor', 'store', 'mellemstor', 'mellemstore', 'ca', 'ca.',
};

/// Articoli usati come numero ("en håndfuld", "et bundt").
const _articleNumbers = <String, double>{'en': 1, 'et': 1};

const _fractionChars = <String, double>{
  '½': 0.5, '¼': 0.25, '¾': 0.75, '⅓': 1 / 3, '⅔': 2 / 3,
};

// ---------------------------------------------------------------------------
// Numeri
// ---------------------------------------------------------------------------

/// Riscrive le frazioni in decimali: `1½` → `1.5`, `½` → `0.5`, `1/2` → `0.5`,
/// `1,5` → `1.5`. L'intero e la frazione tipografica si SOMMANO: il parser
/// italiano li leggerebbe come due numeri e terrebbe l'ultimo ("1 0.5 dl" =
/// 50 ml invece di 150), ed è esattamente l'errore che questa funzione evita.
String normalizeDanishNumbers(String s) {
  var t = s;
  for (final e in _fractionChars.entries) {
    t = t.replaceAllMapped(RegExp('(\\d+)\\s*${e.key}'), (m) {
      return _fmt(int.parse(m.group(1)!) + e.value);
    });
    t = t.replaceAll(e.key, _fmt(e.value));
  }
  t = t.replaceAllMapped(RegExp(r'(\d+)\s*/\s*(\d+)'), (m) {
    final d = int.parse(m.group(2)!);
    return d == 0 ? m.group(0)! : _fmt(int.parse(m.group(1)!) / d);
  });
  return t.replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m[1]}.${m[2]}');
}

String _fmt(double v) {
  final r = (v * 1000).round() / 1000;
  return r == r.roundToDouble() ? r.round().toString() : r.toString();
}

// ---------------------------------------------------------------------------
// Riga → (quantità, nome)   [crawler]
// ---------------------------------------------------------------------------

class SplitLine {
  const SplitLine(this.qty, this.name);
  final String qty;
  final String name;
}

final _leadingAmount = RegExp(
    r'^(\d+(?:[.,]\d+)?\s*[½¼¾⅓⅔]?(?:\s*-\s*\d+(?:[.,]\d+)?)?|\d+\s*/\s*\d+|[½¼¾⅓⅔])\s*');

/// Separa una riga danese in quantità e nome: `500 g hakket svinekød` →
/// (`500 g`, `hakket svinekød`); `1 løg, finthakket` → (`1`, `løg,
/// finthakket`); `salt og friskkværnet peber` → (``, invariata).
///
/// La parola dopo il numero entra nella quantità SOLO se è un'unità nota
/// ([danishUnitWords]): in `1 løg` "løg" è l'ingrediente, non un'unità.
/// Un eventuale peso fra parentesi nel nome passa nella quantità
/// ([moveWeightHint]).
SplitLine splitDanishLine(String line) {
  var s = line.replaceAll(RegExp(r'\s+'), ' ').trim();
  var qty = '';
  final m = _leadingAmount.firstMatch(s);
  if (m != null) {
    qty = m.group(1)!.trim();
    s = s.substring(m.end);
  } else {
    // "en håndfuld persille": l'articolo vale 1 solo davanti a un'unità.
    final art = RegExp(r'^(en|et)\s+(\S+)\s+').firstMatch(s);
    if (art != null && danishUnitWords.containsKey(_unitToken(art.group(2)!))) {
      qty = art.group(1)!;
      s = s.substring(art.group(1)!.length).trim();
    }
  }
  final unit = RegExp(r'^(\S+)\s+').firstMatch(s);
  if (unit != null && danishUnitWords.containsKey(_unitToken(unit.group(1)!))) {
    qty = qty.isEmpty ? unit.group(1)! : '$qty ${unit.group(1)!}';
    s = s.substring(unit.end);
  }
  return moveWeightHint(SplitLine(qty, s.trim()));
}

String _unitToken(String w) => w.toLowerCase().replaceAll('.', '');

final _hintRe = RegExp(
    r'\(\s*((?:ca\.?|cirka|à|a)\s*)?(\d+(?:[.,]\d+)?|[½¼¾⅓⅔]|\d+\s*[½¼¾⅓⅔])\s*'
    r'(g|gram|kg|ml|cl|dl|l|liter)\.?\s*\)',
    caseSensitive: false);

/// Sposta un peso/volume fra parentesi dal NOME alla QUANTITÀ:
/// (`1 dåse`, `koncentreret tomatpuré (ca. 140 g)`) →
/// (`1 dåse (ca. 140 g)`, `koncentreret tomatpuré`).
///
/// Arla scrive l'indicazione nel nome, il contratto dei dump vuole tutto ciò
/// che è quantità nel secondo campo: è lì che il generatore la cerca.
/// Parentesi senza unità (`(ca. 300)`, `(usprøjtet)`) restano nel nome, e il
/// generatore le tratta come note.
SplitLine moveWeightHint(SplitLine l) {
  final m = _hintRe.firstMatch(l.name);
  if (m == null) return l;
  final name = (l.name.substring(0, m.start) + l.name.substring(m.end))
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final qty = l.qty.isEmpty ? m.group(0)! : '${l.qty} ${m.group(0)!}';
  return SplitLine(qty, name);
}

// ---------------------------------------------------------------------------
// Sezioni   [crawler, FR-37.5]
// ---------------------------------------------------------------------------

/// Una sezione di contorno da scartare? In Forkast un contorno è un piatto a
/// sé (FR-37.5): "Tilbehør" (Arla, Valdemarsro) e "Til servering" / "Server
/// med" (Valdemarsro) sono la stessa cosa scritta in modi diversi.
///
/// Solo intestazioni ESPLICITE: una sezione con un nome proprio ("Grov
/// selleri-kartoffelmos") resta, perché il sito la presenta come parte della
/// ricetta; il report la elenca perché il PO possa decidere.
bool isAccompanimentSection(String? title) {
  if (title == null) return false;
  final t = title.toLowerCase().trim().replaceAll(RegExp(r'[:.]$'), '');
  return RegExp(r'^(tilbehør|til servering|servering|server med|serveres med'
          r'|forslag til tilbehør|godt tilbehør)\b')
      .hasMatch(t);
}

// ---------------------------------------------------------------------------
// Quantità → ParsedQty   [generatore]
// ---------------------------------------------------------------------------

/// Legge la quantità danese di un dump. `null` = illeggibile (la ricetta si
/// scarta). Vuota o vaga = q.b.
///
///   `500 g`               metrico, peso
///   `1½ dl`               metrico, volume (150 ml)
///   `2 spsk` / `½ tsk`    misura (convertita dal mapping)
///   `2 stk` / `3`         conteggio di pezzi
///   `1 dåse (ca. 140 g)`  misura + peso indicato (totale della riga)
///   `2 dåser (à 400 g)`   misura + peso indicato PER unità ("à")
///   `2-3 spsk`            intervallo → estremo alto (la spesa non resta corta)
ParsedQty? parseDanishQty(String raw) {
  var s = raw.toLowerCase().trim();
  if (s.isEmpty) return const ParsedQty(qb: true);

  double? hint;
  var hintIsVolume = false;
  var hintPerUnit = false;
  final hm = _hintRe.firstMatch(s);
  if (hm != null) {
    final n = double.tryParse(normalizeDanishNumbers(hm.group(2)!).trim());
    final unit = danishUnitWords[hm.group(3)!.toLowerCase()];
    final metric = unit == null ? null : _metric[unit];
    if (n != null && metric != null) {
      hint = n * metric.$1;
      hintIsVolume = metric.$2;
      hintPerUnit = (hm.group(1) ?? '').trim().startsWith('à') ||
          (hm.group(1) ?? '').trim() == 'a';
    }
  }
  s = s.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  // "saft af ½", "skal og saft af 1": COME si usa il limone, non quanto.
  // Anche "kernerne fra 1 granatæble", "flager af 50 g parmesan".
  s = s.replaceAll(
      RegExp(r'^((fintrevet |revet )?(skal(len)?|saft(en)?|kernerne|kerner'
          r'|flager|strimler)( og (skal(len)?|saft(en)?))?) (af|fra) '),
      '');
  // "ca. 300 g", "cirka 2 dl": l'approssimazione in testa non è una parola.
  s = s.replaceAll(RegExp(r'^(ca\.?|cirka)\s+'), '');
  s = normalizeDanishNumbers(s);
  s = s.replaceAllMapped(
      RegExp(r'(\d+(?:\.\d+)?)\s*-\s*(\d+(?:\.\d+)?)'), (m) => m.group(2)!);
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

  final tokens = s.isEmpty ? <String>[] : s.split(' ');
  double? count;
  var i = 0;
  if (tokens.isNotEmpty) {
    count = double.tryParse(tokens[0]) ?? _articleNumbers[tokens[0]];
    if (count != null) i = 1;
  }
  // "1 lille dåse", "2 store fed": la taglia non è l'unità.
  while (i < tokens.length - 1 && _sizeWords.contains(tokens[i])) {
    i++;
  }
  final unitWord = i < tokens.length ? _unitToken(tokens[i]) : null;
  final unit = unitWord == null ? null : danishUnitWords[unitWord];

  if (unit == null) {
    if (unitWord != null && _vagueWords.contains(unitWord)) {
      return const ParsedQty(qb: true);
    }
    if (count == null) {
      // Solo il peso fra parentesi ("(ca. 140 g)"): vale come metrico.
      if (hint != null) {
        return ParsedQty(metricGrams: hint, metricIsVolume: hintIsVolume);
      }
      return null;
    }
    // Numero nudo: conteggio (la soglia "grammi persi" la applica la
    // conversione, come per GialloZafferano).
    return ParsedQty(
        count: count,
        hintGrams: hint,
        hintIsVolume: hintIsVolume,
        hintPerUnit: hintPerUnit);
  }

  final metric = _metric[unit];
  if (metric != null) {
    return ParsedQty(
        metricGrams: (count ?? 1) * metric.$1,
        metricIsVolume: metric.$2,
        hintGrams: hint,
        hintIsVolume: hintIsVolume,
        hintPerUnit: hintPerUnit);
  }
  if (unit == 'stk') {
    // "stk" è un conteggio ESPLICITO di pezzi: non passa mai dalla soglia
    // dei grammi persi.
    return ParsedQty(
        count: count ?? 1,
        pieceUnit: true,
        hintGrams: hint,
        hintIsVolume: hintIsVolume,
        hintPerUnit: hintPerUnit);
  }
  return ParsedQty(
      measure: unit,
      count: count ?? 1,
      hintGrams: hint,
      hintIsVolume: hintIsVolume,
      hintPerUnit: hintPerUnit);
}

// ---------------------------------------------------------------------------
// Nomi   [generatore, FR-37.3]
// ---------------------------------------------------------------------------

/// Pulisce il nome di un dump danese PRIMA della risoluzione: via le note fra
/// parentesi (`citronskal (usprøjtet)`), via i numeri rimasti attaccati
/// (`cremefraiche 18 %`, `kvark 0,3%` — PRIMA di guardare le virgole, se no
/// la virgola decimale taglia il nome), via tutto ciò che segue la prima
/// virgola (`løg, finthakket`, `kidneybønner, drænede og skyllede`) o un
/// trattino isolato (`fuldkornsris, fx sorte ris - koges`).
///
/// Eccezione: se il pezzo prima della virgola è fatto SOLO di aggettivi
/// ([isFiller]: `Kolde, kogte kartofler`), il nome è nel pezzo dopo.
String cleanDanishName(String raw, {bool Function(String word)? isFiller}) {
  var s = raw.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  // Un link finito nel nome ("Piskefløde https://www.arla.dk/…").
  s = s.replaceAll(RegExp(r'https?://\S+'), ' ');
  // Coppia col trattino: "skind- og benfri laksefileter" è UN aggettivo
  // ("senza pelle né lische"), non due ingredienti. Resta la seconda metà.
  s = s.replaceAll(RegExp(r'\S+-\s+(og|eller)\s+'), '');
  s = s.replaceAll(RegExp(r'\d+(?:[.,]\d+)?\s*%'), ' ');
  final parts = s.split(',');
  s = parts.first;
  for (final p in parts) {
    final words = p.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) continue;
    if (isFiller != null && words.every((w) => isFiller(w.toLowerCase()))) {
      continue;
    }
    s = p;
    break;
  }
  final dash = s.indexOf(' - ');
  if (dash >= 0) s = s.substring(0, dash);
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Misure che Arla a volte scrive nel NOME invece che nella quantità:
/// ("2", "Små hakkede fed hvidløg") vuol dire 2 SPICCHI, non 2 teste d'aglio.
const _unitsFoundInNames = {
  'fed', 'stk', 'dåse', 'bundt', 'håndfuld', 'skive', 'pakke', 'glas',
  'spsk', 'tsk', 'knivspids', 'kvist', 'stængel', 'blad',
};

/// Sposta nella quantità una misura scritta in testa al nome (dopo eventuali
/// aggettivi — [isFiller]), ma solo se la quantità non ha già un'unità:
/// ("2", "Små hakkede fed hvidløg") → ("2 fed", "Små hakkede hvidløg");
/// ("", "Fed hvidløg") → ("1 fed", "hvidløg").
SplitLine unitFromName(SplitLine l, bool Function(String word) isFiller) {
  var q = l.qty.trim();
  var name = l.name.trim();
  final outside = q.replaceAll(RegExp(r'\([^)]*\)'), ' ').trim();
  // Tutta la riga finita nel nome, quantità vuota o fatta solo
  // dell'indicazione fra parentesi ("1 lille dåse kokosmælk" · "(ca. 165
  // ml)"): si divide come una riga di Valdemarsro, e l'indicazione resta.
  if (outside.isEmpty &&
      RegExp(r'^([\d½¼¾⅓⅔]|(en|et)\s)', caseSensitive: false).hasMatch(name)) {
    final split = splitDanishLine(name);
    q = [split.qty, q].where((x) => x.isNotEmpty).join(' ');
    name = split.name;
  }
  // "Ha già un'unità" = contiene una parola-unità, non una lettera qualsiasi:
  // "2 store" (2 grandi) NON ha un'unità, e "Fed hvidløg" deve dargliela.
  final qtyHasUnit = q
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .split(RegExp(r'\s+'))
      .any((t) => danishUnitWords.containsKey(_unitToken(t)));
  if (qtyHasUnit) {
    // La quantità ha già la sua unità: "blade af bredbladet persille" con
    // "1 håndfuld" — la misura nel nome è solo descrizione.
    // Anche dopo aggettivi: "små kviste af persille".
    final ws = name.split(RegExp(r'\s+'));
    var k = 0;
    while (k < ws.length && isFiller(_unitToken(ws[k]))) {
      k++;
    }
    if (k + 2 < ws.length &&
        danishUnitWords.containsKey(_unitToken(ws[k])) &&
        ws[k + 1].toLowerCase() == 'af') {
      name = ws.skip(k + 2).join(' ');
    }
    return SplitLine(q, name);
  }
  final words = name.split(RegExp(r'\s+'));
  for (var i = 0; i < words.length - 1; i++) {
    final w = _unitToken(words[i]);
    final unit = danishUnitWords[w];
    if (unit != null && _unitsFoundInNames.contains(unit)) {
      // "Kviste af persille": dopo la misura, "af" (di) non è il nome.
      final after = words.skip(i + 1).toList();
      if (after.length > 1 && after.first.toLowerCase() == 'af') {
        after.removeAt(0);
      }
      final rest = [
        ...words.take(i).where((x) => !_articles.contains(x.toLowerCase())),
        ...after,
      ].join(' ');
      // La misura va dopo il numero e prima dell'eventuale indicazione fra
      // parentesi: "1 (ca. 165 ml)" + "dåse" → "1 dåse (ca. 165 ml)".
      final paren = q.indexOf('(');
      final number = (paren < 0 ? q : q.substring(0, paren)).trim();
      final hint = paren < 0 ? '' : ' ${q.substring(paren).trim()}';
      return SplitLine(
          '${number.isEmpty ? '1' : number} ${words[i]}$hint', rest);
    }
    if (!isFiller(w) && !_articles.contains(w)) break;
  }
  return SplitLine(q, name);
}

const _articles = {'en', 'et'};

/// Forme singolare/plurale di una parola danese da provare contro il
/// catalogo quando quella scritta non c'è: `citron` ↔ `citroner`, `porre` ↔
/// `porrer`, `avocadoer` → `avocado`, `æble` ↔ `æbler`. Solo le forme
/// regolari: gli irregolari (`gulerod`/`gulerødder`, `kartoffel`/`kartofler`)
/// restano alias espliciti. Una variante vale solo se il catalogo la conosce
/// davvero, quindi il rischio di un falso positivo è nel catalogo, non qui.
List<String> danishInflections(String word) {
  final w = word.toLowerCase();
  if (w.length < 3) return const [];
  final out = <String>{
    '${w}er',
    '${w}r',
    '${w}e',
    if (w.endsWith('erne')) w.substring(0, w.length - 2),
    if (w.endsWith('er')) w.substring(0, w.length - 2),
    if (w.endsWith('r')) w.substring(0, w.length - 1),
    if (w.endsWith('e')) w.substring(0, w.length - 1),
  }..remove(w);
  return out.where((v) => v.length >= 3).toList();
}
