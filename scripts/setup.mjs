#!/usr/bin/env node
// Forkast — first install of your own instance, in one command.
//
//   node scripts/setup.mjs                 set up everything (interactive, re-runnable)
//   node scripts/setup.mjs gate close      after your devices are set up (docs/DEPLOY.md §8)
//   node scripts/setup.mjs gate open|status
//
// What still needs a browser (≈10 minutes, docs/DEPLOY.md "Fast path"): creating
// the free accounts and projects (Supabase, PowerSync, Cloudflare) and three
// tokens. Everything else that docs/DEPLOY.md §2–§7 used to do by hand is done
// here, through the services' own APIs and CLIs:
//
//   Supabase   API keys, Session pooler URI (password percent-encoded), all
//              migrations (`supabase db push`), anonymous sign-in + the
//              before_user_created hook, max_wal_size, the powersync_role, a
//              check of the table grants, the keep-alive user (no household)
//   PowerSync  database connection + Supabase auth + the sync config, deployed
//              with the official CLI (`powersync deploy`)
//   Cloudflare the Worker URL (APP_URL) from your workers.dev subdomain
//   GitHub     every Actions secret (`gh secret set`), then the first deploy
//              (`gh workflow run deploy.yml`): the app is built in CI, so you
//              don't need Flutter on your machine
//
// Every step is idempotent: re-run the script after fixing whatever stopped
// it. Answers and generated passwords are kept in .setup.local.json (git-
// ignored, readable only by you), so a re-run asks nothing twice.
//
// Requirements: Node ≥ 20, and the GitHub CLI (`gh`, logged in) for the last
// step; without it the script prints the secrets to paste by hand.
// No dependencies: run it straight from a clone, no `npm install`.

import { spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import {
  chmodSync, copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const ANSWERS = join(ROOT, '.setup.local.json');

// Same pins as the workflows (deploy.yml, db-tests.yml): a CLI release can't
// change what the setup does without an explicit bump here and there.
export const SUPABASE_CLI = 'supabase@2.109.1';
export const POWERSYNC_CLI = 'powersync@0.10.6';
export const HOOK_URI = 'pg-functions://postgres/public/hook_before_user_created';
export const KEEPALIVE_EMAIL = 'powersync-keepalive@forkast.invalid';
// Deny-all on purpose (pairing, bootstrap gate): the only public tables the app
// role must NOT be able to write (docs/DEPLOY.md §2.5, pgTAP Group 13).
export const DENY_ALL_TABLES = ['bootstrap_gate', 'pairing_attempt', 'pairing_code'];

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

/** The PowerSync service config: Supabase as source, Supabase Auth (JWKS) for clients. */
export function serviceYaml({ name, region, ref }) {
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
`;
}

/** Worker URL: `<worker name in wrangler.toml>.<subdomain>.workers.dev`. */
export function workerUrl(wranglerToml, subdomain) {
  const name = wranglerToml.match(/^name\s*=\s*"([^"]+)"/m)?.[1];
  if (!name) throw new Error('no `name = "…"` in wrangler.toml');
  return `https://${name}.${subdomain}.workers.dev`;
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
  while (!v) v = await ask(`  ${question}: `, opts);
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
  const call = async (method, path, body) => {
    const r = await http(method, `https://api.supabase.com${path}`, {
      headers: { authorization: `Bearer ${a.supabaseAccessToken}` }, body,
    });
    if (!r.ok) fail(`Supabase API ${method} ${path} → HTTP ${r.status}: ${r.text.slice(0, 300)}`);
    return r.json;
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
function npx(args, { env = {}, cwd = ROOT, capture = false } = {}) {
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
  return r.stdout ?? '';
}

function have(cmd) {
  const r = spawnSync(cmd, ['--version'], { shell: process.platform === 'win32', stdio: 'ignore' });
  return r.status === 0;
}

// ──────────────────────────────────────────────────────────────── the steps

async function supabase(a) {
  step('Supabase');
  await need(a, 'supabaseAccessToken', 'Supabase access token', {
    secret: true, hint: 'supabase.com → Account → Access Tokens → Generate new token',
  });
  const api = mgmt(a);
  if (!a.ref) {
    const projects = await api.call('GET', '/v1/projects');
    if (projects.length) {
      console.log(dim('  Your projects:'));
      for (const p of projects) console.log(dim(`    ${p.id}  ${p.name}  (${p.region})`));
    }
  }
  await need(a, 'ref', 'Project ref (the <ref> in https://<ref>.supabase.co)', {
    parse: (v) => v.replace(/^https?:\/\//, '').split('.')[0],
  });
  const project = await api.call('GET', `/v1/projects/${a.ref}`);
  ok(`project ${project.name} (${project.region})`);
  if (!String(project.region).startsWith('eu-')) {
    warn(`region ${project.region} is not in the EU: Forkast keeps data in the EU (ADR-002/008). Continuing anyway.`);
  }
  a.supabaseUrl = `https://${a.ref}.supabase.co`;

  // Keys: the publishable key ships in the app; the secret one stays on this
  // machine (keep-alive user creation) and is never written to a GitHub secret.
  const keys = pickApiKeys(await api.call('GET', `/v1/projects/${a.ref}/api-keys?reveal=true`));
  if (!keys.publishable || !keys.secret) {
    fail('No publishable/secret API key on the project. Dashboard → Settings → API Keys → create them, then re-run.');
  }
  a.publishableKey = keys.publishable;
  ok('publishable and secret API keys');

  // JWT signing: PowerSync verifies Supabase tokens through JWKS, which is empty
  // while the project still signs with the legacy HS256 secret.
  const jwks = await http('GET', `${a.supabaseUrl}/auth/v1/.well-known/jwks.json`);
  if (!jwks.json?.keys?.length) {
    fail('The project still signs tokens with the legacy JWT secret. Dashboard → Settings → JWT Keys → '
      + '"Migrate JWT secret", then "Rotate keys" (docs/DEPLOY.md §2.2), then re-run.');
  }
  ok('asymmetric JWT signing keys (JWKS)');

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

  // Anonymous sign-in on (every device starts anonymous), sign-ups left on
  // (anonymous sign-in checks the same flag), and the hook that refuses every
  // non-anonymous sign-up (migration 00028). Email stays on: the keep-alive
  // identity signs in with a password.
  await api.call('PATCH', `/v1/projects/${a.ref}/config/auth`, {
    external_anonymous_users_enabled: true,
    disable_signup: false,
    hook_before_user_created_enabled: true,
    hook_before_user_created_uri: HOOK_URI,
  });
  ok('anonymous sign-in on, before_user_created hook wired');

  const pg = await api.call('GET', `/v1/projects/${a.ref}/config/database/postgres`);
  if (pg?.max_wal_size === '512MB') {
    ok('max_wal_size already 512MB');
  } else {
    console.log(dim('  Lowering max_wal_size to 512MB (restarts the database for a few seconds)…'));
    npx([SUPABASE_CLI, '--experimental', '--project-ref', a.ref, 'postgres-config', 'update',
      '--config', 'max_wal_size=512MB'], { env: { SUPABASE_ACCESS_TOKEN: a.supabaseAccessToken } });
    ok('max_wal_size 512MB');
  }

  const bad = badGrants(await api.sql(GRANTS_CHECK_SQL));
  if (bad.length) fail(`Wrong table grants on: ${bad.join(', ')} (docs/DEPLOY.md §2.5). A migration is missing?`);
  ok('table grants (17 synced tables writable, 3 deny-all)');

  a.powersyncDbPassword ??= randomBytes(24).toString('base64url');
  saveAnswers(a);
  await api.sql(powersyncRoleSql(a.powersyncDbPassword));
  ok('powersync_role (replication, read-only)');

  await keepAliveUser(a, keys.secret, api);
}

async function keepAliveUser(a, secretKey, api) {
  a.keepalivePassword ??= randomBytes(27).toString('base64url');
  saveAnswers(a);
  const headers = { apikey: secretKey };
  const created = await http('POST', `${a.supabaseUrl}/auth/v1/admin/users`, {
    headers, body: { email: KEEPALIVE_EMAIL, password: a.keepalivePassword, email_confirm: true },
  });
  if (!created.ok) {
    // Already there (a re-run): make sure the password is the one we keep.
    const [row] = await api.sql(`SELECT id FROM auth.users WHERE email = '${KEEPALIVE_EMAIL}';`);
    if (!row) fail(`Could not create the keep-alive user: HTTP ${created.status} ${created.text.slice(0, 200)}`);
    const upd = await http('PUT', `${a.supabaseUrl}/auth/v1/admin/users/${row.id}`, {
      headers, body: { password: a.keepalivePassword, email_confirm: true },
    });
    if (!upd.ok) fail(`Could not update the keep-alive user: HTTP ${upd.status} ${upd.text.slice(0, 200)}`);
  }
  const [check] = await api.sql(`SELECT u.email_confirmed_at IS NOT NULL AS confirmed,
    (SELECT count(*) FROM public.membership m WHERE m.device_id = u.id)::int AS memberships
    FROM auth.users u WHERE u.email = '${KEEPALIVE_EMAIL}';`);
  if (!check?.confirmed || check.memberships !== 0) {
    fail(`The keep-alive user must be confirmed and in no household (got ${JSON.stringify(check)}).`);
  }
  ok(`keep-alive user ${KEEPALIVE_EMAIL} (confirmed, no household)`);
}

async function powersync(a) {
  step('PowerSync');
  await need(a, 'powersyncAdminToken', 'PowerSync personal access token', {
    secret: true, hint: 'PowerSync dashboard → account menu → Personal access tokens → create',
  });
  await need(a, 'powersyncInstanceId', 'PowerSync instance ID', {
    hint: 'PowerSync dashboard → your project → the instance (Free plan, EU region if offered) → its ID',
    parse: (v) => v.replace(/^https?:\/\//, '').split('.')[0],
  });
  a.powersyncUrl = `https://${a.powersyncInstanceId}.powersync.journeyapps.com`;
  saveAnswers(a);

  const env = {
    PS_ADMIN_TOKEN: a.powersyncAdminToken,
    INSTANCE_ID: a.powersyncInstanceId,
    POWERSYNC_DATABASE_PASSWORD: a.powersyncDbPassword,
  };
  const dir = mkdtempSync(join(tmpdir(), 'forkast-powersync-'));
  try {
    // name and region can't change after an instance's first deploy: keep the
    // instance's own, overwrite only the connection and the client auth.
    npx([POWERSYNC_CLI, 'pull', 'instance', `--directory=${dir}`, `--instance-id=${a.powersyncInstanceId}`, '--overwrite'],
      { env, capture: true });
    const pulled = existsSync(join(dir, 'service.yaml')) ? readFileSync(join(dir, 'service.yaml'), 'utf8') : '';
    const { name = 'forkast', region = 'eu' } = readNameRegion(pulled);
    writeFileSync(join(dir, 'service.yaml'), serviceYaml({ name, region, ref: a.ref }));
    copyFileSync(join(ROOT, 'powersync', 'sync-rules.yaml'), join(dir, 'sync-config.yaml'));
    console.log(dim('  Deploying connection + auth + sync config (powersync deploy)…'));
    npx([POWERSYNC_CLI, 'deploy', `--directory=${dir}`, `--instance-id=${a.powersyncInstanceId}`], { env });
  } finally {
    rmSync(dir, { recursive: true, force: true }); // it held a password
  }
  ok(`instance ${a.powersyncUrl}: Supabase connection, Supabase Auth, sync config`);
}

async function cloudflare(a) {
  step('Cloudflare');
  await need(a, 'cloudflareApiToken', 'Cloudflare API token', {
    secret: true, hint: 'Cloudflare → My Profile → API Tokens → Create Token → template "Edit Cloudflare Workers"',
  });
  const cf = async (path) => {
    const r = await http('GET', `https://api.cloudflare.com/client/v4${path}`, {
      headers: { authorization: `Bearer ${a.cloudflareApiToken}` },
    });
    return r;
  };
  if (!a.cloudflareAccountId) {
    const r = await cf('/accounts');
    const accounts = r.json?.result ?? [];
    if (accounts.length === 1) { a.cloudflareAccountId = accounts[0].id; saveAnswers(a); }
    else {
      for (const acc of accounts) console.log(dim(`    ${acc.id}  ${acc.name}`));
      await need(a, 'cloudflareAccountId', 'Cloudflare account ID (Workers & Pages overview)');
    }
  }
  const sub = await cf(`/accounts/${a.cloudflareAccountId}/workers/subdomain`);
  const subdomain = sub.json?.result?.subdomain;
  if (!subdomain) {
    fail('No workers.dev subdomain yet. Cloudflare → Workers & Pages → register one, then re-run.');
  }
  a.appUrl = workerUrl(readFileSync(join(ROOT, 'wrangler.toml'), 'utf8'), subdomain);
  saveAnswers(a);
  ok(`the app will live at ${a.appUrl}`);
}

function writeEnvJson(a) {
  const p = join(ROOT, 'env.json');
  writeFileSync(p, JSON.stringify({
    SUPABASE_URL: a.supabaseUrl,
    SUPABASE_ANON_KEY: a.publishableKey,
    POWERSYNC_URL: a.powersyncUrl,
    APP_URL: a.appUrl,
  }, null, 2) + '\n');
  ok('env.json written (local builds: flutter build web --dart-define-from-file=env.json)');
}

function secretsFor(a) {
  return {
    SUPABASE_DB_URL: a.dbUrl,
    SUPABASE_URL: a.supabaseUrl,
    SUPABASE_ANON_KEY: a.publishableKey,
    POWERSYNC_URL: a.powersyncUrl,
    POWERSYNC_ADMIN_TOKEN: a.powersyncAdminToken,
    POWERSYNC_INSTANCE_ID: a.powersyncInstanceId,
    APP_URL: a.appUrl,
    CLOUDFLARE_API_TOKEN: a.cloudflareApiToken,
    CLOUDFLARE_ACCOUNT_ID: a.cloudflareAccountId,
    POWERSYNC_KEEPALIVE_EMAIL: KEEPALIVE_EMAIL,
    POWERSYNC_KEEPALIVE_PASSWORD: a.keepalivePassword,
  };
}

function gh(args, input) {
  return spawnSync('gh', args, {
    cwd: ROOT, input, encoding: 'utf8', shell: process.platform === 'win32',
    stdio: [input === undefined ? 'inherit' : 'pipe', 'pipe', 'pipe'],
  });
}

async function github(a) {
  step('GitHub');
  const secrets = secretsFor(a);
  if (!have('gh') || gh(['auth', 'status']).status !== 0) {
    warn('GitHub CLI missing or not logged in (`gh auth login`). Set these repository secrets by hand');
    warn('(Settings → Secrets and variables → Actions), then run the "Deploy" workflow from the Actions tab:');
    for (const k of Object.keys(secrets)) console.log(`    ${k}`);
    warn('Their values are in .setup.local.json and env.json.');
    return;
  }
  const repo = gh(['repo', 'view', '--json', 'nameWithOwner', '-q', '.nameWithOwner']).stdout.trim();
  if (!repo) fail('Run the script inside your clone, with `origin` pointing at your GitHub repository.');
  for (const [k, v] of Object.entries(secrets)) {
    const r = gh(['secret', 'set', k, '--repo', repo], v); // value on stdin, never in argv
    if (r.status !== 0) fail(`gh secret set ${k}: ${r.stderr}`);
  }
  ok(`${Object.keys(secrets).length} secrets set on ${repo}`);

  // The smoke set creates households: it needs the bootstrap gate open on the
  // instance it tests (docs/DEPLOY.md §6). Off by default.
  const smoke = (await ask('  Run the browser smoke tests against this instance after each deploy? [y/N] ')).toLowerCase();
  if (smoke === 'y' || smoke === 'yes') {
    gh(['variable', 'set', 'FORKAST_URL', '--repo', repo, '--body', a.appUrl]);
    ok('FORKAST_URL set: the smoke set will run after each deploy');
  }

  const run = gh(['workflow', 'run', 'deploy.yml', '--repo', repo, '--ref', 'main']);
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
  const [cmd, arg] = process.argv.slice(2);
  if (Number(process.versions.node.split('.')[0]) < 20) fail('Node 20 or newer is required.');
  const a = loadAnswers();
  if (cmd === 'gate') return gate(a, arg ?? 'status');
  if (cmd && cmd !== 'all') fail(`unknown command "${cmd}". Usage: node scripts/setup.mjs [gate open|close|status]`);

  console.log(bold('Forkast setup') + dim(`  (answers kept in ${ANSWERS})`));
  await supabase(a);
  await powersync(a);
  await cloudflare(a);
  step('Local config');
  writeEnvJson(a);
  await github(a);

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
