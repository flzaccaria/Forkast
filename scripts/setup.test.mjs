// node --test scripts/setup.test.mjs — pure helpers of scripts/setup.mjs (no network).
import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  badGrants, DENY_ALL_TABLES, GATE_SQL, parseGitHubRemote, pickApiKeys, pickPooler,
  keepaliveKeyPair, powersyncProjects, powersyncRoleSql, readNameRegion, serviceYaml, sessionPoolerUrl,
  signingPlan, workerUrl, workerName, authConfig, githubTargets,
  TURNSTILE_TEST_SECRET, TURNSTILE_TEST_SITE_KEY,
  decryptSupabaseLoginToken, powersyncTokenRefused, supabaseLoginUrl, SUPABASE_TOKEN_RE,
} from './setup.mjs';
import { createCipheriv, createECDH, randomBytes } from 'node:crypto';

test('session pooler URL: port 5432 and a percent-encoded password', () => {
  const url = sessionPoolerUrl({
    dbUser: 'postgres.abcd', dbHost: 'aws-0-eu-central-1.pooler.supabase.com', password: 'p@ss:w/rd#%',
  });
  assert.equal(url, 'postgresql://postgres.abcd:p%40ss%3Aw%2Frd%23%25@aws-0-eu-central-1.pooler.supabase.com:5432/postgres');
  assert.doesNotThrow(() => new URL(url));
});

test('pooler: the PRIMARY entry wins, a single object is accepted', () => {
  const primary = { database_type: 'PRIMARY', db_host: 'p' };
  assert.equal(pickPooler([{ database_type: 'READ_REPLICA', db_host: 'r' }, primary]), primary);
  assert.equal(pickPooler(primary), primary);
});

test('api keys: publishable and secret by type', () => {
  const k = pickApiKeys([
    { type: 'legacy', api_key: 'eyJ' },
    { type: 'publishable', api_key: 'sb_publishable_x' },
    { type: 'secret', api_key: 'sb_secret_y' },
  ]);
  assert.deepEqual(k, { publishable: 'sb_publishable_x', secret: 'sb_secret_y' });
  assert.deepEqual(pickApiKeys([]), { publishable: undefined, secret: undefined });
});

test('service.yaml keeps the pulled name/region and never inlines the password', () => {
  const pulled = '_type: cloud\nname: "My instance"\nregion: eu # fixed\nreplication: {}\n';
  const { name, region } = readNameRegion(pulled);
  assert.deepEqual({ name, region }, { name: 'My instance', region: 'eu' });
  const y = serviceYaml({ name, region, ref: 'abcd' });
  assert.match(y, /name: "My instance"/);
  assert.match(y, /uri: postgresql:\/\/powersync_role@db\.abcd\.supabase\.co:5432\/postgres/);
  assert.match(y, /secret: !env POWERSYNC_DATABASE_PASSWORD/);
  assert.match(y, /jwks_uri: https:\/\/abcd\.supabase\.co\/auth\/v1\/\.well-known\/jwks\.json/);
  assert.match(y, /supabase: true/);
  assert.doesNotMatch(y, /jwks:/, 'no inline key unless one is given');
});

