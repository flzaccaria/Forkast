// Configurazione per-sito del crawler FR-37.2: dove sta il sito, quali
// sitemap seguire, quali URL sono ricette, come leggere dall'HTML i gruppi di
// ingredienti, il tempo totale e le dosi.
//
// Il codice conosce solo STRATEGIE generiche di lettura (una lista HTML con
// righe d'intestazione, un modello JSON in un attributo HTML, un'espressione
// regolare sul testo visibile). QUALI siti, e con quali parametri, sta nella
// sezione `crawl` del mapping della sorgente, `tool/mappings/<sorgente>.json`,
// che non è versionato (vedi `mapping.dart`). Il modello documentato è
// `tool/mappings/example.json`.
//
// Tutto il resto (unità, alias, categorie) sta nello stesso mapping, letto dal
// generatore.

import 'dart:convert';
import 'dart:io';

import 'danish.dart';
import 'extract.dart';
import 'mapping.dart';

/// Come leggere dall'HTML i gruppi di ingredienti CON le loro sezioni.
abstract class IngredientsRule {
  const IngredientsRule();

  /// `null` se la pagina non ha la struttura attesa.
  List<IngredientGroup>? read(String html);

  /// Descrizione per il campo `extraction` del dump.
  String get label;

  static IngredientsRule fromJson(Map<String, dynamic> j) {
    switch (j['type']) {
      case 'html_list':
        return HtmlListIngredients(
          listClass: j['list_class'] as String,
          headerClass: j['header_class'] as String,
        );
      case 'json_attribute':
        return JsonAttributeIngredients(
          JsonAttribute.fromJson(j),
          groups: j['groups'] as String,
          groupTitle: j['group_title'] as String,
          items: j['items'] as String,
          amount: j['amount'] as String,
          name: j['name'] as String,
        );
    }
    throw FormatException('crawl.ingredients.type sconosciuto: ${j['type']} '
        '(attesi: html_list, json_attribute)');
  }
}

/// `<ul class="…<listClass>…">` le cui righe `<li class="…<headerClass>…">`
/// aprono una sezione, e le altre `<li>` sono righe ingrediente.
class HtmlListIngredients extends IngredientsRule {
  const HtmlListIngredients({required this.listClass, required this.headerClass});
  final String listClass;
  final String headerClass;

  @override
  List<IngredientGroup>? read(String html) =>
      htmlListGroups(html, listClass: listClass, headerClass: headerClass);

  @override
  String get label =>
      '<ul class="$listClass"> with $headerClass rows';
}

/// Un modello JSON in un attributo HTML (componenti lato client): i gruppi
/// arrivano GIÀ strutturati, con quantità e nome separati.
class JsonAttributeIngredients extends IngredientsRule {
  const JsonAttributeIngredients(this.attribute,
      {required this.groups,
      required this.groupTitle,
      required this.items,
      required this.amount,
      required this.name});
  final JsonAttribute attribute;
  final String groups;
  final String groupTitle;
  final String items;
  final String amount;
  final String name;

  @override
  List<IngredientGroup>? read(String html) {
    final model = attribute.read(html);
    if (model == null || model[groups] is! List) return null;
    return [
      for (final g in model[groups] as List)
        IngredientGroup(jsonText((g as Map)[groupTitle]), [
          for (final i in (g[items] as List? ?? const []))
            moveWeightHint(SplitLine(
              (jsonText((i as Map)[amount]) ?? '').trim(),
              (jsonText(i[name]) ?? '').trim(),
            )),
        ]),
    ];
  }

  @override
  String get label => '${attribute.attribute} of ${attribute.marker} '
      'with $groups';
}

/// Un attributo HTML che contiene JSON (con le entità HTML), sull'elemento
/// che porta [marker] (un frammento letterale dei suoi attributi).
class JsonAttribute {
  const JsonAttribute({required this.marker, required this.attribute});
  final String marker;
  final String attribute;

  static JsonAttribute fromJson(Map<String, dynamic> j) => JsonAttribute(
        marker: j['marker'] as String,
        attribute: j['attribute'] as String,
      );

  Map<dynamic, dynamic>? read(String html) {
    final m = RegExp(
            '${RegExp.escape(marker)}[^>]*?${RegExp.escape(attribute)}="([^"]*)"',
            dotAll: true)
        .firstMatch(html);
    if (m == null) return null;
    final Object? model;
    try {
      model = jsonDecode(htmlUnescape(m.group(1)!));
    } on FormatException {
      return null;
    }
    return model is Map ? model : null;
  }
}

/// Come leggere la resa che la pagina MOSTRA ("4 personer", "12 stk").
abstract class ServingsRule {
  const ServingsRule();
  String? read(String html);

  static ServingsRule fromJson(Map<String, dynamic> j) {
    switch (j['type']) {
      case 'regex':
        return RegexServings(RegExp(j['pattern'] as String,
            caseSensitive: false));
      case 'json_attribute':
        return JsonAttributeServings(
          JsonAttribute.fromJson(j),
          count: j['count'] as String,
          options: j['options'] as String,
          optionValue: j['option_value'] as String,
          optionText: j['option_text'] as String,
          fallback: j['fallback'] as String?,
        );
    }
    throw FormatException('crawl.servings.type sconosciuto: ${j['type']} '
        '(attesi: regex, json_attribute)');
  }
}

