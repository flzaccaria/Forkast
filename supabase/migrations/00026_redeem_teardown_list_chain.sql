-- 00026: redeem_pairing_code() teardown must clean the shopping-list chain.
--
-- BUG (reported 04/08/2026, live pairing failure "Abbinamento non riuscito"):
-- 00020's teardown assumed "No week_plan can exist here (the guard blocks it),
-- so the plan/list chain is necessarily empty". That was true when the
-- shopping list hung off a week_plan -- but since 00021 the list is GLOBAL per
-- household and needs no plan. Worse: it is created with NO user action at
-- all -- AppShell mounts the Lista tab on the SECOND FRAME of startup
-- (progressive mount) and ListScreen auto-generates the list when watchList()
-- emits null. So EVERY bootstrapped device owns a shopping_list row within
-- ~1s of first launch, its household_id FK is NO ACTION (00001), DELETE FROM
-- household failed with 23503 and the whole redeem aborted: pairing was
-- structurally broken for every new device from 00021 until this migration --
-- the client shows the generic failure and the device can never pair. (Any list_* rows would equally block DELETE FROM ingredient via
-- their NO ACTION ingredient_id FKs.)
--
-- Fix: delete the list chain children-first, then shopping_list, before
-- dish/ingredient/tag/household. Order mirrors
-- tests.household_tables_delete_order() in supabase/seed.sql (kept in sync by
-- hand -- seed.sql lives only in the local test env). The device_has_data
-- guard is deliberately unchanged: an auto-created (or even used) shopping
-- list on a bootstrap household is not user content worth blocking a pairing
-- over -- the list is derived state (ADR-004) and the adopted household has
-- its own.
--
-- Everything else (throttle, single-active-code, idempotent re-join, contract:
-- UUID on success / NULL on invalid / RAISE on lockout, seed-dish handling)
-- is unchanged from 00020.

CREATE OR REPLACE FUNCTION redeem_pairing_code(p_code TEXT)
RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_device    UUID := auth.uid();
    v_household UUID;
    v_old       RECORD;
    v_attempt   pairing_attempt%ROWTYPE;
    c_window    CONSTANT INTERVAL := INTERVAL '10 minutes';
    c_max_fails CONSTANT INT      := 5;
    c_lockout   CONSTANT INTERVAL := INTERVAL '15 minutes';
BEGIN
    IF v_device IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;

    -- Throttle gate: block if this device is inside a lockout window.
    SELECT * INTO v_attempt FROM pairing_attempt
        WHERE device_id = v_device FOR UPDATE;
    IF FOUND AND v_attempt.blocked_until IS NOT NULL
             AND v_attempt.blocked_until > now() THEN
        RAISE EXCEPTION 'too_many_attempts';
    END IF;

    -- Sweep stale codes opportunistically.
    DELETE FROM pairing_code WHERE expires_at < now() OR consumed = TRUE;

    -- Look up the code.
    SELECT household_id INTO v_household FROM pairing_code
        WHERE code = p_code AND consumed = FALSE AND expires_at > now()
        FOR UPDATE;

    IF v_household IS NULL THEN
        -- Invalid/expired. Record the failed attempt and RETURN (not RAISE) so
        -- the counter commits (a RAISE would roll it back). Reset the window if
        -- it has elapsed. The DO UPDATE branch references the LIVE row
        -- (pairing_attempt.*), not the pre-read v_attempt, so it is correct even
        -- under a concurrent same-device redeem and never nulls a NOT NULL col.
        INSERT INTO pairing_attempt (device_id, failed_count, window_start,
                                     blocked_until, updated_at)
        VALUES (v_device, 1, now(), NULL, now())
        ON CONFLICT (device_id) DO UPDATE SET
            failed_count  = CASE WHEN pairing_attempt.window_start < now() - c_window
                                 THEN 1 ELSE pairing_attempt.failed_count + 1 END,
            window_start  = CASE WHEN pairing_attempt.window_start < now() - c_window
                                 THEN now() ELSE pairing_attempt.window_start END,
            blocked_until = CASE
                WHEN (CASE WHEN pairing_attempt.window_start < now() - c_window
                           THEN 1 ELSE pairing_attempt.failed_count + 1 END) >= c_max_fails
                THEN now() + c_lockout
                ELSE pairing_attempt.blocked_until END,
            updated_at    = now();

        RETURN NULL;  -- client maps NULL → "invalid or expired code"
    END IF;

    -- Success path: clear this device's throttle state.
    DELETE FROM pairing_attempt WHERE device_id = v_device;

    -- Already a member: idempotent.
    IF EXISTS (SELECT 1 FROM membership
               WHERE device_id = v_device AND household_id = v_household) THEN
        UPDATE pairing_code SET consumed = TRUE WHERE code = p_code;
        RETURN v_household;
    END IF;

    -- Block only if the device owns genuinely user-created content: a dish the
    -- user created (seed_key IS NULL) or any week_plan. Seeded dishes (seed_key
    -- set) are the default catalog and are NOT a reason to block -- otherwise no
    -- freshly-bootstrapped device could ever pair (see migration 00020 header).
    IF EXISTS (
        SELECT 1 FROM membership m
        WHERE m.device_id = v_device
          AND ( EXISTS (SELECT 1 FROM dish d
                        WHERE d.household_id = m.household_id AND d.seed_key IS NULL) OR
                EXISTS (SELECT 1 FROM week_plan w WHERE w.household_id = m.household_id) )
    ) THEN
        RAISE EXCEPTION 'device_has_data';
    END IF;

    -- Remove the device's old (empty of user data) memberships/households;
    -- cascade-clean orphaned seed data. household_id FKs have NO ON DELETE
    -- CASCADE (00001), so children go first:
    --   * the list chain (list_* reference shopping_list AND ingredient with
    --     NO ACTION FKs), then shopping_list -- since 00021 the GLOBAL list is
    --     created by merely opening the Lista tab, plan or no plan;
    --   * then dish (cascades dish_tag / dish_ingredient), ingredient, tag;
    --   * finally the household row.
    -- No week_plan can exist here (guard above), so the plan chain is empty.
    FOR v_old IN SELECT household_id FROM membership WHERE device_id = v_device LOOP
        DELETE FROM membership WHERE device_id = v_device AND household_id = v_old.household_id;
        IF NOT EXISTS (SELECT 1 FROM membership WHERE household_id = v_old.household_id) THEN
            DELETE FROM list_check               WHERE household_id = v_old.household_id;
            DELETE FROM list_override            WHERE household_id = v_old.household_id;
            DELETE FROM list_manual_item         WHERE household_id = v_old.household_id;
            DELETE FROM list_generated_row       WHERE household_id = v_old.household_id;
            DELETE FROM list_recurring_exclusion WHERE household_id = v_old.household_id;
            DELETE FROM list_event               WHERE household_id = v_old.household_id;
            DELETE FROM shopping_list            WHERE household_id = v_old.household_id;
            DELETE FROM dish                     WHERE household_id = v_old.household_id;
            DELETE FROM ingredient               WHERE household_id = v_old.household_id;
            DELETE FROM tag                      WHERE household_id = v_old.household_id;
            DELETE FROM household                WHERE id = v_old.household_id;
        END IF;
    END LOOP;

    INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
    VALUES (gen_random_uuid(), v_household, v_device, 'member', now(), now());

    UPDATE pairing_code SET consumed = TRUE WHERE code = p_code;

    RETURN v_household;
END;
$$;

GRANT EXECUTE ON FUNCTION redeem_pairing_code(TEXT) TO authenticated;
