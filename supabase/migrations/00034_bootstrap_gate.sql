-- 00034: bootstrap gate. The owner can close self-service household creation
-- (05/11/2026, owner decision: this instance is single-tenant, one family).
--
-- WHY. Every browser that opens the app's URL signs in anonymously and calls
-- bootstrap_household(), which creates a household; the client then seeds a
-- catalog into it and, on a build with a recipe batch, imports thousands of
-- rows. All of it lands on the shared Supabase/PowerSync instance whose
-- Free-plan quota the family depends on. Sync isolation is not the problem
-- (RLS and the sync rules keep households apart); the cost is. So household
-- CREATION is gated, not sign-in: a signed-in stranger without a pairing code
-- can do nothing, and never opens a sync stream either (the client connects
-- PowerSync only once it has a household).
--
-- WHAT.
--   * bootstrap_gate: a single-row, server-only flag. It ships OPEN, so a
--     from-zero deploy can create its first household. The owner closes it once
--     the family's devices are set up and reopens it on demand, with one
--     statement in the SQL Editor (or over SUPABASE_DB_URL; docs/DEPLOY.md §8):
--       UPDATE bootstrap_gate SET is_open = false, updated_at = now() WHERE id;  -- close
--       UPDATE bootstrap_gate SET is_open = true,  updated_at = now() WHERE id;  -- reopen
--     The effect is immediate: the RPC reads the row on every call.
--     Deny-all to the client roles, like pairing_code: RLS on, no policy, no
--     grant. Not added to the `powersync` publication (a table list since
--     00001) and not in the sync rules: no client ever reads it, none can
--     write it, and there is no client-side toggle on purpose.
--   * bootstrap_household(): the "already a member -> return it" early return
--     stays FIRST and is never gated. A device that bootstrapped or paired
--     before the gate closed is never blocked, and neither is the first launch
--     after a redeem whose membership hasn't synced down yet. Only the
--     new-household path reads the gate, and raises 'bootstrap_closed'
--     (SQLSTATE P0001, which PostgREST answers with HTTP 400). The client maps
--     it to the join screen (lib/data/bootstrap.dart, BootstrapClosedException).
--     A MISSING row reads as CLOSED: the flag guards a cost, and a deleted row
--     is a mistake to notice, not a reason to open the door. Re-create it with
--       INSERT INTO bootstrap_gate (id, is_open) VALUES (true, true);
--     Signature, return type, SECURITY DEFINER and search_path are unchanged,
--     so CREATE OR REPLACE keeps the function's ACL; the grants are restated
--     at the end anyway, as 00033 does, so this file reads as the full contract.
--
-- NOT gated, on purpose: redeem_pairing_code() and create_pairing_code(). With
-- the gate closed, pairing is the ONLY way in. That is the point, and it is also
-- why the pairing hardening (00017's throttle, P1.3's CAPTCHA) matters as much
-- as before.
--
-- The PowerSync keep-alive is unaffected: its identity has no membership and
-- never calls bootstrap_household() (scripts/powersync_keepalive.mjs makes only
-- /auth/v1/token, /sync/stream and /auth/v1/logout). Don't "fix" it.
--
-- DEPLOY ORDER. No constraint for applying this migration: the gate ships open,
-- so every client keeps bootstrapping as before. But CLOSE the gate only once
-- the deployed web build knows BootstrapClosedException (the release that ships
-- with this migration). An older build shows its generic startup error screen
-- instead of the join screen.
--
-- pgTAP: Group 15 (15_bootstrap_gate.sql). Group 13 lists the table with the
-- deny-all exclusions, and seed.sql re-revokes it after its blanket anon grant.
-- It has no household_id, so it is not in tests.household_tables() and not in
-- any teardown order (redeem, QA cleanup).

-- ------------------------------------------------------------
-- 1. The gate: one row, server-only.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.bootstrap_gate (
    id         BOOLEAN     PRIMARY KEY DEFAULT true CHECK (id),  -- at most one row
    is_open    BOOLEAN     NOT NULL DEFAULT true,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.bootstrap_gate (id, is_open) VALUES (true, true)
ON CONFLICT (id) DO NOTHING;

-- Deny-all, the pairing_code pattern (00015). The REVOKE matters on the owner's
-- project: its legacy default privileges grant every new table to anon and
-- authenticated (CLAUDE.md, "Open points", P4). RLS with no policy would deny
-- them anyway; both layers are kept, as for the pairing tables.
ALTER TABLE public.bootstrap_gate ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.bootstrap_gate FROM PUBLIC, anon, authenticated;

COMMENT ON TABLE public.bootstrap_gate IS
    'Single-row flag: may a device with no household create one? Owner-only '
    '(SQL Editor / SUPABASE_DB_URL). Read by bootstrap_household(). Not synced. '
    'Migration 00034, docs/DEPLOY.md §8.';

-- ------------------------------------------------------------
-- 2. bootstrap_household(): as in 00013, plus the gate on the new-household path.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.bootstrap_household()
RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_device    UUID := auth.uid();
  v_household UUID;
BEGIN
  IF v_device IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;

  -- Idempotent path FIRST, never gated: re-launches, devices set up before the
  -- gate closed, and the first launch after a redeem all end here.
  SELECT household_id INTO v_household FROM membership WHERE device_id = v_device LIMIT 1;
  IF v_household IS NOT NULL THEN RETURN v_household; END IF;

  -- A new household only while the owner keeps the gate open. No row = closed.
  IF NOT coalesce((SELECT is_open FROM bootstrap_gate WHERE id), false) THEN
    RAISE EXCEPTION 'bootstrap_closed'
      USING HINT = 'Join an existing household with a pairing code (redeem_pairing_code).';
  END IF;

  v_household := gen_random_uuid();
  INSERT INTO household (id, default_guests, week_start_day, created_at, updated_at)
    VALUES (v_household, 4, 1, now(), now());
  INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
    VALUES (gen_random_uuid(), v_household, v_device, 'member', now(), now());
  RETURN v_household;
END $$;

-- Unchanged contract (00013/00033), restated: signed-in devices only.
REVOKE EXECUTE ON FUNCTION public.bootstrap_household() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bootstrap_household() TO authenticated;
