-- Group 12 — regression suite for migration 00031 (redeem_pairing_code can
-- discard the joining device's own data on explicit confirmation; the guard
-- counts only what would be lost; the teardown cleans the whole chain).
--
-- Reported 11/10/2026: a phone used before pairing could never pair, in either
-- direction, and the app offered no way out.
--
-- Setup runs as the (implicit) owner role before any login_as — RLS-bypassing,
-- same convention as Groups 6 and 9. Throwaway identities:
--   70… : a device that only OPENED a dinner (empty week_plan + plan_day) and
--         had just SHOWN its own pairing code — must pair without discard.
--   fixture B : seed.sql fills household B across EVERY household table, with
--         a hand-made dish and a planned dinner — the discard teardown target,
--         and the tripwire for a table missing from the teardown order.
--   80…/90… : two devices sharing a household with a hand-made dish — the one
--         that leaves must not take the shared data with it.

BEGIN;
SELECT plan(16);

-- Captures "message|detail" of a failing redeem (NULL if it succeeds), so the
-- DETAIL payload can be asserted — throws_like only sees the message.
CREATE FUNCTION tests.redeem_error(p_code text, p_discard boolean DEFAULT false)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    v_message text;
    v_detail  text;
BEGIN
    PERFORM redeem_pairing_code(p_code, p_discard);
    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_message = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL;
    RETURN v_message || '|' || coalesce(v_detail, '');
END;
$$;
GRANT EXECUTE ON FUNCTION tests.redeem_error(text, boolean) TO authenticated;

INSERT INTO household (id, default_guests, week_start_day, created_at, updated_at) VALUES
    ('70000000-0000-0000-0000-000000000002', 4, 1, now(), now()),
    ('80000000-0000-0000-0000-000000000002', 4, 1, now(), now());
INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at) VALUES
    (gen_random_uuid(), '70000000-0000-0000-0000-000000000002', '70000000-0000-0000-0000-000000000001', 'member', now(), now()),
    (gen_random_uuid(), '80000000-0000-0000-0000-000000000002', '80000000-0000-0000-0000-000000000001', 'member', now(), now()),
    (gen_random_uuid(), '80000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000001', 'member', now(), now());
-- Device 70: a dinner screen opened (PlanRepository.ensurePlanDay creates both
-- rows) but nothing planned, and a live code of its own.
INSERT INTO week_plan (id, household_id, year, week) VALUES
    ('70000000-0000-0000-0000-000000000006', '70000000-0000-0000-0000-000000000002', 2026, 41);
INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests) VALUES
    ('70000000-0000-0000-0000-000000000007', '70000000-0000-0000-0000-000000000006', '70000000-0000-0000-0000-000000000002', 7, 4);
INSERT INTO pairing_code (id, household_id, code, expires_at, consumed, created_at) VALUES
    (gen_random_uuid(), '70000000-0000-0000-0000-000000000002', '707070', now() + interval '10 minutes', false, now());
-- Shared household 80: a hand-made dish.
INSERT INTO dish (id, household_id, name, seed_key) VALUES
    ('80000000-0000-0000-0000-000000000005', '80000000-0000-0000-0000-000000000002', 'shared dish', NULL);

-- 1. One function, no leftover 1-argument overload (PostgREST could not choose).
SELECT is(
    (SELECT count(*)::int FROM pg_proc WHERE proname = 'redeem_pairing_code'),
    1,
    'redeem_pairing_code has exactly one signature (the old overload was dropped)'
);

-- 2. Only signed-in devices may call it.
SELECT ok(
    has_function_privilege('authenticated', 'public.redeem_pairing_code(text, boolean)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.redeem_pairing_code(text, boolean)', 'EXECUTE'),
    'EXECUTE on redeem_pairing_code: authenticated yes, anon no'
);

-- ── A device that only opened a dinner, with a live code of its own ─────────
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_70 AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 3. An empty week_plan is not user content: no guard, no discard needed.
SELECT tests.login_as('70000000-0000-0000-0000-000000000001'::uuid);
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_70)),
    tests.household_a(),
    'a device with only an EMPTY week_plan/plan_day pairs without discard'
);
SELECT tests.logout();

