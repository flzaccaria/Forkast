-- supabase/seed.sql
--
-- Fixtures and helpers for the pgTAP suite in supabase/tests/. Applied once
-- by `supabase db reset`, AFTER all migrations, and NOT rolled back (unlike
-- each test file, which wraps itself in BEGIN...ROLLBACK per the standard
-- pgTAP/pg_prove convention). That's why every fixture and helper needed by
-- more than one test file lives here rather than in an individual test file:
-- anything created inside a test file's own transaction disappears when
-- that file's ROLLBACK runs, and pg_prove runs each file as its own
-- connection, so nothing survives from one file to the next except what was
-- committed here.
--
-- See CLAUDE.md, "Test RLS", for how to run this locally.

-- ============================================================
-- tests schema: helpers only, no product data model here.
-- ============================================================
CREATE SCHEMA IF NOT EXISTS tests;

-- Both `authenticated` and `anon` need to reach everything in this schema:
-- once a test file calls tests.login_as()/login_as_anon(), every later
-- statement in that transaction (including calls back into this schema,
-- e.g. tests.sample_insert_sql()) runs AS that role, not as the superuser
-- pg_prove connects with. Schema USAGE is not granted to non-owners by
-- default for a non-`public` schema, so without this every tests.* call
-- would fail with "permission denied for schema tests" the moment a test
-- switches role.
GRANT USAGE ON SCHEMA tests TO authenticated, anon;

