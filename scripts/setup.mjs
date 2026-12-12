#!/usr/bin/env node
// Forkast — first install of your own instance, in one command.
//
//   node scripts/setup.mjs                 set up everything (interactive, re-runnable)
//   node scripts/setup.mjs gate close      after your devices are set up (docs/DEPLOY.md §8)
//   node scripts/setup.mjs gate open|status
//
// What still needs a browser (≈5 minutes, docs/DEPLOY.md §0): signing up to
// Supabase, PowerSync and Cloudflare, one PowerSync project, and one token per
// service. None of the three lets an API create an account or a token.
// Everything else is done here, through the services' own APIs and CLIs:
//
//   GitHub     your own private repository (`gh repo create`), unless `origin`
//              already is one of yours
//   Supabase   the project (EU region, generated database password), asymmetric
//              JWT signing keys, API keys, Session pooler URI, all migrations
//              (`supabase db push`), anonymous sign-in + the before_user_created
//              hook, max_wal_size, the powersync_role, a check of the table
//              grants, the keep-alive user (no household)
//   PowerSync  the instance (EU), database connection + Supabase auth + the
//              sync config, deployed with the official CLI (`powersync deploy`)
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
// Frankfurt. Any EU region works (ADR-002/008); the script asks.
export const DEFAULT_SUPABASE_REGION = 'eu-central-1';
export const POWERSYNC_REGION = 'eu';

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

