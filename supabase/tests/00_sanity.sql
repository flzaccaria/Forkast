-- Group 0 — sanity checks that protect the rest of the suite from itself.
--
-- If these fail, every other green result in supabase/tests/ is worthless:
-- either the suite isn't actually impersonating devices (login_as broken),
-- or it's running as a role that bypasses RLS entirely (the classic
-- "ran the tests as superuser/table owner" mistake, which makes every
-- policy look fine because RLS was never actually consulted).

BEGIN;
SELECT plan(5);

-- 0. Baseline, before any role switch: as the pg_prove connection's own
--    (superuser/owner) role, household A's fixture data genuinely exists.
--    If this fails, check #2 below would "pass" vacuously -- 0 rows because
--    there's nothing to see, not because RLS blocked anything.
SELECT ok(
    (SELECT count(*) FROM ingredient WHERE household_id = tests.household_a()) > 0,
    'meta: household A''s fixture ingredient exists and is visible to the owner role'
);

-- 1. auth.uid() reflects tests.login_as() -- the mechanism every other test
--    file depends on.
SELECT tests.login_as(tests.device_b());
SELECT is(auth.uid(), tests.device_b(), 'auth.uid() returns the device set by tests.login_as()');

-- 2. RLS is actually enforced for `authenticated`: device_b (household B)
--    cannot see household A's row.
SELECT ok(
    tests.assert_select_isolated('ingredient'),
    'authenticated device_b sees 0 rows of household A''s ingredient'
);

SELECT tests.logout();

-- 3. Anti-false-positive meta-test: the SAME query, as the owner role again
--    post-logout, still returns the row. This is what makes check #2
--    meaningful -- it proves the 0-row result came from RLS filtering, not
--    from tests.logout() having wiped the fixture, a broken connection, or
--    the suite silently running with RLS bypassed the whole time.
SELECT ok(
    (SELECT count(*) FROM ingredient WHERE household_id = tests.household_a()) > 0,
    'meta: household A''s fixture ingredient still visible to the owner role after logout()'
);

-- 4. Generic, forward-looking: every table in `public` has RLS enabled.
--    Deliberately not scoped to a specific table list -- this must fail
--    automatically the day a future migration adds a table and forgets
--    ENABLE ROW LEVEL SECURITY. That omission is exactly the P0.1 bug
--    shape (pairing_code shipped with no RLS at all, migration 00015).
SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM pg_tables
        WHERE schemaname = 'public' AND rowsecurity = false
    ),
    'every table in the public schema has row level security enabled'
);

SELECT * FROM finish();
ROLLBACK;
