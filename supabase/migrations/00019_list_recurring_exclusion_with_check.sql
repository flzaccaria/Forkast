-- 00019: P3.2 — uniform WITH CHECK on every write policy.
--
-- list_recurring_exclusion (migration 00014) shipped its UPDATE policy with a
-- USING clause but no WITH CHECK. Without WITH CHECK, an UPDATE could rewrite
-- household_id to a value outside the caller's households (moving the row out
-- of scope). No app path issues UPDATEs on this table, but we align it with
-- every other table's write policies and with the CLAUDE.md invariant
-- ("every write policy has an explicit WITH CHECK").
--
-- Idempotent: DROP POLICY IF EXISTS + CREATE.

DROP POLICY IF EXISTS "update_own_household" ON list_recurring_exclusion;
CREATE POLICY "update_own_household" ON list_recurring_exclusion
    FOR UPDATE
    USING (household_id IN (SELECT auth_household_ids()))
    WITH CHECK (household_id IN (SELECT auth_household_ids()));
