// Configurazione per-sito del crawler FR-37.2: dove sta il sito, quali
// sitemap seguire, quali URL sono ricette, come leggere dall'HTML i gruppi di
// ingredienti. Tutto il resto (unità, alias, categorie) sta nel mapping
// per-sorgente letto dal generatore.

import 'extract.dart';

class CrawlSite {
  const CrawlSite({
    required this.source,
    required this.base,
    required this.isRecipeUrl,
    required this.followSitemap,
    required this.htmlIngredientGroups,
    required this.htmlGroupsLabel,
    this.visibleTotalMinutes,
    this.visibleServings,
  });

  /// Chiave `recipe_source` (FR-35) scritta nei dump.
  final String source;
  final Uri base;

  /// Un `<loc>` di una sitemap di URL è una pagina di ricetta?
  final bool Function(Uri url) isRecipeUrl;

  /// Un figlio di un indice di sitemap va letto? Serve a non scaricare le
  /// sitemap di pagine/tag/immagini che non contengono ricette.
  final bool Function(Uri sitemapUrl) followSitemap;

  /// Gruppi di ingredienti CON le loro sezioni, dall'HTML; `null` se la
  /// pagina non ha la struttura attesa.
  final List<IngredientGroup>? Function(String html) htmlIngredientGroups;
  final String htmlGroupsLabel;

  /// Tempo totale come lo mostra la pagina, quando i metadati sono
  /// inaffidabili; la resa come la mostra la pagina, CON la sua unità
  /// ("4 pers.", "1 tærte"), perché solo le persone valgono come dosi.
  final int? Function(String html)? visibleTotalMinutes;
  final String? Function(String html)? visibleServings;
}

final crawlSites = <String, CrawlSite>{
  // WordPress + Yoast: le ricette sono i "post" (post-sitemap*.xml). Le altre
  // sitemap dell'indice (pagine, categorie, tag, promo) non contengono
  // ricette. Qualche post è un articolo e non una ricetta: il conteggio è una
  // stima per eccesso, e l'estrazione scarta le pagine senza lista ingredienti.
  'valdemarsro': CrawlSite(
    source: 'valdemarsro',
    base: Uri.parse('https://www.valdemarsro.dk/'),
    isRecipeUrl: (u) =>
        u.host == 'www.valdemarsro.dk' &&
        u.pathSegments.where((s) => s.isNotEmpty).length == 1,
    followSitemap: (u) => RegExp(r'^/post-sitemap\d*\.xml$').hasMatch(u.path),
    htmlIngredientGroups: valdemarsroGroups,
    htmlGroupsLabel: '<ul class="ingredientlist"> with ingredient-header rows',
    visibleTotalMinutes: valdemarsroTotalMinutes,
    visibleServings: valdemarsroServings,
  ),
  // Sitemap dedicata alle ricette (RecipeSitemapUrlWriter); le altre sono
  // eventi, prodotti, articoli, pagine.
  'arla': CrawlSite(
    source: 'arla',
    base: Uri.parse('https://www.arla.dk/'),
    isRecipeUrl: (u) => u.path.startsWith('/opskrifter/'),
    followSitemap: (u) => u.query.contains('RecipeSitemapUrlWriter'),
    htmlIngredientGroups: arlaGroups,
    htmlGroupsLabel: 'RecipeIngredientList data-model with ingredientGroups',
    visibleServings: arlaServings,
  ),
};
