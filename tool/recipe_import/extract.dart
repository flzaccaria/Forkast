// Estrazione dei campi di una ricetta da una pagina HTML (FR-37.2).
//
// Si tiene SOLO ciò che serve all'app: titolo, categoria, righe ingrediente
// (per sezione), dosi, tempo totale, URL. Niente procedimento, niente
// immagini.
//
// Ordine, come chiede il FR: prima il JSON-LD schema.org `Recipe`, se la
// pagina lo espone; poi l'HTML. Le SEZIONI degli ingredienti vengono sempre
// dall'HTML, perché il `recipeIngredient` del JSON-LD è una lista piatta: da
// lì non si distingue il contorno (FR-37.5) dal resto della ricetta — nella
// lasagne di Arla i "500 g tomatsalat" finirebbero nella lasagne. Il dump
// registra in `extraction` quale via ha preso ogni campo.
//
// Puro (nessun I/O): testato su frammenti in `test/tool/extract_test.dart`.

import 'dart:convert';

import 'danish.dart';
import 'sites.dart';

class IngredientGroup {
  IngredientGroup(this.title, this.lines);
  final String? title;
  final List<SplitLine> lines;
}

class RecipeDump {
  RecipeDump({
    required this.source,
    required this.title,
    required this.url,
    required this.extraction,
    required this.categories,
    required this.people,
    required this.timeMinutes,
    this.yieldText,
    this.ingredients = const [],
    this.droppedSections = const [],
    this.notes = const [],
  });

  final String source;
  final String title;
  final String url;
  final String extraction;
  final List<String> categories;
  final int? people;
  final int? timeMinutes;

  /// La resa come la scrive il sito ("4 personer", "1 tærte"): da qui si
  /// leggono le dosi SOLO se sono persone o porzioni.
  final String? yieldText;

  /// `[nome, quantità]` o `[nome, quantità, sezione]`.
  final List<List<String>> ingredients;
  final List<Map<String, Object?>> droppedSections;
  final List<String> notes;

  /// Il contratto dei dump letto da `tool/recipe_import.dart`.
  Map<String, Object?> toJson() => {
        'source': source,
        'title': title,
        'category': categories,
        'ingredients': ingredients,
        'url': url,
        'difficulty': '',
        'time': timeMinutes ?? 0,
        'people': people ?? 0,
        if (yieldText != null) 'yield': yieldText,
        'extraction': extraction,
        'dropped_sections': droppedSections,
        if (notes.isNotEmpty) 'notes': notes,
      };
}

