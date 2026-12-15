#!/usr/bin/env node
// Forkast — first install of your own instance, in one command.
//
//   node scripts/setup.mjs                 set up everything (interactive, re-runnable)
//   node scripts/setup.mjs gate close      after your devices are set up (docs/DEPLOY.md §8)
//   node scripts/setup.mjs gate open|status
//   node scripts/setup.mjs staging         a second, throwaway instance for the
//                                          browser smoke set (docs/DEPLOY.md §14)
//
// What still needs a browser (≈5 minutes, docs/DEPLOY.md §0): signing up to
// Supabase, PowerSync and Cloudflare, one PowerSync project, and a token on
// PowerSync and Cloudflare (CI keeps using them; neither lets an API mint a
// long-lived one). Supabase's token comes from a browser sign-in done here.
// Everything else is done here, through the services' own APIs and CLIs:
//
//   GitHub     your own private repository (`gh repo create`), unless `origin`
//              already is one of yours
//   Supabase   the project (EU region, generated database password), asymmetric
//              JWT signing keys, API keys, Session pooler URI, all migrations
//              (`supabase db push`), anonymous sign-in + the before_user_created
//              hook, max_wal_size, the powersync_role, a check of the table
//              grants
//   PowerSync  the instance (EU), database connection + Supabase auth + the
//              keep-alive's public key + the sync config, deployed with the
//              official CLI (`powersync deploy`)
//   Cloudflare your workers.dev subdomain, the Worker URL (APP_URL)
//   GitHub     every Actions secret (`gh secret set`), then the first deploy:
//              the app is built in CI, so you don't need Flutter on your machine
//
// Every step is idempotent: re-run the script after fixing whatever stopped
// it. Answers and generated passwords are kept in .setup.local.json (git-
// ignored, readable only by you), so a re-run asks nothing twice.
//
// Requirements: Node ≥ 20, and the GitHub CLI (`gh`, logged in) for the last
// step; without it the script prints the secrets to paste by hand.
// No dependencies: run it straight from a clone, no `npm install`.

import { spawnSync } from 'node:child_process';
import { createDecipheriv, createECDH, generateKeyPairSync, randomBytes, randomUUID } from 'node:crypto';
import {
  chmodSync, copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync,
} from 'node:fs';
import { hostname, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
// `let`: `setup.mjs staging` keeps its answers in a file of its own, so the
// two instances never share a token, a password or a project ref.
let ANSWERS = join(ROOT, '.setup.local.json');
export const STAGING_ANSWERS_FILE = '.setup.staging.local.json';

// Same pins as the workflows (deploy.yml, db-tests.yml): a CLI release can't
// change what the setup does without an explicit bump here and there.
export const SUPABASE_CLI = 'supabase@2.109.1';
export const POWERSYNC_CLI = 'powersync@0.10.6';
export const HOOK_URI = 'pg-functions://postgres/public/hook_before_user_created';
// Deny-all on purpose (pairing, bootstrap gate): the only public tables the app
// role must NOT be able to write (docs/DEPLOY.md §2.5, pgTAP Group 13).
export const DENY_ALL_TABLES = ['bootstrap_gate', 'pairing_attempt', 'pairing_code'];
// Frankfurt. Any EU region works (ADR-002/008); the script asks.
export const DEFAULT_SUPABASE_REGION = 'eu-central-1';
export const POWERSYNC_REGION = 'eu';
// Staging (docs/DEPLOY.md §14): the GitHub Environment holding its secrets,
// and Cloudflare's published Turnstile TEST keys. The secret accepts the dummy
// token the smoke set's fake widget sends (XXXX.DUMMY.TOKEN.XXXX); the site
// key always passes. Public by design: https://developers.cloudflare.com/turnstile/troubleshooting/testing/
export const STAGING_ENVIRONMENT = 'staging';
export const TURNSTILE_TEST_SITE_KEY = '1x00000000000000000000AA';
export const TURNSTILE_TEST_SECRET = '1x0000000000000000000000000000000AA';

// ─────────────────────────────────────────────────────────────── pure helpers
// (exported for scripts/setup.test.mjs)

/** Session pooler URI (port 5432, never the transaction pooler on 6543), password percent-encoded. */
export function sessionPoolerUrl({ dbUser, dbHost, password, dbName = 'postgres' }) {
  return `postgresql://${dbUser}:${encodeURIComponent(password)}@${dbHost}:5432/${dbName}`;
}

/** The PRIMARY database's entry of GET /v1/projects/{ref}/config/database/pooler. */
export function pickPooler(entries) {
  const list = Array.isArray(entries) ? entries : [entries];
  return list.find((e) => e && e.database_type === 'PRIMARY') ?? list[0];
}

/** Publishable + secret keys from GET /v1/projects/{ref}/api-keys?reveal=true. */
export function pickApiKeys(keys) {
  const publishable = keys.find((k) => k.type === 'publishable')?.api_key;
  const secret = keys.find((k) => k.type === 'secret')?.api_key;
  return { publishable, secret };
}

/** name/region of a pulled PowerSync service.yaml (both are fixed after the first deploy). */
export function readNameRegion(yaml) {
  const pick = (key) => {
    const m = yaml.match(new RegExp(`^${key}:\\s*['"]?([^'"#\\n]+?)['"]?\\s*(#.*)?$`, 'm'));
    return m ? m[1].trim() : undefined;
  };
  return { name: pick('name'), region: pick('region') };
}

/**
 * A fresh ES256 key pair for the PowerSync keep-alive (P1.3, 14/12/2026: it
 * signs its own token instead of signing in to Supabase). Same shape as
 * scripts/powersync_keepalive_keygen.mjs prints.
 */
export function keepaliveKeyPair(kid = `forkast-keepalive-${new Date().toISOString().slice(0, 10).replaceAll('-', '')}`) {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  return {
    privateJwk: { ...privateKey.export({ format: 'jwk' }), kid, alg: 'ES256' },
    publicJwk: { ...publicKey.export({ format: 'jwk' }), kid, alg: 'ES256', use: 'sig' },
  };
}

/**
 * The PowerSync service config: Supabase as source, Supabase Auth (JWKS) for
 * clients, plus the keep-alive's own public key (inline JWKS) when given.
 */
export function serviceYaml({ name, region, ref, keepalivePublicJwk }) {
  const { kty, crv, x, y, kid, alg } = keepalivePublicJwk ?? {};
  const inline = keepalivePublicJwk
    ? `  jwks:
    keys:
      - ${JSON.stringify({ kty, crv, x, y, kid, alg })}
`
    : '';
  return `_type: cloud
name: ${JSON.stringify(name)}
region: ${JSON.stringify(region)}
replication:
  connections:
    - type: postgresql
      uri: postgresql://powersync_role@db.${ref}.supabase.co:5432/postgres
      password:
        secret: !env POWERSYNC_DATABASE_PASSWORD
      sslmode: verify-full
client_auth:
  supabase: true
  jwks_uri: https://${ref}.supabase.co/auth/v1/.well-known/jwks.json
  additional_audiences: [authenticated]
${inline}`;
}

/** The Worker name in wrangler.toml, with `-staging` for the staging instance. */
export function workerName(wranglerToml, { staging = false } = {}) {
  const name = wranglerToml.match(/^name\s*=\s*"([^"]+)"/m)?.[1];
  if (!name) throw new Error('no `name = "…"` in wrangler.toml');
  return staging ? `${name}-staging` : name;
}

