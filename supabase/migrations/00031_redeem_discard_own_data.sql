-- 00031: redeem_pairing_code() can discard the joining device's own data,
-- on explicit confirmation.
--
-- REPORTED 11/10/2026: a family member changed phone, installed the PWA and
-- started using it BEFORE pairing. Pairing then failed in both directions with
-- 'device_has_data', and the app offered no way out but wiping the browser's
-- site data -- which a family user cannot be expected to find, and which also
-- leaves the abandoned household on the server forever.
--
-- Three changes, all inside redeem_pairing_code():
--
-- 1. New optional parameter p_discard_data (default FALSE). When TRUE the
--    device_has_data guard is skipped and the abandoned household is torn
--    down WITH its user content. The client sets it only after showing the
--    user what will be lost and getting an explicit confirmation. No privilege
--    is gained: the teardown runs only when the device is the LAST member of
--    the household it leaves, i.e. on data the device could already delete
--    itself through RLS. A household with other members is merely left, its
--    data untouched, exactly as before.
--
-- 2. The guard now counts what the user would actually lose: a dish created by
--    hand (seed_key IS NULL) or a PLANNED DINNER (plan_day_dish). It used to
--    count any week_plan, but merely opening a dinner screen creates a
--    week_plan + plan_day (PlanRepository.ensurePlanDay): a device that had
--    only looked at a day was blocked like one with a month of menus.
--
-- 3. 'device_has_data' now carries its numbers in the error DETAIL, as JSON:
--    {"user_dishes": n, "planned_dinners": n, "other_members": n}. The client
--    shows them in the confirmation dialog -- "3 cene pianificate" is what
--    makes a user notice they are on the WRONG phone (the one holding the
--    family's data). PostgREST surfaces DETAIL as the error's `details`.
--
-- The teardown now cleans the WHOLE household chain unconditionally, plan
-- chain and pairing_code included:
--   * the plan chain can exist even without discard (change 2: an empty
--     week_plan no longer blocks), and with discard it is full;
--   * pairing_code.household_id is NO ACTION (00001): a device that had just
--     SHOWN its own code (the "other direction" attempt, which is exactly what
--     the reporting couple did) still had a live code, and DELETE FROM
--     household failed with 23503 -> generic "Abbinamento non riuscito".
-- Order mirrors tests.household_tables_delete_order() in supabase/seed.sql
-- (plus pairing_code). Any new household_id table must be added here too;
-- Group 12 (supabase/tests/12_redeem_discard.sql) tears down fixture household
-- B, which seed.sql fills across EVERY household table, so a missing table
-- fails that test with an FK violation.
--
-- Signature change: DROP + CREATE rather than CREATE OR REPLACE, which would
-- leave the 1-argument version alongside as an overload (PostgREST cannot pick
-- between them for a call with only p_code). Calls with just {p_code} -- every
-- client already deployed -- resolve to the new function through the default.
--
-- Everything else (throttle, single-active-code, idempotent re-join, contract:
-- UUID on success / NULL on invalid / RAISE on lockout or device_has_data) is
-- unchanged from 00026.

DROP FUNCTION IF EXISTS redeem_pairing_code(TEXT);

CREATE FUNCTION redeem_pairing_code(p_code TEXT, p_discard_data BOOLEAN DEFAULT FALSE)
RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_device          UUID := auth.uid();
    v_household       UUID;
    v_old             RECORD;
    v_attempt         pairing_attempt%ROWTYPE;
    v_user_dishes     INT;
    v_planned_dinners INT;
    v_other_members   INT;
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
        -- the counter commits (a RAISE would roll it back). See 00026.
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

    -- What the device would leave behind: dishes created by hand (seeded ones,
    -- seed_key set, are the default catalog -- 00020) and planned dinners (a
    -- plan_day with at least one dish; an empty week_plan/plan_day is just a
    -- screen that was opened). other_members tells the client whether that
    -- content is deleted (0) or stays with the other devices (> 0).
    IF NOT p_discard_data THEN
        SELECT
            (SELECT count(*) FROM dish d
              WHERE d.household_id IN (SELECT household_id FROM membership WHERE device_id = v_device)
                AND d.seed_key IS NULL),
            (SELECT count(DISTINCT pdd.plan_day_id) FROM plan_day_dish pdd
              WHERE pdd.household_id IN (SELECT household_id FROM membership WHERE device_id = v_device)),
            (SELECT count(*) FROM membership m
              WHERE m.household_id IN (SELECT household_id FROM membership WHERE device_id = v_device)
                AND m.device_id <> v_device)
        INTO v_user_dishes, v_planned_dinners, v_other_members;

        IF v_user_dishes > 0 OR v_planned_dinners > 0 THEN
            RAISE EXCEPTION 'device_has_data'
                USING DETAIL = json_build_object(
                    'user_dishes',     v_user_dishes,
                    'planned_dinners', v_planned_dinners,
                    'other_members',   v_other_members)::text;
        END IF;
    END IF;

    -- Leave the device's old households. One left with no member is torn down
    -- in full; household_id FKs have NO ON DELETE CASCADE (00001), so children
    -- go first:
    --   * the list chain (list_* reference shopping_list AND ingredient with
    --     NO ACTION FKs), then shopping_list;
    --   * the plan chain bottom-up (plan_day_dish.dish_id is NO ACTION, so it
    --     must go before dish);
    --   * dish_ingredient/dish_tag, dish, tag, ingredient;
    --   * pairing_code (a live code the device had just shown);
    --   * finally the household row.
    FOR v_old IN SELECT household_id FROM membership WHERE device_id = v_device LOOP
        DELETE FROM membership WHERE device_id = v_device AND household_id = v_old.household_id;
        IF NOT EXISTS (SELECT 1 FROM membership WHERE household_id = v_old.household_id) THEN
            DELETE FROM list_event               WHERE household_id = v_old.household_id;
            DELETE FROM list_check               WHERE household_id = v_old.household_id;
            DELETE FROM list_recurring_exclusion WHERE household_id = v_old.household_id;
            DELETE FROM list_override            WHERE household_id = v_old.household_id;
            DELETE FROM list_generated_row       WHERE household_id = v_old.household_id;
            DELETE FROM list_manual_item         WHERE household_id = v_old.household_id;
            DELETE FROM shopping_list            WHERE household_id = v_old.household_id;
            DELETE FROM plan_day_dish            WHERE household_id = v_old.household_id;
            DELETE FROM plan_day                 WHERE household_id = v_old.household_id;
            DELETE FROM week_plan                WHERE household_id = v_old.household_id;
            DELETE FROM dish_ingredient          WHERE household_id = v_old.household_id;
            DELETE FROM dish_tag                 WHERE household_id = v_old.household_id;
            DELETE FROM dish                     WHERE household_id = v_old.household_id;
            DELETE FROM tag                      WHERE household_id = v_old.household_id;
            DELETE FROM ingredient               WHERE household_id = v_old.household_id;
            DELETE FROM pairing_code             WHERE household_id = v_old.household_id;
            DELETE FROM household                WHERE id = v_old.household_id;
        END IF;
    END LOOP;

    INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
    VALUES (gen_random_uuid(), v_household, v_device, 'member', now(), now());

    UPDATE pairing_code SET consumed = TRUE WHERE code = p_code;

    RETURN v_household;
END;
$$;

-- Same exposure as before: Postgres grants EXECUTE to PUBLIC on a new
-- function, so revoke it and grant only the signed-in role (anonymous Supabase
-- users are `authenticated`).
REVOKE ALL ON FUNCTION redeem_pairing_code(TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION redeem_pairing_code(TEXT, BOOLEAN) TO authenticated;
