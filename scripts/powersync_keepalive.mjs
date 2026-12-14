#!/usr/bin/env node
// PowerSync keep-alive client.
//
// The PowerSync Free plan deprovisions an instance after more than 7 days with
// no deploy and no client connection; bringing it back means a redeploy, which
// reprocesses everything and re-syncs every device. This script is a REAL
// PowerSync client that connects as a dedicated identity with no household,
// waits for the first checkpoint, KEEPS THE CONNECTION OPEN for a while, then
// leaves. Run once a week by .github/workflows/powersync-keepalive.yml.
// Why and how: CLAUDE.md, "PowerSync keep-alive"; operations:
// docs/powersync_keepalive.md.
//
// ⚠️ Why the connection is held (fixed 05/12/2026, after the instance was
// deprovisioned anyway while every run was green). The service reports its
// connection count to PowerSync Cloud as `powersync_concurrent_connections`,
// an up/down counter exported over OTLP every 5 MINUTES
// (powersync-service: packages/service-core/src/metrics/open-telemetry/util.ts).
// The value exported is the number of connections open AT that instant: a
// connection that opens and closes between two exports adds +1 and -1 and is
// reported as 0. The old run lasted under a second, so for PowerSync Cloud it
// never happened. Holding for DEFAULT_HOLD_MS (7 min) spans at least one
// export instant, with 2 minutes of margin. Don't shorten it to 5 minutes or
// less "to save CI time": the run would again be invisible.
//
// ⚠️ Auth: the job signs its OWN token (since 14/12/2026, P1.3). Turning on
// Supabase's CAPTCHA protection also guards password sign-in, so the old
// e-mail/password sign-in could no longer work, and no CI may hold
// `service_role` to bypass it. Instead the job holds an ES256 private key
// (secret POWERSYNC_KEEPALIVE_JWK); PowerSync knows the matching PUBLIC key,
// added next to "Use Supabase Auth" in its Client Auth settings. The token's
// `sub` is KEEPALIVE_SUBJECT, which is not a UUID and so can never equal a
// device id: no `membership` row can match it. Supabase is not contacted at all.
// Generate a key pair with scripts/powersync_keepalive_keygen.mjs.
//
// Read-only by construction. The whole conversation is ONE request:
//   POST {POWERSYNC_URL}/sync/stream   (download only)
// No Supabase, no PostgREST, no RPC (never bootstrap_household /
// redeem_pairing_code), no upload: the sync stream is the download half of the
// protocol, and this client has no local database to upload from. The unit
// tests pin that list.
//
// Expected payload: ZERO buckets. Every Sync Stream in powersync/sync-rules.yaml
// filters on `my_households` (`membership WHERE device_id = auth.user_id()`),
// so an identity with no membership gets none. Any bucket or data line is a
// bug (the identity joined a household, or the config grew a global stream):
// fail. A stream that reports an error for this identity fails too: the same
// error would reach the family's devices.
//
// Zero dependencies (Node >= 20: fetch, web streams, AbortSignal.timeout) — no
// npm install in a job whose only purpose is to keep something else alive.
// Secrets never reach the output: errors carry HTTP status + server message,
// passed through redact(); tokens are never logged.

import { createPrivateKey, randomUUID, sign } from 'node:crypto';
import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

/** Sent as `client_id` and in `x-user-agent`: how the run shows up in PowerSync logs. */
export const CLIENT_ID = 'forkast-keepalive';
export const USER_AGENT = 'forkast-keepalive/1';

const DEFAULT_TIMEOUT_MS = 60_000;
/** How long the connection stays open, counted from the moment the stream opens. See the header. */
export const DEFAULT_HOLD_MS = 7 * 60_000;

const REQUIRED_ENV = ['POWERSYNC_URL', 'KEEPALIVE_PRIVATE_JWK'];

/**
 * The token's `sub`. Deliberately NOT a UUID: `membership.device_id` is a
 * UUID, so the `my_households` filter of every Sync Stream can never match it.
 * Don't make it configurable.
 */
export const KEEPALIVE_SUBJECT = 'forkast-keepalive';