/// Il primo gruppo di un'espressione regolare sull'HTML.
class RegexServings extends ServingsRule {
  const RegexServings(this.pattern);
  final RegExp pattern;

  @override
  String? read(String html) => regexText(html, pattern);
}

/// Un selettore porzioni con il suo modello JSON: l'opzione che corrisponde
/// alla resa della ricetta. Serve quando i metadati danno un numero nudo
/// ("18"), che da solo non dice se sono persone o pezzi.
class JsonAttributeServings extends ServingsRule {
  const JsonAttributeServings(this.attribute,
      {required this.count,
      required this.options,
      required this.optionValue,
      required this.optionText,
      this.fallback});
  final JsonAttribute attribute;
  final String count;
  final String options;
  final String optionValue;
  final String optionText;
  final String? fallback;

  @override
  String? read(String html) {
    final model = attribute.read(html);
    if (model == null) return null;
    final n = model[count];
    for (final o in (model[options] as List?) ?? const []) {
      if (o is Map && o[optionValue] == n) return jsonText(o[optionText]);
    }
    return fallback == null ? null : jsonText(model[fallback]);
  }
}

class CrawlSite {
  CrawlSite({
    required this.source,
    required this.base,
    required this.recipePath,
    required this.sitemapPattern,
    required this.ingredients,
    this.totalTimePattern,
    this.servings,
  });

  /// Chiave `recipe_source` (FR-35) scritta nei dump.
  final String source;
  final Uri base;

  /// Il percorso di una pagina di ricetta (es. `^/ricette/`).
  final RegExp recipePath;

  /// Il percorso (con la query) di una sitemap da leggere: serve a non
  /// scaricare le sitemap di pagine/tag/immagini che non contengono ricette.
  final RegExp sitemapPattern;

  final IngredientsRule ingredients;

  /// Tempo totale come lo mostra la pagina (primo gruppo), quando i metadati
  /// sono inaffidabili: un sito può scrivere nel `totalTime` dei metadati il
  /// tempo di lavoro e non il totale.
  final RegExp? totalTimePattern;

  /// La resa come la mostra la pagina, CON la sua unità ("4 pers.",
  /// "1 tærte"), perché solo le persone valgono come dosi.
  final ServingsRule? servings;

  /// Un `<loc>` di una sitemap di URL è una pagina di ricetta?
  bool isRecipeUrl(Uri url) =>
      url.host == base.host && recipePath.hasMatch(url.path);

  /// Un figlio di un indice di sitemap va letto?
  bool followSitemap(Uri sitemapUrl) => sitemapPattern.hasMatch(
      '${sitemapUrl.path}${sitemapUrl.hasQuery ? '?${sitemapUrl.query}' : ''}');

  List<IngredientGroup>? htmlIngredientGroups(String html) =>
      ingredients.read(html);

  String get htmlGroupsLabel => ingredients.label;

  int? visibleTotalMinutes(String html) {
    if (totalTimePattern == null) return null;
    final t = regexText(html, totalTimePattern!);
    return t == null ? null : parseDanishDuration(t);
  }

  String? visibleServings(String html) => servings?.read(html);

  static CrawlSite fromJson(String source, Map<String, dynamic> j) {
    RegExp? re(String key) => j[key] == null
        ? null
        : RegExp(j[key] as String, caseSensitive: false);
    return CrawlSite(
      source: source,
      base: Uri.parse(j['base'] as String),
      recipePath: re('recipe_path')!,
      sitemapPattern: re('sitemap')!,
      ingredients:
          IngredientsRule.fromJson(j['ingredients'] as Map<String, dynamic>),
      totalTimePattern: re('total_time'),
      servings: j['servings'] == null
          ? null
          : ServingsRule.fromJson(j['servings'] as Map<String, dynamic>),
    );
  }
}

/// Il sito [source], dalla sezione `crawl` del suo mapping; `null` se il
/// mapping non c'è o non ha quella sezione.
CrawlSite? loadCrawlSite(String source, {String? path}) {
  final f = File(path ?? mappingPathFor(source));
  if (!f.existsSync()) return null;
  final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  final crawl = j['crawl'] as Map<String, dynamic>?;
  return crawl == null ? null : CrawlSite.fromJson(source, crawl);
}

/// Le sorgenti che hanno un mapping con una sezione `crawl`.
List<String> crawlableSources({String dir = 'tool/mappings'}) {
  final d = Directory(dir);
  if (!d.existsSync()) return const [];
  return [
    for (final f in d.listSync().whereType<File>())
      if (f.path.endsWith('.json') &&
          (jsonDecode(f.readAsStringSync()) as Map).containsKey('crawl'))
        f.uri.pathSegments.last.replaceAll('.json', ''),
  ]..sort();
}
