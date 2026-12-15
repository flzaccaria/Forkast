// node --test worker/index.test.mjs — the Worker's header choices (CSP enforce switch,
// captcha page exemptions). Node 20 in CI treats worker/index.js as CommonJS
// (no package.json), so the module is copied to a temporary .mjs and imported.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const tmp = join(mkdtempSync(join(tmpdir(), 'worker-')), 'index.mjs');
writeFileSync(tmp, readFileSync(join(here, 'index.js'), 'utf8'));
const mod = await import(pathToFileURL(tmp).href);
const worker = mod.default;

function envWith(vars, contentType = 'text/html; charset=utf-8') {
  return {
    ...vars,
    ASSETS: {
      fetch: async () =>
        new Response('<html></html>', { headers: { 'content-type': contentType } }),
    },
  };
}

async function get(path, vars = {}, contentType) {
  return worker.fetch(new Request(`https://app.example${path}`), envWith(vars, contentType));
}

test('CSP is report-only when CSP_ENFORCE is unset, "false" or a typo', async () => {
  for (const vars of [{}, { CSP_ENFORCE: 'false' }, { CSP_ENFORCE: 'TRUE' }, { CSP_ENFORCE: '1' }]) {
    const r = await get('/', vars);
    assert.ok(r.headers.get('Content-Security-Policy-Report-Only'), JSON.stringify(vars));
    assert.equal(r.headers.get('Content-Security-Policy'), null, JSON.stringify(vars));
  }
});

test('CSP is enforced only with CSP_ENFORCE === "true"', async () => {
  const r = await get('/', { CSP_ENFORCE: 'true' });
  assert.equal(r.headers.get('Content-Security-Policy-Report-Only'), null);
  const csp = r.headers.get('Content-Security-Policy');
  assert.match(csp, /frame-ancestors 'none'/);
  assert.match(csp, /connect-src [^;]*https:\/\/fonts\.gstatic\.com/);
  assert.match(csp, /font-src [^;]*https:\/\/fonts\.gstatic\.com/);
  assert.equal(r.headers.get('Cross-Origin-Embedder-Policy'), 'credentialless');
});

test('captcha page: its own CSP under the same switch, no isolation headers', async () => {
  for (const path of ['/captcha.html', '/captcha']) {
    const r = await get(path, { CSP_ENFORCE: 'true' });
    const csp = r.headers.get('Content-Security-Policy');
    assert.match(csp, /frame-src https:\/\/challenges\.cloudflare\.com/);
    assert.match(csp, /script-src 'self' https:\/\/challenges\.cloudflare\.com/);
    assert.equal(r.headers.get('Cross-Origin-Embedder-Policy'), null);
    assert.equal(r.headers.get('Cache-Control'), 'no-store');
  }
});

test('no CSP on non-HTML responses', async () => {
  const r = await get('/main.dart.js', { CSP_ENFORCE: 'true' }, 'text/javascript');
  assert.equal(r.headers.get('Content-Security-Policy'), null);
  assert.equal(r.headers.get('Content-Security-Policy-Report-Only'), null);
  assert.equal(r.headers.get('X-Content-Type-Options'), 'nosniff');
});
