-- Group 9 — regression suite for migration 00026 (redeem_pairing_code's
-- teardown must clean the shopping-list chain of the abandoned household).
--
-- Since 00021 the shopping list is GLOBAL per household and is created the
-- first time the Lista tab is opened — no week_plan needed, so 00020's "the
-- plan/list chain is necessarily empty" assumption broke. A device that had
-- merely opened the Lista tab before pairing owned a shopping_list row whose
-- NO ACTION household_id FK made DELETE FROM household fail (23503): the whole
-- redeem aborted and the device could never pair (live incident, 04/08/2026).
--
-- Setup runs as the (implicit) owner role before any login_as — RLS-bypassing,
-- same convention as 06_pairing_seed_dishes.sql.

BEGIN;
SELECT plan(3);

-- Throwaway device 6... in its own bootstrap household, distinct from the A/B
-- fixtures and from Group 6's 4.../5... households. Contents mirror a real
-- bootstrap that opened the Lista tab: seeded catalog + global shopping list,
-- with rows across the list chain that also reference ingredient (the
-- ingredient_id FKs are NO ACTION too, so they would equally block the
-- teardown's DELETE FROM ingredient).
INSERT INTO household (id, default_guests, week_start_day, created_at, updated_at) VALUES
    ('60000000-0000-0000-0000-000000000002', 4, 1, now(), now());
INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at) VALUES
    (gen_random_uuid(), '60000000-0000-0000-0000-000000000002', '60000000-0000-0000-0000-000000000001', 'member', now(), now());
INSERT INTO ingredient (id, household_id, name, unit, seed_key) VALUES
    ('60000000-0000-0000-0000-000000000003', '60000000-0000-0000-0000-000000000002', 'seed ing 9', 'g', 'seed-ing-9');
INSERT INTO dish (id, household_id, name, seed_key) VALUES
    ('60000000-0000-0000-0000-000000000005', '60000000-0000-0000-0000-000000000002', 'seed dish 9', 'seed-dish-9');
INSERT INTO dish_ingredient (id, dish_id, ingredient_id, household_id, qty_base4) VALUES
    (gen_random_uuid(), '60000000-0000-0000-0000-000000000005', '60000000-0000-0000-0000-000000000003', '60000000-0000-0000-0000-000000000002', 100);
INSERT INTO shopping_list (id, household_id, generated_at, plan_hash) VALUES
    ('60000000-0000-0000-0000-000000000008', '60000000-0000-0000-0000-000000000002', now(), 'hash-9');
INSERT INTO list_generated_row (id, shopping_list_id, ingredient_id, household_id, unit) VALUES
    (gen_random_uuid(), '60000000-0000-0000-0000-000000000008', '60000000-0000-0000-0000-000000000003', '60000000-0000-0000-0000-000000000002', 'g');
INSERT INTO list_check (id, shopping_list_id, ingredient_id, household_id) VALUES
    (gen_random_uuid(), '60000000-0000-0000-0000-000000000008', '60000000-0000-0000-0000-000000000003', '60000000-0000-0000-0000-000000000002');
INSERT INTO list_event (id, shopping_list_id, household_id, action, ingredient_id, name) VALUES
    (gen_random_uuid(), '60000000-0000-0000-0000-000000000008', '60000000-0000-0000-0000-000000000002', 'added', '60000000-0000-0000-0000-000000000003', 'seed ing 9');

-- Inviter (household A) mints a code.
SELECT tests.login_as(tests.device_a());
CREATE TEMP TABLE _code_list AS SELECT create_pairing_code() AS payload;
SELECT tests.logout();

-- 1. THE regression: before 00026 this raised an FK violation (23503) from the
--    teardown's DELETE FROM ingredient / DELETE FROM household.
SELECT tests.login_as('60000000-0000-0000-0000-000000000001'::uuid);
SELECT is(
    redeem_pairing_code((SELECT payload ->> 'code' FROM _code_list)),
    tests.household_a(),
    'a device whose bootstrap household has a (global) shopping list can pair (00026 regression)'
);
SELECT tests.logout();

-- 2/3. The abandoned household and its whole list chain are gone.
SELECT ok(
    NOT EXISTS (SELECT 1 FROM household WHERE id = '60000000-0000-0000-0000-000000000002'),
    'the abandoned household is deleted (no FK block from the list chain)'
);
SELECT is(
    (SELECT (SELECT count(*) FROM shopping_list WHERE household_id = '60000000-0000-0000-0000-000000000002')
          + (SELECT count(*) FROM list_generated_row WHERE household_id = '60000000-0000-0000-0000-000000000002')
          + (SELECT count(*) FROM list_check WHERE household_id = '60000000-0000-0000-0000-000000000002')
          + (SELECT count(*) FROM list_event WHERE household_id = '60000000-0000-0000-0000-000000000002'))::int,
    0,
    'shopping_list and every list_* row of the abandoned household are deleted'
);

SELECT * FROM finish();
ROLLBACK;
