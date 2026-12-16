import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/recipe_import/extract.dart';
import '../../tool/recipe_import/polite_fetch.dart';
import '../../tool/recipe_import/robots.dart';
import '../../tool/recipe_import/sitemap.dart';
import '../../tool/recipe_import/sites.dart';

/// Two sites shaped like the ones the crawler was built on, configured the
/// way a local mapping does it (the real configs are not in the repository).
final listSite = CrawlSite.fromJson('site-a', {
  'base': 'https://www.site-a.example/',
  'recipe_path': r'^/[^/]+/?$',
  'sitemap': r'^/post-sitemap\d*\.xml$',
  'ingredients': {
    'type': 'html_list',
    'list_class': 'ingredientlist',
    'header_class': 'ingredient-header',
  },
  'total_time':
      r'recipe-stat-label">\s*Tid i alt\s*</span>\s*<strong[^>]*>([^<]*)<',
  'servings': {
    'type': 'regex',
    'pattern':
        r'recipe-stat-label">\s*Antal\s*</span>\s*<strong[^>]*>([^<]*)<',
  },
});

final modelSite = CrawlSite.fromJson('site-b', {
  'base': 'https://www.site-b.example/',
  'recipe_path': '^/opskrifter/',
  'sitemap': 'RecipeSitemapUrlWriter',
  'ingredients': {
    'type': 'json_attribute',
    'marker': 'data-vue="RecipeIngredientList"',
    'attribute': 'data-model',
    'groups': 'ingredientGroups',
    'group_title': 'title',
    'items': 'ingredients',
    'amount': 'formattedAmount',
    'name': 'formattedName',
  },
  'servings': {
    'type': 'json_attribute',
    'marker': 'data-vue="RecipePortionSelector"',
    'attribute': 'data-model',
    'count': 'portionCount',
    'options': 'options',
    'option_value': 'value',
    'option_text': 'text',
    'fallback': 'notScalablePortionText',
  },
});