RecipeDump extractRecipe(String html,
    {required String url, required CrawlSite site}) {
  final ld = findJsonLdRecipe(html);
  final how = <String>[];
  final notes = <String>[];

  // --- metadati -------------------------------------------------------------
  String? title;
  var categories = <String>[];
  int? people;
  int? time;
  String? yieldText;
  if (ld != null) {
    how.add('metadata: JSON-LD');
    title = _str(ld['name']) ?? _str(ld['headline']);
    categories = _splitCategories(ld['recipeCategory']);
    yieldText = _yieldText(ld['recipeYield']);
    time = parseIsoDuration(_str(ld['totalTime']));
  } else if (_hasMicrodataRecipe(html)) {
    how.add('metadata: schema.org microdata (no JSON-LD Recipe)');
    title = _microdata(html, 'headline') ?? _microdata(html, 'name');
    categories = _splitCategories(_microdataAll(html, 'recipeCategory'));
    yieldText = _microdata(html, 'recipeYield');
    time = parseIsoDuration(_microdata(html, 'totalTime'));
  }
  // Il tempo e le dosi VISIBILI in pagina vincono sui metadati quando ci
  // sono: su Valdemarsro il microdata `totalTime` contiene il tempo di lavoro
  // ("Arbejdstid", 10 min) e non il totale ("Tid i alt", 45 min).
  final visibleTime = site.visibleTotalMinutes?.call(html);
  if (visibleTime != null && visibleTime != time) {
    if (time != null) {
      notes.add('time: page says $visibleTime min, metadata says $time min '
          '— page wins');
    }
    time = visibleTime;
  }
  // Dosi: prima l'etichetta che la pagina MOSTRA (ha l'unità: "4 pers.",
  // "1 tærte"), poi i metadati. Solo persone o porzioni valgono come dosi:
  // "1 tærte" letto come "per 1" moltiplicava per 4 ogni quantità (una
  // torta salata con 20 uova). Senza dosi la ricetta si scarta, come i GZ
  // con `people: 0`.
  final visible = site.visibleServings?.call(html);
  if (visible != null) yieldText = visible;
  people = parseServings(yieldText);
  if (people == null && yieldText != null) {
    notes.add('servings not in persons: "$yieldText" — recipe cannot be rescaled');
  }

  // --- ingredienti ----------------------------------------------------------
  var groups = site.htmlIngredientGroups(html);
  if (groups != null) {
    how.add('ingredients: HTML (${site.htmlGroupsLabel})');
  } else if (ld != null && ld['recipeIngredient'] is List) {
    how.add('ingredients: JSON-LD recipeIngredient (flat: no sections)');
    groups = [
      IngredientGroup(null, [
        for (final l in ld['recipeIngredient'] as List)
          splitDanishLine(htmlUnescape('$l')),
      ]),
    ];
  } else {
    groups = const [];
    how.add('ingredients: none found');
  }

  final kept = <List<String>>[];
  final dropped = <Map<String, Object?>>[];
  for (final g in groups) {
    final rows = [
      for (final l in g.lines)
        if (l.name.isNotEmpty) [l.name, l.qty],
    ];
    if (isAccompanimentSection(g.title)) {
      dropped.add({'title': g.title, 'ingredients': rows});
      continue;
    }
    for (final r in rows) {
      kept.add([...r, if (g.title != null && g.title!.isNotEmpty) g.title!]);
    }
  }

  return RecipeDump(
    source: site.source,
    title: (title ?? '').trim(),
    url: url,
    extraction: how.join('; '),
    categories: categories,
    people: people,
    timeMinutes: time,
    yieldText: yieldText,
    ingredients: kept,
    droppedSections: dropped,
    notes: notes,
  );
}

// ---------------------------------------------------------------------------
// JSON-LD
// ---------------------------------------------------------------------------

/// Il primo oggetto schema.org `Recipe` nei blocchi JSON-LD della pagina, o
/// `null`. Il `type` dello script può essere scritto con l'entità (`ld&#x2B;
/// json`, come fa Arla): un confronto letterale con `ld+json` non lo vede, e
/// la pagina sembrerebbe senza JSON-LD.
Map<String, dynamic>? findJsonLdRecipe(String html) {
  final re = RegExp(
      r'''<script[^>]*type\s*=\s*["']application/ld(?:\+|&#x2B;|&#43;|&plus;)json["'][^>]*>(.*?)</script>''',
      caseSensitive: false,
      dotAll: true);
  for (final m in re.allMatches(html)) {
    Object? j;
    try {
      j = jsonDecode(m.group(1)!.trim());
    } on FormatException {
      continue;
    }
    final r = _findRecipe(j);
    if (r != null) return r;
  }
  return null;
}

Map<String, dynamic>? _findRecipe(Object? j) {
  if (j is List) {
    for (final x in j) {
      final r = _findRecipe(x);
      if (r != null) return r;
    }
  } else if (j is Map<String, dynamic>) {
    final t = j['@type'] ?? j['type'];
    if (t == 'Recipe' || (t is List && t.contains('Recipe'))) return j;
    for (final v in j.values) {
      final r = _findRecipe(v);
      if (r != null) return r;
    }
  }
  return null;
}

// ---------------------------------------------------------------------------
// Microdata (Valdemarsro)
// ---------------------------------------------------------------------------

bool _hasMicrodataRecipe(String html) => RegExp(
        r'''itemtype\s*=\s*["']https?://schema\.org/Recipe["']''',
        caseSensitive: false)
    .hasMatch(html);

String? _microdata(String html, String prop) {
  final all = _microdataAll(html, prop);
  return all.isEmpty ? null : all.first;
}

List<String> _microdataAll(String html, String prop) => [
      for (final m in RegExp(
              '<[a-z0-9]+[^>]*itemprop\\s*=\\s*["\']$prop["\'][^>]*>(.*?)</',
              caseSensitive: false,
              dotAll: true)
          .allMatches(html))
        if (stripTags(m.group(1)!).isNotEmpty) stripTags(m.group(1)!),
    ];

