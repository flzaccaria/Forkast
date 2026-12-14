// Unit tests for scripts/powersync_keepalive.mjs — no network, no secrets.
// Run: node --test scripts/powersync_keepalive.test.mjs
// (Also the first job of .github/workflows/powersync-keepalive.yml.)

import assert from 'node:assert/strict';
import { generateKeyPairSync, verify } from 'node:crypto';
import { describe, it } from 'node:test';

import {
  CLIENT_ID,
  DEFAULT_HOLD_MS,
  KEEPALIVE_SUBJECT,
  KeepAliveError,
  TOKEN_LIFETIME_S,
  USER_AGENT,
  createCheckpointWatcher,
  describeFailure,
  mintToken,
  ndjson,
  readConfig,
  redact,
  run,
  syncAndHold,
} from './powersync_keepalive.mjs';

// A throwaway key pair, made per test run: nothing real is ever in this file.
const { privateKey: TEST_PRIVATE, publicKey: TEST_PUBLIC } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const PRIVATE_JWK = { ...TEST_PRIVATE.export({ format: 'jwk' }), kid: 'forkast-keepalive-test' };
const ENV = {
  POWERSYNC_URL: 'https://inst.powersync.journeyapps.com/',
  KEEPALIVE_PRIVATE_JWK: JSON.stringify(PRIVATE_JWK),
};
/** The same, without the hold: the old behaviour, for tests that don't exercise it. */
const FAST_ENV = { ...ENV, KEEPALIVE_HOLD_MS: '0' };
const TOKEN = 'eyJhbGciOiJFUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJl';
const HOUSEHOLD = '10000000-0000-0000-0000-000000000001';

const enc = new TextEncoder();

/** A Response whose body streams the given NDJSON lines, then optionally hangs until aborted. */
function streamResponse(lines, { hang = false, signal, contentType = 'application/x-ndjson' } = {}) {
  const body = new ReadableStream({
    start(controller) {
      for (const line of lines) controller.enqueue(enc.encode(`${JSON.stringify(line)}\n`));
      if (!hang) {
        controller.close();
        return;
      }
      signal?.addEventListener('abort', () => controller.error(new DOMException('aborted', 'AbortError')));
    },
  });
  return new Response(body, { status: 200, headers: { 'content-type': contentType } });
}

/** A Response that sends each line after its delay (ms from the start), then hangs until aborted. */
function timedResponse(steps, signal) {
  const timers = [];
  const body = new ReadableStream({
    start(controller) {
      for (const { after, line } of steps) {
        timers.push(setTimeout(() => controller.enqueue(enc.encode(`${JSON.stringify(line)}\n`)), after));
      }
      signal?.addEventListener('abort', () => {
        timers.forEach(clearTimeout);
        controller.error(new DOMException('aborted', 'AbortError'));
      });
    },
  });
  return new Response(body, { status: 200, headers: { 'content-type': 'application/x-ndjson' } });
}

const EMPTY_CHECKPOINT = [
  { checkpoint: { last_op_id: '42', write_checkpoint: null, buckets: [] } },
  { checkpoint_complete: { last_op_id: '42' } },
];

/** Fake fetch routing by path; records every call. */
function fakeServer({ sync } = {}) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url);
    calls.push({ url: u, init });
    if (u.pathname === '/sync/stream') {
      return sync ? sync(init) : streamResponse(EMPTY_CHECKPOINT, { hang: true, signal: init.signal });
    }
    throw new Error(`unexpected request to ${u.pathname}`);
  };
  return { fetchImpl, calls };
}

async function collect(gen) {
  const out = [];
  for await (const x of gen) out.push(x);
  return out;
}

async function* chunks(...parts) {
  for (const p of parts) yield typeof p === 'string' ? enc.encode(p) : p;
}