-- ============================================================
-- Client-role table privileges.
--
-- `authenticated` (the app's role) gets its table grants from migration 00032,
-- NOT from here: the suite must run on the grants a real project receives, so
-- that a table missing its GRANT fails Groups 2/3 and Group 13 instead of being
-- papered over by this file. Don't add `authenticated` back to the line below.
--
-- `anon` is granted here on purpose. Projects created before 30/05/2026 (the
-- owner's) still hold Supabase's old default grants for `anon` on every table,
-- so the anon probes must prove that RLS denies even WITH the privilege -- the
-- stricter case. Newer projects grant `anon` nothing, which only denies more.
-- The deny-all server-only tables are re-revoked so the grant can't re-open
-- them: the two pairing tables (migrations 00015/00017) and the bootstrap gate
-- (00034). A new deny-all table goes on this line too. Runs after all
-- migrations.
-- ============================================================
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO anon;
REVOKE ALL ON TABLE pairing_code, pairing_attempt, bootstrap_gate FROM anon, authenticated;

-- ============================================================
-- Fixture identity constants.
--
-- Fixed, readable UUIDs (not gen_random_uuid()) so every test file can
-- reference "household A's dish" etc. without re-querying for it, and so a
-- failing assertion is easy to trace by eye in psql output. One function,
-- one lookup table, rather than dozens of tiny single-constant functions.
-- ============================================================
CREATE OR REPLACE FUNCTION tests.fixture(p_key text)
RETURNS uuid
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE p_key
        WHEN 'household_a'      THEN '10000000-0000-0000-0000-000000000001'
        WHEN 'household_b'      THEN '20000000-0000-0000-0000-000000000001'
        WHEN 'device_a'         THEN '10000000-0000-0000-0000-000000000002'
        WHEN 'device_b'         THEN '20000000-0000-0000-0000-000000000002'
        WHEN 'device_stranger'  THEN '30000000-0000-0000-0000-000000000001'
        WHEN 'ingredient_a'     THEN '10000000-0000-0000-0000-000000000003'
        WHEN 'ingredient_b'     THEN '20000000-0000-0000-0000-000000000003'
        WHEN 'tag_a'            THEN '10000000-0000-0000-0000-000000000004'
        WHEN 'tag_b'            THEN '20000000-0000-0000-0000-000000000004'
        WHEN 'dish_a'           THEN '10000000-0000-0000-0000-000000000005'
        WHEN 'dish_b'           THEN '20000000-0000-0000-0000-000000000005'
        WHEN 'week_plan_a'      THEN '10000000-0000-0000-0000-000000000006'
        WHEN 'week_plan_b'      THEN '20000000-0000-0000-0000-000000000006'
        WHEN 'plan_day_a'       THEN '10000000-0000-0000-0000-000000000007'
        WHEN 'plan_day_b'       THEN '20000000-0000-0000-0000-000000000007'
        WHEN 'shopping_list_a'  THEN '10000000-0000-0000-0000-000000000008'
        WHEN 'shopping_list_b'  THEN '20000000-0000-0000-0000-000000000008'
        WHEN 'manual_item_a'    THEN '10000000-0000-0000-0000-000000000009'
        WHEN 'manual_item_b'    THEN '20000000-0000-0000-0000-000000000009'
        WHEN 'list_event_a'     THEN '10000000-0000-0000-0000-00000000000c'
        WHEN 'list_event_b'     THEN '20000000-0000-0000-0000-00000000000c'
        -- "Spare" tag/ingredient: exist but are deliberately NOT pre-linked
        -- to anything, so a probe INSERT into a relationship table
        -- (dish_tag, dish_ingredient, list_override, list_check,
        -- list_recurring_exclusion) can pair them with the main dish_a /
        -- shopping_list_a anchor without colliding with that relationship
        -- table's own UNIQUE constraint on a pair _seed_household() already
        -- inserted. See tests.sample_insert_sql().
        WHEN 'tag_spare_a'        THEN '10000000-0000-0000-0000-00000000000a'
        WHEN 'tag_spare_b'        THEN '20000000-0000-0000-0000-00000000000a'
        WHEN 'ingredient_spare_a' THEN '10000000-0000-0000-0000-00000000000b'
        WHEN 'ingredient_spare_b' THEN '20000000-0000-0000-0000-00000000000b'
        ELSE NULL
    END::uuid;
$$;

-- Thin, readable wrappers for the identities every test file logs in as.
CREATE OR REPLACE FUNCTION tests.household_a() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT tests.fixture('household_a') $$;
CREATE OR REPLACE FUNCTION tests.household_b() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT tests.fixture('household_b') $$;
CREATE OR REPLACE FUNCTION tests.device_a() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT tests.fixture('device_a') $$;
CREATE OR REPLACE FUNCTION tests.device_b() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT tests.fixture('device_b') $$;
CREATE OR REPLACE FUNCTION tests.device_stranger() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT tests.fixture('device_stranger') $$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA tests TO authenticated, anon;

-- ============================================================
-- Identity switching.
--
-- auth.uid() reads the `sub` claim out of the request.jwt.claims GUC (both
-- the JSON-blob and legacy flat-key forms are set here for
-- version-robustness -- trim whichever turns out unused once verified
-- against the running local stack). `SET LOCAL ROLE` is what actually
-- drives privilege checks (GRANT/REVOKE, and membership_guard's
-- current_user check) and is scoped to the current transaction, same as
-- set_config's `is_local = true` -- both unwind for free when the test
-- file's own ROLLBACK runs.
-- ============================================================
CREATE OR REPLACE FUNCTION tests.login_as(p_device uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM set_config(
        'request.jwt.claims',
        json_build_object('sub', p_device::text, 'role', 'authenticated')::text,
        true);
    PERFORM set_config('request.jwt.claim.sub', p_device::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
END;
$$;

-- Simulates a request with no JWT at all (Postgres role `anon`) -- distinct
-- from tests.login_as(), which simulates the *anonymously signed-in* user
-- (Postgres role `authenticated` with a `sub` claim). Group 1 (pairing_code,
-- P0.1) needs both: BT-55 checks both "as an authenticated device from
-- another household" and "as anon".
CREATE OR REPLACE FUNCTION tests.login_as_anon()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM set_config('request.jwt.claims', NULL, true);
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
    EXECUTE 'SET LOCAL ROLE anon';
END;
$$;

-- Restores whatever role pg_prove actually connected as (not a hardcoded
-- role name -- CI and local setups may connect as different superusers/
-- owners; RESET ROLE always restores the session's own start-of-session
-- role, whatever it is).
CREATE OR REPLACE FUNCTION tests.logout()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM set_config('request.jwt.claims', NULL, true);
    PERFORM set_config('request.jwt.claim.sub', NULL, true);
    RESET ROLE;
END;
$$;

-- ============================================================
-- Group 3 table list.
--
-- Every table carrying household_id EXCEPT household/membership (Groups 2
-- and 4 cover those with different semantics: self-join INSERT, anti-
-- escalation trigger) and pairing_code/pairing_attempt (Groups 1 and 5:
-- deny-all, not household-scoped reads). CLAUDE.md's "Test RLS" section
-- states the rule: a new household_id table needs an entry here, or an
-- explicit documented exclusion. bootstrap_gate (00034) is not listed because
-- it has no household_id at all: a single server-only row, covered by Group 15.
-- ============================================================
CREATE OR REPLACE FUNCTION tests.household_tables()
RETURNS text[]
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT ARRAY[
        'ingredient', 'tag', 'dish', 'dish_tag', 'dish_ingredient',
        'week_plan', 'plan_day', 'plan_day_dish', 'shopping_list',
        'list_generated_row', 'list_override', 'list_manual_item',
        'list_check', 'list_recurring_exclusion', 'list_event'
    ];
$$;

-- Same 14 tables, children-before-parents. Only needed for a loop that
-- actually DELETEs real rows (Group 3's "device_a succeeds on its own
-- household" battery): several FKs here are NOT ON DELETE CASCADE
-- (dish_ingredient.ingredient_id, plan_day_dish.dish_id,
-- list_*.ingredient_id, list_recurring_exclusion/list_check/list_override/
-- list_generated_row/list_manual_item.shopping_list_id -- see 00001/00014),
-- so deleting e.g. `dish` before `plan_day_dish` raises a foreign-key
-- violation rather than proving anything about RLS. household_tables()
-- itself keeps creation order (order doesn't matter for SELECT/UPDATE-noop/
-- INSERT probes) -- this ordering exists solely for safe deletion.
CREATE OR REPLACE FUNCTION tests.household_tables_delete_order()
RETURNS text[]
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT ARRAY[
        'list_event', 'list_check', 'list_recurring_exclusion',
        'list_override', 'list_generated_row', 'list_manual_item',
        'shopping_list', 'plan_day_dish', 'plan_day', 'week_plan',
        'dish_ingredient', 'dish_tag', 'dish', 'tag', 'ingredient'
    ];
$$;

-- ------------------------------------------------------------
-- Generic row-count probes (SELECT / UPDATE-targeting / DELETE-targeting),
-- parameterized by household so the SAME helper proves both directions:
-- device_b against household A expects 0 (isolation), device_a against its
-- own household expects >0 / exactly-1 (the row is genuinely reachable, not
-- just "RLS is on and nobody can do anything"). They work identically on
-- every table in household_tables() because they only ever touch the
-- shared `household_id` column -- no per-table knowledge needed. None of
-- these should ever throw -- RLS silently filters rows out of view rather
-- than raising an error on SELECT/UPDATE/DELETE, so a 0-vs-nonzero row
-- count is the thing under test, not an exception (that's the INSERT
-- and own-row-WITH-CHECK cases below, which DO throw).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION tests.count_visible(p_table text, p_household uuid)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
    v_count integer;
BEGIN
    EXECUTE format('SELECT count(*) FROM %I WHERE household_id = $1', p_table)
        INTO v_count USING p_household;
    RETURN v_count;
END;
$$;

-- Unfiltered sibling of count_visible: every row of p_table the current role
-- can see, whatever its household. Group 10 needs it because "a device with no
-- membership sees nothing" is a statement about ALL rows, not about one
-- fixture household -- and it also has to work on `household` itself, which
-- has no household_id column.
CREATE OR REPLACE FUNCTION tests.count_all(p_table text)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
    v_count integer;
BEGIN
    EXECUTE format('SELECT count(*) FROM %I', p_table) INTO v_count;
    RETURN v_count;
END;
$$;

-- Declarative shim for the Group 0 sanity check: true when the currently
-- logged-in role sees NONE of household A's rows in p_table (i.e. RLS is
-- isolating it). Thin wrapper over count_visible so 00_sanity.sql reads
-- cleanly.
CREATE OR REPLACE FUNCTION tests.assert_select_isolated(p_table text)
RETURNS boolean
LANGUAGE sql
AS $$
    SELECT tests.count_visible(p_table, tests.household_a()) = 0;
$$;

CREATE OR REPLACE FUNCTION tests.update_targeting_rowcount(p_table text, p_household uuid)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
    v_rows integer;
BEGIN
    -- Harmless no-op (household_id set to itself) -- the only thing under
    -- test is whether the caller can target this household's row at all.
    EXECUTE format('UPDATE %I SET household_id = household_id WHERE household_id = $1', p_table)
        USING p_household;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows;
END;
$$;

CREATE OR REPLACE FUNCTION tests.delete_rowcount(p_table text, p_household uuid)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
    v_rows integer;
BEGIN
    EXECUTE format('DELETE FROM %I WHERE household_id = $1', p_table)
        USING p_household;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows;
END;
$$;

-- ------------------------------------------------------------
-- INSERT probe generator -- NOT a bare table-name loop like the three
-- above. A generic "INSERT (id, household_id) VALUES (...)" would fail on
-- NOT NULL/FK grounds on most of these tables (e.g. dish_ingredient needs
-- dish_id + ingredient_id) regardless of RLS, which would be a false
-- positive: the statement fails, but proves nothing about WITH CHECK. Each
-- branch below builds a row that is valid in every respect EXCEPT
-- household_id may be wrong, so the *only* possible failure reason left is
-- RLS -- and since throws_ok() asserts the exact SQLSTATE 42501, a future
-- accidental constraint collision would still correctly fail the test
-- rather than silently passing for the wrong reason.
--
-- Adding a new household_id table means adding one WHEN branch here (and
-- one entry in household_tables() above) -- see CLAUDE.md, "Test RLS".
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION tests.sample_insert_sql(p_table text, p_suffix text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    v_household uuid := tests.fixture('household_' || p_suffix);
BEGIN
    RETURN CASE p_table
        WHEN 'ingredient' THEN format(
            'INSERT INTO ingredient (id, household_id, name, unit) VALUES (gen_random_uuid(), %L, %L, %L)',
            v_household, 'probe-' || gen_random_uuid(), 'g')
        WHEN 'tag' THEN format(
            'INSERT INTO tag (id, household_id, name, "group") VALUES (gen_random_uuid(), %L, %L, %L)',
            v_household, 'probe-' || gen_random_uuid(), 'portata')
        WHEN 'dish' THEN format(
            'INSERT INTO dish (id, household_id, name) VALUES (gen_random_uuid(), %L, %L)',
            v_household, 'probe-' || gen_random_uuid())
        WHEN 'dish_tag' THEN format(
            -- tag_spare, not tag_a/b: _seed_household() already links
            -- dish_a/b to tag_a/b, and dish_tag has UNIQUE(dish_id, tag_id)
            -- -- reusing tag_a/b here would collide on that constraint and
            -- raise 23505, not the 42501 this probe exists to check for.
            'INSERT INTO dish_tag (id, dish_id, tag_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('dish_' || p_suffix), tests.fixture('tag_spare_' || p_suffix), v_household)
        WHEN 'dish_ingredient' THEN format(
            -- ingredient_spare, same reasoning: dish_ingredient has
            -- UNIQUE(dish_id, ingredient_id), already claimed by dish_a/ingredient_a.
            'INSERT INTO dish_ingredient (id, dish_id, ingredient_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('dish_' || p_suffix), tests.fixture('ingredient_spare_' || p_suffix), v_household)
        WHEN 'week_plan' THEN format(
            'INSERT INTO week_plan (id, household_id, year, week) VALUES (gen_random_uuid(), %L, 2099, 1)',
            v_household)
        WHEN 'plan_day' THEN format(
            'INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests) VALUES (gen_random_uuid(), %L, %L, 2, 4)',
            tests.fixture('week_plan_' || p_suffix), v_household)
        WHEN 'plan_day_dish' THEN format(
            'INSERT INTO plan_day_dish (id, plan_day_id, dish_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('plan_day_' || p_suffix), tests.fixture('dish_' || p_suffix), v_household)
        WHEN 'shopping_list' THEN format(
            'INSERT INTO shopping_list (id, household_id, generated_at, plan_hash) VALUES (gen_random_uuid(), %L, now(), %L)',
            v_household, 'probe-' || gen_random_uuid())
        WHEN 'list_generated_row' THEN format(
            'INSERT INTO list_generated_row (id, shopping_list_id, ingredient_id, household_id, unit) VALUES (gen_random_uuid(), %L, %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), tests.fixture('ingredient_' || p_suffix), v_household, 'g')
        WHEN 'list_override' THEN format(
            -- ingredient_spare: list_override has UNIQUE(shopping_list_id,
            -- ingredient_id), already claimed by shopping_list_a/ingredient_a.
            'INSERT INTO list_override (id, shopping_list_id, ingredient_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), tests.fixture('ingredient_spare_' || p_suffix), v_household)
        WHEN 'list_manual_item' THEN format(
            'INSERT INTO list_manual_item (id, shopping_list_id, household_id, name) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), v_household, 'probe item')
        WHEN 'list_check' THEN format(
            -- ingredient_spare: list_check has a partial UNIQUE(shopping_list_id,
            -- ingredient_id) WHERE ingredient_id IS NOT NULL, already claimed.
            'INSERT INTO list_check (id, shopping_list_id, ingredient_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), tests.fixture('ingredient_spare_' || p_suffix), v_household)
        WHEN 'list_recurring_exclusion' THEN format(
            -- ingredient_spare: list_recurring_exclusion has
            -- UNIQUE(shopping_list_id, ingredient_id), already claimed.
            'INSERT INTO list_recurring_exclusion (id, shopping_list_id, ingredient_id, household_id) VALUES (gen_random_uuid(), %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), tests.fixture('ingredient_spare_' || p_suffix), v_household)
        WHEN 'list_event' THEN format(
            -- Append-only, no UNIQUE constraint: any valid ingredient is fine.
            'INSERT INTO list_event (id, shopping_list_id, household_id, action, ingredient_id, name) VALUES (gen_random_uuid(), %L, %L, %L, %L, %L)',
            tests.fixture('shopping_list_' || p_suffix), v_household, 'added',
            tests.fixture('ingredient_' || p_suffix), 'probe event')
        ELSE
            -- Fail loudly instead of silently no-op'ing a table someone
            -- forgot to add a branch for.
            format('SELECT 1/0 /* tests.sample_insert_sql: no case for table %s */', p_table)
    END;
END;
$$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA tests TO authenticated, anon;

-- ============================================================
-- Fixture data: two households, two devices, one full FK chain each.
-- Runs once, as the seed script's own (superuser/owner) role, so RLS never
-- gets in its own way here.
-- ============================================================
CREATE OR REPLACE FUNCTION tests._seed_household(p_suffix text)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    v_household      uuid := tests.fixture('household_' || p_suffix);
    v_device         uuid := tests.fixture('device_' || p_suffix);
    v_ingredient     uuid := tests.fixture('ingredient_' || p_suffix);
    v_tag            uuid := tests.fixture('tag_' || p_suffix);
    v_dish           uuid := tests.fixture('dish_' || p_suffix);
    v_week_plan      uuid := tests.fixture('week_plan_' || p_suffix);
    v_plan_day       uuid := tests.fixture('plan_day_' || p_suffix);
    v_shop_list      uuid := tests.fixture('shopping_list_' || p_suffix);
    v_manual_item    uuid := tests.fixture('manual_item_' || p_suffix);
    v_tag_spare      uuid := tests.fixture('tag_spare_' || p_suffix);
    v_ingredient_spare uuid := tests.fixture('ingredient_spare_' || p_suffix);
BEGIN
    INSERT INTO household (id, default_guests, week_start_day, created_at, updated_at)
    VALUES (v_household, 4, 1, now(), now());

    INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
    VALUES (gen_random_uuid(), v_household, v_device, 'member', now(), now());

    INSERT INTO ingredient (id, household_id, name, unit)
    VALUES (v_ingredient, v_household, 'fixture ingredient ' || p_suffix, 'g');

    -- Deliberately unlinked to anything -- see tests.sample_insert_sql().
    INSERT INTO ingredient (id, household_id, name, unit)
    VALUES (v_ingredient_spare, v_household, 'fixture ingredient spare ' || p_suffix, 'g');

    INSERT INTO tag (id, household_id, name, "group")
    VALUES (v_tag, v_household, 'fixture tag ' || p_suffix, 'portata');

    -- Deliberately unlinked to anything -- see tests.sample_insert_sql().
    INSERT INTO tag (id, household_id, name, "group")
    VALUES (v_tag_spare, v_household, 'fixture tag spare ' || p_suffix, 'portata');

    INSERT INTO dish (id, household_id, name)
    VALUES (v_dish, v_household, 'fixture dish ' || p_suffix);

    INSERT INTO dish_tag (id, dish_id, tag_id, household_id)
    VALUES (gen_random_uuid(), v_dish, v_tag, v_household);

    INSERT INTO dish_ingredient (id, dish_id, ingredient_id, household_id, qty_base4)
    VALUES (gen_random_uuid(), v_dish, v_ingredient, v_household, 100);

    -- year varies per household (2026 'a', 2027 'b', ...): week_plan has
    -- UNIQUE(household_id, year, week), which -- unlike every other
    -- per-suffix name below -- directly incorporates household_id. Group
    -- 3's "move household B's own row into household A" WITH CHECK probe
    -- would otherwise hit a uniqueness violation (23505) instead of the
    -- RLS violation (42501) it exists to test, on this table only.
    INSERT INTO week_plan (id, household_id, year, week)
    VALUES (v_week_plan, v_household, 2026 + (ascii(p_suffix) - ascii('a')), 1);

    INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests)
    VALUES (v_plan_day, v_week_plan, v_household, 1, 4);

    INSERT INTO plan_day_dish (id, plan_day_id, dish_id, household_id)
    VALUES (gen_random_uuid(), v_plan_day, v_dish, v_household);

    INSERT INTO shopping_list (id, household_id, generated_at, plan_hash)
    VALUES (v_shop_list, v_household, now(), 'fixture-hash-' || p_suffix);

    INSERT INTO list_generated_row (id, shopping_list_id, ingredient_id, household_id, qty, unit)
    VALUES (gen_random_uuid(), v_shop_list, v_ingredient, v_household, 100, 'g');

    INSERT INTO list_override (id, shopping_list_id, ingredient_id, household_id, qty_override)
    VALUES (gen_random_uuid(), v_shop_list, v_ingredient, v_household, 200);

    INSERT INTO list_manual_item (id, shopping_list_id, household_id, name)
    VALUES (v_manual_item, v_shop_list, v_household, 'fixture manual item ' || p_suffix);

    INSERT INTO list_check (id, shopping_list_id, ingredient_id, household_id)
    VALUES (gen_random_uuid(), v_shop_list, v_ingredient, v_household);

    INSERT INTO list_recurring_exclusion (id, shopping_list_id, ingredient_id, household_id)
    VALUES (gen_random_uuid(), v_shop_list, v_ingredient, v_household);

    INSERT INTO list_event (id, shopping_list_id, household_id, action, ingredient_id, name)
    VALUES (tests.fixture('list_event_' || p_suffix), v_shop_list, v_household,
            'added', v_ingredient, 'fixture event ' || p_suffix);
END;
$$;

-- Wrapped in a DO/PERFORM block rather than two bare `SELECT
-- tests._seed_household(...)` statements: `supabase db reset` sends seed.sql
-- to Postgres as a single pgx batch, and a trailing result-returning SELECT
-- that calls into the `tests` schema trips the batch's describe/parse step
-- with a misleading "schema \"tests\" does not exist" (SQLSTATE 3F000) even
-- though every helper above created fine. A DO block is a utility statement
-- with no result set to describe, so the batch executes cleanly. (Applying
-- the same file via psql, which uses the simple protocol, works either way.)
DO $seed$
BEGIN
    PERFORM tests._seed_household('a');
    PERFORM tests._seed_household('b');
END
$seed$;
