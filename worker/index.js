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
// + PowerSync. Shipped in REPORT-ONLY first (see the header name below): it
// surfaces violations in the browser console without blocking, so the policy
// can be tightened against a real deployment before enforcing.
//
// To ENFORCE: rename the response header from
//   'Content-Security-Policy-Report-Only'  ->  'Content-Security-Policy'
// after confirming the console shows no blocking violations (acceptance: app +
// sync work, no CSP errors). Consider narrowing the wildcard origins below to
// the exact Supabase project + PowerSync instance hosts at that point.
//
// Notes on the directives:
//  - 'wasm-unsafe-eval' + gstatic: CanvasKit loads canvaskit.js (script) and
//    canvaskit.wasm (fetch) from https://www.gstatic.com and compiles WASM.
//  - 'unsafe-inline' style: Flutter injects inline <style> for its glass pane.
//  - blob:/worker-src: PowerSync spins up web workers, some from blob: URLs.
//  - connect-src: Supabase REST/Realtime (https + wss) and the PowerSync
//    streaming endpoint (journeyapps.com). Wildcards keep this deploy-agnostic.
const CSP = [
  "default-src 'self'",
  "base-uri 'self'",
  "object-src 'none'",
  "frame-ancestors 'none'",
  "form-action 'self'",
  "script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self' data:",
  "worker-src 'self' blob:",
  "child-src 'self' blob:",
  "connect-src 'self' https://www.gstatic.com " +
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
      // Report-only first; flip the header name to enforce once verified.
      // The human-check page gets its own (also report-only) policy.
      newResponse.headers.set(
        'Content-Security-Policy-Report-Only',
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
      // Anti-framing ATTIVO: `frame-ancestors 'none'` vive nella CSP, che è
      // ancora Report-Only — cioè oggi non blocca nulla. Questo header sì,
      // è capito da ogni browser, e diventa ridondante (innocuo) il giorno
      // in cui la CSP passa a enforce.
      newResponse.headers.set('X-Frame-Options', 'DENY');
    }

    return newResponse;
  },
};