describe('readConfig', () => {
  it('normalizes the URL and defaults the timeout, the hold and the audience', () => {
    const cfg = readConfig(ENV);
    assert.equal(cfg.powersyncUrl, 'https://inst.powersync.journeyapps.com');
    assert.equal(cfg.timeoutMs, 60_000);
    assert.equal(cfg.holdMs, DEFAULT_HOLD_MS);
    // The instance URL: PowerSync Cloud refuses `authenticated` on an inline key (PSYNC_S2105).
    assert.equal(cfg.audience, 'https://inst.powersync.journeyapps.com');
    assert.equal(cfg.kid, 'forkast-keepalive-test');
    assert.equal(readConfig({ ...ENV, KEEPALIVE_AUDIENCE: ' https://inst ' }).audience, 'https://inst');
  });

  it('holds longer than PowerSync\'s 5-minute metric export interval', () => {
    // powersync_concurrent_connections is exported every 5 minutes: a
    // connection shorter than that is reported as 0 (see the script header).
    assert.ok(DEFAULT_HOLD_MS > 5 * 60_000, `${DEFAULT_HOLD_MS} ms`);
  });

  it('accepts KEEPALIVE_HOLD_MS >= 0 and refuses anything else', () => {
    assert.equal(readConfig(FAST_ENV).holdMs, 0);
    assert.equal(readConfig({ ...ENV, KEEPALIVE_HOLD_MS: '' }).holdMs, DEFAULT_HOLD_MS);
    for (const bad of ['-1', 'soon', 'Infinity']) {
      assert.throws(() => readConfig({ ...ENV, KEEPALIVE_HOLD_MS: bad }), (e) => e.stage === 'config' && /KEEPALIVE_HOLD_MS/.test(e.message));
    }
  });

  it('refuses a hold that would outlive the token', () => {
    assert.throws(
      () => readConfig({ ...ENV, KEEPALIVE_HOLD_MS: String(TOKEN_LIFETIME_S * 1000) }),
      (e) => e.stage === 'config' && /token lifetime/.test(e.message),
    );
  });

  it('names the missing variables without printing any value', () => {
    assert.throws(
      () => readConfig({ ...ENV, KEEPALIVE_PRIVATE_JWK: '', POWERSYNC_URL: '  ' }),
      (e) =>
        e instanceof KeepAliveError &&
        e.stage === 'config' &&
        /KEEPALIVE_PRIVATE_JWK/.test(e.message) &&
        /POWERSYNC_URL/.test(e.message),
    );
  });

  it('refuses a non-https endpoint', () => {
    assert.throws(() => readConfig({ ...ENV, POWERSYNC_URL: 'http://inst.powersync.journeyapps.com' }), /must be an https URL/);
  });

  it('refuses a key that is not an EC P-256 private JWK with a kid, without echoing it', () => {
    const { d, ...publicOnly } = PRIVATE_JWK;
    const { kid, ...noKid } = PRIVATE_JWK;
    const rsa = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ format: 'jwk' });
    for (const [raw, why] of [
      ['not json', /not JSON/],
      [JSON.stringify(publicOnly), /PRIVATE key/],
      [JSON.stringify({ ...rsa, kid: 'k' }), /EC P-256/],
      [JSON.stringify(noKid), /no kid/],
      [JSON.stringify({ ...PRIVATE_JWK, x: 'AAAA' }), /not a valid EC private key/],
    ]) {
      assert.throws(
        () => readConfig({ ...ENV, KEEPALIVE_PRIVATE_JWK: raw }),
        (e) => e.stage === 'config' && why.test(e.message) && !e.message.includes(PRIVATE_JWK.d),
      );
    }
  });
});

describe('mintToken', () => {
  it('signs an ES256 token PowerSync can verify: kid, sub, aud, iat/exp', () => {
    const cfg = readConfig(ENV);
    const now = Date.UTC(2026, 11, 14, 4, 17);
    const token = mintToken(cfg, { now });
    const [h, p, sig] = token.split('.');
    const header = JSON.parse(Buffer.from(h, 'base64url'));
    const payload = JSON.parse(Buffer.from(p, 'base64url'));
    assert.deepEqual(header, { alg: 'ES256', typ: 'JWT', kid: 'forkast-keepalive-test' });
    assert.equal(payload.sub, KEEPALIVE_SUBJECT);
    assert.equal(payload.aud, 'https://inst.powersync.journeyapps.com');
    assert.equal(payload.iat, now / 1000);
    assert.equal(payload.exp - payload.iat, TOKEN_LIFETIME_S);
    // PowerSync: iat and exp at most 24 h apart, and it advises <= 60 minutes.
    assert.ok(TOKEN_LIFETIME_S <= 60 * 60);
    assert.ok(
      verify('sha256', Buffer.from(`${h}.${p}`), { key: TEST_PUBLIC, dsaEncoding: 'ieee-p1363' }, Buffer.from(sig, 'base64url')),
      'the signature verifies with the public key',
    );
  });

  it('uses a subject that can never be a device id (membership.device_id is a UUID)', () => {
    assert.doesNotMatch(KEEPALIVE_SUBJECT, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i);
  });
});

