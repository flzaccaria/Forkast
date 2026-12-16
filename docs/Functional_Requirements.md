# Weekly Menu & Shopping List App (Forkast) — Functional Requirements

*Version 0.9.4 (consolidated) • Single source of truth.*

> **What it is.** It consolidates and supersedes Requirements v0.6, Addendum v0.7 (FR-24…FR-31), Revision v0.7.1 (global list + additions from the catalog), the List tab Addendum (FR-32…FR-34) and the **Recipe Import Addendum (FR-35, FR-36)**, also folding in decisions that were previously scattered (Recipe URL field, tab order, removal of the regeneration option). Version **0.8.2** (04/08/2026) redefines **FR-20**: the week start shifts the **calendar window** shown by the Plan, and no longer reorders the 7 days of the ISO week (which showed dates out of sequence). Version **0.8.3** (28/09/2026) folds in **FR-38 — «Cosa posso fare?» ("What can I make?")** from Addendum v0.9 (see §14). Version **0.9** (28–29/09/2026) also folds in **FR-37 — import from other sources** (Site DK-A, Site DK-B) after the product owner's (PO) go-ahead on the proof of concept (see §15): Addendum v0.9 is thus folded in entirely. Version **0.9.1** (09/10/2026) adds **FR-39…FR-43 — the catalog at scale** (see §16), from the UX review with the PO on the app with the FR-36/37 batches: with ~4k recipes the UI designed for ~40 dishes no longer held up. It consequently revises FR-24/25 (the «mai» ("never") is not shown on the row), FR-35 (the source is shown on the dish card, not on the row) and point (6) of FR-38 (the loop is closed by planning, FR-43). Version **0.9.2** (10/10/2026) adds **FR-44/FR-45 — touch ergonomics** (see §17), from the touch UX review with the PO on the app used one-handed at the supermarket: in the List, tapping the row checks it off (with «Annulla» ("Undo") in a snackbar) and editing is behind a long press; the screen stays on while shopping. Version **0.9.3** (17/10/2026) revises **FR-13/21/31**: an item added by hand and **checked off counts as bought** and leaves the list, instead of staying there forever and adding up with every future dish that uses the same ingredient (reported by the PO: 500 g of carrots added by hand and bought + 200 g from a dish the following week gave «Carote 700 g» ("Carrots 700 g")). Version **0.9.4** (30/10/2026) opens the **daily moments** review with the PO (see §18) with **FR-46 — «Stasera»** ("Tonight"): tonight's dinner at the top of the Plan, one tap from the recipe, and an empty tonight solved in two taps.
>
> **Pointer.** ✅ Done: `CLAUDE.md` points to `docs/Functional_Requirements.md` (updated from the previous reference to v0.7). The previous documents — including `docs/archive/Requirements Addendum - Recipe import (FR-35, FR-36).md` — are superseded by this consolidated version.
>
> **Status (verified against code/migrations up to `00025`).** All FRs are **implemented in prod**. Only the **tab order** (FR-23) remains to be specifically confirmed. FR-36 is implemented **and populated**: 2,810 recipes from Site IT in the shipped batch (see §13), to which FR-37 adds **1,151 Danish dinners** (530 Site DK-A + 621 Site DK-B, see §15) — 3,961 recipes in all, generated and tested (29/09/2026), to be shipped. **FR-38** is implemented in the code (28/09/2026) and still to be deployed; it requires no migrations or changes to the sync rules, because the selection is ephemeral UI state. **FR-39…FR-43** are implemented in the code (09/10/2026), to be deployed; the only schema change is migration **`00029`** (`dish.is_favorite`, FR-41), which must be applied **before** the client that writes it. **FR-44/FR-45** are implemented in the code (10/10/2026), to be deployed: no migration, no change to the sync rules, one new dependency (`wakelock_plus`).

## 1. Context and goal

Every week the couple decides the menu for the following week's dinners and prepares the shopping list. The app automatically connects three moments — defining the dishes, planning them on the days, generating the list — with quantities proportional to the guests at each dinner, and it also helps *decide* the menu.

## 2. Users and scope

Private, family use, simultaneously from several devices (sync between phones and access via web; distribution as an **installable PWA**, with no store). Deferred: formal privacy/GDPR, pricing and store, formal management of accounts/invites/sharing. Dinners only.

## 3. Main concepts

| Concept | Description |
| --- | --- |
| **Dish** | Reusable recipe, quantities in **base 4**. Optional course and, also optional, difficulty, time, recipe link and **source** (FR-35). Can be a household **favorite** (FR-41). |
| **Ingredient** | Item of the shared catalog. A single **unit** (enum) and an optional **department**. Can be "quanto basta" ("to taste", q.b.) and/or "sempre in lista" ("Always in list"). |
| **Course** | Classification label of the dish: only one, optional, curated vocabulary. |
| **Weekly plan** | Dishes assigned to the days (dinners only), with the evening's **guests**. The history of plans is kept. |
| **Shopping list** | **Single, global** list per household, derived and aggregated from the **future** dinners, on two layers (generated + manual), grouped by department. |

## 4. Dish management