// ── Supabase browser login: the same flow as `supabase login` (CLI 2.109.1,
// internal/login/login.go), done here because the CLI keeps the token in the
// OS keyring, where this script can't read it. The dashboard creates an access
// token, encrypts it for our ephemeral P-256 key and hands it over once the
// user types the verification code it shows. Not a documented API: if it ever
// breaks, pasting a token at the same prompt still works.
export const SUPABASE_TOKEN_RE = /^sbp_(oauth_)?[a-f0-9]{40}$/;

export function supabaseLoginUrl({ sessionId, tokenName, publicKeyHex }) {
  const q = new URLSearchParams({ session_id: sessionId, token_name: tokenName, public_key: publicKeyHex });
  return `https://supabase.com/dashboard/cli/login?${q}`;
}

/** Decrypts the dashboard's answer: ECDH(P-256) secret → AES-256-GCM, tag last. */
export function decryptSupabaseLoginToken(ecdh, { access_token, public_key, nonce }) {
  const secret = ecdh.computeSecret(Buffer.from(public_key, 'hex'));
  const data = Buffer.from(access_token, 'hex');
  const decipher = createDecipheriv('aes-256-gcm', secret, Buffer.from(nonce, 'hex'));
  decipher.setAuthTag(data.subarray(data.length - 16));
  return Buffer.concat([decipher.update(data.subarray(0, data.length - 16)), decipher.final()]).toString('utf8');
}

/** Worker URL: `<worker name>.<subdomain>.workers.dev`. */
export function workerUrl(wranglerToml, subdomain, opts = {}) {
  return `https://${workerName(wranglerToml, opts)}.${subdomain}.workers.dev`;
}

/**
 * Auth settings: anonymous sign-in on, sign-ups left on (anonymous sign-in
 * checks the same flag), the hook that refuses every non-anonymous sign-up
 * (migration 00028). Staging also turns CAPTCHA on with Turnstile's TEST
 * secret, so the smoke set exercises the P1.3 path without a real check.
 */
export function authConfig({ staging = false } = {}) {
  return {
    external_anonymous_users_enabled: true,
    disable_signup: false,
    hook_before_user_created_enabled: true,
    hook_before_user_created_uri: HOOK_URI,
    ...(staging
      ? { security_captcha_enabled: true, security_captcha_provider: 'turnstile', security_captcha_secret: TURNSTILE_TEST_SECRET }
      : {}),
  };
}

/** What setup.mjs stores where on GitHub: repository secrets, or the staging Environment. */
export function githubTargets(a) {
  const secrets = {
    SUPABASE_DB_URL: a.dbUrl,
    SUPABASE_URL: a.supabaseUrl,
    SUPABASE_ANON_KEY: a.publishableKey,
    POWERSYNC_URL: a.powersyncUrl,
    POWERSYNC_ADMIN_TOKEN: a.powersyncAdminToken,
    POWERSYNC_INSTANCE_ID: a.powersyncInstanceId,
    APP_URL: a.appUrl,
    CLOUDFLARE_API_TOKEN: a.cloudflareApiToken,
    CLOUDFLARE_ACCOUNT_ID: a.cloudflareAccountId,
  };
  if (!a.staging) return { secrets: { ...secrets, POWERSYNC_KEEPALIVE_JWK: a.keepaliveJwk }, envVars: {}, repoVars: {} };
  // No keep-alive on staging: every deploy redeploys its sync config, which
  // also brings back an instance the Free plan deprovisioned.
  return {
    secrets,
    envVars: { WORKER_NAME: a.workerName, TURNSTILE_SITE_KEY: TURNSTILE_TEST_SITE_KEY },
    repoVars: { STAGING_ENABLED: 'true', FORKAST_URL: a.appUrl },
  };
}

/** SQL for the role PowerSync replicates with (docs/DEPLOY.md §3.2), idempotent. */
export function powersyncRoleSql(password) {
  const lit = `'${password.replace(/'/g, "''")}'`;
  return `DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'powersync_role') THEN
    EXECUTE 'ALTER ROLE powersync_role WITH REPLICATION BYPASSRLS LOGIN PASSWORD ' || quote_literal(${lit});
  ELSE
    EXECUTE 'CREATE ROLE powersync_role WITH REPLICATION BYPASSRLS LOGIN PASSWORD ' || quote_literal(${lit});
  END IF;
END $$;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO powersync_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO powersync_role;`;
}

export const GRANTS_CHECK_SQL = `SELECT c.relname AS table_name,
       has_table_privilege('authenticated', c.oid, 'INSERT') AS app_can_write
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
ORDER BY 1;`;

/** Tables whose grant is wrong: synced but not writable, or deny-all but writable. */
export function badGrants(rows) {
  return rows.filter((r) => DENY_ALL_TABLES.includes(r.table_name) === Boolean(r.app_can_write))
    .map((r) => r.table_name);
}