test('service.yaml carries the keep-alive PUBLIC key inline, never the private half', () => {
  const { privateJwk, publicJwk } = keepaliveKeyPair('forkast-keepalive-test');
  assert.equal(privateJwk.kid, 'forkast-keepalive-test');
  assert.equal(typeof privateJwk.d, 'string');
  assert.equal(publicJwk.d, undefined);
  const y = serviceYaml({ name: 'n', region: 'eu', ref: 'abcd', keepalivePublicJwk: { ...publicJwk, d: 'leak?' } });
  assert.match(y, /jwks_uri: https:\/\/abcd\.supabase\.co/);
  assert.match(y, /\n {2}jwks:\n {4}keys:\n {6}- \{"kty":"EC","crv":"P-256"/);
  assert.match(y, /"kid":"forkast-keepalive-test","alg":"ES256"/);
  assert.doesNotMatch(y, /leak\?|"d"/);
});

test('worker URL from wrangler.toml name + workers.dev subdomain', () => {
  assert.equal(workerUrl('name = "forkast"\nmain = "worker/index.js"\n', 'alice'), 'https://forkast.alice.workers.dev');
  assert.throws(() => workerUrl('main = "x"', 'alice'));
});

test('staging: its own Worker name and URL, never production\'s', () => {
  const toml = 'name = "forkast"\nmain = "worker/index.js"\n';
  assert.equal(workerName(toml), 'forkast');
  assert.equal(workerName(toml, { staging: true }), 'forkast-staging');
  assert.equal(workerUrl(toml, 'alice', { staging: true }), 'https://forkast-staging.alice.workers.dev');
});

test('auth config: CAPTCHA with the Turnstile TEST secret on staging only', () => {
  const prod = authConfig();
  assert.equal(prod.external_anonymous_users_enabled, true);
  assert.equal('security_captcha_enabled' in prod, false, 'setup must never touch production\'s CAPTCHA');
  const st = authConfig({ staging: true });
  assert.equal(st.security_captcha_enabled, true);
  assert.equal(st.security_captcha_provider, 'turnstile');
  assert.equal(st.security_captcha_secret, TURNSTILE_TEST_SECRET);
  assert.equal(st.hook_before_user_created_enabled, true);
});

test('GitHub targets: production → repo secrets (+ keep-alive); staging → its Environment + the switch', () => {
  const base = {
    dbUrl: 'db', supabaseUrl: 'su', publishableKey: 'pk', powersyncUrl: 'pu', powersyncAdminToken: 'pt',
    powersyncInstanceId: 'pi', appUrl: 'https://forkast-staging.alice.workers.dev', cloudflareApiToken: 'ct',
    cloudflareAccountId: 'ca', keepaliveJwk: '{"k":1}', workerName: 'forkast-staging',
  };
  const prod = githubTargets(base);
  assert.equal(prod.secrets.POWERSYNC_KEEPALIVE_JWK, '{"k":1}');
  assert.deepEqual(prod.envVars, {});
  assert.deepEqual(prod.repoVars, {});
  const st = githubTargets({ ...base, staging: true });
  assert.equal('POWERSYNC_KEEPALIVE_JWK' in st.secrets, false);
  assert.equal(st.secrets.SUPABASE_DB_URL, 'db');
  assert.deepEqual(st.envVars, { WORKER_NAME: 'forkast-staging', TURNSTILE_SITE_KEY: TURNSTILE_TEST_SITE_KEY });
  assert.deepEqual(st.repoVars, { STAGING_ENABLED: 'true', FORKAST_URL: base.appUrl });
});

test('powersync_role SQL: idempotent and quote-safe', () => {
  const sql = powersyncRoleSql("it's");
  assert.match(sql, /IF EXISTS \(SELECT 1 FROM pg_roles WHERE rolname = 'powersync_role'\)/);
  assert.match(sql, /quote_literal\('it''s'\)/);
  assert.match(sql, /REPLICATION BYPASSRLS LOGIN/);
});

test('grants: synced tables writable, deny-all tables not', () => {
  const good = [
    { table_name: 'dish', app_can_write: true },
    ...DENY_ALL_TABLES.map((t) => ({ table_name: t, app_can_write: false })),
  ];
  assert.deepEqual(badGrants(good), []);
  assert.deepEqual(badGrants([
    { table_name: 'dish', app_can_write: false },
    { table_name: 'pairing_code', app_can_write: true },
  ]), ['dish', 'pairing_code']);
});

test('gate SQL touches only the single gate row', () => {
  assert.match(GATE_SQL.close, /SET is_open = false/);
  assert.match(GATE_SQL.open, /SET is_open = true/);
  assert.match(GATE_SQL.status, /^SELECT/);
});

test('GitHub remotes: https and ssh, with or without .git', () => {
  const want = { owner: 'alice', repo: 'forkast' };
  assert.deepEqual(parseGitHubRemote('https://github.com/alice/forkast.git\n'), want);
  assert.deepEqual(parseGitHubRemote('https://github.com/alice/forkast'), want);
  assert.deepEqual(parseGitHubRemote('git@github.com:alice/forkast.git'), want);
  assert.equal(parseGitHubRemote(''), undefined);
  assert.equal(parseGitHubRemote('https://gitlab.com/alice/forkast.git'), undefined);
});

test('PowerSync projects from `fetch instances --output=json`, colours and banner tolerated', () => {
  const out = 'Fetching...\n\x1b[1m{\x1b[0m "cloudInstances": {"o1": {"id": "o1", "name": "Me", "projects": {'
    + '"p1": {"id": "p1", "name": "Default", "instances": []},'
    + '"p2": {"id": "p2", "name": "Other", "instances": [{"id": "abc", "name": "forkast", "region": "eu"}]}}}},'
    + ' "linkedInstances": []}';
  assert.deepEqual(powersyncProjects(out), [
    { orgId: 'o1', orgName: 'Me', projectId: 'p1', projectName: 'Default', instances: [] },
    { orgId: 'o1', orgName: 'Me', projectId: 'p2', projectName: 'Other', instances: [{ id: 'abc', name: 'forkast' }] },
  ]);
});

test('JWT signing plan', () => {
  assert.deepEqual(signingPlan([{ id: 'e', algorithm: 'ES256', status: 'in_use' }]), { ok: true });
  // never migrated: import the legacy secret, then rotate to a new key
  assert.deepEqual(signingPlan([]), { ok: false, importLegacy: true, standbyId: undefined });
  // legacy in use, an ES256 standby already there (e.g. a half-finished run): rotate to it
  assert.deepEqual(signingPlan([
    { id: 'h', algorithm: 'HS256', status: 'in_use' },
    { id: 'e', algorithm: 'ES256', status: 'standby' },
  ]), { ok: false, importLegacy: false, standbyId: 'e' });
  assert.deepEqual(signingPlan([{ id: 'h', algorithm: 'HS256', status: 'in_use' }]),
    { ok: false, importLegacy: false, standbyId: undefined });
});

test('Supabase browser login: the dashboard\'s encrypted token decrypts (ECDH P-256 + AES-256-GCM, tag last)', () => {
  const token = `sbp_${'ab12'.repeat(10)}`;
  const client = createECDH('prime256v1'); client.generateKeys();
  // The dashboard side, as the CLI expects it (internal/login/login.go).
  const server = createECDH('prime256v1'); server.generateKeys();
  const secret = server.computeSecret(client.getPublicKey());
  const nonce = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', secret, nonce);
  const data = Buffer.concat([c.update(token, 'utf8'), c.final(), c.getAuthTag()]);
  const answer = {
    access_token: data.toString('hex'), public_key: server.getPublicKey('hex', 'uncompressed'), nonce: nonce.toString('hex'),
  };
  assert.equal(decryptSupabaseLoginToken(client, answer), token);
  assert.match(token, SUPABASE_TOKEN_RE);
  // A tampered ciphertext must not yield a token.
  const bad = { ...answer, access_token: (data[0] ^ 1).toString(16).padStart(2, '0') + answer.access_token.slice(2) };
  assert.throws(() => decryptSupabaseLoginToken(client, bad));
});

test('Supabase browser login URL: session, token name and the uncompressed public key', () => {
  const pk = '04' + 'aa'.repeat(64);
  const u = new URL(supabaseLoginUrl({ sessionId: 's-1', tokenName: 'forkast_setup_pc_1', publicKeyHex: pk }));
  assert.equal(u.origin + u.pathname, 'https://supabase.com/dashboard/cli/login');
  assert.equal(u.searchParams.get('session_id'), 's-1');
  assert.equal(u.searchParams.get('token_name'), 'forkast_setup_pc_1');
  assert.equal(u.searchParams.get('public_key'), pk);
  assert.doesNotMatch('sbp_short', SUPABASE_TOKEN_RE);
  assert.match(`sbp_oauth_${'0'.repeat(40)}`, SUPABASE_TOKEN_RE);
});

test('PowerSync: a refused token is recognised, not read as "no project"', () => {
  const refused = '{\n  "cloudInstances": {},\n  "linkedInstances": []\n}\n'
    + ' \u001b[33m»\u001b[39m   Warning: Failed to fetch cloud instances: [ACCESS_DENIED] null\n';
  assert.equal(powersyncTokenRefused(refused), true);
  assert.equal(powersyncTokenRefused('{"cloudInstances":{},"linkedInstances":[]}'), false);
});
