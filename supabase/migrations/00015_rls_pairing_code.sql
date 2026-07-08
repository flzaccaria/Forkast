-- 00015: P0.1 — lock down pairing_code.
--
-- Threat: pairing_code never had RLS. A `public` table without RLS is fully
-- readable/writable via PostgREST by anyone holding the (public) anon key.
-- Since our identity is an anonymous Supabase user, "authenticated" ≈ "all of
-- the internet". An attacker could therefore:
--   * SELECT every household's active pairing codes, then
--   * redeem_pairing_code() onto an arbitrary household → full data access.
--
-- Fix: enable RLS and define NO policy. With RLS on and no policy, every direct
-- (non-owner) access is denied. The create_pairing_code() / redeem_pairing_code()
-- RPCs are SECURITY DEFINER and run as the function owner, which BYPASSES RLS —
-- so pairing keeps working end-to-end without any table grant to client roles.
--
-- Defense-in-depth: also revoke the table privileges from anon/authenticated so
-- PostgREST cannot reach the table even if a future migration accidentally adds
-- a permissive policy.
--
-- Idempotent: ENABLE ROW LEVEL SECURITY and REVOKE are safe to re-run.

ALTER TABLE pairing_code ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON pairing_code FROM anon, authenticated;