/** owner/repo of a GitHub remote URL (https or ssh), or undefined. */
export function parseGitHubRemote(url) {
  const m = String(url ?? '').trim().match(/github\.com[:/]([^/\s]+)\/([^/\s]+?)(?:\.git)?\/?$/);
  return m ? { owner: m[1], repo: m[2] } : undefined;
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

function git(args) {
  return spawnSync('git', args, { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

const sleep = (ms) => new Promise((res) => setTimeout(res, ms));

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
  if (!a.ref) await chooseOrCreateProject(a, api);
  const project = await waitForProject(a, api);
  ok(`project ${project.name} (${project.region})`);
  if (!String(project.region).startsWith('eu-')) {
    warn(`region ${project.region} is not in the EU: Forkast keeps data in the EU (ADR-002/008). Continuing anyway.`);
  }
  a.supabaseUrl = `https://${a.ref}.supabase.co`;

  // Keys: the publishable key ships in the app; the secret one stays on this
  // machine (keep-alive user creation) and is never written to a GitHub secret.
  const keysPath = `/v1/projects/${a.ref}/api-keys`;
  let keys = pickApiKeys(await api.call('GET', `${keysPath}?reveal=true`));
  if (!keys.publishable) await api.call('POST', keysPath, { type: 'publishable', name: 'forkast_app' });
  if (!keys.secret) await api.call('POST', keysPath, { type: 'secret', name: 'forkast_setup' });
  keys = pickApiKeys(await api.call('GET', `${keysPath}?reveal=true`));
  if (!keys.publishable || !keys.secret) fail('Could not read or create the publishable/secret API keys.');
  a.publishableKey = keys.publishable;
  ok('publishable and secret API keys');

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

async function chooseOrCreateProject(a, api) {
  const projects = await api.call('GET', '/v1/projects');
  if (projects.length) {
    console.log(dim('  Your projects:'));
    for (const p of projects) console.log(dim(`    ${p.id}  ${p.name}  (${p.region})`));
    const pick = await ask('  Project ref to use, or Enter to create a new project: ');
    if (pick) {
      a.ref = pick.replace(/^https?:\/\//, '').split('.')[0];
      saveAnswers(a);
      return;
    }
  }
  const orgs = await api.call('GET', '/v1/organizations');
  if (!orgs.length) fail('Your Supabase account has no organization: create one in the dashboard, then re-run.');
  let org = orgs[0];
  if (orgs.length > 1) {
    orgs.forEach((o, i) => console.log(dim(`    ${i + 1}. ${o.name}`)));
    org = orgs[Number(await ask('  Organization number: ')) - 1] ?? fail('No such organization.');
  }
  const region = (await ask(`  Region [${DEFAULT_SUPABASE_REGION}]: `)) || DEFAULT_SUPABASE_REGION;
  if (!region.startsWith('eu-')) warn(`${region} is not in the EU: Forkast keeps data in the EU (ADR-002/008).`);
  a.dbPassword ??= randomBytes(24).toString('base64url');
  saveAnswers(a); // before creating: the password must survive a crash right after
  const created = await api.call('POST', '/v1/projects', {
    name: 'forkast', organization_slug: org.slug, db_pass: a.dbPassword,
    region_selection: { type: 'specific', code: region },
  });
  a.ref = created.id ?? created.ref;
  a.createdProject = true;
  saveAnswers(a);
  ok(`project forkast created in ${region} (${a.ref})`);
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
    await api.call('PUT', `/v1/projects/${a.ref}/api-keys/legacy?enabled=false`, undefined, { allow: [404] });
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
  const env = {
    PS_ADMIN_TOKEN: a.powersyncAdminToken,
    POWERSYNC_DATABASE_PASSWORD: a.powersyncDbPassword,
  };
  const dir = mkdtempSync(join(tmpdir(), 'forkast-powersync-'));
  try {
    let name = 'forkast';
    let region = POWERSYNC_REGION;
    if (!a.powersyncInstanceId) {
      await choosePowerSyncInstance(a, env);
    }
    if (!a.powersyncInstanceId) {
      // Create it from a minimal service.yaml (name + region are fixed for life).
      writeFileSync(join(dir, 'service.yaml'), serviceYaml({ name, region, ref: a.ref }));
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
    writeFileSync(join(dir, 'service.yaml'), serviceYaml({ name, region, ref: a.ref }));
    copyFileSync(join(ROOT, 'powersync', 'sync-rules.yaml'), join(dir, 'sync-config.yaml'));
    console.log(dim('  Deploying connection + auth + sync config (powersync deploy)…'));
    npx([POWERSYNC_CLI, 'deploy', `--directory=${dir}`, `--instance-id=${a.powersyncInstanceId}`], { env });
  } finally {
    rmSync(dir, { recursive: true, force: true }); // it held a password
  }
  ok(`instance ${a.powersyncUrl}: Supabase connection, Supabase Auth, sync config`);
}

/** Pick the PowerSync project (and an existing instance, if the user wants one). */
async function choosePowerSyncInstance(a, env) {
  const out = npx([POWERSYNC_CLI, 'fetch', 'instances', '--output=json'], { env, capture: true });
  const projects = powersyncProjects(out);
  if (!projects.length) {
    fail('Your PowerSync account has no project yet: dashboard → create a project (no instance needed), then re-run.');
  }
  let p = projects[0];
  if (projects.length > 1) {
    projects.forEach((x, i) => console.log(dim(`    ${i + 1}. ${x.orgName} / ${x.projectName}`)));
    p = projects[Number(await ask('  PowerSync project number: ')) - 1] ?? fail('No such project.');
  }
  a.powersyncProjectId = p.projectId;
  a.powersyncOrgId = p.orgId;
  if (p.instances.length) {
    console.log(dim(`  Instances in ${p.projectName}:`));
    for (const i of p.instances) console.log(dim(`    ${i.id}  ${i.name}`));
    const pick = await ask('  Instance ID to use, or Enter to create a new one: ');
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
    const proposal = `forkast-${randomBytes(3).toString('hex')}`;
    const wanted = (await ask(`  Choose your workers.dev subdomain [${proposal}]: `)) || proposal;
    const put = await cf(subPath, 'PUT', { subdomain: wanted });
    subdomain = put.json?.result?.subdomain;
    if (!subdomain) fail(`Could not register ${wanted}.workers.dev: ${put.text.slice(0, 300)}`);
    ok(`workers.dev subdomain ${subdomain} registered`);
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
    const perm = gh(['repo', 'view', full, '--json', 'viewerPermission', '-q', '.viewerPermission']).stdout.trim();
    if (perm === 'ADMIN') { a.repo = full; saveAnswers(a); ok(`using ${full}`); return; }
  }
  const login = gh(['api', 'user', '-q', '.login']).stdout.trim();
  const name = (await ask('  Name for your new private repository [forkast]: ')) || 'forkast';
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
  step('GitHub secrets and first deploy');
  const secrets = secretsFor(a);
  if (!a.repo || !ghReady()) {
    warn('GitHub CLI missing or not logged in (`gh auth login`). Set these repository secrets by hand');
    warn('(Settings → Secrets and variables → Actions), then run the "Deploy" workflow from the Actions tab:');
    for (const k of Object.keys(secrets)) console.log(`    ${k}`);
    warn('Their values are in .setup.local.json and env.json.');
    return;
  }
  const repo = a.repo;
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

  if (a.firstPush) {
    const push = spawnSync('git', ['push', '-u', 'origin', 'HEAD:main'], { cwd: ROOT, stdio: 'inherit' });
    if (push.status !== 0) fail('git push to your new repository failed.');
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
  const [cmd, arg] = process.argv.slice(2);
  if (Number(process.versions.node.split('.')[0]) < 20) fail('Node 20 or newer is required.');
  const a = loadAnswers();
  if (cmd === 'gate') return gate(a, arg ?? 'status');
  if (cmd && cmd !== 'all') fail(`unknown command "${cmd}". Usage: node scripts/setup.mjs [gate open|close|status]`);

  console.log(bold('Forkast setup') + dim(`  (answers kept in ${ANSWERS})`));
  await githubRepo(a);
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
