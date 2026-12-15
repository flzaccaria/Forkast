-- Group 13 — table grants for the app's role (migration 00032).
--
-- Supabase no longer grants new tables in `public` to the API roles (new
-- projects since 30/05/2026, new tables of existing projects from 30/10/2026).
-- A table without its GRANT to `authenticated` refuses every app write with
-- 42501, which the upload connector treats as permanent and skips: the rows
-- vanish at the next sync with no error on screen. The privilege check runs
-- before RLS, so policies alone prove nothing about it.
--
-- seed.sql deliberately grants `authenticated` nothing, so what is checked here
-- is what the migrations give a real project. Read straight from the catalog,
-- not from tests.household_tables(): it must fail the day a migration adds a
-- table and forgets the GRANT, whether or not anyone added it to the fixtures.
-- A new deny-all table (server-only, like the pairing ones and bootstrap_gate,
-- 00034) is an explicit exclusion: add it to both lists below.
--
-- Privileges are checked by OID, never by name: the planner may evaluate
-- has_table_privilege() before the schema filter, and a name built for a
-- pg_catalog table ("public.pg_statistic") raises instead of returning false.

BEGIN;
SELECT plan(5);

-- Meta: the catalog query sees the tables at all (a wrong schema or an empty
-- result would make the next check pass vacuously).
SELECT cmp_ok(
    (SELECT count(*)::int FROM pg_class
      WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p')),
    '>=', 20,
    'meta: the public schema holds the 17 synced tables + the 3 deny-all server-only tables'
);

SELECT is_empty(
    $$ SELECT c.relname::text FROM pg_class c
       WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
         AND c.relname NOT IN ('pairing_code', 'pairing_attempt', 'bootstrap_gate')
         AND NOT (    has_table_privilege('authenticated', c.oid, 'SELECT')
                  AND has_table_privilege('authenticated', c.oid, 'INSERT')
                  AND has_table_privilege('authenticated', c.oid, 'UPDATE')
                  AND has_table_privilege('authenticated', c.oid, 'DELETE')) $$,
    'every public table except the pairing ones grants SELECT/INSERT/UPDATE/DELETE to authenticated'
);

SELECT is_empty(
    $$ SELECT c.relname::text FROM pg_class c
       WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
         AND c.relname IN ('pairing_code', 'pairing_attempt', 'bootstrap_gate')
         AND (   has_table_privilege('authenticated', c.oid, 'SELECT')
              OR has_table_privilege('authenticated', c.oid, 'INSERT')
              OR has_table_privilege('authenticated', c.oid, 'UPDATE')
              OR has_table_privilege('authenticated', c.oid, 'DELETE')) $$,
    'pairing_code, pairing_attempt and bootstrap_gate grant nothing to authenticated (deny-all, 00015/00017/00034)'
);

-- 00035 (P4): `anon` holds no privilege on any public table, and the default
-- privileges of `postgres` in public give it nothing on new objects. seed.sql
-- grants `anon` nothing, so a grant seen here comes from a migration.
SELECT is_empty(
    $$ SELECT c.relname::text FROM pg_class c
       WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
         AND has_table_privilege('anon', c.oid,
               'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER') $$,
    'no public table grants anything to anon (00035, P4)'
);

SELECT is_empty(
    $$ SELECT d.defaclobjtype::text FROM pg_default_acl d, aclexplode(d.defaclacl) a
       WHERE d.defaclrole = 'postgres'::regrole
         AND d.defaclnamespace = 'public'::regnamespace
         AND a.grantee = 'anon'::regrole $$,
    'postgres''s default privileges in public grant nothing to anon (00035, P4)'
);

SELECT * FROM finish();
ROLLBACK;
