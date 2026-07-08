-- 00018: P2.1 — minimal membership anti-escalation.
--
-- Decision (product): no `owner` role yet (phase-1 = trusted family that
-- already shares all data). We enforce only the floor:
--   1. membership rows are IMMUTABLE from the client — no change to
--      role / device_id / household_id via PostgREST. Blocks self-escalation
--      and re-homing a membership into another household.
--   2. a client cannot DELETE the last membership of a household (no orphaning).
--
-- Enforced by a trigger, not RLS, because:
--   * a WITH CHECK policy sees only the NEW row, so it cannot detect that
--     `role` changed relative to OLD, and
--   * "is this the last member" needs to count sibling rows.
--
-- The trigger is SECURITY INVOKER (the default), so `current_user` reflects the
-- actual writer. It enforces ONLY for the client roles (authenticated/anon).
-- The SECURITY DEFINER functions (bootstrap_household, redeem_pairing_code) run
-- as the function OWNER — and redeem legitimately deletes a device's old, last
-- membership while re-homing it — so they are exempt and keep working.
--
-- The app never writes membership from the client today (it only reads the row
-- delivered by sync), so this trigger constrains no current flow; it is a guard
-- against a hostile client crafting direct PostgREST writes.

CREATE OR REPLACE FUNCTION membership_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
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
        IF (SELECT count(*) FROM membership
            WHERE household_id = OLD.household_id) <= 1 THEN
            RAISE EXCEPTION 'cannot_remove_last_member';
        END IF;
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS membership_guard_trg ON membership;
CREATE TRIGGER membership_guard_trg
    BEFORE UPDATE OR DELETE ON membership
    FOR EACH ROW EXECUTE FUNCTION membership_guard();
