// Parsing delle sitemap XML (protocollo sitemaps.org) per il crawler FR-37.2.
//
// Il crawler enumera le ricette SOLO dalle sitemap dichiarate in robots.txt —
// non segue link. Qui c'è la parte pura: distinguere un indice di sitemap da
// una sitemap di URL ed estrarne i `<loc>`. Una regex basta: il formato è
// piatto e dichiarato, e non serve una dipendenza XML per leggerlo.

class SitemapDoc {
  SitemapDoc({required this.isIndex, required this.locs});

  /// `true` per un `<sitemapindex>`: i [locs] sono altre sitemap.
  final bool isIndex;
  final List<String> locs;

  factory SitemapDoc.parse(String xml) {
    final isIndex = RegExp(r'<sitemapindex[\s>]').hasMatch(xml);
    final locs = [
      for (final m in RegExp(r'<loc>\s*(?:<!\[CDATA\[)?\s*(.*?)\s*(?:\]\]>)?\s*</loc>',
              dotAll: true)
          .allMatches(xml))
        _unescape(m.group(1)!.trim()),
    ];
    return SitemapDoc(isIndex: isIndex, locs: locs);
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
}
