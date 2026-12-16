// ignore_for_file: avoid_print
//
// Crawler dello export una tantum FR-37.2: un adapter generico, che legge un
// sito secondo la sezione `crawl` del suo mapping (`tool/mappings/<sito>.json`,
// non versionato; il modello è `tool/mappings/example.json`).
//
//   dart run tool/recipe_crawl.dart --site <sito> [--sitemap]
//        [--url <url>]... [--sample N [--seed S]] [--all] [--out <dir>]
//   dart run tool/recipe_crawl.dart --site <sito> --reextract [--out <dir>]
//        (rifà i dump dalle pagine in cache, zero richieste: dopo una
//        correzione dell'estrattore)
//
// COSA FA, nell'ordine:
//   1. rilegge robots.txt (sempre dalla rete, mai dalla cache) e lo rispetta;
//   2. con --sitemap enumera gli URL di ricetta dalle sitemap DICHIARATE in
//      robots.txt — non segue link — ne stampa il numero (stima di scala) e
//      li salva in tool/.cache/sitemaps/<sito>.txt;
//   3. scarica le pagine scelte (dalla cache se ci sono), estrae i soli campi
//      che servono all'app e scrive un dump normalizzato per ricetta, il
//      formato che legge tool/recipe_import.dart. Le pagine da scaricare:
//        --url <url>    quelle indicate;
//        --sample N     N scelte A CASO dall'elenco della sitemap (seme fisso,
//                       --seed, così il campione è riproducibile);
//        --all          tutto l'elenco della sitemap.
//
// RIPRENDIBILE. Un dump già scritto, una pagina già riconosciuta come "non è
// una ricetta" (tool/.cache/crawl_<sito>_not_recipes.txt) e ogni pagina in
// cache non costano richieste: dopo uno stop (errori, Ctrl-C) si rilancia lo
// stesso comando e riparte da dove era.
//
// Rete: vedi `recipe_import/polite_fetch.dart` (una connessione, 5+ s fra le
// richieste anche fra un'esecuzione e l'altra, user-agent onesto, stop agli
// errori). L'app non contatta mai i siti: questo è uno strumento locale dello
// sviluppatore.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'recipe_import/extract.dart';
import 'recipe_import/polite_fetch.dart';
import 'recipe_import/robots.dart';
import 'recipe_import/sitemap.dart';
import 'recipe_import/sites.dart';

