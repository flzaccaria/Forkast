-- Group 14 — privileges and search_path of the functions in `public`
-- (migration 00033, Security Advisor remediation of 30/10/2026).
--
-- Three things went wrong before this group existed, all invisible to the
-- rest of the suite because they concern functions, not policies:
--   * a SECURITY DEFINER function created on the hosted project out of band
--     (rls_auto_enable) was EXECUTE-able by anon and authenticated;
--   * three privileged RPCs were EXECUTE-able by anon, because REVOKE ... FROM
--     PUBLIC does not remove the by-name grant that old Supabase default
--     privileges give anon;
--   * a trigger function (membership_guard) had no pinned search_path.
-- The tripwires in part A read the catalog, so they fail the day ANY new
-- function repeats one of these shapes, whether or not anyone adds it here.
-- Extension-owned functions (pgTAP itself, wherever the CLI installs it) are
-- excluded.
--
-- Part D pins a side effect of 00033 worth knowing about: every household
-- table's RLS policy calls auth_household_ids() and applies to anon too (no TO
-- clause). With anon's EXECUTE revoked, an anon read of those tables fails with
-- 42501 instead of returning zero rows -- on any project where anon still holds
-- table privileges, which seed.sql reproduces. If the policies are ever scoped
-- TO authenticated (the open P4 decision in CLAUDE.md) and anon keeps its table
-- grants, those reads become empty instead: update part D in that change.

BEGIN;
SELECT plan(28);  -- A 3 + B 1 + E 2 (owner) + C 4 + D 17 (anon) + E 1 (authenticated)

-- ------------------------------------------------------------
-- A. Catalog tripwires (as the owner role).
-- ------------------------------------------------------------

-- 1. Every function in `public` pins its search_path (advisor lint 0011).
SELECT is_empty(
    $$ SELECT p.oid::regprocedure::text FROM pg_proc p
       WHERE p.pronamespace = 'public'::regnamespace
         AND NOT EXISTS (SELECT 1 FROM pg_depend d
                         WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
         AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, '{}')) AS c
                         WHERE c LIKE 'search_path=%') $$,
    'every function in public sets search_path'
);

-- 2. No SECURITY DEFINER function in `public` is callable without signing in
--    (advisor lint 0028).
SELECT is_empty(
    $$ SELECT p.oid::regprocedure::text FROM pg_proc p
       WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
         AND NOT EXISTS (SELECT 1 FROM pg_depend d
                         WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
         AND has_function_privilege('anon', p.oid, 'EXECUTE') $$,
    'no SECURITY DEFINER function in public is executable by anon'
);

-- 3. The SECURITY DEFINER functions a signed-in device may call are exactly the
--    app's RPCs plus the RLS helper. A new one must be added here on purpose
--    (advisor lint 0029 flags these four by design: that is how the app works).
SELECT is_empty(
    $$ SELECT p.oid::regprocedure::text FROM pg_proc p
       WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
         AND NOT EXISTS (SELECT 1 FROM pg_depend d
                         WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
         AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
         AND p.oid::regprocedure::text NOT IN (
             'bootstrap_household()', 'create_pairing_code()',
             'redeem_pairing_code(text,boolean)', 'auth_household_ids()') $$,
    'authenticated can execute no SECURITY DEFINER function beyond the app''s RPCs and auth_household_ids()'
);

-- ------------------------------------------------------------
-- B. The app's path still works: a signed-in device keeps every RPC it needs
--    (bootstrap at first launch, pairing, and the helper every policy calls).
--    Groups 1/2/4/5/12 also call them as authenticated, end to end.
-- ------------------------------------------------------------
SELECT is_empty(
    $$ SELECT f FROM unnest(ARRAY[
           'public.bootstrap_household()', 'public.create_pairing_code()',
           'public.redeem_pairing_code(text,boolean)', 'public.auth_household_ids()']) AS f
       WHERE NOT has_function_privilege('authenticated', f::regprocedure, 'EXECUTE') $$,
    'authenticated keeps EXECUTE on bootstrap/create/redeem and auth_household_ids()'
);

-- ------------------------------------------------------------
-- E. Auto-enable RLS on new public tables (event trigger ensure_rls).
-- ------------------------------------------------------------
SELECT is(
    (SELECT concat_ws(' | ', evtevent, evtfoid::regprocedure::text, evtenabled::text,
                      array_to_string(evttags, ','))
       FROM pg_event_trigger WHERE evtname = 'ensure_rls'),
    'ddl_command_end | rls_auto_enable() | O | CREATE TABLE,CREATE TABLE AS,SELECT INTO',
    'event trigger ensure_rls is installed, enabled, and bound to rls_auto_enable()'
);

-- It fires with EXECUTE revoked from the client roles: a table created without
-- ENABLE ROW LEVEL SECURITY gets it anyway. Rolled back with the file.
CREATE TABLE public._g14_rls_probe (id int);
SELECT ok(
    (SELECT relrowsecurity FROM pg_class WHERE oid = 'public._g14_rls_probe'::regclass),
    'a new public table gets RLS enabled automatically'
);

-- ------------------------------------------------------------
-- C. As anon (no JWT): every privileged RPC is refused at the privilege check.
-- ------------------------------------------------------------
SELECT tests.login_as_anon();

SELECT throws_ok($sql$ SELECT public.bootstrap_household() $sql$, '42501', NULL,
    'anon cannot call bootstrap_household()');
SELECT throws_ok($sql$ SELECT public.create_pairing_code() $sql$, '42501', NULL,
    'anon cannot call create_pairing_code()');
SELECT throws_ok($sql$ SELECT public.auth_household_ids() $sql$, '42501', NULL,
    'anon cannot call auth_household_ids()');
SELECT throws_ok($sql$ SELECT public.redeem_pairing_code('000000') $sql$, '42501', NULL,
    'anon cannot call redeem_pairing_code()');

-- ------------------------------------------------------------
-- D. As anon: a household table read fails closed. Since 00035 (P4) anon holds
--    no table privilege, so it stops at the privilege check; before, with the
--    legacy grants, it failed in the policy's auth_household_ids(). Both 42501.
-- ------------------------------------------------------------
SELECT throws_ok(format('SELECT count(*) FROM public.%I', t), '42501', NULL,
    'anon read of ' || t || ' is refused (42501), not answered')
FROM unnest(ARRAY['household', 'membership'] || tests.household_tables()) AS t;

SELECT tests.logout();

-- ------------------------------------------------------------
-- E (cont.). Not callable as an RPC by a signed-in device either.
-- ------------------------------------------------------------
SELECT tests.login_as(tests.device_stranger());
SELECT throws_ok($sql$ SELECT public.rls_auto_enable() IS NULL $sql$, '42501', NULL,
    'an authenticated client cannot call rls_auto_enable() (not exposed as /rpc)');
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
