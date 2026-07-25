-- 00023: deduplicate seeded dishes + enforce one dish per (household, seed_key).
--
-- BUG: `dish` shipped without ANY uniqueness constraint, unlike `ingredient`
-- and `tag`, which both carry UNIQUE(household_id, name) since 00001. Dish
-- seeding is client-side and per-device (lib/data/seed_dishes.dart), keyed by
-- `seed_key` with client-generated UUIDs. When two devices in the same
-- household seed before the catalog sync settles -- e.g. a freshly paired
-- second device that runs its seed against the adopted household before the
-- sync-down lands -- each inserts its OWN row for the same seed_key, so the
-- household ends up with duplicate dishes. Because there was no constraint,
-- BOTH uploads succeeded (unlike ingredients, whose duplicate upload is
-- rejected and reverted), so the duplicates persisted in the catalog and the
-- dish picker.
--
-- FIX (two parts):
--   1. Deduplicate existing seeded dishes: for each (household_id, seed_key)
--      group with >1 row keep the OLDEST (created_at, then id) as the survivor
--      -- matching the client-side "pick the oldest" convergence used for
--      week_plan -- and re-home its associations (plan_day_dish, dish_ingredient,
--      dish_tag) onto the survivor BEFORE deleting the losers.
--      * plan_day_dish.dish_id has NO ON DELETE CASCADE (00001), so a loser
--        still referenced by a plan cannot be deleted until its rows are moved
--        -- which also PRESERVES the user's planned dinners.
--      * dish_ingredient / dish_tag DO cascade from dish, so rows left on a
--        loser (the ones that would violate their UNIQUE(dish_id, …)) are
--        cleaned by the loser's deletion.
--   2. Add a PARTIAL unique index so a device's duplicate seed upload is
--      rejected server-side (class 23) and reverted by the PowerSync connector,
--      exactly like ingredient/tag. Only SEEDED dishes are constrained:
--      user-created dishes (seed_key IS NULL) are created once on one device
--      and synced, never independently duplicated, and a user may legitimately
--      want two dishes sharing a free-text name.
--
-- Client note: the local drift schema carries NO unique constraints (they are
-- all Postgres-side), so this does NOT risk rejecting a legitimate sync-down of
-- another device's row; it only blocks the second device's UPLOAD of a
-- duplicate. Purely additive to PowerSync -- no schema / sync-rule change.

DO $$
DECLARE
    v_grp      RECORD;
    v_survivor UUID;
BEGIN
    FOR v_grp IN
        SELECT household_id, seed_key
        FROM dish
        WHERE seed_key IS NOT NULL
        GROUP BY household_id, seed_key
        HAVING count(*) > 1
    LOOP
        SELECT id INTO v_survivor
        FROM dish
        WHERE household_id = v_grp.household_id AND seed_key = v_grp.seed_key
        ORDER BY created_at ASC, id ASC
        LIMIT 1;

        -- plan_day_dish (no cascade): drop a loser row when the same evening
        -- already carries the survivor dish, then re-home the rest.
        DELETE FROM plan_day_dish l
        USING dish d
        WHERE l.dish_id = d.id
          AND d.household_id = v_grp.household_id AND d.seed_key = v_grp.seed_key
          AND l.dish_id <> v_survivor
          AND EXISTS (SELECT 1 FROM plan_day_dish s
                      WHERE s.plan_day_id = l.plan_day_id AND s.dish_id = v_survivor);
        UPDATE plan_day_dish l
        SET dish_id = v_survivor
        FROM dish d
        WHERE l.dish_id = d.id
          AND d.household_id = v_grp.household_id AND d.seed_key = v_grp.seed_key
          AND l.dish_id <> v_survivor;

        -- dish_ingredient (UNIQUE(dish_id, ingredient_id)): move only the
        -- non-conflicting rows; the rest cascade-delete with the loser dish.
        UPDATE dish_ingredient l
        SET dish_id = v_survivor
        FROM dish d
        WHERE l.dish_id = d.id
          AND d.household_id = v_grp.household_id AND d.seed_key = v_grp.seed_key
          AND l.dish_id <> v_survivor
          AND NOT EXISTS (SELECT 1 FROM dish_ingredient s
                          WHERE s.dish_id = v_survivor
                            AND s.ingredient_id = l.ingredient_id);

        -- dish_tag (UNIQUE(dish_id, tag_id)): same strategy.
        UPDATE dish_tag l
        SET dish_id = v_survivor
        FROM dish d
        WHERE l.dish_id = d.id
          AND d.household_id = v_grp.household_id AND d.seed_key = v_grp.seed_key
          AND l.dish_id <> v_survivor
          AND NOT EXISTS (SELECT 1 FROM dish_tag s
                          WHERE s.dish_id = v_survivor AND s.tag_id = l.tag_id);

        DELETE FROM dish
        WHERE household_id = v_grp.household_id AND seed_key = v_grp.seed_key
          AND id <> v_survivor;
    END LOOP;
END $$;

-- Safety: collapse any duplicate (plan_day_id, dish_id) rows the re-homing may
-- have produced (or that pre-existed), keeping the lowest id. Idempotent.
DELETE FROM plan_day_dish a
USING plan_day_dish b
WHERE a.plan_day_id = b.plan_day_id
  AND a.dish_id = b.dish_id
  AND a.id > b.id;

CREATE UNIQUE INDEX IF NOT EXISTS dish_household_seed_key_uniq
    ON dish (household_id, seed_key)
    WHERE seed_key IS NOT NULL;
