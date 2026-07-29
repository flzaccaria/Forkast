-- Group 8 — regression suite for migration 00024 (plan_day.day_of_week uses the
-- client's `DateTime.weekday` convention: 1 = Monday … 7 = Sunday).
--
-- Before 00024 the column carried `CHECK (day_of_week BETWEEN 0 AND 6)` from
-- 00001, while every client write uses 1..7. Sunday (7) therefore failed the
-- CHECK on upload; `isFatalUploadError` classifies a class-23 error as
-- permanent, so PowerSync logged and SKIPPED the operation and the next
-- sync-down reverted the row — the Sunday dinner silently disappeared.
--
-- Inserts run as the (implicit) owner role — RLS-bypassing, the same convention
-- as Group 7 — because this pins the constraint, not the policies.

BEGIN;
SELECT plan(4);

-- 1. Sunday (7) is accepted: the whole point of 00024.
SELECT lives_ok(
    format($$ INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests)
             VALUES ('a0000000-0000-0000-0000-0000000007d0', %L, %L, 7, 4) $$,
           tests.fixture('week_plan_a'), tests.household_a()),
    'day_of_week = 7 (Sunday, DateTime.weekday) is accepted'
);

-- 2. Monday (1) still works — the lower bound moved, it did not disappear.
SELECT lives_ok(
    format($$ INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests)
             VALUES ('a0000000-0000-0000-0000-0000000001d0', %L, %L, 1, 4) $$,
           tests.fixture('week_plan_a'), tests.household_a()),
    'day_of_week = 1 (Monday) is accepted'
);

-- 3. 0 is no longer a legal weekday: the 0..6 convention never existed in the
--    client, and leaving it legal would let a stray writer create a row that no
--    screen can ever render.
SELECT throws_ok(
    format($$ INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests)
             VALUES ('a0000000-0000-0000-0000-0000000000d0', %L, %L, 0, 4) $$,
           tests.fixture('week_plan_a'), tests.household_a()),
    '23514', NULL,
    'day_of_week = 0 is rejected'
);

-- 4. 8 is out of range on the other side.
SELECT throws_ok(
    format($$ INSERT INTO plan_day (id, week_plan_id, household_id, day_of_week, guests)
             VALUES ('a0000000-0000-0000-0000-0000000008d0', %L, %L, 8, 4) $$,
           tests.fixture('week_plan_a'), tests.household_a()),
    '23514', NULL,
    'day_of_week = 8 is rejected'
);

SELECT * FROM finish();
ROLLBACK;
