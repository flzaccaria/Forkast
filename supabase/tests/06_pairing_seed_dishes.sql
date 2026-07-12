-- Group 6 — regression suite for migration 00020 (pairing must ignore seeded
-- dishes when deciding whether a joining device "already has data").
--
-- Before 00020, redeem_pairing_code() raised 'device_has_data' whenever the
-- joining device's household had ANY dish row. Every device seeds the dish
-- catalog on first launch, so no device could ever pair. This suite pins the
-- fixed behavior: a device whose only content is SEEDED dishes (seed_key set)
-- and no week_plan can pair; a device with a genuinely user-created dish
-- (seed_key IS NULL) is still blocked.
--
-- Setup runs as the (implicit) owner role before any login_as -- RLS-bypassing,
-- same convention as supabase/seed.sql's fixture builder.

BEGIN;
SELECT plan(4);

-- Two throwaway devices, each in its own bootstrap household, distinct from the
-- A/B fixtures. Literal UUIDs (not gen_random_uuid) so a failing assertion is
-- traceable by eye. Reuses fixture household A as the inviter.
--   4........ : device whose household holds ONLY seeded dishes  -> may pair
--   5........ : device whose household holds a user-created dish  -> blocked
INSERT INTO household (id, default_guests, week_start_day, created_at, updated_at) VALUES
    ('40000000-0000-0000-0000-000000000002', 4, 1, now(), now()),
    ('50000000-0000-0000-0000-000000000002', 4, 1, now(), now());
INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at) VALUES
    (gen_random_uuid(), '40000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-000000000001', 'member', now(), now()),
    (gen_random_uuid(), '50000000-0000-0000-0000-000000000002', '50000000-0000-0000-0000-000000000001', 'member', now(), now());
-- Seed-only household: a dish WITH a seed_key (the default catalog). Give it a
-- dish_ingredient too, so the cleanup's cascade (dish -> dish_ingredient) is
-- actually exercised -- if the FK cleanup regressed, DELETE household would fail.
INSERT INTO ingredient (id, household_id, name, unit, seed_key) VALUES
    ('40000000-0000-0000-0000-000000000003', '40000000-0000-0000-0000-000000000002', 'seed ing', 'g', 'seed-ing');
INSERT INTO dish (id, household_id, name, seed_key) VALUES
    ('40000000-0000-0000-0000-000000000005', '40000000-0000-0000-0000-000000000002', 'seed dish', 'seed-dish');
INSERT INTO dish_ingredient (id, dish_id, ingredient_id, household_id, qty_base4) VALUES
    (gen_random_uuid(), '40000000-0000-0000-0000-000000000005', '40000000-0000-0000-0000-000000000003', '40000000-0000-0000-0000-000000000002', 100);
-- User-dish household: a dish with NO seed_key (user-created) -> must block.
INSERT INTO dish (id, household_id, name, seed_key) VALUES
    ('50000000-0000-0000-0000-000000000005', '50000000-0000-0000-0000-000000000002', 'my own dish', NULL);

-- Inviter (household A) mints a code.
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_seed AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 1. The seed-only device successfully adopts household A (THE regression).
SELECT tests.login_as('40000000-0000-0000-0000-000000000001'::uuid);
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_seed)),
    tests.household_a(),
    'a device whose only content is SEEDED dishes can pair (00020 regression)'
);
SELECT tests.logout();

-- 2. Its abandoned bootstrap household was fully cleaned up -- proving the
--    dish (+ dish_ingredient cascade) was deleted before DELETE household, so
--    the dish.household_id FK did not block the teardown.
SELECT ok(
    NOT EXISTS (SELECT 1 FROM household WHERE id = '40000000-0000-0000-0000-000000000002'),
    'the abandoned seed-only household is deleted (no FK block from leftover seed dishes)'
);
SELECT is(
    (SELECT count(*)::int FROM dish WHERE household_id = '40000000-0000-0000-0000-000000000002'),
    0,
    'the abandoned household''s seeded dishes are gone'
);

-- 3. A device with a genuinely user-created dish (seed_key IS NULL) is STILL
--    blocked -- the guard protects real user content, only seed data is ignored.
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_user AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

SELECT tests.login_as('50000000-0000-0000-0000-000000000001'::uuid);
SELECT throws_like(
    format($$ SELECT redeem_pairing_code(%L) $$, (SELECT payload ->> 'code' FROM _code_user)),
    '%device_has_data%',
    'a device with a user-created dish (seed_key IS NULL) is still blocked'
);
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
