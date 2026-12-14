// Browser navigation for the human check (P1.3): leave for the captcha page,
// and tidy the URL bar once the token is spent. Conditional import, like
// `clear_url_query.dart`: on native both are no-ops (no captcha page there,
// see `anonSignInStep`).
export 'web_location_stub.dart'
    if (dart.library.io) 'web_location_native.dart'
    if (dart.library.js_interop) 'web_location_web.dart';
