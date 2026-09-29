// Valutatore minimale di robots.txt (RFC 9309) per il crawler FR-37.
//
// Solo ciò che serve a un export una tantum e rispettoso: gruppi per
// user-agent, Allow/Disallow con precedenza alla regola più lunga (a parità
// vince Allow), caratteri jolly `*` e `$`, `Crawl-delay` e le righe
// `Sitemap:` (è da lì che il crawler enumera le ricette, FR-37.2).
//
// Puro (nessun I/O) e testato: un errore qui significa scaricare pagine che il
// sito ha chiesto di non toccare.

class RobotsRules {
  RobotsRules._(this._groups, this.sitemaps);

  final List<_Group> _groups;

  /// URL dichiarati con `Sitemap:`, nell'ordine del file.
  final List<String> sitemaps;

  factory RobotsRules.parse(String text) {
    final groups = <_Group>[];
    final sitemaps = <String>[];
    _Group? current;
    var lastWasAgent = false;

    for (var raw in text.split(RegExp(r'\r?\n'))) {
      final hash = raw.indexOf('#');
      if (hash >= 0) raw = raw.substring(0, hash);
      final colon = raw.indexOf(':');
      if (colon < 0) continue;
      final key = raw.substring(0, colon).trim().toLowerCase();
      final value = raw.substring(colon + 1).trim();

      switch (key) {
        case 'user-agent':
          // Righe `User-agent` consecutive formano UN gruppo; una
          // `User-agent` dopo una regola ne apre uno nuovo.
          if (current == null || !lastWasAgent) {
            current = _Group();
            groups.add(current);
          }
          current.agents.add(value.toLowerCase());
          lastWasAgent = true;
        case 'allow' || 'disallow':
          lastWasAgent = false;
          if (current == null) continue;
          // `Disallow:` vuoto = nessun divieto: non è una regola.
          if (value.isEmpty) continue;
          current.rules.add(_Rule(value, allow: key == 'allow'));
        case 'crawl-delay':
          lastWasAgent = false;
          final d = double.tryParse(value);
          if (current != null && d != null) current.crawlDelay = d;
        case 'sitemap':
          // Le Sitemap non appartengono a nessun gruppo.
          if (value.isNotEmpty) sitemaps.add(value);
        default:
          lastWasAgent = false;
      }
    }
    return RobotsRules._(groups, sitemaps);
  }

  /// I gruppi che valgono per [productToken]: quelli che lo nominano
  /// esplicitamente (confronto senza maiuscole) e, solo se non ce n'è
  /// nessuno, quelli per `*`. Più gruppi per lo stesso agente si fondono.
  List<_Group> _groupsFor(String productToken) {
    final token = productToken.toLowerCase();
    final specific =
        _groups.where((g) => g.agents.any((a) => a != '*' && a == token));
    if (specific.isNotEmpty) return specific.toList();
    return _groups.where((g) => g.agents.contains('*')).toList();
  }

  /// `true` se [path] (path + query, con `/` iniziale) può essere scaricato.
  bool isAllowed(String productToken, String path) {
    _Rule? best;
    for (final g in _groupsFor(productToken)) {
      for (final r in g.rules) {
        if (!r.matches(path)) continue;
        if (best == null ||
            r.pattern.length > best.pattern.length ||
            (r.pattern.length == best.pattern.length && r.allow)) {
          best = r;
        }
      }
    }
    return best?.allow ?? true;
  }

  /// `Crawl-delay` in secondi per [productToken], se dichiarato.
  double? crawlDelay(String productToken) {
    for (final g in _groupsFor(productToken)) {
      if (g.crawlDelay != null) return g.crawlDelay;
    }
    return null;
  }

  /// Gli user-agent nominati da un gruppo con `Disallow: /` totale: servono
  /// solo al report (es. Valdemarsro blocca `GPTBot`).
  List<String> fullyBlockedAgents() => [
        for (final g in _groups)
          if (g.rules.any((r) => !r.allow && r.pattern == '/'))
            ...g.agents.where((a) => a != '*'),
      ];
}

class _Group {
  final agents = <String>[];
  final rules = <_Rule>[];
  double? crawlDelay;
}

class _Rule {
  _Rule(this.pattern, {required this.allow}) : _re = _compile(pattern);

  final String pattern;
  final bool allow;
  final RegExp _re;

  bool matches(String path) => _re.hasMatch(path);

  static RegExp _compile(String pattern) {
    final anchored = pattern.endsWith(r'$');
    final body = anchored ? pattern.substring(0, pattern.length - 1) : pattern;
    final re = body.split('*').map(RegExp.escape).join('.*');
    return RegExp('^$re${anchored ? r'$' : ''}');
  }
}
