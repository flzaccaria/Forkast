// Cloudflare Worker that injects Cross-Origin Isolation + security headers.
//
// Cross-Origin Isolation (COOP/COEP/CORP) is required for SharedArrayBuffer,
// which PowerSync's SQLite WASM needs. We use "credentialless" (not
// "require-corp") so cross-origin resources like CanvasKit (gstatic) still load.
//
// Security headers (P2.2) are added on document (HTML) responses only; the
// critical asset path (.worker.js / .wasm) is left untouched apart from the
// isolation + cache headers it already needs.

const CRITICAL_ASSET_RE = /\.(worker\.js|wasm)$/;

// Content-Security-Policy tuned for Flutter Web (CanvasKit renderer) + Supabase
// + PowerSync. Report-only or enforced per instance, by the Worker variable
// CSP_ENFORCE (see cspHeaderName): "true" sends `Content-Security-Policy`,
// anything else (unset included) `Content-Security-Policy-Report-Only`.
// deploy-instance.yml passes it from the GitHub variable of the same name, so
// staging can enforce first and production follow once staging's smoke set is
// green (BT-363). Rolling back is unsetting the variable and redeploying.
//
// Notes on the directives:
//  - 'wasm-unsafe-eval' + gstatic: CanvasKit loads canvaskit.js (script) and
//    canvaskit.wasm (fetch) from https://www.gstatic.com and compiles WASM.
//  - 'unsafe-inline' style: Flutter injects inline <style> for its glass pane.
//  - blob:/worker-src: PowerSync spins up web workers, some from blob: URLs.
//  - connect-src: Supabase REST/Realtime (https + wss) and the PowerSync
//    streaming endpoint (journeyapps.com). Wildcards keep this deploy-agnostic.
//  - fonts.gstatic.com (connect-src + font-src): Flutter web fetches Roboto and
//    its fallback fonts (glyphs the bundled fonts lack) from there with fetch().
//    It was BT-07's one documented report-only violation; enforced without it,
//    a missing glyph would render as tofu instead of falling back.
const CSP = [
  "default-src 'self'",
  "base-uri 'self'",
  "object-src 'none'",
  "frame-ancestors 'none'",
  "form-action 'self'",
  "script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self' data: https://fonts.gstatic.com",
  "worker-src 'self' blob:",
  "child-src 'self' blob:",
  "connect-src 'self' https://www.gstatic.com https://fonts.gstatic.com " +
    "https://*.supabase.co wss://*.supabase.co " +
    "https://*.journeyapps.com wss://*.journeyapps.com",
  "manifest-src 'self'",
].join('; ');

// The human-check page (web/captcha.html, P1.3). Cloudflare Turnstile renders
// in a cross-origin iframe, which COEP blocks unless the iframe's own response
// carries COEP — Turnstile's doesn't. So this ONE document is served without
// COOP/COEP/CORP (it needs no SharedArrayBuffer: no Flutter, no PowerSync) and
// with its own CSP. Both spellings: the asset server may redirect
// /captcha.html → /captcha (html_handling "auto-trailing-slash").
const CAPTCHA_PAGE_RE = /^\/captcha(\.html)?$/;
const TURNSTILE_ORIGIN = 'https://challenges.cloudflare.com';
const CAPTCHA_CSP = [
  "default-src 'self'",
  "base-uri 'none'",
  "object-src 'none'",
  "frame-ancestors 'none'",
  "form-action 'none'",
  `script-src 'self' ${TURNSTILE_ORIGIN}`,
  `frame-src ${TURNSTILE_ORIGIN}`,
  `connect-src 'self' ${TURNSTILE_ORIGIN}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data:",
].join('; ');

const PERMISSIONS_POLICY = [
  'accelerometer=()',
  'camera=()',
  'geolocation=()',
  'gyroscope=()',
  'magnetometer=()',
  'microphone=()',
  'payment=()',
  'usb=()',
].join(', ');

// Header name for the CSP, from the Worker variable CSP_ENFORCE. Strict on
// purpose: only the exact string "true" enforces, so a typo stays report-only
// (the safe direction: nothing gets blocked by mistake).
export function cspHeaderName(env) {
  return env && env.CSP_ENFORCE === 'true'
    ? 'Content-Security-Policy'
    : 'Content-Security-Policy-Report-Only';
}

export default {
  async fetch(request, env) {
    let req = request;

    const url = new URL(request.url);
    const isCriticalAsset = CRITICAL_ASSET_RE.test(url.pathname);
    const isCaptchaPage = CAPTCHA_PAGE_RE.test(url.pathname);

    // Strip conditional headers for .worker.js and .wasm so the asset
    // server always returns a full 200 with headers, never a 304.
    if (isCriticalAsset) {
      const headers = new Headers(request.headers);
      headers.delete('If-None-Match');
      headers.delete('If-Modified-Since');
      req = new Request(request, { headers });
    }

    const response = await env.ASSETS.fetch(req);
    const newResponse = new Response(response.body, response);

    // Cross-origin isolation (unchanged — required by PowerSync WASM), on
    // everything except the human-check page (see CAPTCHA_PAGE_RE).
    if (!isCaptchaPage) {
      newResponse.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
      newResponse.headers.set('Cross-Origin-Embedder-Policy', 'credentialless');
      newResponse.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    }

    // Safe on every response: stop MIME sniffing of scripts/wasm/json.
    newResponse.headers.set('X-Content-Type-Options', 'nosniff');

    if (isCriticalAsset) {
      newResponse.headers.set('Cache-Control', 'no-cache');
    }

    // Document-only security headers. Detect an HTML navigation by content
    // type so we never attach CSP to assets/JSON/wasm.
    const contentType = newResponse.headers.get('content-type') || '';
    if (contentType.includes('text/html')) {
      // Report-only or enforced per instance (CSP_ENFORCE). The human-check
      // page gets its own policy, under the same switch.
      newResponse.headers.set(
        cspHeaderName(env),
        isCaptchaPage ? CAPTCHA_CSP : CSP,
      );
      if (isCaptchaPage) {
        // A token page: never cache it in a shared cache, never index it.
        newResponse.headers.set('Cache-Control', 'no-store');
      }
      newResponse.headers.set(
        'Strict-Transport-Security',
        'max-age=63072000; includeSubDomains; preload',
      );
      newResponse.headers.set(
        'Referrer-Policy',
        'strict-origin-when-cross-origin',
      );
      newResponse.headers.set('Permissions-Policy', PERMISSIONS_POLICY);
      // Anti-framing that works whatever CSP_ENFORCE says: `frame-ancestors
      // 'none'` lives in the CSP, which blocks nothing while report-only.
      // Redundant (harmless) where the CSP is enforced.
      newResponse.headers.set('X-Frame-Options', 'DENY');
    }

    return newResponse;
  },
};