describe('redact', () => {
  it('masks JWTs, Supabase keys and explicit secrets, and caps the length', () => {
    const out = redact(`token ${TOKEN} key sb_secret_XYZ123 pw hunter2-long`, { secrets: ['hunter2-long'] });
    assert.doesNotMatch(out, /eyJ|sb_secret_XYZ|hunter2/);
    assert.match(out, /<redacted-jwt>/);
    assert.equal(redact('x'.repeat(500)).length, 301);
  });
});

describe('ndjson', () => {
  it('reassembles lines split across chunks, including a multi-byte character', async () => {
    const bytes = enc.encode('{"a":"æø"}\n');
    const lines = await collect(ndjson(chunks('{"checkpoint":', '{"buckets":[]}}\n', bytes.slice(0, 7), bytes.slice(7), '{"b":1}')));
    assert.deepEqual(lines, [{ checkpoint: { buckets: [] } }, { a: 'æø' }, { b: 1 }]);
  });

  it('skips blank lines and CRLF', async () => {
    assert.deepEqual(await collect(ndjson(chunks('\r\n{"x":1}\r\n\n'))), [{ x: 1 }]);
  });

  it('fails as a protocol error on a non-JSON line', async () => {
    await assert.rejects(collect(ndjson(chunks('not json\n'))), (e) => e.stage === 'protocol');
  });
});

describe('createCheckpointWatcher', () => {
  it('completes on an empty checkpoint, ignoring keepalives and unknown lines', () => {
    const w = createCheckpointWatcher();
    w.onLine({ token_expires_in: 3600 });
    w.onLine({ checkpoint: { last_op_id: '7', buckets: [] } });
    w.onLine({ some_future_line: {} });
    w.onLine({ checkpoint_complete: { last_op_id: '7' } });
    assert.equal(w.state.done, true);
    assert.equal(w.state.lastOpId, '7');
    assert.equal(w.state.keepalives, 1);
    assert.equal(w.state.ignored, 1);
    assert.deepEqual(w.state.streams, []); // legacy Sync Rules: no stream list
  });

  it('records the default Sync Streams of an empty checkpoint', () => {
    const w = createCheckpointWatcher();
    w.onLine({
      checkpoint: {
        last_op_id: '7',
        buckets: [],
        streams: [
          { name: 'by_household', is_default: true, errors: [] },
          { name: 'by_household_bulk', is_default: true, errors: [] },
        ],
      },
    });
    assert.deepEqual(w.state.streams, ['by_household', 'by_household_bulk']);
  });

  it('fails when a Sync Stream reports an error for this identity', () => {
    const w = createCheckpointWatcher();
    assert.throws(
      () =>
        w.onLine({
          checkpoint: {
            last_op_id: '7',
            buckets: [],
            streams: [
              { name: 'by_household', is_default: true, errors: [{ subscription: 'default', message: `bad ${TOKEN}` }] },
              { name: 'by_household_bulk', is_default: true, errors: [] },
            ],
          },
        }),
      (e) => e.stage === 'streams' && /1 Sync Stream\(s\)/.test(e.message) && /by_household: bad/.test(e.message) && !/eyJ/.test(e.message),
    );
  });

  it('fails loudly when the identity is offered a bucket — naming the rule, not the household', () => {
    const w = createCheckpointWatcher();
    assert.throws(
      () =>
        w.onLine({
          checkpoint: {
            last_op_id: '9',
            buckets: [
              { bucket: `by_household["${HOUSEHOLD}"]`, checksum: 1, count: 12, priority: 1 },
              { bucket: `by_household_bulk["${HOUSEHOLD}"]`, checksum: 2, count: 300, priority: 3 },
            ],
          },
        }),
      (e) =>
        e.stage === 'payload' &&
        /2 bucket\(s\) \(by_household, by_household_bulk\)/.test(e.message) &&
        !e.message.includes(HOUSEHOLD),
    );
  });

  it('fails loudly on any data line or bucket added mid-stream', () => {
    const w = createCheckpointWatcher();
    w.onLine({ checkpoint: { last_op_id: '1', buckets: [] } });
    assert.throws(() => w.onLine({ data: { bucket: 'global[]', data: [{}] } }), (e) => e.stage === 'payload');
    assert.throws(
      () => w.onLine({ checkpoint_diff: { last_op_id: '2', updated_buckets: [{ bucket: 'x[]' }], removed_buckets: [] } }),
      (e) => e.stage === 'payload',
    );
  });

  it('rejects protocol violations and an expired token', () => {
    assert.throws(() => createCheckpointWatcher().onLine({ checkpoint_complete: { last_op_id: '1' } }), (e) => e.stage === 'protocol');
    assert.throws(() => createCheckpointWatcher().onLine({ checkpoint: {} }), (e) => e.stage === 'protocol');
    assert.throws(() => createCheckpointWatcher().onLine([1]), (e) => e.stage === 'protocol');
    assert.throws(() => createCheckpointWatcher().onLine({ token_expires_in: 0 }), (e) => e.stage === 'auth');
  });
});