/**
 * The token's `aud` defaults to the PowerSync instance URL (POWERSYNC_URL),
 * which PowerSync Cloud accepts for custom JWTs ("The `aud` of the JWT must
 * match the PowerSync instance URL", docs.powersync.com/configuration/auth/custom).
 * NOT `authenticated`: with "Use Supabase Auth" on, that audience applies to
 * the Supabase keys only, and an inline key's token with it is refused with
 * PSYNC_S2105 (manual run of 14/12/2026). Overridable with KEEPALIVE_AUDIENCE.
 */
/** Token lifetime: the first-checkpoint timeout + the hold + margin, well under PowerSync's 60-minute advice. */
export const TOKEN_LIFETIME_S = 15 * 60;

/** A failure with the stage it happened in: config, auth, connect, stream, protocol, payload, streams, timeout. */
export class KeepAliveError extends Error {
  constructor(stage, message) {
    super(message);
    this.name = 'KeepAliveError';
    this.stage = stage;
  }
}

// ---------------------------------------------------------------------------
// Config & redaction
// ---------------------------------------------------------------------------

export function readConfig(env) {
  // Names only, never values: in this repo even the URLs are secrets.
  const missing = REQUIRED_ENV.filter((k) => !env[k] || !String(env[k]).trim());
  if (missing.length > 0) {
    throw new KeepAliveError('config', `missing environment variables: ${missing.join(', ')}`);
  }
  const timeoutMs = env.KEEPALIVE_TIMEOUT_MS ? Number(env.KEEPALIVE_TIMEOUT_MS) : DEFAULT_TIMEOUT_MS;
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) {
    throw new KeepAliveError('config', 'KEEPALIVE_TIMEOUT_MS must be a positive number of milliseconds');
  }
  // Overridable for a quick manual check (0 = leave right after the first
  // checkpoint, i.e. the old behaviour, which PowerSync Cloud doesn't count).
  const holdMs = env.KEEPALIVE_HOLD_MS !== undefined && env.KEEPALIVE_HOLD_MS !== '' ? Number(env.KEEPALIVE_HOLD_MS) : DEFAULT_HOLD_MS;
  if (!Number.isFinite(holdMs) || holdMs < 0) {
    throw new KeepAliveError('config', 'KEEPALIVE_HOLD_MS must be a number of milliseconds >= 0');
  }
  if (timeoutMs + holdMs >= TOKEN_LIFETIME_S * 1000) {
    throw new KeepAliveError('config', 'KEEPALIVE_TIMEOUT_MS + KEEPALIVE_HOLD_MS must stay under the token lifetime (15 min)');
  }
  const powersyncUrl = httpsBase(env.POWERSYNC_URL, 'POWERSYNC_URL');
  const audience = env.KEEPALIVE_AUDIENCE && String(env.KEEPALIVE_AUDIENCE).trim() ? String(env.KEEPALIVE_AUDIENCE).trim() : powersyncUrl;
  const rawJwk = String(env.KEEPALIVE_PRIVATE_JWK);
  return {
    powersyncUrl,
    ...parsePrivateJwk(rawJwk),
    rawJwk,
    audience,
    timeoutMs,
    holdMs,
  };
}

function httpsBase(raw, name) {
  let url;
  try {
    url = new URL(String(raw).trim());
  } catch {
    throw new KeepAliveError('config', `${name} is not a valid URL`);
  }
  if (url.protocol !== 'https:') {
    throw new KeepAliveError('config', `${name} must be an https URL`);
  }
  return url.origin + url.pathname.replace(/\/+$/, '');
}

const JWT_RE = /eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*/g;
const SUPABASE_KEY_RE = /sb_(?:publishable|secret)_[A-Za-z0-9_-]+/g;

/**
 * Makes server text safe to print: JWTs, Supabase keys and any exact secret
 * value are masked, whitespace is flattened, the length is capped. Defense in
 * depth — GitHub masks secrets too, but not the access token, which is not one.
 */
