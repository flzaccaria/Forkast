-- Group 15 — the bootstrap gate (migration 00034).
--
-- The owner closes self-service household creation once the family's devices
-- are set up. What must hold, in the order a real instance meets it:
--   A. the gate is a single, server-only row that ships open;
--   B. no client can read or flip it (the enforcement lives in the RPC, and
--      "authenticated" is anyone who opened the URL);
--   C. open: a fresh device bootstraps as before;
--   D. closed: a fresh device is refused with 'bootstrap_closed', but every
--      device that already has a household still gets it back (the idempotent
--      path is never gated);
--   E. closed: pairing is the door -- a device with no household redeems a
--      code, and its next bootstrap call returns the joined household (the
--      relaunch that happens before the membership has synced down);
--   F. a missing row reads as closed, and reopening takes effect at once.
--
-- bootstrap_gate has no household_id: it is deliberately absent from
-- tests.household_tables() (Group 3) and from every teardown order.
--
-- Fresh devices are literal UUIDs: membership.device_id has no FK to
-- auth.users, and login_as() only sets the JWT claims.

BEGIN;
SELECT plan(19);  -- A 7 + B 3 + C 1 + D 4 + E 2 + F 2

-- ------------------------------------------------------------
-- A. Shape (as the owner role).
-- ------------------------------------------------------------
SELECT has_table('public', 'bootstrap_gate', 'bootstrap_gate exists');

SELECT is((SELECT count(*)::int FROM public.bootstrap_gate), 1,
    'bootstrap_gate holds exactly one row');

SELECT ok((SELECT is_open FROM public.bootstrap_gate WHERE id),
    'the gate ships open, so a from-zero deploy can create its first household');

SELECT throws_ok(
    $$ INSERT INTO public.bootstrap_gate (id, is_open) VALUES (false, false) $$,
    '23514', NULL,
    'a second row is impossible (CHECK (id) on the boolean primary key)');

SELECT ok(
    (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.bootstrap_gate'::regclass)
    AND NOT EXISTS (SELECT 1 FROM pg_policies
                    WHERE schemaname = 'public' AND tablename = 'bootstrap_gate'),
    'RLS on and no policy: deny-all for every non-owner role');

SELECT is_empty(
    $$ SELECT 1 FROM pg_publication_tables
       WHERE pubname = 'powersync' AND schemaname = 'public' AND tablename = 'bootstrap_gate' $$,
    'bootstrap_gate is not in the powersync publication (server-only, never synced)');

-- By OID, as in Group 13. anon included: seed.sql grants anon every table and
-- must re-revoke this one, like the pairing tables.
SELECT is_empty(
    $$ SELECT r FROM unnest(ARRAY['anon', 'authenticated']) AS r,
                     unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS p
       WHERE has_table_privilege(r::name, 'public.bootstrap_gate'::regclass, p) $$,
    'anon and authenticated hold no privilege on bootstrap_gate');

-- ------------------------------------------------------------
-- B. No client can read or flip the gate.
-- ------------------------------------------------------------
SELECT tests.login_as('15000000-0000-0000-0000-000000000001');
SELECT throws_ok($$ SELECT is_open FROM public.bootstrap_gate $$, '42501', NULL,
    'a signed-in device cannot read the gate');
SELECT throws_ok($$ UPDATE public.bootstrap_gate SET is_open = true $$, '42501', NULL,
    'a signed-in device cannot open the gate');
SELECT tests.login_as_anon();
SELECT throws_ok($$ SELECT is_open FROM public.bootstrap_gate $$, '42501', NULL,
    'anon cannot read the gate');
SELECT tests.logout();

-- ------------------------------------------------------------
-- C. Gate open: a fresh device bootstraps as before.
-- ------------------------------------------------------------
SELECT tests.login_as('15000000-0000-0000-0000-000000000001');
SELECT ok(public.bootstrap_household() IS NOT NULL,
    'open: a fresh device creates its household');
SELECT tests.logout();

-- ------------------------------------------------------------
-- D. Gate closed.
-- ------------------------------------------------------------
UPDATE public.bootstrap_gate SET is_open = false, updated_at = now() WHERE id;

SELECT tests.login_as('15000000-0000-0000-0000-000000000002');
SELECT throws_ok($$ SELECT public.bootstrap_household() $$, 'P0001', 'bootstrap_closed',
    'closed: a fresh device is refused with bootstrap_closed');
SELECT tests.logout();

SELECT is(
    (SELECT count(*)::int FROM public.membership
      WHERE device_id = '15000000-0000-0000-0000-000000000002'),
    0, 'closed: the refused device got no membership');

SELECT tests.login_as(tests.device_a());
SELECT is(public.bootstrap_household(), tests.household_a(),
    'closed: an existing member still gets its household (the idempotent path is not gated)');
SELECT tests.logout();

SELECT tests.login_as('15000000-0000-0000-0000-000000000001');
SELECT is(public.bootstrap_household(),
    (SELECT household_id FROM public.membership WHERE device_id = auth.uid()),
    'closed: a device that bootstrapped while the gate was open is unaffected');
SELECT tests.logout();

-- ------------------------------------------------------------
-- E. Gate closed: pairing still lets a device with no household in.
-- ------------------------------------------------------------
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _g15_code AS SELECT public.create_pairing_code() AS payload;

SELECT tests.login_as('15000000-0000-0000-0000-000000000002');
SELECT is(public.redeem_pairing_code((SELECT payload ->> 'code' FROM _g15_code)),
    tests.household_a(),
    'closed: redeem_pairing_code still joins a device that has no household');
SELECT is(public.bootstrap_household(), tests.household_a(),
    'closed: after the redeem, bootstrap returns the joined household (relaunch before sync-down)');
SELECT tests.logout();

-- ------------------------------------------------------------
-- F. A missing row reads as closed; reopening is immediate.
-- ------------------------------------------------------------
DELETE FROM public.bootstrap_gate;

SELECT tests.login_as('15000000-0000-0000-0000-000000000003');
SELECT throws_ok($$ SELECT public.bootstrap_household() $$, 'P0001', 'bootstrap_closed',
    'a missing gate row reads as closed (fail closed)');
SELECT tests.logout();

INSERT INTO public.bootstrap_gate (id, is_open) VALUES (true, true);

SELECT tests.login_as('15000000-0000-0000-0000-000000000003');
SELECT ok(public.bootstrap_household() IS NOT NULL,
    'reopened: the next call creates a household, no restart or redeploy');
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
