// node --test scripts/setup.test.mjs — pure helpers of scripts/setup.mjs (no network).
import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
  badGrants, DENY_ALL_TABLES, GATE_SQL, pickApiKeys, pickPooler, powersyncRoleSql,
  readNameRegion, serviceYaml, sessionPoolerUrl, workerUrl,
} from './setup.mjs';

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
});

test('worker URL from wrangler.toml name + workers.dev subdomain', () => {
  assert.equal(workerUrl('name = "forkast"\nmain = "worker/index.js"\n', 'alice'), 'https://forkast.alice.workers.dev');
  assert.throws(() => workerUrl('main = "x"', 'alice'));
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