// ---------------------------------------------------------------------------
// Parser HTML per sito (sezioni degli ingredienti)
// ---------------------------------------------------------------------------

/// Valdemarsro: `<ul class="ingredientlist">` con `<li
/// class="ingredient-header">Sezione</li>` e `<li
/// itemprop="recipeIngredient">500 g hakket svinekød</li>`.
List<IngredientGroup>? valdemarsroGroups(String html) {
  final ul = RegExp(r'<ul[^>]*class="[^"]*ingredientlist[^"]*"[^>]*>(.*?)</ul>',
          dotAll: true)
      .firstMatch(html);
  if (ul == null) return null;
  final groups = <IngredientGroup>[IngredientGroup(null, [])];
  for (final li in RegExp(r'<li([^>]*)>(.*?)</li>', dotAll: true)
      .allMatches(ul.group(1)!)) {
    final text = stripTags(li.group(2)!);
    if (text.isEmpty) continue;
    if (li.group(1)!.contains('ingredient-header')) {
      groups.add(IngredientGroup(text, []));
    } else {
      groups.last.lines.add(splitDanishLine(text));
    }
  }
  return groups.where((g) => g.lines.isNotEmpty).toList();
}

/// Valdemarsro: il "Tid i alt" visibile (vedi `extractRecipe`).
int? valdemarsroTotalMinutes(String html) {
  final m = RegExp(r'recipe-stat-label">\s*Tid i alt\s*</span>\s*<strong[^>]*>([^<]*)<',
          caseSensitive: false)
      .firstMatch(html);
  return m == null ? null : parseDanishDuration(htmlUnescape(m.group(1)!));
}

String? valdemarsroServings(String html) {
  final m = RegExp(r'recipe-stat-label">\s*Antal\s*</span>\s*<strong[^>]*>([^<]*)<',
          caseSensitive: false)
      .firstMatch(html);
  return m == null ? null : htmlUnescape(m.group(1)!).trim();
}

/// Arla: l'opzione del selettore porzioni che corrisponde alla resa della
/// ricetta ("4 personer", "12 stk"). Serve quando il JSON-LD dà un numero
/// nudo ("18"), che da solo non dice se sono persone o pezzi.
String? arlaServings(String html) {
  final m = RegExp(r'data-vue="RecipePortionSelector"[^>]*?data-model="([^"]*)"',
          dotAll: true)
      .firstMatch(html);
  if (m == null) return null;
  final Object? model;
  try {
    model = jsonDecode(htmlUnescape(m.group(1)!));
  } on FormatException {
    return null;
  }
  if (model is! Map) return null;
  final count = model['portionCount'];
  for (final o in (model['options'] as List?) ?? const []) {
    if (o is Map && o['value'] == count) return _str(o['text']);
  }
  return _str(model['notScalablePortionText']);
}

/// Arla: il componente `RecipeIngredientList` porta nel suo `data-model` i
/// gruppi GIÀ strutturati — titolo del gruppo, e per ogni ingrediente nome e
/// quantità separati (`formattedName`, `formattedAmount`).
List<IngredientGroup>? arlaGroups(String html) {
  final m = RegExp(r'data-vue="RecipeIngredientList"[^>]*?data-model="([^"]*)"',
          dotAll: true)
      .firstMatch(html);
  if (m == null) return null;
  final Object? model;
  try {
    model = jsonDecode(htmlUnescape(m.group(1)!));
  } on FormatException {
    return null;
  }
  if (model is! Map || model['ingredientGroups'] is! List) return null;
  return [
    for (final g in model['ingredientGroups'] as List)
      IngredientGroup(_str((g as Map)['title']), [
        for (final i in (g['ingredients'] as List? ?? const []))
          moveWeightHint(SplitLine(
            (_str((i as Map)['formattedAmount']) ?? '').trim(),
            (_str(i['formattedName']) ?? '').trim(),
          )),
      ]),
  ];
}

// ---------------------------------------------------------------------------
// Utilità
// ---------------------------------------------------------------------------

