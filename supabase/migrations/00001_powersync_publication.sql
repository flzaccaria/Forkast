-- 00001_powersync_publication.sql
--
-- Bootstraps the `powersync` publication for a from-scratch database
-- (local dev / CI via the Supabase CLI). This is NOT a schema change and
-- has no effect on the hosted project: there, this publication already
-- exists because it was created once, out-of-band, as a manual step when
-- Postgres was first connected to the PowerSync instance (that's how
-- PowerSync's own setup docs instruct you to do it — it is not, and never
-- was, tracked as a migration). `00014_surprise_me_and_recurring.sql` later
-- does `ALTER PUBLICATION powersync ADD TABLE list_recurring_exclusion`,
-- which silently assumes the publication already exists; on a brand-new
-- database it doesn't, so `supabase db reset` fails at 00014 without this.
--
-- Table list: every household_id table that existed at this point in the
-- migration history (i.e. everything 00001_initial_schema.sql creates,
-- excluding pairing_code — deliberately never synced, see migration 00015).
-- list_recurring_exclusion (added in 00014) and pairing_attempt (added in
-- 00017, also never synced) are intentionally NOT listed here: the former
-- is added by 00014's own ALTER PUBLICATION statement, and adding it here
-- would fail anyway (the table doesn't exist yet at this point in the
-- chain).
--
-- Sorts as "00001_..." (right after 00001_initial_schema.sql, before
-- 00002_pairing.sql) purely by lexicographic filename order — the CLI does
-- not otherwise infer sequencing. Tables must already exist (hence not
-- "00000") and the publication must exist before 00014 (hence not
-- appended after 00019). See CLAUDE.md, "Test RLS", for the full rationale.
--
-- CREATE PUBLICATION has no IF NOT EXISTS clause (unlike CREATE TABLE), so
-- idempotency — required both for `supabase db reset` re-runs and for the
-- (harmless, since the object already exists) case where this migration
-- is ever applied against the linked hosted project — is done via
-- exception handling.

DO $$
BEGIN
    CREATE PUBLICATION powersync FOR TABLE
        household, membership, ingredient, tag, dish, dish_tag,
        dish_ingredient, week_plan, plan_day, plan_day_dish,
        shopping_list, list_generated_row, list_override,
        list_manual_item, list_check;
EXCEPTION WHEN duplicate_object THEN
    -- Already exists (hosted project, or a repeated local reset) — no-op.
    NULL;
END $$;
