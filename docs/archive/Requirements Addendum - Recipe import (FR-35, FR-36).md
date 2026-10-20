# Forkast — Functional Requirements · Addendum: recipe import from CSV (multi-source)

*New requirements FR-35, FR-36. To be folded into the consolidated requirements.*

> **Theme.** Populate the catalog with curated recipes from external sources (GialloZafferano and, in the future, other sites) **one-off**, as data, keeping the **link** to the original recipe. It is **not** an integration: no runtime fetch, no API, no in-app scraping. The recipes become normal dishes, with their provenance, and from there you do the shopping and jump to the site.

---

## Requirements

| ID | Requirement |
| --- | --- |
| **FR-35** | A dish can have a **source** (`recipe_source`, e.g. "GialloZafferano"), in addition to the link (`recipe_url`, FR-14). The source is shown in the catalog and is **filterable** (e.g. "show only recipes from GZ"); the field is **extensible** to more sites without a migration. Together with the link, it makes it possible to **jump to the original recipe** from the app. |
| **FR-36** | There is a mechanism for the **curated import of recipes from CSV**, **source-agnostic**, which bulk-inserts recipes (name, course, difficulty, time, `recipe_url`, `recipe_source`, original servings, ingredients mapped to the catalog) into an **already existing** household. Properties: (a) it is **not** a runtime integration — no access to external sites; (b) **idempotent** by per-recipe key (`seed_key`), safe on re-runs and across devices, **not** governed by `household.seeded_at`; (c) it **rescales** quantities from the **original servings** to **base 4**; (d) it **creates the missing catalog ingredients** if a recipe uses ones that are not present; (e) imported dishes are **normal, editable items** (rename, edit, delete), like any other dish. |

## Notes for the dev (data model)

- `dish.recipe_source` (TEXT nullable): short identifier of the source (e.g. `giallozafferano`), with a display label. **Controlled but extensible** vocabulary (new sources without a migration). Filter in the dish catalog.
- **Import idempotency**: per-recipe key = `seed_key`; upsert by `(household_id, seed_key)`; use a **deterministic id** derived from `(household_id, seed_key)` or an existence check, so that re-runs and concurrent imports from two devices **converge to a single row** (no duplicates). This applies to both **dishes** and new **ingredients**.
- **Decoupled from `seeded_at`**: the original run-once seed stays as it is; this import is a **separate and repeatable** path, idempotent per row. (E.g. bundling the CSVs as assets + idempotent import at startup: adding a batch = shipping new rows, imported without duplicates.)
- **Rescaling**: the CSV carries the **original servings** (`dosi_per`); base-4 = original quantity × (4 ÷ `dosi_per`), then **centralized rounding** (existing module). Quantities are stored in base 4 like every dish (FR-2); scaling by the evening's guests stays at the planning level (FR-11), unchanged.
- **New ingredients**: the import adds them to the catalog (idempotent by `seed_key`) with department/unit/qb from the prepared data; unit from the enum (FR-5).

## CSV format (preparation pipeline)

Source-agnostic: the same pipeline applies to every site; the source is a field.

- `import_ricette.csv`: `seed_key, nome, portata, difficolta, tempo, recipe_url, recipe_source, dosi_per`
- `import_ricette_ingredienti.csv`: `ricetta_seed_key, ingrediente, quantita_origine` (quantity in the original servings; empty = q.b.)
- **New ingredients** are added to the catalog by extending `seed_ingredienti.csv` (existing format + `seed_key`).

## Data preparation (a workstream separate from the code)

It is the real bulk of the work, and it is **data, not code**. For ~100 recipes: each one needs name, course, difficulty/time, URL, source, original servings, and the **ingredients mapped to the catalog** (adding the new ones to the catalog). Since GZ blocks automated access, **the user provides the source** (URL + pasted ingredient list); the mapping onto the seed model produces the CSVs, with **validation scripts** (as for the original seed: every ingredient exists or is added, consistent q.b., valid difficulty/time).

## Open points

- Import trigger: **CSV bundle as assets + idempotent import at startup** (proposal) vs a manual/dev action.
- `recipe_source`: initial set of known sources (for the filter) — e.g. `giallozafferano`; extensible.
- Mapping during prep: GZ category → **course**; GZ difficulty (Facile/Media/Elaborata) → enum; time (minutes) → *veloce/medio/lento* (thresholds to be defined).

## Legal (reminder, not blocking for private use)

Saving **name + ingredients + link** and pointing back to the source is clean personal use (neither the method nor the photos are republished). *If it is ever published*: check the sources' **ToS** and the **sui generis database right** (EU) on systematic extraction. To be reviewed at the time of publication.

---

*Recipe import addendum — to be integrated into the consolidated requirements.*
