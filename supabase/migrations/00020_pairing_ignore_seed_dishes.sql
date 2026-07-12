-- 00020: fix device pairing for freshly-seeded devices.
--
-- BUG: redeem_pairing_code()'s "device_has_data" guard (introduced in 00017,
-- carried over from 00007) blocked pairing whenever the joining device's own
-- household had ANY row in `dish` or `week_plan`. But every device seeds the
-- dish catalog on first launch (lib/data/seed_dishes.dart, run on every startup
-- after the ingredient catalog), so EVERY normally-bootstrapped device has dish
-- rows and could NEVER pair -- it always hit 'device_has_data'. Pairing has been
-- effectively broken for all users since dish seeding was introduced.
--
-- The guard's intent (see the comment in 00017) is to protect *user-created*
-- content from being discarded when the device abandons its bootstrap household
-- to adopt the inviter's. Seeded dishes are not user content: they are the same
-- default catalog the adopted household already has. So:
--
--   * GUARD: only genuinely user-created data blocks pairing -- a dish the user
--     made (`seed_key IS NULL`), or any `week_plan` (seeding never creates plans,
--     so any plan row is real user activity). Seeded dishes (`seed_key` set) are
--     ignored.
--
--   * CLEANUP: once the guard passes, the abandoned (now member-less) household
--     is deleted. Its seeded dishes must be removed first: `dish.household_id`
--     REFERENCES household(id) with NO ON DELETE CASCADE (00001), so a leftover
--     seed dish would make `DELETE FROM household` fail with an FK violation.
--     The prior cleanup deleted only ingredient/tag/household -- it never had to
--     handle dishes because the guard always fired before reaching it. Deleting
--     `dish` cascades to dish_tag / dish_ingredient (both ON DELETE CASCADE).
--     No week_plan can exist here (the guard blocks it), so the plan/list chain
--     is necessarily empty and needs no cleanup.
--
-- Everything else (throttle, single-active-code, idempotent re-join, contract:
-- UUID on success / NULL on invalid / RAISE on lockout) is unchanged from 00017.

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
    -- freshly-bootstrapped device could ever pair (see migration header).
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
    -- cascade-clean orphaned seed data. Delete `dish` before `household`:
    -- dish.household_id has no ON DELETE CASCADE, so a leftover seed dish would
    -- make DELETE FROM household fail. Deleting dish cascades dish_tag /
    -- dish_ingredient. No week_plan can exist here (guard above), so the
    -- plan/shopping-list chain is necessarily empty.
    FOR v_old IN SELECT household_id FROM membership WHERE device_id = v_device LOOP
        DELETE FROM membership WHERE device_id = v_device AND household_id = v_old.household_id;
        IF NOT EXISTS (SELECT 1 FROM membership WHERE household_id = v_old.household_id) THEN
            DELETE FROM dish WHERE household_id = v_old.household_id;
            DELETE FROM ingredient WHERE household_id = v_old.household_id;
            DELETE FROM tag WHERE household_id = v_old.household_id;
            DELETE FROM household WHERE id = v_old.household_id;
        END IF;
    END LOOP;

    INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
    VALUES (gen_random_uuid(), v_household, v_device, 'member', now(), now());

    UPDATE pairing_code SET consumed = TRUE WHERE code = p_code;

    RETURN v_household;
END;
$$;

GRANT EXECUTE ON FUNCTION redeem_pairing_code(TEXT) TO authenticated;
