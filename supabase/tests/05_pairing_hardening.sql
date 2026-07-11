-- Group 5 — regression suite for P1.1 (migration 00017: pairing brute-force
-- hardening -- single active code per household, CSPRNG generation, and a
-- per-device throttle on redeem_pairing_code()).
--
-- Time-based behavior (window expiry) is simulated by mutating
-- pairing_attempt.window_start / pairing_code.expires_at directly, as
-- (implicit) owner-role statements -- never pg_sleep.

BEGIN;
SELECT plan(7);

-- Setup: device_a creates two codes back-to-back for household A. The
-- second must supersede the first (one active code per household).
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code1 AS SELECT create_pairing_code() AS payload;
CREATE TEMP TABLE _code2 AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 1. Single active code: the first code is no longer redeemable once a
--    second was created for the same household.
SELECT tests.login_as(tests.device_b());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code1)),
    NULL,
    'the superseded first code is not redeemable (single active code per household)'
);
SELECT tests.logout();

-- 2. Counter-test: the current (second) code still works -- a genuine,
--    fresh device successfully joins household A. (This also marks code2
--    consumed, which check #3 relies on.)
SELECT tests.login_as(tests.device_stranger());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code2)),
    tests.household_a(),
    'the current (second) code is still redeemable'
);
SELECT tests.logout();

-- 3. Already-consumed code: redeeming the same code again fails.
SELECT tests.login_as(tests.device_b());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code2)),
    NULL,
    'an already-consumed code is not redeemable'
);
SELECT tests.logout();

-- 4. Expired code: create one, then force its expiry into the past
--    directly (no pg_sleep) as the owner role -- pairing_code is
--    REVOKE ALL'd from client roles (migration 00015), so this can't be
--    done as any logged-in device.
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_expired AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

UPDATE pairing_code
SET expires_at = now() - interval '1 minute'
WHERE code = (SELECT payload ->> 'code' FROM _code_expired);

SELECT tests.login_as(tests.device_b());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_expired)),
    NULL,
    'an expired code is not redeemable'
);
SELECT tests.logout();

-- 5-7. Throttle: 5 failed attempts within the window lock the device out;
--      the 6th is rejected before the code is even looked up.
--
-- Uses device_stranger, NOT device_b: device_b already made 3 failed
-- attempts above (checks #1/#3/#4 are ALSO invalid-code redeems, and they
-- share the same per-device counter), so its failed_count is already 3
-- going into this section -- reusing it here would throw off the exact
-- counts below, and worse, could trip the lockout mid-setup on an
-- unwrapped call and abort the whole file. device_stranger's counter, by
-- contrast, is guaranteed to start at 0 here: redeem_pairing_code() clears
-- pairing_attempt on SUCCESS, and check #2 above was device_stranger's
-- only (successful) redeem call so far.
--
-- Attempts 1-4 (junk codes, astronomically unlikely to collide with a real
-- one): unasserted setup, just to drive the counter up.
SELECT tests.login_as(tests.device_stranger());
SELECT redeem_pairing_code('000001');
SELECT redeem_pairing_code('000002');
SELECT redeem_pairing_code('000003');
SELECT redeem_pairing_code('000004');
SELECT tests.logout();

-- 5. Direct proof the counter is genuinely incrementing on the
--    invalid-code path -- not decorative. Read as the owner role:
--    pairing_attempt is REVOKE ALL'd from client roles too (migration
--    00017), same reasoning as pairing_code above.
SELECT is(
    (SELECT failed_count FROM pairing_attempt WHERE device_id = tests.device_stranger()),
    4,
    'pairing_attempt.failed_count really increments on the invalid-code path (not decorative)'
);

-- 6. The 5th failed attempt reaches the threshold but -- since the lockout
--    gate is checked at the START of the function, before this attempt's
--    own failure is recorded -- it still just returns NULL like any other
--    invalid code.
SELECT tests.login_as(tests.device_stranger());
SELECT is(
    redeem_pairing_code('000005'),
    NULL,
    'the 5th failed attempt itself still just returns NULL (the lockout it sets applies to the NEXT call)'
);

-- 7. The 6th attempt is rejected purely by the throttle gate, before the
--    code is even looked up.
SELECT throws_like(
    $$ SELECT redeem_pairing_code('000006') $$,
    '%too_many_attempts%',
    'the 6th attempt within the window is blocked by the throttle'
);
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
