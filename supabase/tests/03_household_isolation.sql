-- Group 3 — household isolation, table-driven, across every household_id
-- table (see tests.household_tables() in seed.sql for the list and the rule
-- for adding a new one).
--
-- Two directions per table:
--   Part A: device_b (household B) must be fully blocked from household A --
--           SELECT, UPDATE/DELETE-targeting (USING), fresh INSERT and
--           own-row UPDATE (WITH CHECK).
--   Part B: device_a (household A) must be able to do all of the above on
--           its OWN household without any RLS interference.
-- Testing only Part A would not distinguish "RLS correctly scopes access"
-- from "RLS (or a REVOKE) accidentally blocks everyone, including the
-- rightful owner" -- Part B is what makes Part A meaningful.

BEGIN;
SELECT plan(126);  -- (5 checks x 14 tables) Part A + (4 checks x 14 tables) Part B

-- ============================================================
-- Part A: device_b is isolated from household A.
-- ============================================================
SELECT tests.login_as(tests.device_b());

-- A1. SELECT: household A's rows are invisible.
SELECT ok(
    tests.count_visible(t, tests.household_a()) = 0,
    'select isolation (household A hidden from device_b): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- A2. UPDATE-targeting: device_b cannot even target household A's row (a
--     harmless no-op update matches 0 rows -- RLS's USING hides it, this
--     never throws).
SELECT ok(
    tests.update_targeting_rowcount(t, tests.household_a()) = 0,
    'update-targeting isolation (household A unreachable): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- A3. DELETE-targeting: same, for DELETE.
SELECT ok(
    tests.delete_rowcount(t, tests.household_a()) = 0,
    'delete-targeting isolation (household A unreachable): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- A4. INSERT WITH CHECK: a fresh, otherwise fully valid row that merely
--     CLAIMS household_id = household A must be rejected.
SELECT throws_ok(
    tests.sample_insert_sql(t, 'a'),
    '42501',
    NULL,
    'insert isolation (device_b cannot claim household_id=A): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- A5. UPDATE WITH CHECK, specifically: device_b CAN target its OWN
--     (household B) row -- that's what USING allows -- but must not be able
--     to rewrite it into household A. This is the direction migration
--     00019 (P3.2) was defending, distinct from A2 (which only proves
--     device_b can't touch a row it can't even see).
SELECT throws_ok(
    format('UPDATE %I SET household_id = %L WHERE household_id = %L',
           t, tests.household_a(), tests.household_b()),
    '42501',
    NULL,
    'update with-check isolation (own row cannot move into household A): ' || t
) FROM unnest(tests.household_tables()) AS t;

SELECT tests.logout();

-- ============================================================
-- Part B: device_a succeeds at every operation on ITS OWN household.
-- ============================================================
SELECT tests.login_as(tests.device_a());

-- B1. SELECT: household A's rows are visible.
SELECT ok(
    tests.count_visible(t, tests.household_a()) > 0,
    'select success (household A visible to device_a): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- B2. INSERT: the exact same generator used (against) device_b in A4 now
--     succeeds for the rightful owner.
SELECT lives_ok(
    tests.sample_insert_sql(t, 'a'),
    'insert success (device_a into its own household): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- B3. UPDATE: the no-op self-update genuinely affects a row (not just "0
--     rows, no error" -- that would be indistinguishable from RLS
--     mistakenly blocking the owner too).
SELECT ok(
    tests.update_targeting_rowcount(t, tests.household_a()) > 0,
    'update success (device_a on its own household): ' || t
) FROM unnest(tests.household_tables()) AS t;

-- B4. DELETE: last operation in the file (deletes the fixture rows for
--     household A -- harmless, this whole transaction rolls back at the
--     end, so seed.sql's fixture is untouched for the next test file).
--     Uses household_tables_delete_order(), NOT household_tables(): several
--     FKs here are not ON DELETE CASCADE, so deleting parents before
--     children would fail on a foreign-key violation that has nothing to do
--     with RLS.
SELECT ok(
    tests.delete_rowcount(t, tests.household_a()) > 0,
    'delete success (device_a on its own household): ' || t
) FROM unnest(tests.household_tables_delete_order()) AS t;

SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
