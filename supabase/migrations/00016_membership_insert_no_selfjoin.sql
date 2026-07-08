-- 00016: P0.2 — remove the self-join branch from membership_insert.
--
-- Threat: the policy created in 00006_fix_infinite_recursion.sql was
--   WITH CHECK (device_id = auth.uid() OR household_id IN (SELECT auth_household_ids()))
-- The `device_id = auth.uid()` branch let ANY device insert a membership row
-- linking ITSELF to ANY household whose UUID it knows — a direct bypass of the
-- pairing flow. Combined with anonymous auth ("authenticated" ≈ the whole
-- internet), that is arbitrary household takeover of the data-access boundary.
--
-- Why the branch is unnecessary:
--   * First-member bootstrap inserts membership inside bootstrap_household()
--     (SECURITY DEFINER → bypasses RLS).
--   * Pairing inserts membership inside redeem_pairing_code()
--     (SECURITY DEFINER → bypasses RLS).
--   * The client never inserts membership locally (see lib/data/bootstrap.dart:
--     the row arrives via PowerSync sync-down, never via the upload queue).
-- So no legitimate PostgREST/PowerSync write path needs the self-join branch.
--
-- The remaining check still lets a device add rows to a household it already
-- belongs to (household_id IN auth_household_ids()), which is the only
-- non-privileged membership write we ever want to allow.

DROP POLICY IF EXISTS membership_insert ON membership;
CREATE POLICY membership_insert ON membership
  FOR INSERT
  WITH CHECK (household_id IN (SELECT auth_household_ids()));
