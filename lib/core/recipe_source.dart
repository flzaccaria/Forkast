/// Recipe provenance (FR-35): the site/collection a dish's recipe came from.
///
/// `dish.recipe_source` is a plain nullable TEXT column holding a short slug
/// (e.g. `ricette-di-mamma`). The vocabulary below is **controlled but
/// extensible**: it exists only to (a) supply a pretty display label and
/// (b) canonicalize spelling variants onto one filter value. A source that is
/// not listed here still stores, displays and filters correctly — adding a new
/// site needs **no migration and no code change**, just a new value in the
/// import CSV. Recipe sites are deliberately not listed: which sites a
/// deployment imports from is its own choice (`tool/mappings/`), and their
/// slugs display humanized.
library;

import 'diacritics.dart';

/// Known sources: canonical slug → display label.
///
/// Add entries here only to get a nicer label / to fold spelling variants
/// together. Never treat this map as a validation allowlist.
const Map<String, String> knownRecipeSources = {
  'famiglia': 'Ricetta di famiglia',
};

/// Canonical storage key for a raw source string, or `null` for empty input.
///
/// Slugifies (see [slugify]) and then folds the hyphen-less form onto a known
/// slug, or onto one of the [existing] keys (the sources already in the
/// household), when it matches: with `ricettedimamma` stored, typing
/// `Ricette di Mamma` or `ricette-di-mamma` lands on `ricettedimamma` — one
/// filter value, not three. Unknown sources keep their slug verbatim.
/// Slug della LABEL curata → chiave canonica. Serve al round-trip
/// dell'editor: il campo "Sorgente" mostra la label ("Ricetta di famiglia") e
/// al salvataggio ri-normalizza quel testo. Senza questa mappa, una label che
/// non coincide con la propria chiave (famiglia → "Ricetta di famiglia")
/// veniva ri-slugificata in una chiave NUOVA (`ricetta-di-famiglia`):
/// riaprire e salvare un piatto senza toccare nulla ne corrompeva la
/// sorgente, e il filtro si sdoppiava in due chip per la stessa fonte.
final Map<String, String> _labelSlugToKey = {
  for (final e in knownRecipeSources.entries) ...{
    slugify(e.value): e.key,
    slugify(e.value).replaceAll('-', ''): e.key,
  },
};

String? recipeSourceKey(String? raw,
    {Iterable<String> existing = const []}) {
  if (raw == null) return null;
  final slug = slugify(raw);
  if (slug.isEmpty) return null;
  if (knownRecipeSources.containsKey(slug)) return slug;
  final collapsed = slug.replaceAll('-', '');
  if (knownRecipeSources.containsKey(collapsed)) return collapsed;
  final byLabel = _labelSlugToKey[slug] ?? _labelSlugToKey[collapsed];
  if (byLabel != null) return byLabel;
  if (existing.contains(slug)) return slug;
  for (final e in existing) {
    if (e.replaceAll('-', '') == collapsed) return e;
  }
  return slug;
}

/// Display label for a stored source key. Known keys get their curated label;
/// unknown ones are humanized (`ricette-di-mamma` → `Ricette Di Mamma`) so an
/// unlisted site never renders as a raw slug.
String recipeSourceLabel(String key) {
  final known = knownRecipeSources[key];
  if (known != null) return known;
  return key
      .split('-')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

/// Sorts source keys for the catalog filter: curated labels first (in the
/// [knownRecipeSources] declaration order), then the rest alphabetically.
int compareRecipeSources(String a, String b) {
  final ia = knownRecipeSources.keys.toList().indexOf(a);
  final ib = knownRecipeSources.keys.toList().indexOf(b);
  if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
  if (ia >= 0) return -1;
  if (ib >= 0) return 1;
  return recipeSourceLabel(a).compareTo(recipeSourceLabel(b));
}
