#!/usr/bin/env node
// PowerSync keep-alive client.
//
// The PowerSync Free plan deprovisions an instance after more than 7 days with
// no deploy and no client connection; bringing it back means a redeploy, which
// reprocesses everything and re-syncs every device. This script is a REAL
// PowerSync client that connects as a dedicated identity with no household,
// waits for the first checkpoint and leaves. Run twice a week by
// .github/workflows/powersync-keepalive.yml. Why and how: CLAUDE.md, "PowerSync
// keep-alive"; operations: docs/powersync_keepalive.md.
//
// Same auth path as the app (SupabaseConnector.fetchCredentials): a Supabase
// session's access token handed to PowerSync as `Authorization: Token <jwt>`.
// The only difference is how the session starts — a password sign-in for the
// keep-alive user instead of the app's anonymous sign-in.
//
// Read-only by construction. The whole conversation is three requests:
//   1. POST {SUPABASE_URL}/auth/v1/token?grant_type=password   (sign in)
//   2. POST {POWERSYNC_URL}/sync/stream                          (download only)
//   3. POST {SUPABASE_URL}/auth/v1/logout?scope=local            (sign out)
// No PostgREST, no RPC (never bootstrap_household / redeem_pairing_code), no
// upload: the sync stream is the download half of the protocol, and this client
// has no local database to upload from. The unit tests pin that list.
//
// Expected payload: ZERO buckets. Every bucket in powersync/sync-rules.yaml is
// parameterized by `membership WHERE device_id = token_parameters.user_id`, so
// an identity with no membership gets none. Any bucket or data line is a bug
// (the identity joined a household, or the rules grew a global bucket): fail.
//
// Zero dependencies (Node >= 20: fetch, web streams, AbortSignal.timeout) — no
// npm install in a job whose only purpose is to keep something else alive.
// Secrets never reach the output: errors carry HTTP status + server message,
// passed through redact(); tokens are never logged.

import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

/** Sent as `client_id` and in `x-user-agent`: how the run shows up in PowerSync logs. */
export const CLIENT_ID = 'forkast-keepalive';
export const USER_AGENT = 'forkast-keepalive/1';

const DEFAULT_TIMEOUT_MS = 60_000;
const HTTP_TIMEOUT_MS = 20_000;

const REQUIRED_ENV = [
  'SUPABASE_URL',
  'SUPABASE_ANON_KEY',
  'POWERSYNC_URL',
  'KEEPALIVE_EMAIL',
  'KEEPALIVE_PASSWORD',
];

/** A failure with the stage it happened in: config, auth, connect, stream, protocol, payload, timeout, signout. */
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
  return {
    supabaseUrl: httpsBase(env.SUPABASE_URL, 'SUPABASE_URL'),
    powersyncUrl: httpsBase(env.POWERSYNC_URL, 'POWERSYNC_URL'),
    anonKey: String(env.SUPABASE_ANON_KEY).trim(),
    email: String(env.KEEPALIVE_EMAIL).trim(),
    password: String(env.KEEPALIVE_PASSWORD),
    timeoutMs,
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
  return [cfg.password, cfg.email, cfg.anonKey, accessToken].filter(Boolean);
}

// ---------------------------------------------------------------------------
// HTTP helpers
// ---------------------------------------------------------------------------

async function request(fetchImpl, url, init, stage) {
  try {
    return await fetchImpl(url, { ...init, signal: init.signal ?? AbortSignal.timeout(HTTP_TIMEOUT_MS) });
  } catch (e) {
    if (e?.name === 'TimeoutError') {
      throw new KeepAliveError(stage, `no response within ${HTTP_TIMEOUT_MS / 1000} s`);
    }
    throw new KeepAliveError(stage, `network error (${networkCode(e)})`);
  }
}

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

// GoTrue speaks two error dialects: {error_code, msg} and {error, error_description}.
const AUTH_HINTS = {
  invalid_credentials: 'check the POWERSYNC_KEEPALIVE_EMAIL / POWERSYNC_KEEPALIVE_PASSWORD secrets, and that the user still exists',
  invalid_grant: 'check the POWERSYNC_KEEPALIVE_EMAIL / POWERSYNC_KEEPALIVE_PASSWORD secrets, and that the user still exists',
  email_provider_disabled: 'the Email provider is off in Supabase Auth — see docs/DEPLOY.md, section 7',
  email_not_confirmed: 'the user was created without "Auto Confirm User" — confirm it in the dashboard',
  captcha_failed: 'CAPTCHA is on (P1.3): password sign-in now needs a captcha token — see docs/powersync_keepalive.md',
  over_request_rate_limit: 'Supabase rate limit — retry later with a manual run',
};

function describeAuthError(text, secrets) {
  let body = null;
  try {
    body = JSON.parse(text);
  } catch {
    // not JSON: fall through to the raw text
  }
  if (!body || typeof body !== 'object') return redact(text, { secrets });
  const code = body.error_code ?? body.error ?? '';
  const message = body.msg ?? body.error_description ?? body.message ?? '';
  const hint = AUTH_HINTS[code];
  return redact(`${code}${code && message ? ': ' : ''}${message}${hint ? ` — ${hint}` : ''}`, { secrets });
}

// ---------------------------------------------------------------------------
// Auth (same token PowerSync receives from the app)
// ---------------------------------------------------------------------------

