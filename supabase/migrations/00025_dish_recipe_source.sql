-- 00025: dish.recipe_source — recipe provenance (FR-35).
--
-- Short slug of the site/collection a recipe came from (e.g. `ricette-di-mamma`),
-- paired with the existing `recipe_url` (00013) so the app can badge the source
-- in the dish catalog, filter by it, and jump to the original page.
--
-- Deliberately plain nullable TEXT, NOT an enum / FK to a sources table: the
-- vocabulary lives in the client (`lib/core/recipe_source.dart`) and is
-- "controlled but extensible" — importing recipes from a new site must never
-- require a migration. Unknown values are displayed (humanized) and filtered
-- like any other, so there is nothing to validate server-side.
--
-- Purely additive: no RLS change (the dish policies from 00001/00006 are
-- table-scoped, not column-scoped) and no publication change (`dish` is
-- already in the `powersync` publication). The client-side PowerSync schema
-- gains the matching Column.text('recipe_source').

ALTER TABLE dish ADD COLUMN IF NOT EXISTS recipe_source TEXT;
