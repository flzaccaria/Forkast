-- Group 7 — regression suite for migration 00023 (one seeded dish per
-- (household, seed_key); user dishes unconstrained).
--
-- Before 00023, `dish` had no uniqueness at all, so two devices seeding the
-- same household produced duplicate dishes (same seed_key, different UUIDs)
-- that both uploaded successfully. This pins the partial unique index:
--   * a second seeded dish with the same (household_id, seed_key) is rejected;
--   * the same seed_key is fine in a DIFFERENT household;
--   * user-created dishes (seed_key IS NULL) may still duplicate freely.
--
-- Inserts run as the (implicit) owner role — RLS-bypassing, same convention as
-- supabase/seed.sql's fixture builder — because this exercises the index, not
-- the row-level policies (those are Groups 1–5).

BEGIN;
SELECT plan(3);

-- Baseline: one seeded dish in fixture household A.
INSERT INTO dish (id, household_id, name, seed_key) VALUES
    ('a0000000-0000-0000-0000-0000000000d1', tests.household_a(), 'Hamburger', 'hamburger');

-- 1. A second row with the SAME (household, seed_key) is rejected (23505).
SELECT throws_ok(
    format($$ INSERT INTO dish (id, household_id, name, seed_key)
             VALUES ('a0000000-0000-0000-0000-0000000000d2', %L, 'Hamburger', 'hamburger') $$,
           tests.household_a()),
    '23505', NULL,
    'a duplicate seeded dish (same household + seed_key) is rejected'
);

-- 2. The same seed_key in a DIFFERENT household is allowed (scoped per household).
SELECT lives_ok(
    format($$ INSERT INTO dish (id, household_id, name, seed_key)
             VALUES ('b0000000-0000-0000-0000-0000000000d1', %L, 'Hamburger', 'hamburger') $$,
           tests.household_b()),
    'the same seed_key is allowed in a different household'
);

-- 3. User-created dishes (seed_key IS NULL) are NOT constrained: two identical
--    names + NULL seed_key coexist in the same household.
SELECT lives_ok(
    format($$ INSERT INTO dish (id, household_id, name, seed_key) VALUES
             ('a0000000-0000-0000-0000-0000000000d3', %L, 'Barbecue', NULL),
             ('a0000000-0000-0000-0000-0000000000d4', %L, 'Barbecue', NULL) $$,
           tests.household_a(), tests.household_a()),
    'user-created dishes (seed_key IS NULL) can duplicate freely'
);

SELECT * FROM finish();
ROLLBACK;
