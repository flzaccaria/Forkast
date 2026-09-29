// Client HTTP "educato" del crawler FR-37.2.
//
// Le regole non sono negoziabili e stanno tutte qui, in un solo punto:
//   · UNA connessione, richieste strettamente in sequenza;
//   · pausa FISSA fra due richieste di rete (minimo 5 s, di più se il sito
//     dichiara un Crawl-delay maggiore);
//   · user-agent onesto che nomina uno strumento personale e non commerciale —
//     mai un browser, mai un crawler noto;
//   · stop al primo 429/403/503 e a una raffica di errori (3 su 10: un 500
//     isolato è una pagina rotta, non un sito in difficoltà);
//   · cache su disco: una pagina già scaricata non si riscarica mai.
//
// La cache (`tool/.cache/`) è in .gitignore: le pagine grezze non si
// committano (FR-37.2).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Token di prodotto usato sia nell'header User-Agent sia per scegliere il
/// gruppo giusto di robots.txt.
const crawlerProductToken = 'ForkastRecipeExport';

const crawlerUserAgent = '$crawlerProductToken/0.1 '
    '(personal, non-commercial family meal-planning tool; one-off export of '
    'recipe names and ingredient lists with links back to the source; '
    'single connection, 1 request every 5+ seconds)';

class CrawlStopped implements Exception {
  CrawlStopped(this.message);
  final String message;
  @override
  String toString() => 'CrawlStopped: $message';
}

class FetchFailed implements Exception {
  FetchFailed(this.url, this.status, this.message);
  final Uri url;
  final int? status;
  final String message;
  @override
  String toString() => 'FetchFailed($status) $url: $message';
}

class PoliteFetcher {
  PoliteFetcher({
    required this.cacheDir,
    Duration minDelay = const Duration(seconds: 5),
    this.maxErrorsInWindow = 3,
    this.errorWindow = 10,
  }) : _delay = minDelay {
    if (minDelay < const Duration(seconds: 5)) {
      throw ArgumentError('La pausa minima fra richieste è 5 s (FR-37.2).');
    }
    _client
      ..maxConnectionsPerHost = 1
      ..userAgent = crawlerUserAgent
      ..connectionTimeout = const Duration(seconds: 30)
      ..autoUncompress = true;
    // La pausa vale anche FRA un'esecuzione e la successiva: senza, due
    // lanci ravvicinati dello strumento sullo stesso sito farebbero due
    // richieste a meno di 5 s di distanza.
    final stamp = _stampFile;
    if (stamp.existsSync()) {
      _lastRequestAt = DateTime.tryParse(stamp.readAsStringSync().trim());
    }
  }

  final Directory cacheDir;
  final int maxErrorsInWindow;
  final int errorWindow;

  final _client = HttpClient();
  Duration _delay;
  DateTime? _lastRequestAt;

  /// L'ultima richiesta di rete a questo sito, anche da un'esecuzione
  /// precedente (vedi il costruttore).
  DateTime? get lastRequestAt => _lastRequestAt;

  File get _stampFile => File('${cacheDir.path}/.last_request');

  void _markRequest() {
    _lastRequestAt = DateTime.now();
    _stampFile.parent.createSync(recursive: true);
    _stampFile.writeAsStringSync(_lastRequestAt!.toIso8601String());
  }

  final _recent = <bool>[]; // true = errore, finestra scorrevole

  int networkRequests = 0;
  int cacheHits = 0;

  /// Allunga la pausa se robots.txt chiede un Crawl-delay maggiore. Non la
  /// accorcia mai sotto il minimo.
  void honorCrawlDelay(double? seconds) {
    if (seconds == null) return;
    final d = Duration(milliseconds: (seconds * 1000).round());
    if (d > _delay) _delay = d;
  }

  Duration get delay => _delay;

  File cacheFileFor(Uri url) {
    final path = '${url.host}${url.path}${url.hasQuery ? '_${url.query}' : ''}'
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final trimmed = path.length > 150 ? path.substring(0, 150) : path;
    return File('${cacheDir.path}/${trimmed}_${_hash(url.toString())}.cache');
  }

  /// Scarica [url] come testo. Con [useCache] una copia su disco evita la
  /// richiesta; senza (robots.txt, che va riletto a ogni avvio) si va sempre
  /// in rete, sempre rispettando la pausa.
  Future<String> get(Uri url, {bool useCache = true}) async {
    final cached = cacheFileFor(url);
    if (useCache && cached.existsSync()) {
      cacheHits++;
      return cached.readAsStringSync();
    }

    await _waitTurn();
    networkRequests++;
    stdout.writeln('  GET $url');
    try {
      final req = await _client.getUrl(url);
      req.followRedirects = true;
      req.maxRedirects = 3;
      req.headers.set(HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8');
      final res = await req.close().timeout(const Duration(seconds: 60));
      final bytes = await res
          .fold<List<int>>(<int>[], (a, b) => a..addAll(b))
          .timeout(const Duration(seconds: 120));
      _markRequest();

      final status = res.statusCode;
      // Il sito chiede di rallentare (429), è indisponibile (503) o ci rifiuta
      // (403): ci si ferma SUBITO. Un 500/502/504 isolato è invece una pagina
      // rotta (Valdemarsro, 29/09/2026: un solo post, "duftpinde-hjemmelavet",
      // rispondeva 500): la pagina si salta e l'errore conta nella finestra
      // qui sotto, che ferma comunque il crawl a una raffica (3 su 10).
      if (status == 429 || status == 403 || status == 503) {
        _record(error: true);
        throw CrawlStopped('HTTP $status su $url: il sito chiede di fermarsi '
            'o è in difficoltà — stop immediato.');
      }
      if (status != 200) {
        _record(error: true);
        throw FetchFailed(url, status, 'HTTP $status');
      }
      _record(error: false);

      final body = url.path.endsWith('.gz') && _isGzip(bytes)
          ? utf8.decode(gzip.decode(bytes), allowMalformed: true)
          : utf8.decode(bytes, allowMalformed: true);
      cached.parent.createSync(recursive: true);
      cached.writeAsStringSync(body);
      return body;
    } on CrawlStopped {
      rethrow;
    } on FetchFailed {
      rethrow;
    } catch (e) {
      _markRequest();
      _record(error: true);
      throw FetchFailed(url, null, '$e');
    }
  }

  void close() => _client.close(force: true);

  Future<void> _waitTurn() async {
    final last = _lastRequestAt;
    if (last == null) return;
    final wait = _delay - DateTime.now().difference(last);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }

  void _record({required bool error}) {
    _recent.add(error);
    if (_recent.length > errorWindow) _recent.removeAt(0);
    final errors = _recent.where((e) => e).length;
    if (errors >= maxErrorsInWindow) {
      throw CrawlStopped('$errors errori nelle ultime ${_recent.length} '
          'richieste: stop, non si insiste.');
    }
  }

  static bool _isGzip(List<int> b) =>
      b.length > 2 && b[0] == 0x1f && b[1] == 0x8b;

  /// FNV-1a a 32 bit: basta a distinguere due URL con lo stesso path
  /// sanificato, senza dipendere da `package:crypto`.
  static String _hash(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }
}