export function redact(text, { secrets = [], max = 300 } = {}) {
  let s = String(text ?? '');
  for (const secret of secrets) {
    if (secret && secret.length >= 4) s = s.split(secret).join('<redacted>');
  }
  s = s.replace(JWT_RE, '<redacted-jwt>').replace(SUPABASE_KEY_RE, '<redacted-key>');
  s = s.replace(/\s+/g, ' ').trim();
  return s.length > max ? `${s.slice(0, max)}…` : s;
}

function secretsOf(cfg, accessToken) {
  return [cfg.rawJwk, accessToken].filter(Boolean);
}

// ---------------------------------------------------------------------------
// HTTP helpers
// ---------------------------------------------------------------------------

// The cause message can contain the host name; the code (ENOTFOUND,
// ECONNRESET, ...) is what matters and is safe to print.
function networkCode(e) {
  return e?.cause?.code ?? e?.code ?? e?.name ?? 'unknown';
}

async function safeText(res) {
  try {
    return await res.text();
  } catch {
    return '';
  }
}

// ---------------------------------------------------------------------------
// The job's own token
// ---------------------------------------------------------------------------

/**
 * Reads the private key from the secret: an EC P-256 private JWK with a `kid`
 * (scripts/powersync_keepalive_keygen.mjs prints one). Never echoes it.
 */
export function parsePrivateJwk(raw) {
  let jwk;
  try {
    jwk = JSON.parse(raw);
  } catch {
    throw new KeepAliveError('config', 'KEEPALIVE_PRIVATE_JWK is not JSON — paste the private JWK printed by scripts/powersync_keepalive_keygen.mjs');
  }
  if (!jwk || typeof jwk !== 'object' || jwk.kty !== 'EC' || jwk.crv !== 'P-256' || typeof jwk.d !== 'string') {
    throw new KeepAliveError('config', 'KEEPALIVE_PRIVATE_JWK must be an EC P-256 PRIVATE key (kty EC, crv P-256, with d)');
  }
  if (typeof jwk.kid !== 'string' || jwk.kid.trim() === '') {
    throw new KeepAliveError('config', 'KEEPALIVE_PRIVATE_JWK has no kid: PowerSync picks the public key by kid');
  }
  let privateKey;
  try {
    privateKey = createPrivateKey({ key: { kty: jwk.kty, crv: jwk.crv, x: jwk.x, y: jwk.y, d: jwk.d }, format: 'jwk' });
  } catch {
    throw new KeepAliveError('config', 'KEEPALIVE_PRIVATE_JWK is not a valid EC private key');
  }
  return { kid: jwk.kid, privateKey };
}

function base64url(input) {
  return Buffer.from(input).toString('base64url');
}

/**
 * Signs a short-lived ES256 token for PowerSync: `sub` = KEEPALIVE_SUBJECT,
 * `aud` = cfg.audience, `iat`/`exp` (PowerSync requires both, at most 24 h
 * apart), header `kid` = the key's kid. No network.
 */
