-- 00032: explicit table grants for the app's role.
--
-- Supabase stopped granting new tables in `public` to the API roles: the default
-- for NEW projects since 30/05/2026, and for new tables of EXISTING projects from
-- 30/10/2026 (https://github.com/orgs/supabase/discussions/45329,
-- https://supabase.com/docs/guides/api/securing-your-api). Migrations 00001…00031
-- create tables and RLS policies but no table grants: they relied on the old
-- default. On a project created after that date every app write gets 42501,
-- which isFatalUploadError treats as permanent and SKIPS, so local changes
-- vanish at the next sync with no error on screen.
--
-- GRANT is idempotent and only adds: on a project that already has these
-- privileges (the owner's, created before May 2026) this is a no-op.
--
-- Scope, on purpose:
-- * `authenticated` only. The app touches tables after the anonymous sign-in,
--   i.e. as `authenticated`; `anon` needs nothing, and nothing here relies on
--   `service_role` (the DB jobs connect as the owner through SUPABASE_DB_URL).
-- * The 17 synced tables, listed by name. pairing_code / pairing_attempt stay
--   deny-all (00015/00017): they are reached only through SECURITY DEFINER
--   functions. No `ALTER DEFAULT PRIVILEGES`: a new table gets its grant in the
--   same migration as its RLS policies (CLAUDE.md, "Invariant for future
--   migrations"), so a table created without policies is never exposed.
--
-- No RLS, publication or sync-rule change, no deploy-ordering constraint.
-- pgTAP: seed.sql no longer grants `authenticated`, so Groups 2/3 exercise these
-- grants; Group 13 fails on any public table missing one.

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  household, membership, ingredient, tag, dish, dish_tag, dish_ingredient,
  week_plan, plan_day, plan_day_dish, shopping_list, list_generated_row,
  list_override, list_manual_item, list_check, list_recurring_exclusion, list_event
TO authenticated;