/** owner/repo of a GitHub remote URL (https or ssh), or undefined. */
export function parseGitHubRemote(url) {
  const m = String(url ?? '').trim().match(/github\.com[:/]([^/\s]+)\/([^/\s]+?)(?:\.git)?\/?$/);
  return m ? { owner: m[1], repo: m[2] } : undefined;
}

/** `powersync fetch instances` output (stdout + stderr) for a refused token. */
export function powersyncTokenRefused(output) {
  return /Failed to fetch cloud instances|ACCESS_DENIED/.test(stripAnsi(output));
}

export function stripAnsi(text) {
  // eslint-disable-next-line no-control-regex
  return String(text).replace(/\x1b\[[0-9;]*m/g, '');
}

/** Flat project list from `powersync fetch instances --output=json`. */
export function powersyncProjects(fetchOutput) {
  const text = stripAnsi(fetchOutput);
  const json = JSON.parse(text.slice(text.indexOf('{')));
  const out = [];
  for (const org of Object.values(json.cloudInstances ?? {})) {
    for (const project of Object.values(org.projects ?? {})) {
      out.push({
        orgId: org.id, orgName: org.name, projectId: project.id, projectName: project.name,
        instances: (project.instances ?? []).map((i) => ({ id: i.id, name: i.name })),
      });
    }
  }
  return out;
}

/**
 * What to do to sign with an asymmetric key (GET …/config/auth/signing-keys):
 * nothing, or rotate to an ES256 standby key (importing the legacy secret
 * first when the project has never been migrated).
 */
export function signingPlan(keys) {
  const inUse = keys.find((k) => k.status === 'in_use');
  if (inUse && inUse.algorithm !== 'HS256') return { ok: true };
  const standby = keys.find((k) => k.status === 'standby' && k.algorithm !== 'HS256');
  return { ok: false, importLegacy: keys.length === 0, standbyId: standby?.id };
}

export const GATE_SQL = {
  open: 'UPDATE bootstrap_gate SET is_open = true, updated_at = now() WHERE id RETURNING is_open, updated_at;',
  close: 'UPDATE bootstrap_gate SET is_open = false, updated_at = now() WHERE id RETURNING is_open, updated_at;',
  status: 'SELECT is_open, updated_at FROM bootstrap_gate;',
};

// ──────────────────────────────────────────────────────────────── plumbing

const c = (n) => (s) => (process.stdout.isTTY ? `\x1b[${n}m${s}\x1b[0m` : s);
const bold = c(1); const green = c(32); const yellow = c(33); const red = c(31); const dim = c(2);

function step(title) { console.log(`\n${bold('▸ ' + title)}`); }
function ok(msg) { console.log(`  ${green('✓')} ${msg}`); }
function warn(msg) { console.log(`  ${yellow('!')} ${msg}`); }

class SetupError extends Error {}
function fail(msg) { throw new SetupError(msg); }

function loadAnswers() {
  return existsSync(ANSWERS) ? JSON.parse(readFileSync(ANSWERS, 'utf8')) : {};
}
function saveAnswers(a) {
  writeFileSync(ANSWERS, JSON.stringify(a, null, 2) + '\n', { mode: 0o600 });
  try { chmodSync(ANSWERS, 0o600); } catch { /* Windows: ACLs, not modes */ }
}

async function ask(question, { secret = false } = {}) {
  const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: true });
  if (secret) {
    // Don't echo tokens and passwords.
    rl._writeToOutput = (s) => { if (s.includes(question)) process.stdout.write(s); };
  }
  const answer = await new Promise((res) => rl.question(question, res));
  rl.close();
  if (secret) process.stdout.write('\n');
  return answer.trim();
}

/** Ask once, remember in .setup.local.json. */
async function need(a, key, question, opts = {}) {
  if (a[key]) return a[key];
  if (opts.hint) console.log(dim(`  ${opts.hint}`));
  let v = '';
  while (!v) v = await ask(`  ${question}${opts.secret ? ' (paste it, then press Enter; it stays hidden)' : ''}: `, opts);
  if (opts.parse) v = opts.parse(v);
  a[key] = v;
  saveAnswers(a);
  return v;
}

