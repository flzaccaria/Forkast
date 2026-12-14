/// Human check before the first anonymous sign-in (P1.3, 14/12/2026).
///
/// Supabase's CAPTCHA protection (Cloudflare Turnstile) makes
/// `signInAnonymously` require a `captchaToken`. Turnstile cannot render
/// inside the app: the app document is cross-origin isolated (COEP, needed by
/// PowerSync's SQLite WASM) and COEP blocks Turnstile's iframe. So the device
/// goes to `web/captcha.html`, served by the Worker WITHOUT COOP/COEP, which
/// sends it back to "/" with `?captcha_token=…`.
///
/// Pure and tested; the navigation itself is in `web_location.dart`.
/// CLAUDE.md, "CAPTCHA on anonymous sign-in".
library;

/// Query parameter that carries the Turnstile token back to the app.
/// Same name in `web/captcha.js`.
const kCaptchaTokenParam = 'captcha_token';

/// Path of the human-check page (the Worker matches it to drop COOP/COEP).
const kCaptchaPagePath = '/captcha.html';

/// What the app does when it has NO Supabase session.
enum AnonSignInStep {
  /// No CAPTCHA configured in this build (no site key), or not the web:
  /// plain `signInAnonymously()`, as before P1.3.
  plain,

  /// Go to the human-check page; it comes back with a token.
  goToCaptcha,

  /// Back from the human-check page: sign in with this token.
  withToken,
}

/// Decides the step. A site key enables the check, on the web only: the app is
/// distributed as a PWA (phase 1), and a native build has no captcha page —
/// with CAPTCHA on, its sign-in is refused (accepted: no native distribution).
AnonSignInStep anonSignInStep({
  required String siteKey,
  required bool isWeb,
  required String? token,
}) {
  if (siteKey.isEmpty || !isWeb) return AnonSignInStep.plain;
  if (token == null || token.isEmpty) return AnonSignInStep.goToCaptcha;
  return AnonSignInStep.withToken;
}

/// The human-check page's URL for the app currently at [current]. It carries
/// the site key and the app's own query (e.g. a pairing `?code=`), minus any
/// spent token, so the device comes back to exactly where it was.
Uri captchaPageUri(Uri current, String siteKey) {
  final back = Map<String, String>.of(current.queryParameters)
    ..remove(kCaptchaTokenParam);
  return Uri(
    path: kCaptchaPagePath,
    queryParameters: {
      'sitekey': siteKey,
      if (back.isNotEmpty) 'return': Uri(queryParameters: back).query,
    },
  );
}

/// [current] without the token parameter: what the URL bar should show once
/// the token is spent (single-use — a reload must never resend it).
Uri withoutCaptchaToken(Uri current) {
  final rest = Map<String, String>.of(current.queryParameters)
    ..remove(kCaptchaTokenParam);
  // Uri.replace(queryParameters: null) would KEEP the old query: rebuild.
  return Uri(
    scheme: current.scheme,
    userInfo: current.userInfo,
    host: current.host,
    port: current.hasPort ? current.port : null,
    path: current.path,
    queryParameters: rest.isEmpty ? null : rest,
    fragment: current.hasFragment ? current.fragment : null,
  );
}

/// True when Supabase Auth refused the sign-in because of the CAPTCHA: a
/// missing, expired (300 s) or already used token. GoTrue answers
/// `captcha_failed` (HTTP 400); older servers only say it in the message.
bool isCaptchaFailure({String? code, required String message}) =>
    code == 'captcha_failed' || message.toLowerCase().contains('captcha');