| ID | Requirement |
| --- | --- |
| **FR-1** | Create, edit and delete dishes in a reusable catalog. |
| **FR-2** | Ingredient quantities in **base 4 people**. |
| **FR-3** | A dish contains several ingredients, from the shared catalog. |
| **FR-14** | A dish is assigned: a **course** (single, optional, curated vocabulary); a **difficulty** (*facile·medio·difficile*: "Easy·Medium·Hard") and a **time** (*veloce·medio·lento*: "Quick·Medium·Slow"), optional, ordered scales; an optional **recipe link** (`recipe_url`), tappable. The free attributes of v0.5 are removed (archived). |
| **FR-15** | Catalog searchable by name, filterable by course/difficulty/time; also sortable by "meno recenti" ("Least recent") (FR-25). |
| **FR-24** | For each dish the **last past date** on which it was planned is determined ("last time"); never planned (or future only) → **"mai"**. Requires the history (FR-30). *(v0.9.1: «mai» remains the value for sorting and filtering, but it is not written on the catalog row, FR-39.)* |
| **FR-25** | The catalog shows the **"da quanto"** ("Last made") in a readable, locale-aware form — **only for dishes already planned** (FR-39) —, with "meno recenti" sorting and the "non fatti da più di N settimane" ("Not made for over N weeks") filter (where never-planned dishes count as the oldest). |
| **FR-35** | A dish can have a **source** (`recipe_source`, e.g. "Site IT"), in addition to the link (`recipe_url`, FR-14). The source is shown on the **dish card** (FR-40) and is **filterable** in the catalog *(v0.9.1: no longer as a badge on the row, FR-39)*; the vocabulary is **controlled but extensible** — a new source requires neither a migration nor code changes. Together with the link it makes it possible to **jump to the original recipe**. |
| **FR-36** | There is a mechanism for the **curated import of recipes from CSV**, **source-agnostic**, that bulk-inserts recipes (name, course, difficulty, time, `recipe_url`, `recipe_source`, source servings, ingredients mapped to the catalog) into an **already existing** household. Properties: (a) it is **not** a runtime integration — no access to external sites, it reads only bundled CSVs; (b) **idempotent** per per-recipe key (`seed_key`), safe on re-execution and across devices, **not** governed by `household.seeded_at`; (c) it **rescales** quantities from the **source servings** to **base 4** with the centralized rounding; (d) it **creates the missing catalog ingredients**; (e) imported dishes are **normal, editable items** (rename, edit, delete). Incomplete or inconsistent data produce an **explicit error**, not a guess. |
| **FR-37** | **Import from other sources.** The FR-36 batch generator is **source-independent**: one generator, one **mapping per source**; adding a site = a mapping and a crawler, never changing the import contract. (1) Recipes are obtained with a **one-off export** run locally by the developer: URLs from the **sitemaps** declared in `robots.txt` (not by following links), respecting `robots.txt`, **slowly** (one connection, fixed pause ≥ 5 s), with an **honest** user agent. Only title, category, ingredient lines, servings, time, URL are kept — **no procedure and no images**; downloaded pages are not committed; the app never contacts the sites. (2) Ingredients are recognized first by the **Danish names in the catalog** (L2), then by **curated aliases** per source; a new ingredient only if nothing in the catalog is the same purchase, always with it/en/da names. FR-36 rule unchanged: **discard, don't guess**. (3) Danish units are converted into the **catalog unit** at generation time, never at runtime (§15). (4) **Side-dish** sections («Tilbehør», «Til servering») are discarded: in Forkast a side dish is a dish in its own right. (5) Course: dinner / main-course categories → **Unico** (one-dish meal); the others are **discarded and counted**. (6) Dish names are **not translated**. (7) The `seed_key`s of the new sources are **per source** (`<sorgente>-<slug>`); the Site IT ones stay unchanged. (8) Every recipe carries `recipe_source` (with a curated label) and `recipe_url`. (9) Difficulty optional, empty if the site does not give it; time with the existing thresholds; servings → `dosi_per`. |
| **FR-38** | **«Cosa posso fare?»**: from the dish catalog a mode opens in which you pick one or more **catalog ingredients** you have available (same search as the catalog: accent- and case-insensitive, localized names) and see the dishes you can prepare. (1) The comparison is **binary** (have / don't have): **quantities are ignored**. (2) **«quanto basta» ingredients are excluded** from the comparison: they always count as available, picked or not. (3) The dishes shown are those that share **at least one** of the picked ingredients, **ordered by coverage** = share of the dish's non-q.b. ingredients that you have; at equal coverage, the one with **fewer missing** first, then the name. Each result says **how many** ingredients are missing and **which ones**. A dish with no non-q.b. ingredients is not shown (undefined coverage). (4) The mode **composes** with the catalog filters (course, source, difficulty, time, not made for): e.g. «quick Site IT dishes with what I have». (5) The selection is **ephemeral**: it lives as long as the mode is in use (leaving it or switching tab clears it), it is **neither saved nor synced** — so the feature stays outside pantry management (§12). (6) Opening a result leads to the normal dish detail (the card, FR-40). From a result you can **plan** the dish, checking off on the list what you have (FR-43); adding the missing ones to the list **as manual items** remains **out of scope** (§16). |
| **FR-39** | **Catalog rows at scale.** A dish's row shows the name and the **course · difficulty · time** chips, and the «da quanto» **only if the dish has been planned**. The «mai» and the source do not appear on the row: on thousands of imported recipes they repeated the same information on every item. The source stays in the filter sheet and on the card (FR-40). |
| **FR-40** | **Dish card, read-only.** Tapping a dish (from the catalog or from «Cosa posso fare?») opens a viewing card: localized name, chips including the **source**, «da quanto» if planned, ingredients in **base 4** with units (q.b. as a pill) under the line «Le quantità sono per 4 persone» ("Quantities are for 4 people"), and — if there is a valid link (`http`/`https`, P2.3) — **«Apri la ricetta originale»** ("Open the original recipe") in a prominent position. Actions: **«Pianifica…»** ("Plan…") (picks an evening in the Plan window, FR-20; the guests are the household default, FR-8) and **«Modifica»** ("Edit") (opens the editor: editing is a deliberate action). The catalog's «+» still opens the editor of a new dish directly. |
| **FR-41** | **«Miei · Preferiti · Tutti»** ("Mine · Favorites · All"). A control at the top of the catalog (not inside the filters) chooses which part of the catalog to draw from: **Miei** (default) = the dishes **created by hand**, those **without a source** (the seeded family dishes), those with source **«famiglia»** ("family") and the **favorites**; **Preferiti** = the dishes with the **star**; **Tutti** = the whole recipe collection, imported recipes included. The choice is a **device preference**, remembered and **not synced**, shared between the catalog and the Plan's dish picker; it composes in AND with the filters. The **star** (`dish.is_favorite`) is the household's judgment on a recipe: it **syncs**. It is set from the catalog row and from the card; an imported recipe with the star is «mine». A search or a filter that «Miei» or «Preferiti» does not satisfy offers **«Cerca in tutti»** ("Search all"). |
| **FR-43** | **Closing the «Cosa posso fare?» loop by planning.** On a result (row or card) **«Pianifica…»** puts the dish on an evening and **checks off on the list** the ingredients **of that dish** that the user said they have. Only an ingredient that **enters the list for this dish** is checked off: one that is **also** needed by another dinner already planned stays to be bought (checks are per ingredient: checking it off would also hide that other need), and the confirmation says so. The selection is **read** to compute the checks and is not saved (FR-38, point 5). |

## 5. Ingredient catalog

| ID | Requirement |
| --- | --- |
| **FR-4** | Shared catalog: the same ingredient in different dishes = the same item. |
| **FR-5** | A single **unit** per ingredient, from a **closed enum in the code**. Different units = different items. No conversion. |
| **FR-6** | An ingredient can be **"quanto basta"**: on the list with no quantity, not rescaled. |
| **FR-16** | Unit not editable after its first use in a dish. |
| **FR-17** | An ingredient in use cannot be deleted while it is used; the UI shows where. |
| **FR-18** | Duplicate items can be merged only when their units match. |
| **FR-22** | Each ingredient has an optional **department** (fixed list). List grouped/ordered by department (aisle route); the `null`s at the end ("Senza reparto" ("No department")); within a department, order by name. |
| **FR-23** | **Ingredient management** is a navigation section, the **first item on the left** (bar order: **Ingredients · Dishes · Plan · List**; the app opens on **Plan**). Grouping by department; **search** (diacritics/case-insensitive), **filters** (department, unit, q.b., usage, recurring), **sorting** (locale-aware name, department, usage), **toggle** grouped ↔ flat view. FR-16/17/18 apply. |
| **FR-28** | An ingredient can be **"sempre in lista"** (recurring), with an **optional default quantity**. It appears in every generated list, **aggregating** (FR-12) with any quantities from the dishes; a q.b. recurring item is a reminder with no quantity. Flag and filter in the Ingredients tab. |

## 6. Weekly planning

| ID | Requirement |
| --- | --- |
| **FR-7** | One or more dishes are assigned to each day (dinners only). The plan **shows the names** of the dishes per day, not a count. |
| **FR-8** | The **guests** have a configurable global default, proposed for every dinner and overridable for the evening. |
| **FR-9** | The same dish on different days with different guests. |
| **FR-19** | Copy of the previous week's dishes and guests; on a non-empty week, **sostituisci** ("Replace") or **aggiungi** ("Add"). The list is not copied (it is regenerated). |
| **FR-20** | **Configurable week start** (`DateTime.weekday` convention, 1=Monday…7=Sunday). The Plan shows the **calendar window** of 7 consecutive dates starting from the chosen day (e.g. Sunday start: Sun 2 → Sat 8), with **dates always ascending**. The data unit remains the **ISO week** (Mon→Sun): with a start ≠ Monday the window spans two of them, and each day keeps its own ISO coordinates. The header shows the window's range and the number of the ISO week of its Monday. The Plan's actions (FR-19, FR-26/27) operate on the **window shown**: FR-19's "previous week" is the window shifted back by 7 days, FR-26's "empty days" are the 7 visible days. The history (FR-30) stays by ISO weeks. *(v0.8.2: replaces the reordering of the view of the 7 ISO days, which put the closing Sunday at the top and the dates out of sequence.)* |
| **FR-26** | **"Sorprendimi"** ("Surprise me") proposes dishes for the **empty dinner days** of the current week, without overwriting the ones already decided; the result is editable (regenerate/undo). |
| **FR-27** | The proposal respects the difficulty/time **filters**, avoids repetitions, **prefers the "meno recenti"** (FR-24), uses the default guests; if there are not enough, it fills what it can and reports it. The seeded dish **«Leftovers»** is never proposed: it can only be picked by hand. |
| **FR-42** | **«Sorprendimi» with a scope.** Before proposing, a small sheet asks where to draw from: **Miei** (default), **Preferiti** or **Tutti** (same definitions as FR-41); the last choice is remembered on the device. Without a scope, with «never planned» at the top (FR-27), the proposal picked among the ~3,900 imported recipes never cooked instead of rotating the household's own dishes. If the scope has fewer dishes than empty days, it fills what it can and reports it (FR-27). «Annulla» unchanged. |
| **FR-46** | **«Stasera» ("Tonight").** A card at the top of the Plan shows **today's** dinner, whatever week the grid is showing: its dishes — each one opens the dish detail (FR-40), where the recipe link is — and its guests; the card's header opens today's dinner. **Empty tonight**: «Scegli…» ("Choose…") opens the Dish selection straight away (the dinner is created only if something is picked), and «Sorprendimi stasera» ("Surprise me tonight") is FR-26/27/42 on **today only** — same scope sheet and remembered choice; the rest of the window counts as already decided, so a dish planned elsewhere in it is not proposed again; the dish is auto-assigned, so «Annulla» removes it. «Today» lasts **until local midnight**: no time-of-day logic. |
| **FR-30** | The **history of past plans** is kept and viewable (dishes + guests). It enables FR-24. Generated lists are not archived (derivable, ADR-004). |

## 7. Shopping list

| ID | Requirement |
| --- | --- |
| **FR-10** | The list is **a single global list per household** (not per week), generated by aggregating the ingredients of **all dinners from today onwards** (`data ≥ oggi`). Past dinners are **excluded** (they drop out by themselves as the days go by). |
| **FR-11** | Quantities rescaled from base 4 to the guests of each dinner, excluding the "quanto basta" ones. |
| **FR-12** | Identical ingredients (same item, same unit) from different dinners **aggregated** into a single row. |
| **FR-13** | **Manual additions** are picked from the **catalog** (suggestions/lookup), not free text by default: the item **references a catalog item**, inherits department (it is grouped with the generated ones, **never** in a separate sublist) and unit, and **aggregates** with rows of the same ingredient (FR-12). Creating a new ingredient is **deliberate**, with an anti-duplicate guard; free text only from there. *(v0.9.3: the item stays until it is bought. Once checked off, it counts as **bought** and leaves the list when the need for its ingredient changes (FR-21) or with the shopping reset (FR-31). An item added **after** the check is a new need and stays.)* |
| **FR-21** | **Two-layer** list on the single global list: the **generated** rows are **regenerated automatically and invisibly** when a future plan changes or as the date advances (no notice, no option); the global **manual layer** (overrides, manual items, checks, recurring exclusions) **persists**. Override **reversible** ("ripristina" ("restore")). *(Revised 08/08/2026: the check and the removal of an ingredient whose need grows, appears or leaves the list are cleared, because they described a different shopping trip. v0.9.3, 17/10/2026: at that moment the manual items covered by the check leave as bought, instead of coming back on the list added to the new need.)* |
| **FR-29** | A recurring item can be **excluded** from the current global list; the exclusion persists across regenerations and **is cleared by the shopping reset** (FR-31), after which the ingredient comes back. |
| **FR-31** | **"Reset spesa"** ("Reset shopping") clears the **checks** of the global list and **reactivates** the excluded recurring items (new cycle); it does not touch the plan, the generated rows or the overrides. *(v0.9.3: manual items **already checked off** count as bought and leave; those still to be bought stay.)* |
| **FR-32** | When an item is checked off, it **disappears from view** (the list gets shorter); the check **does not delete** (it persists). A department that is entirely checked off also loses its header. |
| **FR-33** | A **funnel** shows/hides the checked items (default: hidden); with "mostra" ("show") they reappear struck through and can be unchecked. It is a **per-device view preference**, remembered, **not synced**. |
| **FR-34** | **Audit log** (**eye** icon): timestamped, **append-only** history of the **user's** additions/removals on the global list, **synced** at household level, with a name/quantity/unit **snapshot** and **retention** (30 days / 200 events). It does not record the automatic churn nor the check/uncheck actions. |
| **FR-44** | **Tap on the row = check.** In the List, tapping a row checks it off (or unchecks it); the checkbox stays as a state indicator and does the same. **Editing** (quantity, remove, exclude recurring, restore) requires a **long press**: never by accident. Since checked items are hidden by default (FR-32), every check made with the funnel on «nascondi» ("hide") shows a **snackbar «✓ nome — Annulla»** ("✓ name — Undo") that withdraws it with one tap (always the latest check): without it, an accidental tap would make the row **disappear** with no signal. A **removed** row cannot be checked off: the tap opens the sheet, where «Ripristina» is. Rows are **at least 56 px** tall. It also applies to free-text manual items. |
| **FR-45** | **Screen on while shopping.** With the List tab on screen and the app in the foreground the screen does not turn off; the lock is released when switching tab, going to the background and closing, and taken again when coming back. No setting, no UI; where the platform does not support it nothing happens. |

## 8. Settings

Default guests (FR-8); week start (FR-20); weekly reminder (optional); course vocabulary (FR-14); appearance and language; sync status. *(There is no automatic regeneration option: it is the only behavior, FR-21. Ingredient management is a tab, it is not in Settings.)*

## 9. Calculation rules

- **Rescaling**: `qty finale = qty base 4 × (commensali ÷ 4)`, except the "quanto basta" ones.
- **Aggregation**: grouping by catalog item over **all future dinners**; sum of the rescaled quantities.
- **Quanto basta**: appears once, with no quantity.
- **Rounding**: a single rule, deterministic, isolated and tested; **internal and invisible**. Deterministic → recalculations on different devices converge.
- **Inbound rescaling (import, FR-36)**: `qty base 4 = qty origine × (4 ÷ dosi_per)`, then the **same** centralized rounding. It is the inverse of FR-11's rescaling: quantities are always stored in base 4 (FR-2), rescaling on the guests stays at planning level.
- **Coverage («Cosa posso fare?», FR-38)**: `copertura = |ingredienti non-q.b. del piatto ∩ scelti| ÷ |ingredienti non-q.b. del piatto|`. Binary (presence, never quantity), computed **on the device and in memory**; no rounding, no data written.

## 10. Localization

App in **Italian, English, Danish**, always **metric**. UI via ARB (`lib/l10n/app_it.arb`, `app_en.arb`, `app_da.arb`, gen-l10n); localized enum labels; **locale-aware** numbers and dates/times. The **language is a per-device preference**, not synced. **Seeded content** carries a `seed_key` and is translated at display time; when its **name is edited** a seeded item is "disconnected" (it is no longer translated). Aggregation and references are based on the **id/UUID**, never on the name.

**What is translated, and what is not (decided).** The **ingredients** are translated: they are shopping-list items, and at the supermarket you need the local word — **complete coverage, 333/333**, verified by `seed_integrity_test`. The **dish names** are **not** translated, neither seeded nor imported: the catalog is Italian cooking, "Pasta alla Norma" is called that in every language and an English or Danish rendering would make it worse. It is not a gap to fill. ⚠️ Technical consequence: `seed_key` is a namespace **shared** between ingredients and dishes, so a recipe that collides with an ingredient would be renamed in en/da — prevented by a test and by the generator (see `CLAUDE.md`).

## 11. Open points

- Removing a **course** in use: protect it or "disconnect from the dishes".
- Growth of the **course vocabulary**: curated vs free additions.
- Reintroducing a **free labeling** dimension (e.g. dietary), removed today.
- Initial set and extensibility of **units** and **departments**.
- Security: the **JWT JWKS** migration and the **CAPTCHA** on anonymous sign-in remain open (the rest — RLS, pairing hardening, headers, pgTAP suite — is closed).

*Resolved: list horizon boundary (FR-10) = `data ≥ oggi`, implemented (`isPlanDayInHorizon`).*
*Resolved: it/en/da translations — **ingredients yes** (complete coverage), **dish names no**, by choice (§10).*
*Resolved: recipe import trigger (FR-36) = **CSV as an asset + idempotent import at startup**, not a manual action (see §13).*

## 12. Out of scope (for now)

Breakfasts/lunches; pantry management ("ce l'ho già" ("I already have it") — recurring items are **not** a pantry, and neither is «Cosa posso fare?»: its selection is ephemeral, FR-38); adding the missing ingredients from «Cosa posso fare?» to the shopping list **as manual items without planning** (the loop is closed by planning, FR-43; reason in §16); nutritional suggestions; pricing, store; formal accounts/invites/sharing. **Scraping/runtime integration with recipe sites**: FR-36 is a data import, not an integration (no in-app fetch, no API, no scraping). **Suggesting which supermarket to shop at** (parked on 29/09/2026): no Danish chain exposes the shelf prices of its assortment via API (Salling Group offers stores and anti-waste offers, Coop its offer flyers; Rema 1000 and Lidl nothing official); prices are live data that would require a server-side update process, absent today; and matching a list item → real product (brand, package) is harder than matching recipes. Realistic version, if one day: «which list items are on offer this week, and where».

## 13. CSV recipe import (FR-35/36) — decisions

**Theme.** Populate the catalog with curated recipes from external sources (Site IT and, in the future, other sites) **as data**, keeping the **link** to the original recipe. The recipes become normal dishes: from there you plan, shop and jump to the site.

**Trigger (decided).** **CSVs bundled as assets + idempotent import at startup**, not a manual action: adding a batch = shipping new rows, imported without duplicates at the next launch. It runs after the run-once seeds (`seedCatalogIfNeeded` → `seedDishesIfNeeded` → import), because the recipes resolve ingredients **by name** against the local catalog.

**Two distinct paths.** The original seeds are **run-once per household** (`household.seeded_at` guard); this import is **repeatable and idempotent per row** (`seed_key` key) and is not governed by `seeded_at`.

**Idempotency.** Per-recipe key = `(household_id, seed_key)`, with a **deterministic id** (UUID v5 over a fixed namespace) derived from the same pair: a re-run recomputes the same id and finds the row already present; two devices importing the same batch offline insert the **same** id, so the second upload collides on the primary key and the sync-down leaves **one** row. It applies to dishes, new ingredients, course tags and `dish_ingredient` rows.

**Recipe already present → skipped, not overwritten.** FR-36(e) wants imported dishes to be **editable**: refreshing the fields at every launch would silently undo the user's edits. Correcting an already-shipped recipe means shipping it with a **new `seed_key`**.

**CSV format (asset).**
- `assets/import_ricette.csv`: `seed_key, nome, portata, difficolta, tempo, recipe_url, recipe_source, dosi_per`
- `assets/import_ricette_ingredienti.csv`: `ricetta_seed_key, ingrediente, quantita_origine` (quantity in the source servings; **empty = q.b.**)
- **New ingredients** are added by extending `assets/seed_ingredienti.csv` (existing format, with `seed_key`): the import creates them in the catalog taking department/unit/qb from there.

**Fail instead of guessing.** Unit outside the enum, missing department, `dosi_per ≤ 0`, difficulty/time outside the enum, non-http(s) `recipe_url`, unresolvable ingredient, a quantity on a q.b. item, duplicate or non-slug `seed_key` → **explicit error** with the complete list of problems, and **no write** (validation precedes the transaction).

**Data preparation — done.** It was the bulk of the work, and it was **data, not code**. Since Site IT blocks automated access, the source was provided by the user (JSON dump of 8,255 recipes). The conversion is a **repeatable script** in the repo, `tool/recipe_import.dart`, with the curated data in the source's mapping (`tool/mappings/`, local and git-ignored since 16/12/2026); validation is automatic (`seed_integrity_test` runs the import validator over the committed CSVs, with an **empty** local catalog — every ingredient referenced must be resolvable from the seed alone).

**Shipped batch**: **2,810 recipes** (no cap), ~27,600 ingredient rows, catalog grown by **98 items** (from 235 to 333), all with it/en/da translations. A cap (`--max-per-portata 300`, 1,537 recipes) was tried and then **removed**: it had been introduced by attributing to the volume a slowness that actually came from four real defects of the app (household read before the sync-down, streams recreated inside `build()` in three screens). With those fixed, the full batch passes the smoke suite 16/16. The only cost left to the volume is the **first launch**: ~134 s of import plus the upload queue draining afterwards. Discards: 2,330 recipes with an unmappable ingredient, 1,596 without servings (`people: 0`, not rescalable), 1,435 out of scope (Lievitati, Salse, Bevande, Conserve — leavened baked goods, sauces, drinks, preserves —, no category), 77 with an unconvertible quantity, 7 with a `seed_key` collision (3 with a dish from the run-once seed, 4 with an ingredient — see the note on the shared namespace in `CLAUDE.md`).

**DISH names stay in Italian** even with the UI in English or Danish — a product choice, see §10.

**The cost, measured**: the first launch inserts ~30,000 rows (2,810 dishes + ~27,600 `dish_ingredient`), which then go through the PowerSync upload queue and in sync-down on every paired device; the assets grow by ~1.7 MB. The import measures **~134 s** on web, and while the queue drains the SQLite worker stays busy (a newly created dish appears in the catalog in ~15 s instead of immediately). It is all **first-launch** cost: it does not affect daily use. To ship a smaller batch: `dart run tool/recipe_import.dart --source <dir> --max-per-portata N --apply`.

**Mapping at prep time.** Source category → **course**; source difficulty (Facile/Media/Elaborata: "Easy/Medium/Elaborate") → enum `facile·medio·difficile`; time in minutes → `veloce·medio·lento` (thresholds to be defined in the prep, not in the code).

**Legal (reminder, not blocking for private use).** Saving **name + ingredients + link** and pointing to the source is clean personal use (neither the procedure nor the photos are republished). *If it is ever published*: check the sources' **ToS** and the **sui generis database right** (EU) on systematic extraction.

## 14. «Cosa posso fare?» (FR-38) — decisions

**Theme.** Turn the catalog upside down: instead of choosing a dish and finding out what to buy, you start from what you have and find out what you can cook. It is **a tool for deciding**, not an inventory.

**Entry and exit.** A **«Cosa posso fare?»** chip in the dish catalog bar opens and closes the mode. On opening, the ingredient selector opens straight away (at first there is nothing to show). While the mode is active, the name search gives way to the **chips of the selected ingredients** (removable) and to the «Aggiungi ingrediente» ("Add ingredient") action. Leaving the mode **forgets the selection**.

**Selector.** It is the **same shared selector** as the dish editor and the list (FR-13), in **multiple selection** and **without «crea nuovo ingrediente»** ("Create new ingredient"): you can only *have* what the catalog knows. A new ingredient is in no dish and could never match.

**q.b. ingredients can be picked, but they do not count** (FR-38.3). They appear dimmed, like the q.b. pill, with the explanation on long press. A selection made **only** of q.b. keeps asking for an ingredient, instead of answering «nessun piatto» ("no dish").

**Sorting.** It is the coverage (FR-38.4), so in the filter sheet the «Ordina per» ("Sort by") section **does not appear** while the mode is active. The sorting chosen before remains valid on exit. The name, as a tie-breaker, is compared ignoring accents and case, with the same key as the ingredients' name sorting (FR-23).

**Ephemeral, that is** (FR-38.6): no table, no migration, no sync rule. The selection lives in the screen's memory and **ends on a tab switch** (decided on 28/09/2026): moving to another section closes the mode and clears the selection. Opening a dish from the results, or Settings, is **not** a tab switch: on return the selection is intact. Nor does it survive leaving the mode, an app restart or a household switch.

**Cost.** Everything is computed on the device. The «dish → non-q.b. ingredients» index is read with **a single query** when the mode opens, never at startup. Every tap on the selection re-sorts **in memory**, never with a query. On the full batch (2,810 recipes, ~27,600 rows) building the index measures ~2 ms and re-sorting 1–2.5 ms (Dart VM). The technical detail is in `CLAUDE.md`.

## 15. Import from other sources (FR-37) — decisions

> **Site names (16/12/2026).** The repository does not name the recipe sites: in this document they are *Site IT* (the Italian source of FR-36), *Site DK-A* and *Site DK-B* (the two Danish sources). Which sites a deployment reads, and how, lives in its local, git-ignored mappings (`tool/mappings/<site>.json`; template: `tool/mappings/example.json`); the crawler is a generic adapter configured there.

**Theme.** Bring Danish recipes from **Site DK-A** and **Site DK-B** into the catalog, with the same FR-36 import (same CSVs, same idempotency, same rescaling). It came in two steps: a **proof of concept** on 6 recipes (report in `docs/archive/PoC Report - FR-37 multi-source recipe import.md`), then — with the PO's go-ahead — a random sample of 50 recipes per site and the full batch.

**What the PO decided after the PoC (28/09/2026).**
- **Sections with a name of their own are kept.** Only the explicit side-dish headings are discarded («Tilbehør», «Til servering», «Server med»…). A mash that Site DK-B puts under «Grov selleri-kartoffelmos» stays in the recipe, because the site presents it as part of the dish.
- **Water isn't bought: «vand» lines are skipped**, also when prepared («kogende vand») or before a preposition («vand til at fylde bradepanden»). A skipped line is not an error and the recipe stays. Same treatment for the tools listed among the ingredients (toothpicks, string, baking paper).
- **Cumin is a new entry (`Cumino`)**, not `Curry` as in the Site IT mapping. The Site IT mapping **is not corrected**.
- **Bacontern are `Pancetta a cubetti`**, a new entry, not `Pancetta`.
- **Kale (grønkål) is a new entry**, distinct from cavolo nero (sortkål).
- **The approximate «same purchase» aliases that follow the Site IT precedents are accepted**: pasta cheese → Parmigiano, minced pork → Carne macinata mista, white sauce → Besciamella, white pepper → Pepe nero, ground coriander → Coriandolo.

**Danish units (FR-37.4).** `spsk` = the same spoon as Site IT (12 g), but **15 ml** for a volume entry; `tsk` = **q.b.** (on a weighed entry the `qb_fallback` applies, otherwise the recipe is discarded); `dl`/`l` → ml/l; `fed` = clove; `stk` = pieces; `dåse` 400 g unless stated otherwise. A **stated weight** (`1 dåse (ca. 140 g)`, `à 400 g` per unit) beats containers and volumes, but not an explicit weight. Fractions (`½`, `1½`) are summed, ranges taken at the upper end. Compound lines («salt og peber») are split: **all** the parts must resolve, and a real quantity shared by several ingredients is not split by eye (it is discarded).

**From volume to weight only with a declared density.** Danish recipes measure even flour, rice, oats and sugar in dl. «1 dl = 100 g» for oats is 250% of the truth: the same kind of silent error as the «250 pz di peperoni» ("250 pcs of peppers"). The densities (1 dl flour = 60 g, rice 85 g, oats 40 g…) are approximations **declared** in the mapping; without a density the recipe is discarded. The Site IT path keeps its historic approximation 1 g ≈ 1 ml.

**The Site IT dumps no longer exist.** The Site IT batch therefore cannot be regenerated. The generator rewrites only the sources in the run and **copies the already-shipped rows of the others, byte for byte**: adding the Danish recipes does not touch the 2,810 Site IT recipes.

**Batch (29/09/2026)**: **1,151 recipes** — 530 from Site DK-A, 621 from Site DK-B — with 14,674 ingredient rows; the shipped batch goes to **3,961 recipes** and **42,293 rows**, the catalog from 333 to **414 items** (+81, all with it/en/da names). The crawl read all 2,932 URLs of the Site DK-A sitemap (1,764 recipes, 1,166 blog articles, 2 broken pages) and all 3,086 of Site DK-B (0 errors), ~3,000 requests in all, one every 5 s.

| | Site DK-A | Site DK-B |
|---|---:|---:|
| Recipes read | 1,764 | 3,086 |
| Out of scope (not dinner, FR-37.6) | 1,082 | 1,858 |
| No servings in persons (`people: 0`) | 46 | 134 |
| One unrecognized ingredient | 104 | 462 |
| Unconvertible quantity / other | 2 | 11 |
| **Kept** | **530** (78% of the dinners) | **621** (51% of the dinners) |
| Ingredient rows recognized | 99% | 95% |

The recipes discarded because of an ingredient are mostly **sub-recipes** («karrysauce», «tomatsuppe», «rødvinssauce»: a sauce to be prepared separately, which you don't buy) or ingredients that appear only once. Discarding them is the rule: the shopping list would be incomplete.

**Two defects found by the plausibility check, and fixed before shipping**: a yield like «1 tærte» or «12 stk» was read as «for 1 person», and **«1 portion» is, on both sites, the default label for «the whole recipe»** (1.5 kg of pork «for 1 serving»). Rescaled to 4 people, the quantities were multiplied by 4 (a savory tart with 20 eggs, 6 kg of pork). Now only real persons and portions count as servings; the other recipes are discarded (180).

**Curation**: 352 aliases, 81 new ingredients, 48 densities, 16 new `qb_fallback`s (the others inherited from Site IT), in the local Danish mappings. First launch measured on a new device (29/09/2026): **about 30 s of import**, a minute and a half including the upload; an already-populated device imports only the new recipes.

**Legal (reminder).** Site DK-A explicitly blocks `GPTBot` in its `robots.txt`. Our use is different (no training, a personal index with a link to the source) and the crawler declares itself honestly, never passing itself off as a known crawler. *If the app is ever published*: review the terms of each source and the *sui generis* database right (EU) before shipping any batch.

## 16. Catalog at scale (FR-39…FR-43) — decisions

**Theme.** The catalog went from ~40 family dishes to **3,961 recipes** (FR-36/37), but almost all of its UI was designed for 40: the Plan's dish picker was an alphabetical list of ~4k checkboxes, tapping a recipe opened an **editable form**, every row repeated «mai» and the source, and «Sorprendimi» drew from ~3,900 never-cooked recipes. Origin: UX review with the PO on 09/10/2026. Five changes, only one of them to the schema (`dish.is_favorite`, migration `00029`). **The decisions below were confirmed by the PO on 10/10/2026**, including those that depart from the brief (definition of «Miei», three-way control, checking off only what the dish brings onto the list, synced star).

**What «Miei» means (FR-41).** The starting definition was «no source or `famiglia`». It was widened to the dishes **created by hand** (`seed_key` null): someone who copies a recipe by hand and notes where it came from («Site IT») has still created a dish of their own, and with the narrow definition it would have vanished from the default view. What stays out is exactly the imported recipe collection, which carries both a `seed_key` and the source of a site. The star makes any recipe «mine».

**A three-way control, not a switch plus a chip.** The brief had «Miei · Tutti» plus a «Preferiti» chip next to it. But favorites are always inside «Miei», so two of the four chip combinations coincided. A single **Miei · Preferiti · Tutti** control says the same thing without duplicate states, and it is the same set of choices that «Sorprendimi» uses (FR-42).

**The star syncs, the view does not.** The star is the household's judgment on a recipe (data, synced, last write wins per field); the chosen view is a device preference, like the list's funnel (FR-33).

**Planning from the card (FR-40).** The «Pianifica per…» ("Plan for…") sheet shows the Plan window that contains today (same week start, FR-20), with the dishes already present for each evening and the past evenings not selectable, and it moves forward week by week. Planning the same dish twice on the same evening writes nothing and says so.

**The «Cosa posso fare?» loop is closed by planning (FR-43), not with manual items.** An ingredient added by hand from the catalog **adds up** with the generated row (FR-12): adding the missing ones as manual items and then planning the dish would have counted the same quantities twice. Planning for **today** already covers the «last-minute tonight» case (the list horizon is `data ≥ oggi`). Two rules:
- **The order is the feature.** Planning makes a need appear or grow, which is exactly what makes the checks get cleared on regeneration (FR-21, revised on 08/08/2026). The checks are therefore written **after** an explicit regeneration, in a single operation: written before, the automatic regeneration of the List tab would delete them.
- **Only what enters the list for this dish is checked off.** If the ingredient is also needed by another dinner already planned, checking it off would also hide that need (checks are per ingredient, not per dinner): it stays to be bought, with the summed quantity, and the confirmation says so. It errs toward visibility.

**Plan dish picker (M4).** Same «Miei · Preferiti · Tutti» control (same preference as the catalog), same filter sheet, same row (chips and «da quanto»). «Cosa posso fare?» stays in the catalog only.

**Renaming a seeded recipe.** The brief feared that an accidental edit of a seeded recipe's name would «disconnect» it from its translation forever. That does not happen: dish names **are not translated** (§10) and editing a dish does not touch `name_modified`. Besides, with the editor behind «Modifica», an accidental edit is unlikely anyway. No warning added.

## 17. Touch ergonomics (FR-44/FR-45) — decisions

**Theme.** The app is used one-handed, at the supermarket, on a phone. The touch review with the PO (10/10/2026, on `main` after FR-39…43) found three gaps verified in the code: the List's **most frequent** gesture (checking off) had the **smallest** target (the checkbox), while the rare one (editing) owned the whole row; the screen turned off in the middle of shopping (no wake lock); no haptic feedback. Plus two reachability touches. No schema, no migrations, no sync rules; one new dependency (`wakelock_plus`).

**Gesture hierarchy (FR-44).** Tap = check, long press = edit. The undo snackbar **is not polish**: with the default funnel (checked items hidden, FR-32) a checked row **disappears**, and an accidental tap between the shelves must be undoable with one tap. It always shows **the latest** check — taps come in bursts, and a queue would show the undo of the first item while you are on the fifth. With «mostra spuntati» ("Show checked") the row stays visible, struck through and uncheckable: no snackbar. Free-text manual items follow the same gesture; they have no edit sheet, the ✕ stays.

**Screen on (FR-45) only on the List in the foreground.** The rule is pure: current tab **and** app in the foreground (`resumed` or `inactive` — `inactive` is the control center or an unfocused window: the list is still visible). The «I'm on screen» cannot come from the tab: the `IndexedStack` keeps it alive and tells it nothing, so it comes from the shell through `isCurrentTab`, the same channel as «Cosa posso fare?» (FR-38). The system may revoke the lock in the background: the resume transition takes it again. On the web it is the Screen Wake Lock API (iOS Safari ≥ 16.4, hence also the installed PWA); where it is missing it is a silent no-op.

**Haptics: two voices, and the visual carries iOS.** A light click on check, guests stepper, filter chips, «Sorprendimi», week swipe; a medium impact on destructive confirmations (delete dish, shopping reset). Web vibration **does not exist on iOS Safari/PWA** and does exist on Android Chrome: it is a cheap win on Android, and the visual response (the row's ripple) is what has to carry iOS. No new color.

**Reachability.** In the dish editor «Salva» ("Save") is also in a **fixed bar at the bottom** (SafeArea, above the keyboard), because after scrolling through a long list of ingredients the thumb is at the bottom; the action in the app bar stays. In the Plan a **horizontal swipe on the body** of the grid moves the window by one week, exactly like the arrows (no new data path): on the body and not from the edge, because edge swipes are iOS back navigation (and Safari's, in the PWA).

**Numeric input.** The quantity fields (editor rows, override in the List, manual add, default quantity of recurring items) have a decimal keyboard and **select all on focus**: «600» gets overwritten, not deleted backwards. Parsing stays as it was, locale-aware. **No compact density** nor shrunken targets, anywhere: the defaults are the right ones for mobile (the two previous occurrences — the Miei/Preferiti/Tutti segments and «Pianifica…» on the row — were removed).

## 18. Daily moments (FR-46…) — decisions

**Theme.** Planning, shopping and choosing are covered. The UX review with the PO (30/10/2026, on `main` after FR-44/45) looked at what is left of daily use. The first piece is the question of the late afternoon — *what are we eating tonight, and where is the recipe* — which took four taps: Plan, the right week, the day, the dish.

**Pinned to today, not to the week shown (FR-46).** The card answers «tonight» even while the user browses another week. When the window shown contains today the card reads the **same** data as the grid — one read, not two; otherwise it reads today alone. Switching between the two while navigating does not make it flash.

**No time of day.** After dinner the card keeps showing tonight's dinner until midnight: simpler than guessing when dinner is over; revisit only if the PO asks. At local midnight — and when the app comes back from the background, because a suspended PWA runs no timer — the card moves to the new day. The grid stays on the week the user is looking at.

**An empty tonight in two taps.** «Sorprendimi stasera» → scope (Miei/Preferiti/Tutti) → done. Same rules as the week's «Sorprendimi» (FR-27/42), plus one: a dish already planned in the window is not proposed again. The dish is auto-assigned, so the week's «Annulla» removes it too; the snackbar's «Annulla» removes only tonight's. «Scegli…» opens the Dish selection directly rather than the dinner screen: one tap less, and backing out leaves nothing behind.

---

*Functional Requirements v0.9.4 (consolidated) — supersedes v0.6, Addendum v0.7, Revision v0.7.1, the List tab Addendum, the Recipe Import Addendum and Addendum v0.9 (FR-37, FR-38); adds FR-39…FR-43 (catalog at scale, §16), FR-44/FR-45 (touch ergonomics, §17) and FR-46 (daily moments, §18); revises FR-13/21/31 (bought manual items, 17/10/2026). The file was named `Requisiti Funzionali v0.8.md` until the public release (19/10/2026), when it was translated and renamed `Functional_Requirements.md`.*
