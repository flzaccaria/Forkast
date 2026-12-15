-- ============================================================================
-- schema_fingerprint.sql — compare the hosted database with the migrations.
--
-- WHY IT EXISTS
--   The repository is the source of truth for the schema, but nothing stops an
--   object from being created on the hosted project by hand (SQL Editor, a
--   dashboard toggle, a docs snippet). That happened once: public.rls_auto_enable()
--   and its event trigger `ensure_rls` lived only on prod until migration 00033
--   (found by the Security Advisor on 30/10/2026). One such object means the two
--   drifted at least once; this query is how to check that they no longer do.
--
-- WHAT IT DOES
--   Lists the objects that matter (functions with a hash of their source,
--   tables and their RLS flags, columns, constraints, indexes, policies,
--   triggers, event triggers, publications, ACLs, default privileges, roles,
--   schemas, extensions) and prints ONE md5 PER KIND. Read-only.
--
-- HOW TO USE IT
--   1. Hosted project: paste this file into the Supabase SQL Editor and run it.
--   2. Locally, migrations only (no seed: seed.sql adds a `tests` schema and
--      grants that prod doesn't have):
--        supabase start
--        supabase db reset --no-seed
--        psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f scripts/schema_fingerprint.sql
--      The local Postgres major version must match prod's (supabase/config.toml,
--      db.major_version): policy and default expressions are deparsed by the
--      server, and their text can change between majors.
--   3. Compare the two outputs kind by kind. For a kind whose hash differs,
--      replace the final SELECT with the commented one at the bottom and diff
--      the rows.
--
-- EXPECTED DIFFERENCES (after 00033, as of 30/10/2026)
--   * relation_acl, function_acl, default_acl — the hosted project was created
--     before Supabase's 30/05/2026 privilege change and still carries the old
--     default grants: anon (and service_role) on every synced table and
--     function, and default privileges that grant them on every new object.
--     The local CLI stack starts with the new defaults. 00035 (15/12/2026)
--     revokes the anon half; service_role's legacy grants, and default
--     privileges of roles other than postgres, may still differ.
--   * extension, role, schema — platform services differ between the CLI
--     stack and the hosted platform (pg_net, _realtime/realtime,
--     supabase_functions, supabase_realtime_admin).
--   Every other kind must match. A difference there is drift: bring the object
--   into a migration, or drop it on prod, and say which in the commit.
-- ============================================================================

WITH snap(kind, key, detail) AS (
  SELECT 'function', p.oid::regprocedure::text,
         concat_ws(' | ', 'ret=' || pg_get_function_result(p.oid), 'lang=' || l.lanname,
                   'secdef=' || p.prosecdef, 'vol=' || p.provolatile::text,
                   'cfg=' || coalesce(array_to_string(p.proconfig, ','), ''),
                   'owner=' || p.proowner::regrole::text,
                   'src=' || md5(btrim(regexp_replace(p.prosrc, '\s+', ' ', 'g'))))
    FROM pg_proc p JOIN pg_language l ON l.oid = p.prolang
   WHERE p.pronamespace = 'public'::regnamespace
  UNION ALL
  SELECT 'function_acl', p.oid::regprocedure::text, coalesce(p.proacl::text, '<default>')
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
  UNION ALL
  SELECT 'relation', c.relname,
         concat_ws(' | ', 'kind=' || c.relkind::text, 'rls=' || c.relrowsecurity,
                   'force=' || c.relforcerowsecurity, 'owner=' || c.relowner::regrole::text)
    FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v','m','S','f')
  UNION ALL
  SELECT 'relation_acl', c.relname, coalesce(c.relacl::text, '<default>')
    FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v','m','S','f')
  UNION ALL
  SELECT 'column', table_name || '.' || column_name,
         concat_ws(' | ', data_type, udt_name, 'null=' || is_nullable,
                   'default=' || coalesce(column_default, ''))
    FROM information_schema.columns WHERE table_schema = 'public'
  UNION ALL
  SELECT 'constraint', conrelid::regclass::text || '.' || conname, pg_get_constraintdef(oid)
    FROM pg_constraint WHERE connamespace = 'public'::regnamespace
  UNION ALL
  SELECT 'index', indexname, indexdef FROM pg_indexes WHERE schemaname = 'public'
  UNION ALL
  SELECT 'policy', tablename || '.' || policyname,
         concat_ws(' | ', permissive, roles::text, cmd,
                   'using=' || coalesce(qual, ''), 'check=' || coalesce(with_check, ''))
    FROM pg_policies WHERE schemaname IN ('public', 'storage')
  UNION ALL
  SELECT 'trigger', t.tgrelid::regclass::text || '.' || t.tgname, pg_get_triggerdef(t.oid)
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
   WHERE NOT t.tgisinternal AND c.relnamespace IN ('public'::regnamespace, 'auth'::regnamespace)
  UNION ALL
  SELECT 'event_trigger', evtname,
         concat_ws(' | ', evtevent, evtfoid::regprocedure::text, evtenabled::text,
                   coalesce(array_to_string(evttags, ','), ''), evtowner::regrole::text)
    FROM pg_event_trigger
  UNION ALL
  SELECT 'publication', pubname,
         concat_ws(' | ', 'all=' || puballtables, pubinsert, pubupdate, pubdelete, pubtruncate)
    FROM pg_publication
  UNION ALL
  SELECT 'pub_table', pubname || '.' || schemaname || '.' || tablename, '' FROM pg_publication_tables
  UNION ALL
  SELECT 'type', t.typname, t.typtype::text
    FROM pg_type t LEFT JOIN pg_class c ON c.oid = t.typrelid
   WHERE t.typnamespace = 'public'::regnamespace AND t.typtype IN ('e','d','c','r')
     AND (t.typrelid = 0 OR c.relkind = 'c')
  UNION ALL
  SELECT 'schema', nspname, nspowner::regrole::text || ' | ' || coalesce(nspacl::text, '')
    FROM pg_namespace
   WHERE nspname NOT LIKE 'pg\_%' AND nspname <> 'information_schema'
  UNION ALL
  SELECT 'extension', extname, extversion || ' | ' || extnamespace::regnamespace::text FROM pg_extension
  UNION ALL
  SELECT 'role', rolname,
         concat_ws(' | ', 'super=' || rolsuper, 'login=' || rolcanlogin,
                   'repl=' || rolreplication, 'bypassrls=' || rolbypassrls)
    FROM pg_roles WHERE rolname NOT LIKE 'pg\_%'
  UNION ALL
  SELECT 'default_acl', defaclrole::regrole::text || '.' || coalesce(defaclnamespace::regnamespace::text, '*') || '.' || defaclobjtype::text,
         defaclacl::text
    FROM pg_default_acl
)
SELECT kind, count(*) AS n,
       md5(string_agg(key || ' => ' || detail, E'\n' ORDER BY key COLLATE "C")) AS h
  FROM snap GROUP BY kind ORDER BY kind;

-- Drill-down: replace the SELECT above with this one (and a WHERE kind = '…').
-- SELECT kind, key, detail FROM snap ORDER BY kind, key COLLATE "C";
