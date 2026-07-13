-- Migration 00022: list audit log (FR-34, v0.7.1).
--
-- Append-only, household-synced history of user add/remove actions on the
-- global shopping list, so the two devices can coordinate. Each row carries a
-- name/qty snapshot so it stays readable even if the referenced ingredient is
-- later deleted (hence ingredient_id is nullable and ON DELETE SET NULL).
--
-- Scope (see ListRepository / CLAUDE.md): only user add/remove actions are
-- logged (manual add/remove, generated-row removal, restore). Automatic
-- regeneration churn and check/uncheck are NOT logged. Retention is capped
-- client-side (~30 days / ~200 events per list) to keep the sync bucket small.

CREATE TABLE IF NOT EXISTS list_event (
    id                  UUID PRIMARY KEY,
    shopping_list_id    UUID         NOT NULL REFERENCES shopping_list(id),
    household_id        UUID         NOT NULL,
    action              TEXT         NOT NULL
        CHECK (action IN ('added', 'removed', 'checked', 'unchecked')),
    ingredient_id       UUID         REFERENCES ingredient(id) ON DELETE SET NULL,
    name                TEXT         NOT NULL,
    qty                 REAL,
    unit                TEXT,
    device              TEXT,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_list_event_list
    ON list_event(shopping_list_id);

-- RLS: household-scoped, following the auth_household_ids() pattern (00006) and
-- the invariant of an explicit WITH CHECK on every write path.
ALTER TABLE list_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY "select_own_household" ON list_event
    FOR SELECT USING (household_id IN (SELECT auth_household_ids()));
CREATE POLICY "insert_own_household" ON list_event
    FOR INSERT WITH CHECK (household_id IN (SELECT auth_household_ids()));
CREATE POLICY "update_own_household" ON list_event
    FOR UPDATE
    USING (household_id IN (SELECT auth_household_ids()))
    WITH CHECK (household_id IN (SELECT auth_household_ids()));
CREATE POLICY "delete_own_household" ON list_event
    FOR DELETE USING (household_id IN (SELECT auth_household_ids()));

-- PowerSync publication (household bucket).
ALTER PUBLICATION powersync ADD TABLE list_event;
