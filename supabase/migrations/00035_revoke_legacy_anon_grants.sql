-- ============================================================
-- 00035: revoke the legacy `anon` privileges (P4, 15/12/2026, PO decision).
--
-- The hosted project was created before Supabase's 30/05/2026 privilege
-- change, so it still carried the old defaults (checked on the live catalog,
-- 30/10/2026): `anon` held every privilege, TRUNCATE included, on the 17
-- synced tables, and the default privileges of `postgres` in `public` granted
-- `anon` everything on every NEW table, sequence and function.
--
-- It was not an active hole: RLS filters every row for `anon`, the policies'
-- auth_household_ids() refuses it outright since 00033, and PostgREST can't
-- reach TRUNCATE. It is removed because nothing needs it: the app never
-- queries as `anon` (every request after the anonymous sign-in carries an
-- `authenticated` JWT), and a privilege nobody uses is surface. A project
-- created from zero (docs/DEPLOY.md) never had these grants, so on it this
-- migration is a no-op.
--
-- Not touched:
--   * `authenticated` (00032 grants it the synced tables, the app's role);
--   * PUBLIC, which still holds EXECUTE on the functions that never revoked
--     it (the trigger/helper functions: none is SECURITY DEFINER and callable
--     by anon, Group 14 checks that);
--   * default privileges of roles other than `postgres` (e.g. supabase_admin):
--     only their owner may change them, and migrations run as `postgres`.
--
-- Effect on an anon request: a table read now fails at the privilege check
-- ("permission denied for table", 42501) instead of in the policy's
-- auth_household_ids() (also 42501). Same SQLSTATE, still fails closed.
-- Pinned by pgTAP Group 13 (no anon privilege on any public table, no anon in
-- postgres's default privileges for public) and Group 14 (anon refused).
-- Idempotent: REVOKE of a privilege not held is a no-op.
-- ============================================================

REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM anon;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES    FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon;
