-- Group 2 — regression suite for P0.2 (migration 00016: membership_insert's
-- WITH CHECK had a `device_id = auth.uid()` branch that let ANY device
-- insert a membership row linking ITSELF to ANY household whose UUID it
-- knew -- a direct pairing bypass / household takeover).
--
-- Fix under test: WITH CHECK (household_id IN (SELECT auth_household_ids()))
-- only -- a device can only ever insert a membership row into a household
-- it is already a member of.

BEGIN;
SELECT plan(4);

-- 1. Core P0.2 regression: device_b cannot self-join household A by
--    INSERTing a membership row, even knowing household A's UUID.
SELECT tests.login_as(tests.device_b());

SELECT throws_ok(
    format(
        $sql$ INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
              VALUES (gen_random_uuid(), %L, %L, 'member', now(), now()) $sql$,
        tests.household_a(), tests.device_b()),
    '42501',
    NULL,
    'device_b cannot self-join household A by INSERTing a membership row (P0.2)'
);

-- 2. Documented, intended behavior (CLAUDE.md, migration 00016 comment): the
--    policy constrains household_id only, not device_id -- so a device CAN
--    insert a membership row for its OWN household, for an arbitrary
--    device_id (e.g. adding a third device by hand). No current app code
--    path does this (membership always arrives via PowerSync sync-down,
--    never the local upload queue), but it is the one non-privileged
--    membership write the policy deliberately still allows. Verifying it
--    here so a future tightening of this policy is a conscious choice, not
--    an accidental regression caught only by this test going red.
SELECT lives_ok(
    format(
        $sql$ INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
              VALUES (gen_random_uuid(), %L, gen_random_uuid(), 'member', now(), now()) $sql$,
        tests.household_b()),
    'device_b CAN insert a membership row into its OWN household for an arbitrary device_id (documented, accepted)'
);

SELECT tests.logout();

-- 3. An outsider with no household at all sees 0 membership rows for either
--    fixture household.
SELECT tests.login_as(tests.device_stranger());

SELECT is(
    (SELECT count(*) FROM membership
     WHERE household_id IN (tests.household_a(), tests.household_b()))::int,
    0,
    'device_stranger sees 0 membership rows for household A or B'
);

-- 4. Counter-test: the privileged (SECURITY DEFINER) bootstrap path still
--    inserts a membership row on a fresh device's behalf. (The other
--    privileged path, redeem_pairing_code(), has its own counter-test in
--    01_pairing_code.sql, where the pairing-code fixture it needs already
--    lives.)
SELECT isnt(
    bootstrap_household(),
    NULL,
    'bootstrap_household() still creates a household + membership for a fresh device'
);

SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