export async function signIn(cfg, fetchImpl = fetch) {
  const res = await request(
    fetchImpl,
    `${cfg.supabaseUrl}/auth/v1/token?grant_type=password`,
    {
      method: 'POST',
      // `apikey` only: it works for both the legacy anon JWT and an
      // sb_publishable_ key, which must not travel as a Bearer token.
      headers: { apikey: cfg.anonKey, 'content-type': 'application/json' },
      body: JSON.stringify({ email: cfg.email, password: cfg.password }),
    },
    'auth',
  );
  const text = await safeText(res);
  if (!res.ok) {
    throw new KeepAliveError('auth', `sign-in refused: HTTP ${res.status} ${describeAuthError(text, secretsOf(cfg))}`);
  }
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    throw new KeepAliveError('auth', 'sign-in answered with a body that is not JSON');
  }
  if (typeof body?.access_token !== 'string' || body.access_token === '') {
    throw new KeepAliveError('auth', 'sign-in answered without an access_token');
  }
  return { accessToken: body.access_token, userId: typeof body.user?.id === 'string' ? body.user.id : '' };
}

/** Revokes this run's session (its refresh token), so sessions don't pile up. */
export async function signOut(cfg, accessToken, fetchImpl = fetch) {
  const res = await request(
    fetchImpl,
    `${cfg.supabaseUrl}/auth/v1/logout?scope=local`,
    { method: 'POST', headers: { apikey: cfg.anonKey, authorization: `Bearer ${accessToken}` } },
    'signout',
  );
  const text = await safeText(res);
  if (!res.ok) {
    throw new KeepAliveError('signout', `sign-out refused: HTTP ${res.status} ${describeAuthError(text, secretsOf(cfg, accessToken))}`);
  }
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
  const state = { done: false, lines: 0, keepalives: 0, ignored: 0, lastOpId: null };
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
 * up to the first completed checkpoint, then disconnects.
 */
export async function syncToFirstCheckpoint(cfg, accessToken, fetchImpl = fetch) {
  const started = Date.now();
  const controller = new AbortController();
  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    controller.abort();
  }, cfg.timeoutMs);
  const timeoutError = () => new KeepAliveError('timeout', `no completed checkpoint within ${cfg.timeoutMs / 1000} s`);
  const secrets = secretsOf(cfg, accessToken);
  const watcher = createCheckpointWatcher();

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
        body: JSON.stringify({ buckets: [], include_checksum: true, raw_data: true, client_id: CLIENT_ID }),
        signal: controller.signal,
      });
    } catch (e) {
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('connect', `network error (${networkCode(e)})`);
    }

    if (!res.ok) {
      const stage = res.status === 401 || res.status === 403 ? 'auth' : 'connect';
      throw new KeepAliveError(stage, `PowerSync refused the connection: HTTP ${res.status} ${redact(await safeText(res), { secrets })}`);
    }
    const type = res.headers.get('content-type') ?? '';
    if (!type.includes('ndjson')) {
      throw new KeepAliveError('protocol', `unexpected content-type "${redact(type, { max: 80 })}" (expected application/x-ndjson)`);
    }
    if (!res.body) throw new KeepAliveError('protocol', 'the sync stream has no body');

    try {
      for await (const line of ndjson(res.body)) {
        watcher.onLine(line);
        if (watcher.state.done) break;
      }
    } catch (e) {
      if (e instanceof KeepAliveError) throw e;
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('stream', `the sync stream broke (${networkCode(e)})`);
    }
    if (!watcher.state.done) {
      if (timedOut) throw timeoutError();
      throw new KeepAliveError('protocol', 'the sync stream closed before the first checkpoint completed');
    }
    const { lines, keepalives, ignored, lastOpId } = watcher.state;
    return { elapsedMs: Date.now() - started, lines, keepalives, ignored, lastOpId };
  } finally {
    clearTimeout(timer);
    controller.abort(); // the disconnect: closes the stream if it is still open
  }
}

// ---------------------------------------------------------------------------
// Orchestration
// ---------------------------------------------------------------------------

function shortId(id) {
  return id ? `${id.slice(0, 8)}…` : 'unknown';
}

/**
 * Sign in → first checkpoint → sign out. Sign-out runs whenever sign-in
 * succeeded, even after a sync failure. Returns every failure, in order; an
 * empty list means success.
 */
export async function run({ env = process.env, fetchImpl = fetch, log = console.log } = {}) {
  const failures = [];
  let cfg;
  try {
    cfg = readConfig(env);
  } catch (e) {
    return { failures: [e], result: null };
  }

  let session = null;
  let result = null;
  try {
    session = await signIn(cfg, fetchImpl);
    log(`signed in as the keep-alive identity (user ${shortId(session.userId)})`);
    result = await syncToFirstCheckpoint(cfg, session.accessToken, fetchImpl);
    log(`first checkpoint complete in ${result.elapsedMs} ms: 0 buckets, 0 rows (${result.lines} sync lines)`);
  } catch (e) {
    failures.push(e);
  }

  if (session) {
    try {
      await signOut(cfg, session.accessToken, fetchImpl);
      log('signed out');
    } catch (e) {
      failures.push(e);
    }
  }
  return { failures, result };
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
      `✅ **PowerSync keep-alive**: connected as the no-household identity, first checkpoint in ${r.elapsedMs} ms — ` +
        `0 buckets, 0 rows. Client id \`${CLIENT_ID}\`, user agent \`${USER_AGENT}\`.`,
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