describe('syncAndHold', () => {
  const cfg = readConfig(FAST_ENV);

  it('connects like an SDK client and, with no hold, stops at the first checkpoint', async () => {
    const { fetchImpl, calls } = fakeServer();
    const r = await syncAndHold(cfg, TOKEN, fetchImpl);
    assert.equal(r.lines, 2);
    assert.equal(r.lastOpId, '42');

    const { url, init } = calls[0];
    assert.equal(url.href, 'https://inst.powersync.journeyapps.com/sync/stream');
    assert.equal(init.method, 'POST');
    assert.equal(init.headers.authorization, `Token ${TOKEN}`);
    assert.equal(init.headers.accept, 'application/x-ndjson');
    assert.equal(init.headers['x-user-agent'], USER_AGENT);
    assert.deepEqual(JSON.parse(init.body), {
      buckets: [],
      include_checksum: true,
      raw_data: true,
      client_id: CLIENT_ID,
      streams: { include_defaults: true, subscriptions: [] },
    });
    // The disconnect: the stream was left open by the server and must be closed by us.
    assert.equal(init.signal.aborted, true);
  });

  it('maps a 401 to an auth failure without echoing the token', async () => {
    const { fetchImpl } = fakeServer({
      sync: () => new Response(`PSYNC_S2101 bad token ${TOKEN}`, { status: 401 }),
    });
    await assert.rejects(syncAndHold(cfg, TOKEN, fetchImpl), (e) => {
      assert.equal(e.stage, 'auth');
      assert.match(e.message, /HTTP 401 PSYNC_S2101/);
      assert.doesNotMatch(e.message, /eyJ/);
      return true;
    });
  });

  it('fails when the stream closes before the checkpoint completes', async () => {
    const { fetchImpl } = fakeServer({ sync: () => streamResponse([EMPTY_CHECKPOINT[0]]) });
    await assert.rejects(syncAndHold(cfg, TOKEN, fetchImpl), (e) => e.stage === 'protocol');
  });

  it('fails on a non-NDJSON answer (e.g. an HTML error page with 200)', async () => {
    const { fetchImpl } = fakeServer({
      sync: () => new Response('<html>', { status: 200, headers: { 'content-type': 'text/html' } }),
    });
    await assert.rejects(syncAndHold(cfg, TOKEN, fetchImpl), (e) => e.stage === 'protocol');
  });

  it('times out when no checkpoint ever completes, and disconnects', async () => {
    let signal;
    const { fetchImpl } = fakeServer({
      sync: (init) => {
        signal = init.signal;
        return streamResponse([EMPTY_CHECKPOINT[0]], { hang: true, signal: init.signal });
      },
    });
    await assert.rejects(syncAndHold({ ...cfg, timeoutMs: 50 }, TOKEN, fetchImpl), (e) => e.stage === 'timeout');
    assert.equal(signal.aborted, true);
  });

  it('keeps the connection open for the hold, then disconnects — and still counts as a success', async () => {
    let signal;
    let firstCalls = 0;
    const { fetchImpl } = fakeServer({
      sync: (init) => {
        signal = init.signal;
        return timedResponse(
          [
            ...EMPTY_CHECKPOINT.map((line) => ({ after: 0, line })),
            { after: 40, line: { token_expires_in: 3500 } },
          ],
          init.signal,
        );
      },
    });
    const r = await syncAndHold({ ...cfg, holdMs: 150 }, TOKEN, fetchImpl, {
      onFirstCheckpoint: (first) => {
        firstCalls++;
        assert.equal(signal.aborted, false); // still connected when the first checkpoint is reported
        assert.equal(first.lines, 2);
      },
    });
    assert.equal(firstCalls, 1);
    assert.ok(r.heldMs >= 150, `held ${r.heldMs} ms`);
    assert.ok(r.firstCheckpointMs < 150);
    assert.equal(r.keepalives, 1); // lines during the hold are read and checked
    assert.equal(signal.aborted, true);
  });

  it('does not let the first-checkpoint timeout cut the hold short', async () => {
    const { fetchImpl } = fakeServer({
      sync: (init) => timedResponse(EMPTY_CHECKPOINT.map((line) => ({ after: 0, line })), init.signal),
    });
    const r = await syncAndHold({ ...cfg, timeoutMs: 30, holdMs: 120 }, TOKEN, fetchImpl);
    assert.ok(r.heldMs >= 120, `held ${r.heldMs} ms`);
  });

  it('fails when the server closes the stream before the hold is over', async () => {
    const { fetchImpl } = fakeServer({ sync: () => streamResponse(EMPTY_CHECKPOINT) });
    await assert.rejects(
      syncAndHold({ ...cfg, holdMs: 5_000 }, TOKEN, fetchImpl),
      (e) => e.stage === 'stream' && /before the 5 s hold/.test(e.message),
    );
  });

  it('fails if a bucket is offered during the hold', async () => {
    const { fetchImpl } = fakeServer({
      sync: (init) =>
        timedResponse(
          [
            ...EMPTY_CHECKPOINT.map((line) => ({ after: 0, line })),
            {
              after: 30,
              line: { checkpoint_diff: { last_op_id: '43', updated_buckets: [{ bucket: 'global[]', count: 1 }], removed_buckets: [] } },
            },
          ],
          init.signal,
        ),
    });
    await assert.rejects(syncAndHold({ ...cfg, holdMs: 5_000 }, TOKEN, fetchImpl), (e) => e.stage === 'payload');
  });

  it('fails with a payload error as soon as a bucket is offered', async () => {
    const { fetchImpl } = fakeServer({
      sync: (init) =>
        streamResponse([{ checkpoint: { last_op_id: '5', buckets: [{ bucket: `by_household["${HOUSEHOLD}"]`, count: 3 }] } }], {
          hang: true,
          signal: init.signal,
        }),
    });
    await assert.rejects(syncAndHold(cfg, TOKEN, fetchImpl), (e) => e.stage === 'payload');
  });
});

