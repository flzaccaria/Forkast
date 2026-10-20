# Forkast — Functional Requirements · Addendum v0.9

*Multi-source recipe import (Danish sites) and "What can I make?" · New requirements FR-37, FR-38 · To be folded into the consolidated requirements (currently v0.8.2).*

> **Scope of this addendum.** Two independent features.
> 1. Extend the FR-36 import pipeline (today GialloZafferano only) to Danish recipe sites, starting with **Valdemarsro** and **Arla**. Delivered in two steps: a **proof of concept** on a handful of recipes (report only, nothing imported), then — only after the product owner's go/no-go — the full batch.
> 2. A **"What can I make?"** mode in the dish catalog: pick the ingredients you have, see the dishes you can make, ordered by coverage.
>
> **Already in place, not re-specified here.** Source categorization and the source filter in the dish catalog (FR-35, migration `00025`): the source vocabulary is extensible, so new sites need no migration. The repeatable, idempotent CSV import (FR-36) and its generator.

---

## FR-37 — Recipe import from additional sources

| ID | Requirement |
| --- | --- |
| **FR-37.1** | The recipe batch generator is **source-agnostic**: one generator, one **per-source mapping** (aliases, measure table, category map, time thresholds, q.b. fallback). Adding a site means adding a mapping and a crawler, never changing the import contract (FR-36). |
| **FR-37.2** | Recipes are obtained by a **one-off export** run locally by the developer: crawl the site's recipe pages (enumerated from the site's **sitemap**, not by following links), respecting `robots.txt`, **slowly** (single connection, fixed delay between requests), with an honest user agent. Only the fields the app needs are kept: title, category, ingredient lines, servings, total time, URL. **No procedure text, no images.** Raw pages are not committed. The app itself never contacts the sites (FR-36 unchanged). |
| **FR-37.3** | Ingredient names are matched to the catalog through the catalog's **existing Danish names** (`seed_translations.json`, via `seed_key`, L2), then through curated per-source **aliases**. New catalog ingredients are added only when no existing entry is the same purchase, and each must carry **it/en/da** names (the existing coverage test must stay green). Rule unchanged from FR-36: **discard, never guess** — a recipe is kept only if every ingredient resolves and every quantity converts. |
| **FR-37.4** | **Danish units**. Conversion always targets the **unit of the catalog entry** (FR-5), at batch-generation time, never at runtime: <br>• `spsk` (tablespoon) = the same spoon as Italian *cucchiaio* → existing measure table (grams, or 15 ml for a ml-counted ingredient); <br>• `tsk` (teaspoon) → **q.b.**; if the target ingredient is **not** q.b. in the catalog, the existing **per-ingredient `qb_fallback`** default quantity applies (an empty quantity on a weighed ingredient would read "0 g" on the list); <br>• `dl` → ml/l; `fed` (clove) → as *spicchio*; `stk` → pieces; <br>• containers with a weight hint (e.g. `1 dåse … (ca. 140 g)`) use the hinted weight; <br>• compound lines (e.g. `salt og friskkværnet peber`) split into their ingredients. |
| **FR-37.5** | **Accompaniment sections** (Danish *tilbehør*, e.g. "500 g Tomatsalat" suggested with a lasagne) are **discarded**: in Forkast a side dish is a dish of its own. |
| **FR-37.6** | **Course (portata)**: Danish dinner main-course categories (*aftensmad*, *hovedret* and equivalents) map to **Unico**. Categories without a mapping (desserts, baking, drinks, snacks…) are **discarded and counted** in the report; whether to map them is a later product decision. |
| **FR-37.7** | **Dish names are proper names and are never translated** ("Frikadeller" stays "Frikadeller" in every UI language). |
| **FR-37.8** | **Seed keys are namespaced per source** for every new source (`<source>-<slug(title)>`, e.g. `arla-lasagne`), so the same title on two sites never collides. Existing GialloZafferano keys are **unchanged** (they are shipped; changing them would break FR-36 idempotency). The collision check against seeded dishes and existing keys still applies. |
| **FR-37.9** | Imported recipes carry `recipe_source` (FR-35) and `recipe_url` (FR-14), so the dish catalog can be filtered by source and every recipe links back to its original page. The new sources get curated labels (e.g. `valdemarsro` → "Valdemarsro", `arla` → "Arla") when the full batch ships. |
| **FR-37.10** | Difficulty is optional (FR-14) and left empty when the site does not provide it. Time maps through the existing thresholds. Servings map to `dosi_per` and are rescaled to base 4 by the FR-36 import. |

### Delivery steps

1. **Proof of concept** — 3 recipes per site (6 in total), generator in report-only mode, **nothing imported, no assets changed**. Output: a report showing, line by line, how each ingredient resolved (catalog / alias / proposed new / unresolved), each unit conversion, and every discard reason, plus the size of each site's recipe sitemap (for scale estimates).
2. **Product owner go/no-go** on the evidence of the report: mapping quality, proposed new ingredients, and **batch size per source** (the current GialloZafferano batch already costs ~134 s of first-launch import plus the sync drain behind it).
3. **Full batch** — only after step 2, in a separate phase.

---

## FR-38 — "What can I make?"

| ID | Requirement |
| --- | --- |
| **FR-38.1** | From the dish catalog, the user can open a **"What can I make?"** mode and select one or more **catalog ingredients** they have available (same catalog search as elsewhere: diacritics-insensitive, localized names). |
| **FR-38.2** | The comparison is **binary** (have / don't have): **quantities are ignored**. |
| **FR-38.3** | **q.b. ingredients are excluded** from the comparison: they count as always available, whether selected or not. |
| **FR-38.4** | Results show the dishes sharing **at least one** selected ingredient, **ordered by coverage** = share of the dish's non-q.b. ingredients the user has. Ties: fewer missing ingredients first, then name. Each result shows how many ingredients are missing and which ones. Dishes with no non-q.b. ingredients are not shown (coverage undefined). |
| **FR-38.5** | The mode **composes** with the existing catalog filters (course, source, difficulty, time, not-made-since): e.g. "quick dishes from Valdemarsro with what I have". |
| **FR-38.6** | The ingredient selection is **ephemeral**: kept only while the user is working with it, **not persisted and not synced**. This keeps the feature out of pantry management, which stays out of scope. |
| **FR-38.7** | Opening a result leads to the normal dish detail; planning works as usual. Adding the missing ingredients to the shopping list is **out of scope** for this version. |

---

## Open points

- Mapping of non-dinner Danish categories (desserts, baking…): after the proof of concept (FR-37.6).
- Batch size per source: after the proof of concept.
- Which further sources come next.

## Legal and ethical note (private use)

Name + ingredients + link back to the source is private, personal use: no procedure, no images, links drive traffic to the source. Note that **Valdemarsro explicitly blocks `GPTBot` in its `robots.txt`**, a clear stance against AI data collection. Our use is different (no training, a personal index), but the crawler must identify itself honestly and must never impersonate a known crawler. **If the app is ever published**, review each source's terms and the EU *sui generis* database right before shipping any batch.
