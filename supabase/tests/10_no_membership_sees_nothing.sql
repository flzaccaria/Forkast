-- Group 10 — an authenticated identity with NO membership sees zero rows on
-- every household table.
--
-- Why it exists: the PowerSync keep-alive (CLAUDE.md, "PowerSync keep-alive")
-- signs in twice a week as a real, persistent Supabase user that must never
-- belong to a household. Its sync payload is decided by the sync rules (no
-- membership row → no bucket → nothing), not by RLS; this group pins the
-- other half: if those credentials ever leak, an `authenticated` JWT without a
-- membership reads nothing through PostgREST either.
--
-- Why not just Group 2/3: Group 3 Part A proves a device of household B can't
-- see household A's rows (filtered by household_id), and Group 2 #3 counts
-- only membership rows of the two fixture households. Neither asserts the
-- unfiltered statement -- "no household ⇒ zero rows, anywhere" -- nor covers
-- the `household` table, which has no household_id column.
--
-- device_stranger is the fixture for exactly this identity: an auth uid with
-- no membership (seed.sql). Pairing tables are out of scope: they are
-- deny-all for every client role and covered by Groups 1 and 5.

BEGIN;
SELECT plan(36);  -- 1 + 17 meta (owner) + 1 + 17 (stranger), 17 = household + membership + 15

-- ------------------------------------------------------------
-- Meta, as the owner role: the zeros below are only meaningful if the rows
-- exist and the stranger really has no membership.
-- ------------------------------------------------------------
SELECT is(
    (SELECT count(*) FROM membership WHERE device_id = tests.device_stranger())::int,
    0,
    'meta: device_stranger has no membership in the fixture'
);

SELECT ok(
    tests.count_all(t) > 0,
    'meta: fixture rows exist in ' || t
) FROM unnest(ARRAY['household', 'membership'] || tests.household_tables()) AS t;

-- ------------------------------------------------------------
-- As the no-membership identity.
-- ------------------------------------------------------------
SELECT tests.login_as(tests.device_stranger());

-- The function every policy calls: the root of the zeros below.
SELECT is(
    (SELECT count(*) FROM auth_household_ids())::int,
    0,
    'auth_household_ids() is empty for an identity with no membership'
);

SELECT is(
    tests.count_all(t),
    0,
    'no-membership identity sees 0 rows (unfiltered): ' || t
) FROM unnest(ARRAY['household', 'membership'] || tests.household_tables()) AS t;

SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