describe('run', () => {
  const quiet = () => {};

  it('makes exactly ONE request — the sync stream, with its own token — and nothing else', async () => {
    const { fetchImpl, calls } = fakeServer();
    const logs = [];
    const { failures, result } = await run({ env: FAST_ENV, fetchImpl, log: (m) => logs.push(m) });
    assert.deepEqual(failures, []);
    assert.equal(result.lines, 2);
    // Read-only by construction: no Supabase at all (no sign-in, so the
    // CAPTCHA of P1.3 cannot affect it), no PostgREST table, no /rpc (never
    // bootstrap_household or redeem_pairing_code), no upload endpoint.
    assert.deepEqual(
      calls.map((c) => `${c.init.method} ${c.url.host}${c.url.pathname}`),
      ['POST inst.powersync.journeyapps.com/sync/stream'],
    );
    const token = calls[0].init.headers.authorization.replace(/^Token /, '');
    assert.equal(JSON.parse(Buffer.from(token.split('.')[1], 'base64url')).sub, KEEPALIVE_SUBJECT);
    const out = logs.join('\n');
    assert.doesNotMatch(out, /eyJ/);
    assert.ok(!out.includes(PRIVATE_JWK.d));
    assert.match(out, /kid forkast-keepalive-test/);
  });

  it('reports a sync failure', async () => {
    const { fetchImpl } = fakeServer({ sync: () => new Response('boom', { status: 503 }) });
    const { failures } = await run({ env: FAST_ENV, fetchImpl, log: quiet });
    assert.deepEqual(failures.map((f) => f.stage), ['connect']);
  });

  it('points at the PowerSync Client Auth setup when the token is refused', async () => {
    const { fetchImpl } = fakeServer({ sync: () => new Response('PSYNC_S2101 Could not find an appropriate key', { status: 401 }) });
    const { failures } = await run({ env: FAST_ENV, fetchImpl, log: quiet });
    assert.equal(failures[0].stage, 'auth');
    assert.match(failures[0].message, /Client Auth/);
  });

  it('turns a missing secret into a config failure without any request', async () => {
    const { fetchImpl, calls } = fakeServer();
    const { failures } = await run({ env: { ...FAST_ENV, KEEPALIVE_PRIVATE_JWK: '' }, fetchImpl, log: quiet });
    assert.equal(calls.length, 0);
    assert.equal(failures[0].stage, 'config');
  });
});

describe('describeFailure', () => {
  it('labels the stage, and redacts an unexpected error', () => {
    assert.equal(describeFailure(new KeepAliveError('timeout', 'slow')), '[timeout] slow');
    assert.match(describeFailure(new Error(`bug ${TOKEN}`)), /^\[unexpected\] .*<redacted-jwt>/);
  });
});