async function http(method, url, { headers = {}, body } = {}) {
  const res = await fetch(url, {
    method,
    headers: { ...(body !== undefined ? { 'content-type': 'application/json' } : {}), ...headers },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json; try { json = text ? JSON.parse(text) : undefined; } catch { json = undefined; }
  return { status: res.status, ok: res.ok, json, text };
}

/** Supabase Management API (https://api.supabase.com). */
function mgmt(a) {
  const call = async (method, path, body, { allow = [] } = {}) => {
    const r = await http(method, `https://api.supabase.com${path}`, {
      headers: { authorization: `Bearer ${a.supabaseAccessToken}` }, body,
    });
    if (!r.ok && !allow.includes(r.status)) {
      fail(`Supabase API ${method} ${path} → HTTP ${r.status}: ${r.text.slice(0, 300)}`);
    }
    return r.ok ? r.json : undefined;
  };
  return {
    call,
    sql: (query) => call('POST', `/v1/projects/${a.ref}/database/query`, { query }),
  };
}

/**
 * Runs `npx <args>` without a shell: a percent-encoded database URL must reach
 * the CLI untouched (cmd.exe would expand `%xx`).
 */
function npx(args, { env = {}, cwd = ROOT, capture = false, withStderr = false } = {}) {
  const nodeDir = dirname(process.execPath);
  const cli = [
    join(nodeDir, 'node_modules', 'npm', 'bin', 'npx-cli.js'),            // Windows
    join(nodeDir, '..', 'lib', 'node_modules', 'npm', 'bin', 'npx-cli.js'), // macOS / Linux
  ].find(existsSync);
  const [cmd, argv, shell] = cli
    ? [process.execPath, [cli, '--yes', ...args], false]
    : ['npx', ['--yes', ...args], process.platform === 'win32'];
  const r = spawnSync(cmd, argv, {
    cwd, shell, env: { ...process.env, ...env },
    stdio: capture ? ['inherit', 'pipe', 'pipe'] : 'inherit', encoding: 'utf8',
  });
  if (r.status !== 0) {
    fail(`\`npx ${args.slice(0, 3).join(' ')} …\` failed (exit ${r.status}).${capture ? '\n' + (r.stderr || r.stdout) : ''}`);
  }
  return withStderr ? { stdout: r.stdout ?? '', stderr: r.stderr ?? '' } : (r.stdout ?? '');
}

function git(args) {
  return spawnSync('git', args, { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

const sleep = (ms) => new Promise((res) => setTimeout(res, ms));

function have(cmd) {
  // No shell: gh and git are real executables on Windows too, and a shell with
  // an args array triggers Node's DEP0190 warning.
  const r = spawnSync(cmd, ['--version'], { stdio: 'ignore' });
  return r.status === 0;
}

// ──────────────────────────────────────────────────────────────── the steps

async function supabase(a) {
  step('Supabase');
  if (!a.supabaseAccessToken) {
    a.supabaseAccessToken = await supabaseBrowserLogin();
    saveAnswers(a);
  }
  const api = mgmt(a);
  if (!a.ref) await chooseOrCreateProject(a, api);
  const project = await waitForProject(a, api);
  ok(`project ${project.name} (${project.region})`);
  if (!String(project.region).startsWith('eu-')) {
    warn(`region ${project.region} is not in the EU: Forkast keeps data in the EU (ADR-002/008). Continuing anyway.`);
  }
  a.supabaseUrl = `https://${a.ref}.supabase.co`;

  // The publishable key ships in the app. No secret key is needed any more:
  // it only served to create the keep-alive user, which signs its own token
  // since P1.3 (14/12/2026).
  const keysPath = `/v1/projects/${a.ref}/api-keys`;
  let keys = pickApiKeys(await api.call('GET', `${keysPath}?reveal=true`));
  if (!keys.publishable) await api.call('POST', keysPath, { type: 'publishable', name: 'forkast_app' });
  keys = pickApiKeys(await api.call('GET', `${keysPath}?reveal=true`));
  if (!keys.publishable) fail('Could not read or create the publishable API key.');
  a.publishableKey = keys.publishable;
  ok('publishable API key');

  await asymmetricSigning(a, api);

  // Session pooler URI: GitHub runners and many home networks are IPv4-only,
  // Supabase's direct endpoint is IPv6-only.
  await need(a, 'dbPassword', 'Database password (the one you chose when creating the project)', { secret: true });
  const pooler = pickPooler(await api.call('GET', `/v1/projects/${a.ref}/config/database/pooler`));
  a.dbUrl = sessionPoolerUrl({ dbUser: pooler.db_user, dbHost: pooler.db_host, password: a.dbPassword, dbName: pooler.db_name });
  saveAnswers(a);
  ok(`Session pooler ${pooler.db_host}:5432`);

  console.log(dim('  Applying the migrations (supabase db push)…'));
  npx([SUPABASE_CLI, 'db', 'push', '--db-url', a.dbUrl, '--yes']);
  ok('migrations applied');

  // The keep-alive no longer signs in to Supabase (P1.3), so nothing here
  // needs the Email provider.
  await api.call('PATCH', `/v1/projects/${a.ref}/config/auth`, authConfig({ staging: a.staging }));
  ok('anonymous sign-in on, before_user_created hook wired'
    + (a.staging ? ', CAPTCHA on with Turnstile\'s TEST secret' : ''));

  const pg = await api.call('GET', `/v1/projects/${a.ref}/config/database/postgres`);
  // 1GB is the lowest value Supabase accepts (400 "Allowed values: >= 1GB",
  // seen 14/12/2026); it used to take 512MB.
  if (['1GB', '1024MB'].includes(pg?.max_wal_size)) {
    ok('max_wal_size already 1GB');
  } else {
    console.log(dim('  Lowering max_wal_size to 1GB (restarts the database for a few seconds)…'));
    // Flags go AFTER the subcommand: CLI 2.109.1 rejects `--project-ref`
    // and `--config` placed before it ("Unrecognized flag … in command supabase").
    npx([SUPABASE_CLI, 'postgres-config', 'update', '--project-ref', a.ref,
      '--config', 'max_wal_size=1GB', '--experimental'], { env: { SUPABASE_ACCESS_TOKEN: a.supabaseAccessToken } });
    ok('max_wal_size 1GB');
  }

  const bad = badGrants(await api.sql(GRANTS_CHECK_SQL));
  if (bad.length) fail(`Wrong table grants on: ${bad.join(', ')} (docs/DEPLOY.md §2.5). A migration is missing?`);
  ok('table grants (17 synced tables writable, 3 deny-all)');

  a.powersyncDbPassword ??= randomBytes(24).toString('base64url');
  saveAnswers(a);
  await api.sql(powersyncRoleSql(a.powersyncDbPassword));
  ok('powersync_role (replication, read-only)');
}

/** A Supabase access token, from the browser (Enter) or pasted. */
async function supabaseBrowserLogin() {
  for (let attempt = 0; attempt < 3; attempt++) {
    const pasted = await ask('  Supabase sign-in: just press Enter to open the browser (or paste an access token): ', { secret: true });
    if (pasted) {
      if (SUPABASE_TOKEN_RE.test(pasted)) return pasted;
      warn('That is not a Supabase access token (sbp_…).');
      continue;
    }
    const ecdh = createECDH('prime256v1');
    ecdh.generateKeys();
    const sessionId = randomUUID();
    const tokenName = `forkast_setup_${hostname().replace(/[^\w.-]/g, '')}_${Math.floor(Date.now() / 1000)}`;
    const url = supabaseLoginUrl({ sessionId, tokenName, publicKeyHex: ecdh.getPublicKey('hex', 'uncompressed') });
    console.log(dim(`  If the browser doesn't open, or is signed in to another Supabase account,\n  open this link (a private window works):\n  ${url}`));
    openBrowser(url);
    for (let tries = 0; tries < 3; tries++) {
      const code = await ask('  Type the verification code shown in the browser, then press Enter: ');
      if (!code) continue;
      const r = await http('GET', `https://api.supabase.com/platform/cli/login/${sessionId}?device_code=${encodeURIComponent(code)}`);
      if (!r.ok || !r.json?.access_token) { warn(`Supabase didn't accept the code (HTTP ${r.status}).`); continue; }
      let token;
      try { token = decryptSupabaseLoginToken(ecdh, r.json); } catch { token = ''; }
      if (SUPABASE_TOKEN_RE.test(token)) { ok(`signed in to Supabase (access token ${tokenName})`); return token; }
      warn('Could not read the token Supabase sent back.');
      break;
    }
    warn('Browser sign-in failed. Try again, or paste a token: supabase.com → Account → Access Tokens → Generate new token.');
  }
  fail('No Supabase access token.');
}

function openBrowser(url) {
  // No shell: the URL has `&`, which cmd.exe would split on.
  const [cmd, args] = process.platform === 'win32' ? ['rundll32', ['url.dll,FileProtocolHandler', url]]
    : process.platform === 'darwin' ? ['open', [url]] : ['xdg-open', [url]];
  try { spawnSync(cmd, args, { stdio: 'ignore', timeout: 10_000 }); } catch { /* the link is printed */ }
}

async function chooseOrCreateProject(a, api) {
  const projects = await api.call('GET', '/v1/projects');
  if (projects.length) {
    console.log(dim('  Your projects:'));
    for (const p of projects) console.log(dim(`    ${p.id}  ${p.name}  (${p.region})`));
    const pick = await ask('  Paste the ref of a project to reuse it, or just press Enter to create a new one: ');
    if (pick) {
      a.ref = pick.replace(/^https?:\/\//, '').split('.')[0];
      saveAnswers(a);
      return;
    }
  }
  const orgs = await api.call('GET', '/v1/organizations');
  let org = orgs[0];
  if (!org) {
    // A brand-new account has none (seen 15/12/2026): create it rather than
    // sending the user back to the dashboard. New organizations start on Free.
    org = await api.call('POST', '/v1/organizations', { name: 'forkast' });
    ok(`organization ${org.name} created`);
  }
  if (orgs.length > 1) {
    orgs.forEach((o, i) => console.log(dim(`    ${i + 1}. ${o.name}`)));
    org = orgs[Number(await ask('  Type the organization number, then press Enter: ')) - 1] ?? fail('No such organization.');
  }
  // No question: Frankfurt unless FORKAST_SUPABASE_REGION says otherwise.
  const region = process.env.FORKAST_SUPABASE_REGION || DEFAULT_SUPABASE_REGION;
  if (!region.startsWith('eu-')) warn(`${region} is not in the EU: Forkast keeps data in the EU (ADR-002/008).`);
  a.dbPassword ??= randomBytes(24).toString('base64url');
  saveAnswers(a); // before creating: the password must survive a crash right after
  const created = await api.call('POST', '/v1/projects', {
    name: a.staging ? 'forkast-staging' : 'forkast', organization_slug: org.slug ?? org.id, db_pass: a.dbPassword,
    region_selection: { type: 'specific', code: region },
  });
  a.ref = created.id ?? created.ref;
  a.createdProject = true;
  saveAnswers(a);
  ok(`project ${a.staging ? 'forkast-staging' : 'forkast'} created in ${region} (${a.ref})`);
}

/** A new project takes a minute or two; pooler and auth can lag behind the database. */
async function waitForProject(a, api) {
  const deadline = Date.now() + 15 * 60_000;
  let shown = false;
  for (;;) {
    const project = await api.call('GET', `/v1/projects/${a.ref}`);
    const health = project.status === 'ACTIVE_HEALTHY'
      ? await api.call('GET', `/v1/projects/${a.ref}/health?services=db,pooler,auth,rest`, undefined, { allow: [400, 404, 503] })
      : undefined;
    if (project.status === 'ACTIVE_HEALTHY' && health?.every((h) => h.status === 'ACTIVE_HEALTHY')) {
      if (shown) process.stdout.write('\n');
      return project;
    }
    if (['INACTIVE', 'INIT_FAILED', 'REMOVED', 'PAUSING'].includes(project.status)) {
      fail(`Project ${a.ref} is ${project.status}: resume or fix it in the dashboard, then re-run.`);
    }
    if (Date.now() > deadline) fail(`Project ${a.ref} still ${project.status} after 15 minutes. Re-run later.`);
    if (!shown) { process.stdout.write(dim('  Waiting for the project to come up')); shown = true; }
    process.stdout.write(dim('.'));
    await sleep(10_000);
  }
}

/**
 * PowerSync verifies Supabase tokens through JWKS, which is empty while the
 * project signs with the legacy HS256 secret. Rotate to an ES256 key; on a
 * project this script created, also retire the legacy secret and the legacy
 * JWT-based API keys (docs/DEPLOY.md §2.2), which nothing in Forkast uses.
 */
async function asymmetricSigning(a, api) {
  const base = `/v1/projects/${a.ref}/config/auth/signing-keys`;
  const list = async () => (await api.call('GET', base))?.keys ?? [];
  let keys = await list();
  const plan = signingPlan(keys);
  if (!plan.ok) {
    if (plan.importLegacy) await api.call('POST', `${base}/legacy`, undefined, { allow: [404, 409] });
    const id = plan.standbyId ?? (await api.call('POST', base, { algorithm: 'ES256', status: 'standby' })).id;
    await api.call('PATCH', `${base}/${id}`, { status: 'in_use' });
    keys = await list();
    ok('rotated to an ES256 JWT signing key');
  }
  if (a.createdProject) {
    // 422 = "already disabled": a re-run after a later step failed.
    await api.call('PUT', `/v1/projects/${a.ref}/api-keys/legacy?enabled=false`, undefined, { allow: [404, 422] });
    for (const k of keys.filter((k) => k.algorithm === 'HS256' && k.status === 'previously_used')) {
      await api.call('PATCH', `${base}/${k.id}`, { status: 'revoked' }, { allow: [400, 404] });
    }
  }
  for (let i = 0; i < 12; i++) {
    const jwks = await http('GET', `${a.supabaseUrl}/auth/v1/.well-known/jwks.json`);
    if (jwks.json?.keys?.length) { ok('asymmetric JWT signing keys (JWKS)'); return; }
    await sleep(5_000);
  }
  fail('JWKS still empty. Dashboard → Settings → JWT Keys: check the current key is ES256 (docs/DEPLOY.md §2.2), then re-run.');
}

async function powersync(a) {
  step('PowerSync');
  await need(a, 'powersyncAdminToken', 'PowerSync personal access token', {
    secret: true, hint: 'PowerSync dashboard → account menu → Personal access tokens → create',
  });
  const env = {
    PS_ADMIN_TOKEN: a.powersyncAdminToken,
    POWERSYNC_DATABASE_PASSWORD: a.powersyncDbPassword,
  };
  // The keep-alive's key pair: private half → GitHub secret, public half →
  // this instance's client auth. Kept across re-runs (.setup.local.json).
  if (!a.staging && !a.keepaliveJwk) {
    const pair = keepaliveKeyPair();
    a.keepaliveJwk = JSON.stringify(pair.privateJwk);
    a.keepalivePublicJwk = pair.publicJwk;
    saveAnswers(a);
  }
  const dir = mkdtempSync(join(tmpdir(), 'forkast-powersync-'));
  try {
    let name = a.staging ? 'forkast-staging' : 'forkast';
    let region = POWERSYNC_REGION;
    if (!a.powersyncInstanceId) {
      await choosePowerSyncInstance(a, env);
    }
    if (!a.powersyncInstanceId) {
      // Create it from a minimal service.yaml (name + region are fixed for life).
      writeFileSync(join(dir, 'service.yaml'), serviceYaml({ name, region, ref: a.ref, keepalivePublicJwk: a.keepalivePublicJwk }));
      npx([POWERSYNC_CLI, 'link', 'cloud', '--create', `--directory=${dir}`,
        `--project-id=${a.powersyncProjectId}`, `--org-id=${a.powersyncOrgId}`], { env, capture: true });
      const link = readFileSync(join(dir, 'cli.yaml'), 'utf8');
      a.powersyncInstanceId = link.match(/^instance_id:\s*['"]?([^'"\s]+)/m)?.[1]
        ?? fail('PowerSync created an instance but cli.yaml has no instance_id.');
      saveAnswers(a);
      ok(`instance created (${region}): ${a.powersyncInstanceId}`);
    } else {
      // An existing instance keeps its own name and region: overwrite only the
      // connection and the client auth.
      npx([POWERSYNC_CLI, 'pull', 'instance', `--directory=${dir}`, `--instance-id=${a.powersyncInstanceId}`, '--overwrite'],
        { env, capture: true });
      const pulled = existsSync(join(dir, 'service.yaml')) ? readFileSync(join(dir, 'service.yaml'), 'utf8') : '';
      ({ name = name, region = region } = readNameRegion(pulled));
    }
    a.powersyncUrl = `https://${a.powersyncInstanceId}.powersync.journeyapps.com`;
    saveAnswers(a);
    env.INSTANCE_ID = a.powersyncInstanceId;
    writeFileSync(join(dir, 'service.yaml'), serviceYaml({ name, region, ref: a.ref, keepalivePublicJwk: a.keepalivePublicJwk }));
    copyFileSync(join(ROOT, 'powersync', 'sync-rules.yaml'), join(dir, 'sync-config.yaml'));
    console.log(dim('  Deploying connection + auth + sync config (powersync deploy)…'));
    npx([POWERSYNC_CLI, 'deploy', `--directory=${dir}`, `--instance-id=${a.powersyncInstanceId}`], { env });
  } finally {
    rmSync(dir, { recursive: true, force: true }); // it held a password
  }
  ok(`instance ${a.powersyncUrl}: Supabase connection, Supabase Auth + keep-alive key, sync config`);
}

/** Pick the PowerSync project (and an existing instance, if the user wants one). */
async function choosePowerSyncInstance(a, env) {
  const out = npx([POWERSYNC_CLI, 'fetch', 'instances', '--output=json'], { env, capture: true, withStderr: true });
  // The CLI turns a refused token into a WARNING and an empty list (exit 0):
  // without this check that read as "no project" (BT-355, 15/12/2026).
  if (powersyncTokenRefused(`${out.stdout}\n${out.stderr}`)) {
    delete a.powersyncAdminToken;
    saveAnswers(a);
    fail('PowerSync refused the token (ACCESS_DENIED). Create a new personal access token in the PowerSync'
      + ' dashboard (account menu → Personal access tokens), copy its value, then re-run: it will ask for it again.');
  }
  const projects = powersyncProjects(out.stdout);
  if (!projects.length) {
    fail('Your PowerSync account has no project yet: dashboard → Create Project (keep the Production instance, region EU), then re-run.');
  }
  let p = projects[0];
  if (projects.length > 1) {
    projects.forEach((x, i) => console.log(dim(`    ${i + 1}. ${x.orgName} / ${x.projectName}`)));
    p = projects[Number(await ask('  Type the PowerSync project number, then press Enter: ')) - 1] ?? fail('No such project.');
  }
  a.powersyncProjectId = p.projectId;
  a.powersyncOrgId = p.orgId;
  // A new project always comes with an instance (the dashboard refuses one
  // without): use it when it is the only one, don't ask.
  if (!a.staging && p.instances.length === 1) {
    a.powersyncInstanceId = p.instances[0].id;
    ok(`using instance ${p.instances[0].name} (${p.instances[0].id}) of ${p.projectName}`);
  } else if (p.instances.length) {
    console.log(dim(`  Instances in ${p.projectName}:`));
    for (const i of p.instances) console.log(dim(`    ${i.id}  ${i.name}`));
    if (a.staging) console.log(dim('  Staging: pick an instance production does NOT use. Check by ID, not by name: production is the <id> in the app\'s <id>.powersync.journeyapps.com requests.'));
    const pick = await ask('  Paste the ID of an instance to reuse it, or just press Enter to create a new one: ');
    if (pick) a.powersyncInstanceId = pick.replace(/^https?:\/\//, '').split('.')[0];
  }
  saveAnswers(a);
}

async function cloudflare(a) {
  step('Cloudflare');
  await need(a, 'cloudflareApiToken', 'Cloudflare API token', {
    secret: true, hint: 'Cloudflare → My Profile → API Tokens → Create Token → template "Edit Cloudflare Workers"',
  });
  const cf = (path, method = 'GET', body = undefined) => http(method, `https://api.cloudflare.com/client/v4${path}`, {
    headers: { authorization: `Bearer ${a.cloudflareApiToken}` }, body,
  });
  if (!a.cloudflareAccountId) {
    const r = await cf('/accounts');
    const accounts = r.json?.result ?? [];
    if (accounts.length === 1) { a.cloudflareAccountId = accounts[0].id; saveAnswers(a); }
    else {
      for (const acc of accounts) console.log(dim(`    ${acc.id}  ${acc.name}`));
      await need(a, 'cloudflareAccountId', 'Cloudflare account ID (Workers & Pages overview)');
    }
  }
  const subPath = `/accounts/${a.cloudflareAccountId}/workers/subdomain`;
  let subdomain = (await cf(subPath)).json?.result?.subdomain;
  if (!subdomain) {
    // First Worker on this account: register the workers.dev subdomain.
    // No question: a random name, retried if taken. It only shows in the URL.
    let put;
    for (let i = 0; i < 3 && !subdomain; i++) {
      put = await cf(subPath, 'PUT', { subdomain: `forkast-${randomBytes(3).toString('hex')}` });
      subdomain = put.json?.result?.subdomain;
    }
    if (!subdomain) fail(`Could not register a workers.dev subdomain: ${put.text.slice(0, 300)}`);
    ok(`workers.dev subdomain ${subdomain} registered`);
  }
  const toml = readFileSync(join(ROOT, 'wrangler.toml'), 'utf8');
  a.workerName = workerName(toml, { staging: a.staging });
  a.appUrl = workerUrl(toml, subdomain, { staging: a.staging });
  saveAnswers(a);
  ok(`the app will live at ${a.appUrl}`);
}

function writeEnvJson(a) {
  const p = join(ROOT, a.staging ? 'env.staging.json' : 'env.json');
  writeFileSync(p, JSON.stringify({
    SUPABASE_URL: a.supabaseUrl,
    SUPABASE_ANON_KEY: a.publishableKey,
    POWERSYNC_URL: a.powersyncUrl,
    APP_URL: a.appUrl,
  }, null, 2) + '\n');
  const f = a.staging ? 'env.staging.json' : 'env.json';
  ok(`${f} written (local builds: flutter build web --dart-define-from-file=${f})`);
}

function gh(args, input) {
  return spawnSync('gh', args, {
    cwd: ROOT, input, encoding: 'utf8',
    stdio: [input === undefined ? 'inherit' : 'pipe', 'pipe', 'pipe'],
  });
}

const ghReady = () => have('gh') && gh(['auth', 'status']).status === 0;

/** Your own private repository: CI deploys from it with your secrets. */
async function githubRepo(a) {
  step('GitHub repository');
  if (!ghReady()) {
    warn('GitHub CLI missing or not logged in (`gh auth login`): skipping the repository and the secrets.');
    warn('docs/DEPLOY.md §1 and §6 describe doing both by hand.');
    return;
  }
  const origin = parseGitHubRemote(git(['remote', 'get-url', 'origin']).stdout);
  if (origin) {
    const full = `${origin.owner}/${origin.repo}`;
    const view = gh(['api', `repos/${full}`, '-q', '"\\(.permissions.admin) \\(.private)"']).stdout.trim();
    const [isAdmin, isPrivate] = view.split(' ');
    const perm = isAdmin === 'true' ? 'ADMIN' : '';
    // Admin is not enough: the public repository you cloned may be your own
    // (BT-355, 15/12/2026: the secrets landed on the public mirror). Secrets
    // and the deploy belong in a private repository.
    if (perm === 'ADMIN' && isPrivate === 'true') { a.repo = full; saveAnswers(a); ok(`using ${full}`); return; }
    if (perm === 'ADMIN') warn(`${full} is public: creating a private repository of your own instead (${full} becomes upstream).`);
  }
  // Staging lives next to production, in the same repository: never a new one.
  if (a.staging) fail('Staging needs `origin` to be your own repository (the one production deploys from), with admin rights.');
  const login = gh(['api', 'user', '-q', '.login']).stdout.trim();
  // No question: `forkast`, or `forkast-2`… if you already have one.
  let name = 'forkast';
  for (let n = 2; gh(['repo', 'view', `${login}/${name}`, '--json', 'name']).status === 0; n++) name = `forkast-${n}`;
  if (git(['rev-parse', '--is-shallow-repository']).stdout.trim() === 'true') {
    console.log(dim('  Fetching the full history (shallow clone)…'));
    if (git(['fetch', '--unshallow', 'origin']).status !== 0) fail('git fetch --unshallow failed.');
  }
  // Keep the original as `upstream`; `origin` becomes yours.
  if (origin) {
    const hasUpstream = git(['remote', 'get-url', 'upstream']).status === 0;
    git(hasUpstream ? ['remote', 'remove', 'origin'] : ['remote', 'rename', 'origin', 'upstream']);
  }
  const created = gh(['repo', 'create', name, '--private', '--source', '.', '--remote', 'origin']);
  if (created.status !== 0) fail(`gh repo create: ${created.stderr}`);
  a.repo = `${login}/${name}`;
  a.firstPush = true; // pushed after the secrets exist, or the first deploy fails
  saveAnswers(a);
  ok(`private repository ${a.repo} created (origin; the original is now upstream)`);
}

async function github(a) {
  step(a.staging ? 'GitHub: the staging Environment and its first deploy' : 'GitHub secrets and first deploy');
  const { secrets, envVars, repoVars } = githubTargets(a);
  if (!a.repo || !ghReady()) {
    warn('GitHub CLI missing or not logged in (`gh auth login`). Set these repository secrets by hand');
    warn('(Settings → Secrets and variables → Actions), then run the "Deploy" workflow from the Actions tab:');
    for (const k of Object.keys(secrets)) console.log(`    ${k}`);
    warn('Their values are in .setup.local.json and env.json.');
    return;
  }
  const repo = a.repo;
  if (a.staging) {
    // Creating an Environment is idempotent (PUT).
    const env = gh(['api', '-X', 'PUT', `repos/${repo}/environments/${STAGING_ENVIRONMENT}`, '--silent']);
    if (env.status !== 0) fail(`gh api environments/${STAGING_ENVIRONMENT}: ${env.stderr}`);
  }
  const where = a.staging ? ['--env', STAGING_ENVIRONMENT] : [];
  for (const [k, v] of Object.entries(secrets)) {
    const r = gh(['secret', 'set', k, '--repo', repo, ...where], v); // value on stdin, never in argv
    if (r.status !== 0) fail(`gh secret set ${k}: ${r.stderr}`);
  }
  ok(`${Object.keys(secrets).length} secrets set on ${repo}${a.staging ? ` (Environment ${STAGING_ENVIRONMENT})` : ''}`);
  for (const [k, v] of Object.entries(envVars)) {
    const r = gh(['variable', 'set', k, '--repo', repo, ...where, '--body', v]);
    if (r.status !== 0) fail(`gh variable set ${k}: ${r.stderr}`);
  }
  if (a.staging) {
    // Last: from here on every deploy also deploys staging, and the smoke set
    // tests it instead of production.
    for (const [k, v] of Object.entries(repoVars)) {
      const r = gh(['variable', 'set', k, '--repo', repo, '--body', v]);
      if (r.status !== 0) fail(`gh variable set ${k}: ${r.stderr}`);
    }
    ok(`STAGING_ENABLED on, FORKAST_URL → ${a.appUrl}: the smoke set now tests staging`);
    const run = gh(['workflow', 'run', 'deploy.yml', '--repo', repo, '--ref', 'main']);
    if (run.status !== 0) fail(`gh workflow run deploy.yml: ${run.stderr}`);
    ok(`deploy started (production + staging): https://github.com/${repo}/actions/workflows/deploy.yml`);
    return;
  }

  // No question about the browser smoke set: it is off unless you set the
  // FORKAST_URL variable yourself (docs/DEPLOY.md §6).

  if (a.firstPush) {
    const push = spawnSync('git', ['push', '-u', 'origin', 'HEAD:main'], { cwd: ROOT, stdio: 'inherit' });
    // A token without the `workflow` scope can't push .github/workflows/
    // ("refusing to allow an OAuth App to create or update workflow"): gh's
    // web login adds it when it sets up git over HTTPS, a pasted classic PAT
    // may not have it.
    if (push.status !== 0) {
      fail('git push to your new repository failed. If git says "without `workflow` scope", run'
        + ' `gh auth refresh -s workflow` (or give your token the workflow scope), then re-run.');
    }
    delete a.firstPush;
    saveAnswers(a);
  }
  // A push to main may already have started Deploy; start it only if not.
  const sha = git(['rev-parse', 'HEAD']).stdout.trim();
  let started = false;
  for (let i = 0; i < 4 && !started; i++) {
    await sleep(5_000);
    const runs = gh(['run', 'list', '--repo', repo, '--workflow', 'deploy.yml', '--json', 'headSha', '-L', '5']);
    started = runs.status === 0 && JSON.parse(runs.stdout || '[]').some((r) => r.headSha === sha);
  }
  const run = started ? { status: 0 } : gh(['workflow', 'run', 'deploy.yml', '--repo', repo, '--ref', 'main']);
  if (run.status !== 0) fail(`gh workflow run deploy.yml: ${run.stderr}`);
  ok(`first deploy started: https://github.com/${repo}/actions/workflows/deploy.yml (≈4 minutes)`);
  const ka = gh(['workflow', 'run', 'powersync-keepalive.yml', '--repo', repo, '--ref', 'main']);
  if (ka.status === 0) ok('keep-alive started once by hand (it then runs every Monday)');
}

async function gate(a, action) {
  if (!GATE_SQL[action]) fail('usage: node scripts/setup.mjs gate open|close|status');
  if (!a.supabaseAccessToken || !a.ref) fail('Run `node scripts/setup.mjs` first (no .setup.local.json).');
  const [row] = await mgmt(a).sql(GATE_SQL[action]);
  if (!row) fail('No bootstrap_gate row (a missing row counts as closed). See docs/DEPLOY.md §8.');
  ok(`bootstrap gate ${row.is_open ? 'OPEN: a new browser creates its own household'
    : 'CLOSED: new browsers get the "join with a code" screen'} (since ${row.updated_at})`);
}

// ──────────────────────────────────────────────────────────────── main

async function main() {
  let [cmd, arg, arg2] = process.argv.slice(2);
  if (Number(process.versions.node.split('.')[0]) < 20) fail('Node 20 or newer is required.');
  const staging = cmd === 'staging';
  if (staging) {
    ANSWERS = join(ROOT, STAGING_ANSWERS_FILE);
    [cmd, arg] = [arg, arg2]; // `staging gate status` works too
  }
  const a = loadAnswers();
  if (staging && !a.staging) { a.staging = true; saveAnswers(a); }
  if (cmd === 'gate') return gate(a, arg ?? 'status');
  if (cmd && cmd !== 'all') fail(`unknown command "${cmd}". Usage: node scripts/setup.mjs [staging] [gate open|close|status]`);

  console.log(bold(staging ? 'Forkast setup — STAGING' : 'Forkast setup') + dim(`  (answers kept in ${ANSWERS})`));
  await githubRepo(a);
  await supabase(a);
  await powersync(a);
  await cloudflare(a);
  step('Local config');
  writeEnvJson(a);
  await github(a);

  if (staging) {
    console.log(`\n${green(bold('Done.'))} When the deploy is green, the smoke set runs against ${a.appUrl}.`);
    console.log('  Its bootstrap gate stays open: only the smoke set uses it. docs/DEPLOY.md §14.');
    return;
  }
  console.log(`\n${green(bold('Done.'))} When the deploy is green:`);
  console.log(`  1. open ${a.appUrl} on your phone and add it to the home screen;`);
  console.log('  2. pair the other devices (Settings → pairing, docs/DEPLOY.md §8);');
  console.log(`  3. then close the door to strangers: ${bold('node scripts/setup.mjs gate close')}`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((e) => {
    console.error(`\n${red('✗')} ${e instanceof SetupError ? e.message : e.stack}`);
    console.error(dim('  Fix it and re-run: finished steps are skipped or repeated harmlessly.'));
    process.exit(1);
  });
}
