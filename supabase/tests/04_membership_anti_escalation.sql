-- Group 4 — regression suite for P2.1 (migration 00018: membership_guard
-- trigger). The trigger's own comment states an assumption -- that
-- privileged RPCs run as a non-client role and are therefore exempt from
-- the guard -- this file actually verifies that assumption rather than
-- taking it on faith.

BEGIN;
SELECT plan(6);

SELECT tests.login_as(tests.device_a());

-- 1. Cannot change role via direct UPDATE.
SELECT throws_like(
    format('UPDATE membership SET role = %L WHERE device_id = %L', 'owner', tests.device_a()),
    '%membership_immutable_field%',
    'device_a cannot UPDATE its own membership.role (P2.1)'
);

-- 2. Cannot change device_id via direct UPDATE.
SELECT throws_like(
    format('UPDATE membership SET device_id = %L WHERE device_id = %L', gen_random_uuid(), tests.device_a()),
    '%membership_immutable_field%',
    'device_a cannot UPDATE its own membership.device_id (P2.1)'
);

-- 3. Cannot change household_id via direct UPDATE (re-homing itself without
--    going through pairing).
SELECT throws_like(
    format('UPDATE membership SET household_id = %L WHERE device_id = %L', tests.household_b(), tests.device_a()),
    '%membership_immutable_field%',
    'device_a cannot UPDATE its own membership.household_id (P2.1)'
);

-- 4. Cannot delete the last membership of a household (device_a is
--    household A's only member in the fixture).
SELECT throws_like(
    format('DELETE FROM membership WHERE device_id = %L', tests.device_a()),
    '%cannot_remove_last_member%',
    'device_a cannot DELETE the last membership of household A (P2.1)'
);

SELECT tests.logout();

-- 5-6. Counter-test: the trigger's exemption for SECURITY DEFINER RPCs
--      actually holds. redeem_pairing_code() legitimately deletes a
--      device's OLD, LAST membership while re-homing it -- exactly the
--      operation check #4 just proved a client can't do directly. Set up a
--      device with a fresh, EMPTY household (via bootstrap_household(): no
--      dish/week_plan, so the "device_has_data" guard inside
--      redeem_pairing_code() doesn't block the re-home), then have it
--      redeem a real code into household A.
SELECT tests.login_as(tests.device_stranger());

SELECT isnt(
    bootstrap_household(),
    NULL,
    'bootstrap_household() creates a fresh household + membership for device_stranger'
);

SELECT tests.logout();

SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _fixture_pairing_g4 AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

SELECT tests.login_as(tests.device_stranger());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _fixture_pairing_g4)),
    tests.household_a(),
    'redeem_pairing_code() still deletes a device''s old, last membership while re-homing it, under the anti-escalation trigger'
);
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