/// The FR-37.2 crawler: robots.txt, sitemaps, politeness, the per-site
/// configuration, and extraction of the fields the app needs from a page.
/// Fixtures are short fragments shaped like real pages (the cached pages are
/// git-ignored).
void main() {
  group('robots.txt', () {
    // A WordPress site's, trimmed: GPTBot fully blocked, everyone else allowed.
    const siteA = '''
User-agent: GPTBot
Disallow: /

User-agent: *
Disallow: /wp-admin/
Allow: /wp-admin/admin-ajax.php

# START YOAST BLOCK
User-agent: *
Disallow:

Sitemap: https://www.site-a.example/sitemap_index.xml
''';
    // A deep-path rule for bingbot only.
    const siteB = '''
Sitemap:  https://www.site-b.example/sitemap.index.xml
User-agent: *
Disallow: /sog/?query
User-Agent: bingbot
Disallow: /opskrifter/*/*/*/
''';

    test('our crawler may fetch recipe pages on both sites', () {
      final v = RobotsRules.parse(siteA);
      expect(v.isAllowed(crawlerProductToken, '/frikadeller/'), isTrue);
      expect(v.isAllowed(crawlerProductToken, '/wp-admin/x'), isFalse);
      expect(v.isAllowed(crawlerProductToken, '/wp-admin/admin-ajax.php'), isTrue);
      final a = RobotsRules.parse(siteB);
      expect(a.isAllowed(crawlerProductToken, '/opskrifter/lasagne/'), isTrue);
      expect(a.isAllowed(crawlerProductToken, '/sog/?query=x'), isFalse);
    });

    test('a group for another agent does not apply to us', () {
      final a = RobotsRules.parse(siteB);
      expect(a.isAllowed('bingbot', '/opskrifter/a/b/c/'), isFalse);
      expect(a.isAllowed(crawlerProductToken, '/opskrifter/a/b/c/'), isTrue);
    });

    test('GPTBot is reported as fully blocked, and would be blocked', () {
      final v = RobotsRules.parse(siteA);
      expect(v.fullyBlockedAgents(), ['gptbot']);
      expect(v.isAllowed('GPTBot', '/frikadeller/'), isFalse);
    });

    test('sitemaps are read from robots.txt', () {
      expect(RobotsRules.parse(siteB).sitemaps,
          ['https://www.site-b.example/sitemap.index.xml']);
    });

    test('longest match wins, Allow wins a tie, \$ anchors', () {
      final r = RobotsRules.parse('''
User-agent: *
Disallow: /a
Allow: /a/b
Disallow: /*.pdf\$
''');
      expect(r.isAllowed('x', '/a/c'), isFalse);
      expect(r.isAllowed('x', '/a/b/c'), isTrue);
      expect(r.isAllowed('x', '/doc.pdf'), isFalse);
      expect(r.isAllowed('x', '/doc.pdf?v=1'), isTrue);
    });

    test('Crawl-delay is read (the fetcher only ever lengthens its pause)', () {
      final r = RobotsRules.parse('User-agent: *\nCrawl-delay: 10\n');
      expect(r.crawlDelay(crawlerProductToken), 10);
    });
  });

  group('politeness', () {
    test('the pause between requests can never go below 5 s', () {
      expect(
          () => PoliteFetcher(
              cacheDir: Directory('unused'),
              minDelay: const Duration(seconds: 4)),
          throwsArgumentError);
    });

    test('the pause also holds across runs (last request is persisted)', () {
      final dir = Directory.systemTemp.createTempSync('forkast_fetch_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final at = DateTime(2026, 9, 28, 22, 20, 5);
      File('${dir.path}/.last_request').writeAsStringSync(at.toIso8601String());
      final f = PoliteFetcher(cacheDir: dir);
      addTearDown(f.close);
      expect(f.lastRequestAt, at);
    });

    test('the user agent is honest', () {
      for (final bad in ['Mozilla', 'Chrome', 'Safari', 'GPTBot', 'Googlebot',
          'bingbot', 'CCBot']) {
        expect(crawlerUserAgent.contains(bad), isFalse, reason: bad);
      }
      expect(crawlerUserAgent, startsWith(crawlerProductToken));
      expect(crawlerUserAgent, contains('non-commercial'));
    });
  });

  group('sitemaps', () {
    test('an index lists child sitemaps', () {
      final d = SitemapDoc.parse('''<?xml version="1.0"?>
<sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <sitemap><loc>https://www.site-b.example/sitemap.xml?type=A&amp;b=1</loc></sitemap>
  <sitemap><loc><![CDATA[https://www.site-b.example/sitemap.xml?type=Recipe]]></loc></sitemap>
</sitemapindex>''');
      expect(d.isIndex, isTrue);
      expect(d.locs, [
        'https://www.site-b.example/sitemap.xml?type=A&b=1',
        'https://www.site-b.example/sitemap.xml?type=Recipe',
      ]);
    });

    test('a urlset lists pages, filtered per site', () {
      final d = SitemapDoc.parse('''<urlset>
<url><loc>https://www.site-a.example/frikadeller/</loc></url>
<url><loc>https://www.site-a.example/</loc></url>
</urlset>''');
      expect(d.isIndex, isFalse);
      final site = listSite;
      expect(d.locs.where((l) => site.isRecipeUrl(Uri.parse(l))),
          ['https://www.site-a.example/frikadeller/']);
      expect(site.followSitemap(Uri.parse('https://www.site-a.example/post-sitemap2.xml')),
          isTrue);
      expect(site.followSitemap(Uri.parse('https://www.site-a.example/page-sitemap.xml')),
          isFalse);
    });
  });

  group('extraction — JSON-LD + a JSON model in an attribute', () {
    const html = '''
<script type="application/ld&#x2B;json">
[{"@type":"Organization","name":"Site B"},
 {"@context":"https://schema.org/","type":"Recipe","name":"Lasagne",
  "totalTime":"PT1H","recipeYield":"4 personer","recipeCategory":"Hovedretter, Aftensmad",
  "recipeIngredient":["25 g smør","500 g tomatsalat"],
  "recipeInstructions":[{"text":"Brun kødet."}],
  "image":"https://x/img.jpg","@type":"Recipe"}]
</script>
<div data-vue="RecipeIngredientList" data-alternative="True"
 data-model="{&quot;ingredientGroups&quot;:[{&quot;title&quot;:&quot;K&#xF8;dsauce&quot;,&quot;ingredients&quot;:[{&quot;formattedName&quot;:&quot;Sm&#xF8;r&quot;,&quot;formattedAmount&quot;:&quot;25 g&quot;},{&quot;formattedName&quot;:&quot;Koncentreret tomatpur&#xE9; (ca. 140 g)&quot;,&quot;formattedAmount&quot;:&quot;1 d&#xE5;se&quot;},{&quot;formattedName&quot;:&quot;Friskkv&#xE6;rnet peber&quot;,&quot;formattedAmount&quot;:&quot;&quot;}]},{&quot;title&quot;:null,&quot;ingredients&quot;:[{&quot;formattedName&quot;:&quot;Lasagneplader&quot;,&quot;formattedAmount&quot;:&quot;15&quot;}]},{&quot;title&quot;:&quot;Tilbeh&#xF8;r&quot;,&quot;ingredients&quot;:[{&quot;formattedName&quot;:&quot;Tomatsalat&quot;,&quot;formattedAmount&quot;:&quot;500 g&quot;}]}]}">
</div>''';

    test('finds JSON-LD even when "+" is written as an entity', () {
      expect(findJsonLdRecipe(html)?['name'], 'Lasagne');
    });

    test('metadata from JSON-LD, sections from the HTML model', () {
      final d = extractRecipe(html,
          url: 'https://www.site-b.example/opskrifter/lasagne/',
          site: modelSite);
      expect(d.title, 'Lasagne');
      expect(d.categories, ['Hovedretter', 'Aftensmad']);
      expect((d.people, d.timeMinutes), (4, 60));
      expect(d.extraction, contains('metadata: JSON-LD'));
      expect(d.extraction, contains('ingredients: HTML'));
      expect(d.ingredients, [
        ['Smør', '25 g', 'Kødsauce'],
        ['Koncentreret tomatpuré', '1 dåse (ca. 140 g)', 'Kødsauce'],
        ['Friskkværnet peber', '', 'Kødsauce'],
        ['Lasagneplader', '15'],
      ]);
    });

    test('the tilbehør section is dropped and recorded (FR-37.5)', () {
      final d = extractRecipe(html,
          url: 'https://www.site-b.example/opskrifter/lasagne/',
          site: modelSite);
      expect(d.droppedSections, [
        {
          'title': 'Tilbehør',
          'ingredients': [
            ['Tomatsalat', '500 g'],
          ],
        },
      ]);
    });

    test('no procedure text and no images reach the dump', () {
      final json = extractRecipe(html,
              url: 'https://www.site-b.example/opskrifter/lasagne/',
              site: modelSite)
          .toJson()
          .toString();
      expect(json, isNot(contains('Brun kødet')));
      expect(json, isNot(contains('img.jpg')));
    });
  });

  group('extraction — microdata + an HTML list', () {
    const html = '''
<div class="post-wrapper" itemscope="itemscope" itemtype="http://schema.org/Recipe">
<span itemprop="recipeCategory">Aftensmad</span>
<h1 itemprop="headline">Boller i Karry</h1>
<div class="hidden-schema"><span itemprop="cookTime">PT35M</span><span itemprop="totalTime">PT20M</span><span itemprop="recipeYield">4</span></div>
<div class="recipe-stat"><span class="recipe-stat-label">Tid i alt</span><strong>35 min.</strong></div>
<div class="recipe-stat"><span class="recipe-stat-label">Antal</span><strong style="cursor:pointer;">4 pers. <i></i></strong></div>
<ul class="ingredientlist content"><li class="ingredient-header">K&oslash;dboller</li><li itemprop="recipeIngredient">400 g hakket svinek&oslash;d</li><li itemprop="recipeIngredient">1 l&oslash;g, finthakket</li><li class="ingredient-header">Tilbeh&oslash;r</li><li itemprop="recipeIngredient">4 dl basmati ris</li></ul>
<div itemprop="recipeInstructions"><p>Rør farsen.</p></div>
</div>''';

    test('no JSON-LD: metadata from microdata, visible total time wins', () {
      final d = extractRecipe(html,
          url: 'https://www.site-a.example/boller-i-karry/',
          site: listSite);
      expect(d.title, 'Boller i Karry');
      expect(d.categories, ['Aftensmad']);
      expect(d.people, 4);
      // The microdata totalTime (20) is the working time; the page says 35.
      expect(d.timeMinutes, 35);
      expect(d.notes.single, contains('page wins'));
      expect(d.extraction, contains('microdata'));
    });

    test('sections from ingredient-header rows; lines split into qty + name',
        () {
      final d = extractRecipe(html,
          url: 'https://www.site-a.example/boller-i-karry/',
          site: listSite);
      expect(d.ingredients, [
        ['hakket svinekød', '400 g', 'Kødboller'],
        ['løg, finthakket', '1', 'Kødboller'],
      ]);
      expect(d.droppedSections.single['title'], 'Tilbehør');
      expect(d.toJson().toString(), isNot(contains('Rør farsen')));
    });
  });

  group('site configuration', () {
    test('the committed template parses', () {
      final site = loadCrawlSite('example', path: 'tool/mappings/example.json')!;
      expect(site.source, 'example');
      expect(site.isRecipeUrl(Uri.parse('https://www.example.org/recipes/x/')),
          isTrue);
      expect(site.isRecipeUrl(Uri.parse('https://other.example/recipes/x/')),
          isFalse, reason: 'another host is never a recipe page');
      expect(site.followSitemap(
              Uri.parse('https://www.example.org/recipe-sitemap2.xml')),
          isTrue);
    });

    test('every local site configuration parses', () {
      for (final s in crawlableSources()) {
        expect(loadCrawlSite(s), isNotNull, reason: s);
      }
    });

    test('a sitemap rule sees the query too', () {
      expect(modelSite.followSitemap(Uri.parse(
              'https://www.site-b.example/sitemap.xml?type=RecipeSitemapUrlWriter')),
          isTrue);
      expect(modelSite.followSitemap(
              Uri.parse('https://www.site-b.example/sitemap.xml?type=Events')),
          isFalse);
    });

    test('an unknown strategy is refused, not guessed', () {
      expect(
          () => CrawlSite.fromJson('x', {
                'base': 'https://x.example/',
                'recipe_path': '/',
                'sitemap': 'x',
                'ingredients': {'type': 'magic'},
              }),
          throwsFormatException);
    });
  });

  group('small parsers', () {
    test('ISO 8601 durations', () {
      expect(parseIsoDuration('PT1H45M'), 105);
      expect(parseIsoDuration('PT45M'), 45);
      expect(parseIsoDuration('PT00M'), isNull);
      expect(parseIsoDuration('soon'), isNull);
    });

    test('Danish visible durations', () {
      expect(parseDanishDuration('45 min.'), 45);
      expect(parseDanishDuration('1 time 30 min.'), 90);
      expect(parseDanishDuration('1½ time'), 90);
      expect(parseDanishDuration('2 timer'), 120);
    });

    test('servings: only persons or portions count', () {
      expect(parseServings('4 personer'), 4);
      expect(parseServings('4 pers.'), 4);
      expect(parseServings('6 portioner'), 6);
      expect(parseServings('1 person'), 1);
      expect(parseServings('2 portioner'), 2);
      expect(parseServings('Opskriften gælder for 4 personer'), 4);
      // "1 portion" is the sites' default label for the WHOLE recipe (pulled
      // pork with 1.5 kg of meat "per 1 portion"): not a serving count.
      expect(parseServings('1 portion'), isNull);
      // Not servings: rescaling "per 1 tart" to 4 persons would multiply
      // every quantity by 4 (the vegetable tart with 20 eggs).
      for (final y in ['1 tærte', '12 stk.', '2 glas', '1 kage', '18', '1 liter']) {
        expect(parseServings(y), isNull, reason: y);
      }
      expect(parseServings(null), isNull);
    });

    test('HTML entities', () {
      expect(htmlUnescape('K&#xF8;dsauce &amp; mere &aring; &#248; &frac12;'),
          'Kødsauce & mere å ø ½');
    });
  });
}
