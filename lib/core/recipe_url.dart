/// Parsing + validation for the optional `dish.recipe_url` (FR-14/P9).
///
/// Security (P2.3): only `http`/`https` URLs with a non-empty host may ever be
/// opened. This blocks `javascript:`, `data:`, `file:`, `mailto:`, and other
/// schemes that `launchUrl` would otherwise happily hand to the platform.
library;

final _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:');

/// Returns a launchable [Uri] for a user-entered recipe URL, or `null` if the
/// value is not a valid `http`/`https` URL with a host.
///
/// - Trims whitespace; empty input → `null`.
/// - When no scheme is present, `https://` is prepended (light UX: users type
///   `example.com/recipe`).
/// - When a scheme IS present, it must be `http` or `https`; anything else
///   (e.g. `javascript:`, `file:`, `data:`) is rejected — we never "fix" a
///   dangerous scheme by prepending https.
Uri? parseRecipeUri(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final hasScheme = _schemePattern.hasMatch(trimmed);
  final candidate = hasScheme ? trimmed : 'https://$trimmed';

  final uri = Uri.tryParse(candidate);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri;
}

/// Whether [raw] is an openable recipe URL. Convenience for UI enable/disable.
bool isValidRecipeUrl(String raw) => parseRecipeUri(raw) != null;
