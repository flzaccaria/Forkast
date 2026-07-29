import { test, expect } from '@playwright/test';
import { APP_URL } from './fixtures/forkast';

/**
 * Freshness gate — file separato di proposito.
 *
 * Non usa il browser: interroga il Worker con una richiesta HTTP diretta. Sta
 * fuori da smoke.spec.ts perché quel file è in `mode: 'serial'`, dove il primo
 * FAIL salta tutto il resto: un caso che non dipende dalla sessione non deve
 * poter essere silenziato da una regressione applicativa a monte.
 */
test.describe('Freshness gate (indipendente dal browser)', () => {
  test('SM-1bis + BT-06 — security header sul documento, bypassando la cache', async ({
    request,
  }) => {
    const res = await request.get(`${APP_URL}?nocache=${Date.now()}`);
    expect(res.status()).toBe(200);
    const h = res.headers();

    expect(h['cross-origin-opener-policy']).toBe('same-origin');
    expect(h['cross-origin-embedder-policy']).toBe('credentialless');

    // BT-06 — header di sicurezza P2.2 del Worker.
    expect(h['x-content-type-options']).toBe('nosniff');
    expect(h['strict-transport-security']).toBeTruthy();
    expect(h['referrer-policy']).toBe('strict-origin-when-cross-origin');
    expect(h['permissions-policy']).toBeTruthy();

    // La CSP è in Report-Only per scelta finché non è tarata (CLAUDE.md, P2.2).
    // Il test accetta entrambe le forme, così il giorno in cui si gira l'header
    // a enforce non serve toccare questo file: cambia il nome, non il contratto.
    const csp =
      h['content-security-policy'] ?? h['content-security-policy-report-only'];
    expect(csp, 'nessuna CSP sul documento').toBeTruthy();
    expect(csp, "frame-ancestors 'none' deve stare nella CSP").toContain(
      "frame-ancestors 'none'",
    );
  });
});