-- 4/5. Its plan chain and its live pairing code were torn down with it — the
--      code's NO ACTION FK used to make DELETE FROM household fail (23503).
SELECT ok(
    NOT EXISTS (SELECT 1 FROM household WHERE id = '70000000-0000-0000-0000-000000000002'),
    'the abandoned household is deleted despite its live pairing code and plan rows'
);
SELECT is(
    (SELECT (SELECT count(*) FROM week_plan    WHERE household_id = '70000000-0000-0000-0000-000000000002')
          + (SELECT count(*) FROM plan_day     WHERE household_id = '70000000-0000-0000-0000-000000000002')
          + (SELECT count(*) FROM pairing_code WHERE household_id = '70000000-0000-0000-0000-000000000002'))::int,
    0,
    'its week_plan, plan_day and pairing_code rows are gone'
);

-- ── Fixture B: hand-made dish + planned dinner, sole member ─────────────────
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_b AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 6/7. Without discard: blocked, and the DETAIL carries what would be lost.
SELECT tests.login_as(tests.device_b());
CREATE TEMP TABLE _err_b AS
    SELECT tests.redeem_error((SELECT payload ->> 'code' FROM _code_b)) AS err;
SELECT tests.logout();

SELECT is(
    split_part((SELECT err FROM _err_b), '|', 1),
    'device_has_data',
    'a device with a hand-made dish and a planned dinner is blocked without discard'
);
SELECT is(
    split_part((SELECT err FROM _err_b), '|', 2)::jsonb,
    '{"user_dishes": 1, "planned_dinners": 1, "other_members": 0}'::jsonb,
    'device_has_data DETAIL reports user_dishes, planned_dinners, other_members'
);

-- 8. The refusal rolled back: household B is untouched and the code still valid.
SELECT ok(
    EXISTS (SELECT 1 FROM dish WHERE id = tests.fixture('dish_b'))
    AND EXISTS (SELECT 1 FROM pairing_code
                 WHERE code = (SELECT payload ->> 'code' FROM _code_b) AND NOT consumed),
    'the refused redeem changed nothing: B''s dish is there, the code is still unconsumed'
);

-- 9. With discard: joins household A.
SELECT tests.login_as(tests.device_b());
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_b), true),
    tests.household_a(),
    'with p_discard_data the same code joins household A'
);
SELECT tests.logout();

-- 10/11. Household B is gone in full. seed.sql puts a row in EVERY household
--        table, so a table missing from the teardown order would have failed
--        the redeem above with an FK violation, and would show up here.
SELECT ok(
    NOT EXISTS (SELECT 1 FROM household WHERE id = tests.household_b()),
    'the discarded household row is deleted'
);
SELECT is(
    (SELECT sum(tests.count_visible(t, tests.household_b()))::int
       FROM unnest(tests.household_tables()) AS t),
    0,
    'no row of the discarded household survives in any household table'
);

-- 12. The adopted household is untouched, and B's device is now its member.
SELECT ok(
    EXISTS (SELECT 1 FROM dish WHERE id = tests.fixture('dish_a'))
    AND (SELECT count(*) FROM plan_day_dish WHERE household_id = tests.household_a()) = 1
    AND EXISTS (SELECT 1 FROM membership
                 WHERE device_id = tests.device_b() AND household_id = tests.household_a()),
    'household A keeps its data and gains device_b as a member'
);

-- ── Shared household 80: the leaver must not take the data with it ─────────
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_80 AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 13. Blocked, and the DETAIL says the data stays with one other device.
SELECT tests.login_as('80000000-0000-0000-0000-000000000001'::uuid);
CREATE TEMP TABLE _err_80 AS
    SELECT tests.redeem_error((SELECT payload ->> 'code' FROM _code_80)) AS err;
SELECT tests.logout();

SELECT is(
    split_part((SELECT err FROM _err_80), '|', 2)::jsonb,
    '{"user_dishes": 1, "planned_dinners": 0, "other_members": 1}'::jsonb,
    'a shared household reports other_members = 1'
);

-- 14. With discard it leaves and joins A ...
SELECT tests.login_as('80000000-0000-0000-0000-000000000001'::uuid);
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_80), true),
    tests.household_a(),
    'a member of a shared household joins A with p_discard_data'
);
SELECT tests.logout();

-- 15/16. ... and the shared household keeps its data and its other member.
SELECT ok(
    EXISTS (SELECT 1 FROM household WHERE id = '80000000-0000-0000-0000-000000000002')
    AND EXISTS (SELECT 1 FROM dish WHERE id = '80000000-0000-0000-0000-000000000005'),
    'discard never deletes a household that still has another member'
);
SELECT is(
    (SELECT array_agg(device_id::text ORDER BY device_id) FROM membership
      WHERE household_id = '80000000-0000-0000-0000-000000000002'),
    ARRAY['90000000-0000-0000-0000-000000000001'],
    'only the leaving device''s membership was removed'
);

SELECT * FROM finish();
ROLLBACK;