export function mintToken(cfg, { now = Date.now() } = {}) {
  const iat = Math.floor(now / 1000);
  const header = { alg: 'ES256', typ: 'JWT', kid: cfg.kid };
  const payload = { sub: KEEPALIVE_SUBJECT, aud: cfg.audience, iat, exp: iat + TOKEN_LIFETIME_S, jti: randomUUID() };
  const signingInput = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(payload))}`;
  const signature = sign('sha256', Buffer.from(signingInput), { key: cfg.privateKey, dsaEncoding: 'ieee-p1363' });
  return `${signingInput}.${signature.toString('base64url')}`;
}

// ---------------------------------------------------------------------------
// PowerSync sync stream
// ---------------------------------------------------------------------------

/** Parses an NDJSON byte (or string) stream into objects, across chunk boundaries. */
export async function* ndjson(chunks) {
  const decoder = new TextDecoder();
  let buffer = '';
  for await (const chunk of chunks) {
    buffer += typeof chunk === 'string' ? chunk : decoder.decode(chunk, { stream: true });
    let nl;
    while ((nl = buffer.indexOf('\n')) >= 0) {
      const raw = buffer.slice(0, nl).trim();
      buffer = buffer.slice(nl + 1);
      if (raw) yield parseLine(raw);
    }
  }
  buffer += decoder.decode();
  if (buffer.trim()) yield parseLine(buffer.trim());
}

function parseLine(raw) {
  try {
    return JSON.parse(raw);
  } catch {
    throw new KeepAliveError('protocol', `the sync stream sent a line that is not JSON: ${redact(raw, { max: 120 })}`);
  }
}

// Bucket names embed their parameters (`by_household["<uuid>"]`): print the
// definition names only — enough to know which rule matched.
function bucketDefinitions(names) {
  return [...new Set(names.map((n) => String(n ?? '?').split('[')[0]))].join(', ');
}

/**
 * Follows the server's lines up to the first `checkpoint_complete`, and fails
 * on anything a no-household identity must never receive. Line types per the
 * PowerSync service's protocol-types.ts; unknown types are ignored (forward
 * compatibility), not errors.
 */
export function createCheckpointWatcher() {
  const state = { done: false, lines: 0, keepalives: 0, ignored: 0, lastOpId: null, streams: [] };
  let sawCheckpoint = false;

  function onLine(line) {
    state.lines++;
    if (line === null || typeof line !== 'object' || Array.isArray(line)) {
      throw new KeepAliveError('protocol', 'a sync line is not a JSON object');
    }
    if ('checkpoint' in line) {
      const buckets = line.checkpoint?.buckets;
      if (!Array.isArray(buckets)) throw new KeepAliveError('protocol', 'checkpoint without a bucket list');
      if (buckets.length > 0) {
        throw new KeepAliveError(
          'payload',
          `the keep-alive identity was offered ${buckets.length} bucket(s) (${bucketDefinitions(buckets.map((b) => b?.bucket))}). ` +
            'It must belong to no household: check its membership rows and powersync/sync-rules.yaml (CLAUDE.md, "PowerSync keep-alive").',
        );
      }
      // Sync Streams: the server lists the streams this client is subscribed
      // to (the auto_subscribe ones) and any error resolving them. Absent
      // under legacy Sync Rules — not an error.
      const streams = Array.isArray(line.checkpoint.streams) ? line.checkpoint.streams : [];
      const failing = streams.filter((s) => Array.isArray(s?.errors) && s.errors.length > 0);
      if (failing.length > 0) {
        const detail = failing
          .map((s) => `${String(s.name ?? '?')}: ${s.errors.map((e) => String(e?.message ?? '?')).join('; ')}`)
          .join(' | ');
        throw new KeepAliveError(
          'streams',
          `${failing.length} Sync Stream(s) report an error for this identity — the family's devices likely get it too: ${redact(detail)}`,
        );
      }
      state.streams = streams.map((s) => String(s?.name ?? '?'));
      sawCheckpoint = true;
      state.lastOpId = line.checkpoint.last_op_id ?? null;
      return;
    }
    if ('checkpoint_diff' in line) {
      const updated = line.checkpoint_diff?.updated_buckets ?? [];
      if (updated.length > 0) {
        throw new KeepAliveError(
          'payload',
          `the keep-alive identity was offered ${updated.length} bucket(s) mid-stream (${bucketDefinitions(updated.map((b) => b?.bucket))}).`,
        );
      }
      return;
    }
    if ('data' in line) {
      throw new KeepAliveError('payload', `the keep-alive identity received bucket data (${bucketDefinitions([line.data?.bucket])}).`);
    }
    if ('checkpoint_complete' in line) {
      if (!sawCheckpoint) throw new KeepAliveError('protocol', 'checkpoint_complete arrived before any checkpoint');
      state.lastOpId = line.checkpoint_complete?.last_op_id ?? state.lastOpId;
      state.done = true;
      return;
    }
    if ('partial_checkpoint_complete' in line) return; // per-priority progress; no buckets → normally absent
    if ('token_expires_in' in line) {
      state.keepalives++;
      if (!(Number(line.token_expires_in) > 0)) {
        throw new KeepAliveError('auth', 'PowerSync reports the token as expired (token_expires_in ≤ 0)');
      }
      return;
    }
    state.ignored++;
  }

  return { onLine, state };
}