Future<void> main(List<String> args) async {
  String? siteName;
  var doSitemap = false;
  var all = false;
  var reextract = false;
  var sample = 0;
  var seed = 42;
  final urls = <String>[];
  String? outDir;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--site':
        siteName = args[++i];
      case '--sitemap':
        doSitemap = true;
      case '--url':
        urls.add(args[++i]);
      case '--sample':
        sample = int.parse(args[++i]);
      case '--seed':
        seed = int.parse(args[++i]);
      case '--all':
        all = true;
      case '--reextract':
        reextract = true;
      case '--out':
        outDir = args[++i];
    }
  }
  final site = siteName == null ? null : loadCrawlSite(siteName);
  if (site == null) {
    final known = crawlableSources();
    stderr.writeln('Uso: --site <sito> [--sitemap] '
        '[--url <url>]... [--sample N [--seed S]] [--all] [--out <dir>]\n'
        'Il sito si configura nella sezione "crawl" di '
        'tool/mappings/<sito>.json (modello: tool/mappings/example.json). '
        '${known.isEmpty ? 'Nessun sito configurato.' : 'Siti configurati: ${known.join(', ')}.'}');
    exitCode = 64;
    return;
  }

  final cache = Directory('tool/.cache/pages/${site.source}');
  final listFile = File('tool/.cache/sitemaps/${site.source}.txt');
  final notRecipes = File('tool/.cache/crawl_${site.source}_not_recipes.txt');
  final fetcher = PoliteFetcher(cacheDir: cache);

  // --reextract: rifà i dump già scritti dalle pagine IN CACHE, con il codice
  // di estrazione attuale. Zero richieste di rete (non legge nemmeno
  // robots.txt): serve dopo una correzione dell'estrattore.
  if (reextract) {
    final out = Directory(outDir ?? 'tool/.cache/dumps/${site.source}');
    var redone = 0, gone = 0, missing = 0;
    for (final f in out.listSync().whereType<File>()) {
      if (!f.path.endsWith('.json')) continue;
      final url = (jsonDecode(f.readAsStringSync()) as Map)['url'] as String;
      final page = fetcher.cacheFileFor(Uri.parse(url));
      if (!page.existsSync()) {
        missing++;
        continue;
      }
      final dump = extractRecipe(page.readAsStringSync(), url: url, site: site);
      if (dump.title.isEmpty ||
          (dump.ingredients.isEmpty && dump.droppedSections.isEmpty)) {
        f.deleteSync();
        notRecipes.writeAsStringSync('$url\t${dump.title}\n',
            mode: FileMode.append);
        gone++;
        continue;
      }
      f.writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(dump.toJson()));
      redone++;
    }
    fetcher.close();
    print('Ri-estratti $redone dump dalla cache; $gone non sono più ricette; '
        '$missing senza pagina in cache (lasciati com\'erano).');
    return;
  }
  final summary = <String, Object?>{'site': site.source};
  try {
    // 1. robots.txt, sempre fresco.
    final robotsUrl = site.base.resolve('/robots.txt');
    final robots = RobotsRules.parse(await fetcher.get(robotsUrl, useCache: false));
    fetcher.honorCrawlDelay(robots.crawlDelay(crawlerProductToken));
    print('robots.txt: ${robots.sitemaps.length} sitemap dichiarate; '
        'pausa effettiva ${fetcher.delay.inMilliseconds / 1000} s; '
        'agenti bloccati del tutto: ${robots.fullyBlockedAgents().join(', ')}');
    summary['robots_sitemaps'] = robots.sitemaps;
    summary['robots_fully_blocked_agents'] = robots.fullyBlockedAgents();

    bool allowed(Uri u) => robots.isAllowed(crawlerProductToken,
        u.path.isEmpty ? '/' : '${u.path}${u.hasQuery ? '?${u.query}' : ''}');

    // 2. Sitemap → URL di ricetta.
    if (doSitemap) {
      final recipeUrls = <String>{};
      final visited = <String>{};
      final perSitemap = <String, int>{};
      Future<void> walk(String loc, int depth) async {
        if (!visited.add(loc) || depth > 3) return;
        final u = Uri.parse(loc);
        if (u.host != site.base.host) return;
        if (!allowed(u)) {
          print('  (robots.txt vieta $loc: saltata)');
          return;
        }
        final doc = SitemapDoc.parse(await fetcher.get(u));
        if (doc.isIndex) {
          for (final child in doc.locs) {
            final follow = site.followSitemap(Uri.parse(child));
            print('  indice $loc → ${follow ? 'LEGGO' : 'salto'} $child');
            if (follow) await walk(child, depth + 1);
          }
          return;
        }
        final found = doc.locs.where((l) => site.isRecipeUrl(Uri.parse(l)));
        perSitemap[loc] = found.length;
        recipeUrls.addAll(found);
      }

      for (final s in robots.sitemaps) {
        await walk(s, 0);
      }
      final sorted = recipeUrls.toList()..sort();
      listFile.parent.createSync(recursive: true);
      listFile.writeAsStringSync('${sorted.join('\n')}\n');
      print('URL di ricetta nelle sitemap: ${sorted.length} '
          '(elenco in ${listFile.path})');
      perSitemap.forEach((k, v) => print('  $v  $k'));
      summary['sitemap_recipe_urls'] = sorted.length;
      summary['sitemaps_read'] = perSitemap;
    }

    // 3. Pagine di ricetta → dump normalizzati.
    final targets = <String>[...urls];
    if (all || sample > 0) {
      if (!listFile.existsSync()) {
        throw StateError('Manca ${listFile.path}: lancia prima con --sitemap.');
      }
      final list = listFile
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (all) {
        targets.addAll(list);
      } else {
        targets.addAll((List.of(list)..shuffle(Random(seed))).take(sample));
      }
    }
    if (targets.isEmpty) return;

    final out = Directory(outDir ?? 'tool/.cache/dumps/${site.source}');
    out.createSync(recursive: true);
    final known = notRecipes.existsSync()
        ? notRecipes.readAsLinesSync().map((l) => l.split('\t').first).toSet()
        : <String>{};
    var written = 0, resumed = 0, notRecipe = 0, failed = 0, forbidden = 0;
    final started = DateTime.now();
    final requestsAtStart = fetcher.networkRequests;
    for (var i = 0; i < targets.length; i++) {
      final raw = targets[i];
      final u = Uri.parse(raw);
      final slug = u.pathSegments.where((s) => s.isNotEmpty).last;
      final f = File('${out.path}/$slug.json');
      if (f.existsSync()) {
        resumed++;
        continue;
      }
      if (known.contains(raw)) {
        notRecipe++;
        continue;
      }
      if (!allowed(u)) {
        forbidden++;
        print('  robots.txt vieta $raw: NON scaricata');
        continue;
      }
      final String html;
      try {
        html = await fetcher.get(u);
      } on FetchFailed catch (e) {
        failed++;
        print('  ✗ $e');
        continue;
      }
      final dump = extractRecipe(html, url: raw, site: site);
      if (dump.title.isEmpty ||
          (dump.ingredients.isEmpty && dump.droppedSections.isEmpty)) {
        notRecipe++;
        notRecipes.writeAsStringSync('$raw\t${dump.title}\n',
            mode: FileMode.append);
        continue;
      }
      f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(dump.toJson()));
      written++;
      if (targets.length <= 10) {
        print('  → ${f.path}  [${dump.extraction}] "${dump.title}" '
            '${dump.ingredients.length} righe, '
            '${dump.droppedSections.length} sezioni scartate');
      } else if ((i + 1) % 25 == 0 || i == targets.length - 1) {
        final done = fetcher.networkRequests - requestsAtStart;
        final left = targets.length - i - 1;
        final perReq = done == 0
            ? fetcher.delay
            : DateTime.now().difference(started) ~/ done;
        print('  ${i + 1}/${targets.length}: $written dump, $resumed già '
            'fatti, $notRecipe non-ricette, $failed errori · '
            'fine stimata fra ≤ ${(perReq * left).inMinutes} min');
      }
    }
    print('Pagine: $written dump nuovi, $resumed già presenti, '
        '$notRecipe non-ricette, $failed errori, $forbidden vietate.');
    summary['last_batch'] = {
      'targets': targets.length,
      'written': written,
      'resumed': resumed,
      'not_recipe': notRecipe,
      'failed': failed,
      'forbidden': forbidden,
      'mode': all ? 'all' : (sample > 0 ? 'sample $sample seed $seed' : 'urls'),
    };
  } on CrawlStopped catch (e) {
    stderr.writeln('\n$e');
    summary['stopped'] = e.message;
    exitCode = 2;
  } finally {
    fetcher.close();
    summary['network_requests'] = fetcher.networkRequests;
    summary['cache_hits'] = fetcher.cacheHits;
    final f = File('tool/.cache/crawl_${site.source}.json');
    f.parent.createSync(recursive: true);
    // Il riepilogo si ACCUMULA fra le esecuzioni: una corsa --sitemap e una
    // corsa sulle pagine scrivono chiavi diverse dello stesso file.
    final prev = f.existsSync()
        ? (jsonDecode(f.readAsStringSync()) as Map<String, dynamic>)
        : <String, dynamic>{};
    prev.addAll(summary);
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(prev));
    print('\nRichieste di rete: ${fetcher.networkRequests}, '
        'dalla cache: ${fetcher.cacheHits}');
  }
}
