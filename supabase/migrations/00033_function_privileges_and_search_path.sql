-- 00033: Security Advisor remediation, functions only (30/10/2026).
--
-- A live `get_advisors(security)` run on the hosted project flagged the three
-- items below. None was exploitable; each was exposed surface or hygiene.
-- Table policies and table grants are deliberately NOT touched here: whether to
-- revoke the legacy `anon` table grants is an open decision (CLAUDE.md, "Open
-- points").
--
-- 1. public.rls_auto_enable() + event trigger `ensure_rls`. They existed on the
--    hosted project only, created out of band, and were in no migration. Both
--    are byte for byte the snippet in Supabase's RLS guide ("Auto-enable RLS
--    for new tables"): after every CREATE TABLE in `public` they run ALTER
--    TABLE ... ENABLE ROW LEVEL SECURITY. That is a safety net for this
--    project's own invariant, "never create a table without RLS". So they are
--    KEPT and written down here: dropping them would remove the net, and the
--    repository has to describe prod. On the hosted DB this is a no-op for the
--    function body (same text), and the trigger is created only if missing.
--    The snippet ships without a REVOKE, so the default privileges of a
--    pre-30/05/2026 project left the function EXECUTE-able by anon and
--    authenticated through /rest/v1/rpc (advisor lints 0028/0029). A direct
--    call never runs the body: supautils turns it into a no-op for the client
--    roles, PL/pgSQL refuses it for the others ("trigger functions can only be
--    called as triggers"), and pg_event_trigger_ddl_commands() fails outside
--    an event trigger anyway. Postgres does not check EXECUTE when an event
--    trigger fires, so the REVOKE below does not change when it runs (verified
--    locally on PG17 with EXECUTE revoked from every role, the owner included).
--
-- 2. membership_guard() (00018) had no pinned search_path (advisor lint 0011),
--    so `membership` resolved through the writer's search_path. It is SECURITY
--    INVOKER, so the risk was low. Now `SET search_path = ''` with the table
--    reference schema-qualified; the body is otherwise unchanged. CREATE OR
--    REPLACE keeps membership_guard_trg attached.
--
-- 3. anon could EXECUTE bootstrap_household(), create_pairing_code() and
--    auth_household_ids(). 00006/00007/00013 revoked them from PUBLIC, but a
--    pre-30/05/2026 project's default privileges grant EXECUTE to anon BY NAME,
--    which REVOKE ... FROM PUBLIC does not touch; create_pairing_code() never
--    had even that. All three need a JWT (auth.uid() is NULL without one), so
--    nothing was reachable. The app calls them only after the anonymous
--    sign-in, i.e. as `authenticated`, which keeps EXECUTE.
--    ⚠️ auth_household_ids() is also called by every household table's RLS
--    policy, and those policies have no TO clause, so they apply to anon too.
--    Where anon still holds table privileges (the owner's project, and
--    seed.sql locally), an anon read of a household table now fails with 42501
--    "permission denied for function auth_household_ids" instead of returning
--    zero rows. That fails closed, with the SQLSTATE the upload connector
--    already treats as permanent (an anon write was already 42501 from RLS),
--    and the app never queries as anon. Group 14 pins it.
--
-- No table, policy, publication or sync-rule change. No deploy-ordering
-- constraint: the client sends nothing new. pgTAP: Group 14
-- (14_function_hardening.sql).

-- ------------------------------------------------------------
-- 1. Auto-enable RLS on new public tables (Supabase RLS guide snippet).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rls_auto_enable()
RETURNS EVENT_TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated;

-- Created only if missing: the hosted project already has it, and dropping it
-- there first would open a window with no net.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_event_trigger WHERE evtname = 'ensure_rls') THEN
        CREATE EVENT TRIGGER ensure_rls
            ON ddl_command_end
            WHEN TAG IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
            EXECUTE FUNCTION public.rls_auto_enable();
    END IF;
END $$;

-- ------------------------------------------------------------
-- 2. membership_guard: pinned search_path. Body as in 00018.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.membership_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    -- Only constrain direct client writes. Privileged RPCs (SECURITY DEFINER,
    -- running as the owner) and service_role are exempt.
    IF current_user NOT IN ('authenticated', 'anon') THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF NEW.role        IS DISTINCT FROM OLD.role
        OR NEW.device_id   IS DISTINCT FROM OLD.device_id
        OR NEW.household_id IS DISTINCT FROM OLD.household_id THEN
            RAISE EXCEPTION 'membership_immutable_field'
                USING HINT = 'role/device_id/household_id cannot be changed by a client';
        END IF;
        RETURN NEW;
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF (SELECT count(*) FROM public.membership
            WHERE household_id = OLD.household_id) <= 1 THEN
            RAISE EXCEPTION 'cannot_remove_last_member';
        END IF;
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

-- ------------------------------------------------------------
-- 3. Privileged RPCs: authenticated only. The GRANTs are already in place
--    (00006/00013/00017); restated so this file reads as the full contract.
-- ------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.bootstrap_household() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_pairing_code() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.auth_household_ids()  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bootstrap_household() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_pairing_code() TO authenticated;
GRANT EXECUTE ON FUNCTION public.auth_household_ids()  TO authenticated;