/**
 * Opens the sync stream like an SDK client with an empty local database, reads
 * up to the first completed checkpoint, keeps the connection open until
 * `cfg.holdMs` after it opened (still checking every line), then disconnects.
 * `onFirstCheckpoint` is called once, as soon as the first checkpoint completes.
 */
export async function syncAndHold(cfg, accessToken, fetchImpl = fetch, { onFirstCheckpoint = () => {} } = {}) {
  const started = Date.now();
  const controller = new AbortController();
  let timedOut = false;
  let held = false;
  let holdTimer = null;
  let firstCheckpointMs = null;
  const timer = setTimeout(() => {
    timedOut = true;
    controller.abort();
  }, cfg.timeoutMs);
  const timeoutError = () => new KeepAliveError('timeout', `no completed checkpoint within ${cfg.timeoutMs / 1000} s`);
  const secrets = secretsOf(cfg, accessToken);
  const watcher = createCheckpointWatcher();
  const result = () => {
    const { lines, keepalives, ignored, lastOpId, streams } = watcher.state;
    return { firstCheckpointMs, heldMs: Date.now() - started, lines, keepalives, ignored, lastOpId, streams };
  };

  try {
    let res;
    try {
      res = await fetchImpl(`${cfg.powersyncUrl}/sync/stream`, {
        method: 'POST',
        // Headers as the JS SDK sends them (AbstractRemote), NDJSON only.
        headers: {
          authorization: `Token ${accessToken}`,
          'content-type': 'application/json',
          accept: 'application/x-ndjson',
          'x-user-agent': USER_AGENT,
        },
        // `streams` as a current SDK sends it: the auto-subscribed (default)
        // Sync Streams, no explicit subscription. The service defaults
        // include_defaults to true anyway; explicit is clearer.
        body: JSON.stringify({
          buckets: [],
          include_checksum: true,
          raw_data: true,
          client_id: CLIENT_ID,
          streams: { include_defaults: true, subscriptions: [] },
        }),
        signal: controller.signal,
      });
    } catch (e) {
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('connect', `network error (${networkCode(e)})`);
    }

    if (!res.ok) {
      const auth = res.status === 401 || res.status === 403;
      throw new KeepAliveError(
        auth ? 'auth' : 'connect',
        `PowerSync refused the connection: HTTP ${res.status} ${redact(await safeText(res), { secrets })}` +
          (auth ? ' — does PowerSync Client Auth hold the public key for this kid, with this audience? (docs/powersync_keepalive.md)' : ''),
      );
    }
    const type = res.headers.get('content-type') ?? '';
    if (!type.includes('ndjson')) {
      throw new KeepAliveError('protocol', `unexpected content-type "${redact(type, { max: 80 })}" (expected application/x-ndjson)`);
    }
    if (!res.body) throw new KeepAliveError('protocol', 'the sync stream has no body');

    try {
      for await (const line of ndjson(res.body)) {
        watcher.onLine(line);
        if (watcher.state.done && firstCheckpointMs === null) {
          firstCheckpointMs = Date.now() - started;
          clearTimeout(timer); // the timeout guards the first checkpoint only
          onFirstCheckpoint(result());
          const remaining = cfg.holdMs - (Date.now() - started);
          if (remaining <= 0) break;
          // Node timers can fire ~1 ms early against Date.now() (seen on a CI
          // runner: "held 119 ms" for a 120 ms hold), so re-arm until the
          // hold has really elapsed: the hold is the whole point of the run.
          const endHold = () => {
            const left = cfg.holdMs - (Date.now() - started);
            if (left > 0) {
              holdTimer = setTimeout(endHold, left);
              return;
            }
            held = true;
            controller.abort(); // the planned disconnect, once the hold is over
          };
          holdTimer = setTimeout(endHold, remaining);
        }
      }
    } catch (e) {
      if (e instanceof KeepAliveError) throw e;
      if (held) return result();
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('stream', `the sync stream broke after ${Math.round((Date.now() - started) / 1000)} s (${networkCode(e)})`);
    }
    if (!watcher.state.done) {
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('protocol', 'the sync stream closed before the first checkpoint completed');
    }
    if (firstCheckpointMs !== null && cfg.holdMs > 0 && !held && Date.now() - started < cfg.holdMs) {
      // The server closed it early: the connection may not have been counted.
      throw new KeepAliveError(
        'stream',
        `PowerSync closed the sync stream after ${Math.round((Date.now() - started) / 1000)} s, before the ${Math.round(cfg.holdMs / 1000)} s hold ` +
          '(a connection shorter than 5 minutes may not count as activity) — rerun',
      );
    }
    return result();
  } finally {
    clearTimeout(timer);
    clearTimeout(holdTimer);
    controller.abort(); // the disconnect: closes the stream if it is still open
  }
}

