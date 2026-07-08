-- 00017: P1.1 — harden device pairing against brute-force.
--
-- Product decision: keep the 6-digit code (easy to dictate); brute-force
-- protection comes from THROTTLING, one-active-code-per-household, and a sweep
-- of stale codes — not from raising the code entropy. We still generate the
-- digits with gen_random_bytes (CSPRNG) instead of random() (predictable PRNG).
--
-- HONEST LIMITATION (documented in CLAUDE.md): the throttle is keyed by device
-- (auth.uid()). Anonymous sign-in mints device identities for free, so an
-- attacker can rotate identities to sidestep a per-device limit. This control
-- is only *fully* effective combined with P1.3 (CAPTCHA / attestation on
-- anonymous sign-in), which gates identity creation at the platform layer.
-- One-active-code-per-household keeps the guessable pool tiny (≤ households
-- currently pairing), which is the other half of the mitigation.

-- ------------------------------------------------------------
-- Server-side throttle table. NEVER synced: not in the powersync publication,
-- not in the drift/PowerSync schema. Only the SECURITY DEFINER redeem function
-- touches it, so RLS-deny-all + REVOKE keep it invisible to client roles
-- (consistent with pairing_code, migration 00015).
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS pairing_attempt (
    device_id     UUID PRIMARY KEY,
    failed_count  INT          NOT NULL DEFAULT 0,
    window_start  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    blocked_until TIMESTAMPTZ,
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);

ALTER TABLE pairing_attempt ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON pairing_attempt FROM anon, authenticated;

-- ------------------------------------------------------------
-- create_pairing_code: sweep stale codes, invalidate the household's previous
-- code (single active code), then mint a fresh CSPRNG 6-digit code.
-- Return type unchanged (JSON {code, expires_at}) — client contract preserved.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION create_pairing_code()
RETURNS JSON
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    v_device     UUID := auth.uid();
    v_household  UUID;
    v_code       TEXT;
    v_expires_at TIMESTAMPTZ;
BEGIN
    IF v_device IS NULL THEN RAISE EXCEPTION 'not_authenticated'; END IF;

    SELECT household_id INTO v_household
    FROM membership WHERE device_id = v_device LIMIT 1;
    IF v_household IS NULL THEN RAISE EXCEPTION 'no_household'; END IF;

    -- Sweep stale codes across all households (expired or consumed).
    DELETE FROM pairing_code WHERE expires_at < now() OR consumed = TRUE;

    -- One active code per household: drop any previous code for this household.
    DELETE FROM pairing_code WHERE household_id = v_household;

    v_expires_at := now() + INTERVAL '10 minutes';

    -- 6-digit code from a CSPRNG. We use gen_random_uuid() (core, pg_catalog,
    -- backed by pg_strong_random) rather than pgcrypto's gen_random_bytes,
    -- which lives in the `extensions` schema and would not resolve under
    -- `SET search_path = public`. The first 8 hex chars of a v4 UUID are the
    -- fully-random time_low field (32 random bits); reduced mod 1e6 the bias is
    -- negligible for a throttled, short-lived code. bit(32)::bigint is always
    -- non-negative (the 32 bits fill only the low half of the int8).
    LOOP
        v_code := lpad(
            ((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))::bit(32)::bigint) % 1000000)::TEXT,
            6, '0');
        BEGIN
            INSERT INTO pairing_code (id, household_id, code, expires_at, consumed, created_at)
            VALUES (gen_random_uuid(), v_household, v_code, v_expires_at, FALSE, now());
            EXIT;
        EXCEPTION WHEN unique_violation THEN
            -- extremely unlikely collision; retry with another code
        END;
    END LOOP;

    RETURN json_build_object('code', v_code, 'expires_at', v_expires_at);
END;
$$;

-- ------------------------------------------------------------
-- redeem_pairing_code: throttled redeem.
--
-- Contract change (client updated in lib/data/pairing_service.dart):
--   * returns the joined household UUID on success (as before),
--   * returns NULL on an invalid/expired code — NOT an exception. This is
--     deliberate: we must persist the failed-attempt counter, and a RAISE
--     rolls back the whole function transaction (counter included). Returning
--     commits the counter; the client maps NULL → "invalid or expired code".
--   * RAISEs 'too_many_attempts' when the device is in a lockout window,
--     and 'not_authenticated' / 'device_has_data' as before (no state to
--     persist on those paths, so a RAISE is fine).
-- ------------------------------------------------------------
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

    -- Block if the device already owns user-created content (dishes or plans).
    IF EXISTS (
        SELECT 1 FROM membership m
        WHERE m.device_id = v_device
          AND ( EXISTS (SELECT 1 FROM dish      d WHERE d.household_id = m.household_id) OR
                EXISTS (SELECT 1 FROM week_plan w WHERE w.household_id = m.household_id) )
    ) THEN
        RAISE EXCEPTION 'device_has_data';
    END IF;

    -- Remove the device's old (empty) memberships/households; cascade-clean
    -- orphaned seed data.
    FOR v_old IN SELECT household_id FROM membership WHERE device_id = v_device LOOP
        DELETE FROM membership WHERE device_id = v_device AND household_id = v_old.household_id;
        IF NOT EXISTS (SELECT 1 FROM membership WHERE household_id = v_old.household_id) THEN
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

GRANT EXECUTE ON FUNCTION create_pairing_code() TO authenticated;
GRANT EXECUTE ON FUNCTION redeem_pairing_code(TEXT) TO authenticated;
