-- Migration 00021: global shopping list (FR-10 v0.7.1) + manual item catalog
-- reference (FR-13 v0.7.1).
--
-- The shopping list stops being scoped by week: from now on there is a single
-- global list per household, aggregating every future planned dinner (see
-- ListRepository). Manual items reference a catalog ingredient so they inherit
-- reparto/unit and aggregate with generated/recurring rows instead of piling up
-- as free-text duplicates.
--
-- On a from-scratch `supabase db reset` all of these tables are empty, so the
-- collapse DO-block is a no-op; on the hosted project it folds the existing
-- per-week lists into one per household before dropping week_plan_id.

-- 1. Manual items reference the catalog (nullable: legacy free-text items keep
--    ingredient_id = NULL).
ALTER TABLE list_manual_item
    ADD COLUMN IF NOT EXISTS ingredient_id UUID REFERENCES ingredient(id);

CREATE INDEX IF NOT EXISTS idx_list_manual_ingredient
    ON list_manual_item(ingredient_id);

-- 2. Collapse the per-week shopping lists into a single canonical list per
--    household, re-pointing every child row. Generated rows are derivable
--    (ADR-004) so they are simply dropped and regenerated on next open; the
--    persistent manual layer (manual items, overrides, checks, recurring
--    exclusions) is re-pointed, dropping rows that would violate the per-list
--    UNIQUE constraints (keeping the canonical list's existing row).
DO $$
DECLARE
    h          UUID;
    canonical  UUID;
BEGIN
    FOR h IN SELECT DISTINCT household_id FROM shopping_list LOOP
        SELECT id INTO canonical
            FROM shopping_list
            WHERE household_id = h
            ORDER BY created_at ASC, id ASC
            LIMIT 1;

        -- Derivable snapshot: drop non-canonical generated rows.
        DELETE FROM list_generated_row
            WHERE household_id = h AND shopping_list_id <> canonical;

        -- Manual items are additive/persistent: re-point them all.
        UPDATE list_manual_item
            SET shopping_list_id = canonical
            WHERE household_id = h AND shopping_list_id <> canonical;

        -- Overrides: UNIQUE(shopping_list_id, ingredient_id).
        DELETE FROM list_override o
            WHERE o.household_id = h AND o.shopping_list_id <> canonical
              AND EXISTS (SELECT 1 FROM list_override c
                          WHERE c.shopping_list_id = canonical
                            AND c.ingredient_id = o.ingredient_id);
        UPDATE list_override
            SET shopping_list_id = canonical
            WHERE household_id = h AND shopping_list_id <> canonical;

        -- Checks: partial UNIQUE on (shopping_list_id, ingredient_id).
        DELETE FROM list_check c
            WHERE c.household_id = h AND c.shopping_list_id <> canonical
              AND c.ingredient_id IS NOT NULL
              AND EXISTS (SELECT 1 FROM list_check k
                          WHERE k.shopping_list_id = canonical
                            AND k.ingredient_id = c.ingredient_id);
        UPDATE list_check
            SET shopping_list_id = canonical
            WHERE household_id = h AND shopping_list_id <> canonical;

        -- Recurring exclusions: UNIQUE(shopping_list_id, ingredient_id).
        DELETE FROM list_recurring_exclusion e
            WHERE e.household_id = h AND e.shopping_list_id <> canonical
              AND EXISTS (SELECT 1 FROM list_recurring_exclusion c
                          WHERE c.shopping_list_id = canonical
                            AND c.ingredient_id = e.ingredient_id);
        UPDATE list_recurring_exclusion
            SET shopping_list_id = canonical
            WHERE household_id = h AND shopping_list_id <> canonical;

        -- Remove the now-empty non-canonical lists.
        DELETE FROM shopping_list
            WHERE household_id = h AND id <> canonical;
    END LOOP;
END $$;

-- 3. Drop the week scoping. The global list is keyed by household_id only.
DROP INDEX IF EXISTS idx_shopping_list_week_plan;
ALTER TABLE shopping_list DROP COLUMN IF EXISTS week_plan_id;