/// `PT1H45M` → 105. `PT00M` e input non validi → `null`.
int? parseIsoDuration(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:\d+S)?)?$')
      .firstMatch(s.trim().toUpperCase());
  if (m == null) return null;
  final total = int.parse(m.group(1) ?? '0') * 1440 +
      int.parse(m.group(2) ?? '0') * 60 +
      int.parse(m.group(3) ?? '0');
  return total > 0 ? total : null;
}

/// "45 min." → 45; "1 time 30 min." → 90; "1½ time" → 90; "2 timer" → 120.
int? parseDanishDuration(String s) {
  final t = normalizeDanishNumbers(s.toLowerCase());
  var total = 0.0;
  final h = RegExp(r'(\d+(?:\.\d+)?)\s*(?:t\b|t\.|time|timer)').firstMatch(t);
  if (h != null) total += double.parse(h.group(1)!) * 60;
  final mi = RegExp(r'(\d+)\s*min').firstMatch(t);
  if (mi != null) total += double.parse(mi.group(1)!);
  return total > 0 ? total.round() : null;
}

/// Dosi in PERSONE da una resa: "4 personer", "4 pers.", "6 portioner",
/// "1 person" → il numero. Qualunque altra cosa — "12 stk", "1 tærte",
/// "2 glas", "1 kage", e anche un numero nudo, che non dice cosa conta — è
/// `null`: riscalare "per 1 torta" a 4 persone quadruplica ogni quantità.
///
/// "1 portion" (singolare, uno) è l'eccezione: su Arla (464 ricette) e
/// Valdemarsro (71) è l'etichetta di DEFAULT per "tutta la ricetta" — pulled
/// pork con 1,5 kg di carne, 800 g di patate, un impasto per biscotti "per 1
/// portion". Letta come una dose, il riscalo a base 4 moltiplicava per 4
/// (6 kg di maiale per 4 persone). Le dosi vere si scrivono "4 personer",
/// "2 portioner", "Opskriften gælder for 4 personer"; e "1 person" è davvero
/// per uno (i toast).
int? parseServings(String? y) {
  if (y == null) return null;
  final m = RegExp(
          r'^\D*?(\d+)\s*(personer|person|pers\.?|portioner|portion|pax)\b',
          caseSensitive: false)
      .firstMatch(y.trim());
  if (m == null) return null;
  final n = int.parse(m.group(1)!);
  if (n == 1 && m.group(2)!.toLowerCase() == 'portion') return null;
  return n;
}

String? _yieldText(Object? y) {
  if (y is List) {
    final withUnit = y.map((x) => '$x').where((x) => parseServings(x) != null);
    return withUnit.isNotEmpty ? withUnit.first : (y.isEmpty ? null : '${y.first}');
  }
  return y == null ? null : htmlUnescape('$y').trim();
}

List<String> _splitCategories(Object? c) {
  final raw = c is List ? c.map((x) => '$x').join(',') : (c as String? ?? '');
  return [
    for (final p in htmlUnescape(raw).split(','))
      if (p.trim().isNotEmpty) p.trim(),
  ];
}

String? _str(Object? v) => v == null ? null : htmlUnescape('$v').trim();

String stripTags(String s) => htmlUnescape(s.replaceAll(RegExp(r'<[^>]+>'), ' '))
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

const _named = <String, String>{
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ',
  'aelig': 'æ', 'AElig': 'Æ', 'oslash': 'ø', 'Oslash': 'Ø',
  'aring': 'å', 'Aring': 'Å', 'eacute': 'é', 'egrave': 'è', 'uuml': 'ü',
  'ouml': 'ö', 'auml': 'ä', 'frac12': '½', 'frac14': '¼', 'frac34': '¾',
  'ndash': '–', 'mdash': '—', 'deg': '°', 'hellip': '…', 'plus': '+',
};

String htmlUnescape(String s) => s.replaceAllMapped(
        RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+\d*);'), (m) {
      final e = m.group(1)!;
      if (e.startsWith('#x') || e.startsWith('#X')) {
        return String.fromCharCode(int.parse(e.substring(2), radix: 16));
      }
      if (e.startsWith('#')) return String.fromCharCode(int.parse(e.substring(1)));
      return _named[e] ?? m.group(0)!;
    });
