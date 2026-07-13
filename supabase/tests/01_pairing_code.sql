-- Group 1 — regression suite for P0.1 (migration 00015: pairing_code had NO
-- RLS at all, so any holder of the anon key could read every household's
-- active pairing codes and redeem onto an arbitrary household).
--
-- Fix under test: ENABLE ROW LEVEL SECURITY with NO policy (deny-all for
-- every non-owner role) + REVOKE ALL FROM anon, authenticated. Because of
-- the REVOKE, a client-role query against this table is denied at the
-- privilege-check stage (SQLSTATE 42501) before RLS is even consulted --
-- so every direct-access assertion below is throws_ok(..., '42501', ...),
-- not a quiet "0 rows" read (that's the Group 3 tables, which keep their
-- default client-role table grants and rely on RLS alone).

BEGIN;
SELECT plan(10);

-- Setup + counter-test (part 1): the legitimate owner (device_a, household
-- A) can still create a pairing code through the RPC. Only the RPC's own
-- return value is inspected here -- exactly what a real client can see,
-- since it never has table-level access to pairing_code either.
SELECT tests.login_as(tests.device_a());

CREATE TEMP TABLE _fixture_pairing AS
SELECT create_pairing_code() AS payload;

SELECT ok(
    (SELECT payload ->> 'code' FROM _fixture_pairing) ~ '^[0-9]{6}$',
    'create_pairing_code() returns a 6-digit code for a device with a household'
);

SELECT tests.logout();

-- 1-4. device_b (authenticated, household B -- NOT the code's owner) is
--      denied on every direct operation, even though an active code for
--      household A exists right now (created above).
SELECT tests.login_as(tests.device_b());

SELECT throws_ok(
    $$ SELECT * FROM pairing_code $$,
    '42501',
    NULL,
    'authenticated device_b cannot SELECT pairing_code directly'
);

SELECT throws_ok(
    format(
        $sql$ INSERT INTO pairing_code (id, household_id, code, expires_at, consumed, created_at)
              VALUES (gen_random_uuid(), %L, '999999', now() + interval '10 minutes', false, now()) $sql$,
        tests.household_b()),
    '42501',
    NULL,
    'authenticated device_b cannot INSERT into pairing_code directly'
);

SELECT throws_ok(
    $$ UPDATE pairing_code SET consumed = true $$,
    '42501',
    NULL,
    'authenticated device_b cannot UPDATE pairing_code directly'
);

SELECT throws_ok(
    $$ DELETE FROM pairing_code $$,
    '42501',
    NULL,
    'authenticated device_b cannot DELETE from pairing_code directly'
);

SELECT tests.logout();

-- 5-8. Same four operations as `anon` (no JWT at all) -- the literal
--      unauthenticated case BT-55 originally called out.
SELECT tests.login_as_anon();

SELECT throws_ok(
    $$ SELECT * FROM pairing_code $$,
    '42501',
    NULL,
    'anon cannot SELECT pairing_code directly'
);

SELECT throws_ok(
    format(
        $sql$ INSERT INTO pairing_code (id, household_id, code, expires_at, consumed, created_at)
              VALUES (gen_random_uuid(), %L, '888888', now() + interval '10 minutes', false, now()) $sql$,
        tests.household_b()),
    '42501',
    NULL,
    'anon cannot INSERT into pairing_code directly'
);

SELECT throws_ok(
    $$ UPDATE pairing_code SET consumed = true $$,
    '42501',
    NULL,
    'anon cannot UPDATE pairing_code directly'
);

SELECT throws_ok(
    $$ DELETE FROM pairing_code $$,
    '42501',
    NULL,
    'anon cannot DELETE from pairing_code directly'
);

SELECT tests.logout();

-- Counter-test (part 2): redeem_pairing_code() still works end-to-end for a
-- brand-new device given the valid code created above. This is the
-- non-regression half -- a suite that only proves "denied" could pass
-- equally well if pairing itself were accidentally broken.
SELECT tests.login_as(tests.device_stranger());

SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _fixture_pairing)),
    tests.household_a(),
    'redeem_pairing_code() with a valid code still joins the inviting household'
);

SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