// ---------------------------------------------------------------------------
// Orchestration
// ---------------------------------------------------------------------------

function streamList(names) {
  return names.length > 0 ? `default streams: ${names.join(', ')}` : 'no Sync Streams listed (legacy Sync Rules?)';
}

/**
 * Own token → first checkpoint → hold → disconnect. Returns every failure, in
 * order; an empty list means success.
 */
export async function run({ env = process.env, fetchImpl = fetch, log = console.log, now = Date.now } = {}) {
  let cfg;
  try {
    cfg = readConfig(env);
  } catch (e) {
    return { failures: [e], result: null };
  }
  try {
    const token = mintToken(cfg, { now: now() });
    log(`signed a ${TOKEN_LIFETIME_S / 60}-minute token for "${KEEPALIVE_SUBJECT}" (kid ${redact(cfg.kid, { max: 40 })}, aud ${redact(cfg.audience, { max: 40 })})`);
    const result = await syncAndHold(cfg, token, fetchImpl, {
      onFirstCheckpoint: (r) =>
        log(
          `first checkpoint complete in ${r.firstCheckpointMs} ms: 0 buckets, 0 rows (${r.lines} sync lines); ${streamList(r.streams)}` +
            (cfg.holdMs > r.firstCheckpointMs ? `; holding the connection for ${Math.round(cfg.holdMs / 1000)} s` : ''),
        ),
    });
    log(`disconnected after ${Math.round(result.heldMs / 1000)} s (${result.lines} sync lines, ${result.keepalives} keepalives)`);
    return { failures: [], result };
  } catch (e) {
    return { failures: [e], result: null };
  }
}

export function describeFailure(e) {
  if (e instanceof KeepAliveError) return `[${e.stage}] ${e.message}`;
  // A bug in this script, not a server answer: still never print raw values.
  return `[unexpected] ${redact(e?.stack ?? e?.message ?? e, { max: 600 })}`;
}

async function cli() {
  const inActions = process.env.GITHUB_ACTIONS === 'true';
  let outcome;
  try {
    outcome = await run();
  } catch (e) {
    outcome = { failures: [e], result: null };
  }

  const summary = [];
  if (outcome.failures.length === 0) {
    const r = outcome.result;
    summary.push(
      `✅ **PowerSync keep-alive**: connected as the no-household identity, first checkpoint in ${r.firstCheckpointMs} ms — ` +
        `0 buckets, 0 rows; ${streamList(r.streams)}. Connection held for ${Math.round(r.heldMs / 1000)} s ` +
        `(PowerSync reports open connections every 5 minutes). Client id \`${CLIENT_ID}\`, user agent \`${USER_AGENT}\`.`,
    );
  } else {
    summary.push('❌ **PowerSync keep-alive failed** — see docs/powersync_keepalive.md, "When the job is red".');
    for (const f of outcome.failures) {
      const msg = describeFailure(f);
      console.error(inActions ? `::error title=PowerSync keep-alive::${msg}` : `keep-alive FAILED: ${msg}`);
      summary.push(`- ${msg}`);
    }
    process.exitCode = 1;
  }

  if (process.env.GITHUB_STEP_SUMMARY) {
    try {
      appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${summary.join('\n')}\n`);
    } catch {
      // the summary is a convenience; the exit code is the signal
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await cli();
}
