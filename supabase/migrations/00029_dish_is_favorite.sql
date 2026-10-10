-- 00029: dish.is_favorite — the household's starred dishes (FR-41).
--
-- A star is the family's judgment on a recipe, so it is household data and
-- syncs like every other dish column (last-write-wins per field, ADR-003): a
-- dish starred on one phone is a favorite on the other. It feeds the catalog's
-- "Miei" / "Preferiti" views and Sorprendimi's scope (FR-42); a starred
-- imported recipe counts as "mine" whatever its source.
--
-- Purely additive, same shape as 00025: no RLS change (the dish policies are
-- table-scoped), no publication change (`dish` is already in `powersync`), no
-- new table (pgTAP Group 3's plan is unchanged). The client-side PowerSync
-- schema gains Column.integer('is_favorite'). Rows written before this column
-- existed — and the FR-36 import, which never sets it — read the default.
--
-- ⚠️ Deploy ordering: this must be applied BEFORE the client that writes the
-- column goes live, or uploads fail with PGRST204 and the queue stalls until it
-- lands (by design: CLAUDE.md, "Deploy ordering").

ALTER TABLE dish ADD COLUMN IF NOT EXISTS is_favorite BOOLEAN DEFAULT false;
