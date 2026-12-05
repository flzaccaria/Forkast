// Unit tests for scripts/powersync_keepalive.mjs — no network, no secrets.
// Run: node --test scripts/powersync_keepalive.test.mjs
// (Also the first job of .github/workflows/powersync-keepalive.yml.)

import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import {
  CLIENT_ID,
  DEFAULT_HOLD_MS,
  KeepAliveError,
  USER_AGENT,
  createCheckpointWatcher,
  describeFailure,
  ndjson,
  readConfig,
  redact,
  run,
  syncAndHold,
} from './powersync_keepalive.mjs';

const ENV = {
  SUPABASE_URL: 'https://proj.supabase.co/',
  SUPABASE_ANON_KEY: 'sb_publishable_abcDEF123',
  POWERSYNC_URL: 'https://inst.powersync.journeyapps.com',
  KEEPALIVE_EMAIL: 'keepalive@forkast.invalid',
  KEEPALIVE_PASSWORD: 'correct-horse-battery-staple',
};
/** The same, without the hold: the old behaviour, for tests that don't exercise it. */
const FAST_ENV = { ...ENV, KEEPALIVE_HOLD_MS: '0' };
const TOKEN = 'eyJhbGciOiJFUzI1NiJ9.eyJzdWIiOiJ4In0.c2lnbmF0dXJl';
const USER_ID = '7f1c2d3e-4a5b-4c6d-8e9f-0a1b2c3d4e5f';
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
function fakeServer({ token, sync, logout } = {}) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url);
    calls.push({ url: u, init });
    if (u.pathname === '/auth/v1/token') {
      return token ? token(init) : Response.json({ access_token: TOKEN, user: { id: USER_ID } });
    }
    if (u.pathname === '/sync/stream') {
      return sync ? sync(init) : streamResponse(EMPTY_CHECKPOINT, { hang: true, signal: init.signal });
    }
    if (u.pathname === '/auth/v1/logout') {
      return logout ? logout(init) : new Response(null, { status: 204 });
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
  it('normalizes the URLs and defaults the timeout and the hold', () => {
    const cfg = readConfig(ENV);
    assert.equal(cfg.supabaseUrl, 'https://proj.supabase.co');
    assert.equal(cfg.powersyncUrl, 'https://inst.powersync.journeyapps.com');
    assert.equal(cfg.timeoutMs, 60_000);
    assert.equal(cfg.holdMs, DEFAULT_HOLD_MS);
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

  it('names the missing variables without printing any value', () => {
    assert.throws(
      () => readConfig({ ...ENV, KEEPALIVE_PASSWORD: '', POWERSYNC_URL: '  ' }),
      (e) =>
        e instanceof KeepAliveError &&
        e.stage === 'config' &&
        /KEEPALIVE_PASSWORD/.test(e.message) &&
        /POWERSYNC_URL/.test(e.message) &&
        !/proj\.supabase|keepalive@/.test(e.message),
    );
  });

  it('refuses a non-https endpoint', () => {
    assert.throws(() => readConfig({ ...ENV, SUPABASE_URL: 'http://proj.supabase.co' }), /must be an https URL/);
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

  it('makes exactly three requests — sign in, sync stream, sign out — and nothing else', async () => {
    const { fetchImpl, calls } = fakeServer();
    const logs = [];
    const { failures, result } = await run({ env: FAST_ENV, fetchImpl, log: (m) => logs.push(m) });
    assert.deepEqual(failures, []);
    assert.equal(result.lines, 2);
    // Read-only by construction: no PostgREST table, no /rpc (never
    // bootstrap_household or redeem_pairing_code), no upload endpoint.
    assert.deepEqual(
      calls.map((c) => `${c.init.method} ${c.url.pathname}${c.url.search}`),
      ['POST /auth/v1/token?grant_type=password', 'POST /sync/stream', 'POST /auth/v1/logout?scope=local'],
    );
    assert.deepEqual(JSON.parse(calls[0].init.body), { email: ENV.KEEPALIVE_EMAIL, password: ENV.KEEPALIVE_PASSWORD });
    assert.equal(calls[2].init.headers.authorization, `Bearer ${TOKEN}`);
    const out = logs.join('\n');
    assert.doesNotMatch(out, /eyJ|correct-horse|keepalive@|7f1c2d3e-4a5b/);
    assert.match(out, /user 7f1c2d3e…/);
  });

  it('still signs out when the sync fails, and reports the sync failure first', async () => {
    const { fetchImpl, calls } = fakeServer({ sync: () => new Response('boom', { status: 503 }) });
    const { failures } = await run({ env: FAST_ENV, fetchImpl, log: quiet });
    assert.equal(failures.length, 1);
    assert.equal(failures[0].stage, 'connect');
    assert.equal(calls.at(-1).url.pathname, '/auth/v1/logout');
  });

  it('reports a sign-out failure even after a successful sync', async () => {
    const { fetchImpl } = fakeServer({ logout: () => new Response('{"msg":"nope"}', { status: 500 }) });
    const { failures } = await run({ env: FAST_ENV, fetchImpl, log: quiet });
    assert.deepEqual(failures.map((f) => f.stage), ['signout']);
  });

  it('stops after a refused sign-in: no sync, no sign-out, an actionable hint, no secrets', async () => {
    for (const [code, hint] of [
      ['invalid_credentials', /POWERSYNC_KEEPALIVE_EMAIL/],
      ['email_provider_disabled', /Email provider is off/],
      ['captcha_failed', /CAPTCHA is on \(P1\.3\)/],
    ]) {
      const { fetchImpl, calls } = fakeServer({
        token: () => Response.json({ code: 400, error_code: code, msg: `no ${ENV.KEEPALIVE_EMAIL}` }, { status: 400 }),
      });
      const { failures } = await run({ env: FAST_ENV, fetchImpl, log: quiet });
      assert.equal(calls.length, 1, code);
      assert.equal(failures[0].stage, 'auth');
      assert.match(failures[0].message, hint);
      assert.doesNotMatch(describeFailure(failures[0]), /keepalive@forkast/);
    }
  });

  it('turns a missing secret into a config failure without any request', async () => {
    const { fetchImpl, calls } = fakeServer();
    const { failures } = await run({ env: { ...FAST_ENV, KEEPALIVE_EMAIL: '' }, fetchImpl, log: quiet });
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
