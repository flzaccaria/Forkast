# Forkast — Dev Prompt: Proof of concept · Multi-source recipe import (FR-37)

*For Claude Code on the repo. Implements the **proof-of-concept step only** of Requirements Addendum v0.9, FR-37. Read the addendum first.*

> **Goal.** Prove, on **3 recipes per site** (Valdemarsro and Arla, 6 in total), that the existing FR-36 pipeline can absorb Danish sources cleanly, and produce the evidence the product owner needs for a go/no-go. **Nothing is imported and no committed asset changes in this phase.**
>
> **Hard constraints.**
> - Do **not** modify `assets/` (no CSV, no `seed_translations.json`), app code under `lib/`, migrations, or sync rules.
> - Do **not** commit or push. Leave the changes in the working tree for review (per `CLAUDE.md` git workflow).
> - The app never contacts external sites; crawling happens **only** in a local developer tool.
> - If anything in this prompt contradicts `CLAUDE.md` or an ADR, **stop and flag it**.
> - Discover existing code and data by reading the repo (the generator under `tool/`, its mapping, the seed assets, `lib/core/`); don't rely on file lists written here.

---

## Step 1 — Make the generator source-agnostic (FR-37.1, FR-37.8)

Today the generator is GialloZafferano-specific (its dump format, its single mapping file).

- Keep the **normalized dump format** the generator already reads (`title, category, ingredients:[[name, qty]], url, difficulty, time, people`) as **the** contract between crawlers and generator, adding a `source` field (defaulting to `giallozafferano` for existing dumps).
- Load the mapping **per source**: one mapping file per source, same schema as the current one (aliases, new ingredients, measure table, piece weights, category map, difficulty map, time thresholds, `qb_fallback`, bare-number threshold). The existing GZ mapping keeps working unchanged.
- **Seed keys**: for every source other than GialloZafferano, `<source>-<slugify(title)>`. GZ keys stay exactly as they are (they are shipped; FR-36 idempotency depends on them). Keep the existing collision checks.
- `recipe_source` comes from the dump's `source`, through the existing canonicalization.
- **Regression gate**: re-running the generator on the existing GZ dumps in report-only mode must give the **same result as before** (same kept/discarded counts). Show that comparison in the report.

## Step 2 — Crawlers for Valdemarsro and Arla (FR-37.2)

A local tool (same place and language as the generator) that writes normalized dumps.

- **Enumerate** recipe URLs from each site's **sitemap** (declared in its `robots.txt`); do not follow links. Report the total number of recipe URLs found per site (scale estimate).
- **Politeness, non-negotiable**: re-read and honor `robots.txt` at start; single connection; fixed delay of **at least 5 seconds** between requests; stop on repeated errors or any 4xx/5xx burst; an **honest user agent** naming a personal, non-commercial tool. Never impersonate a browser or a known crawler (Valdemarsro explicitly blocks `GPTBot`).
- **Cache** fetched pages locally so the PoC never re-downloads; the cache and any raw HTML must be **git-ignored and never committed**.
- **Extraction**: first check whether the page exposes schema.org `Recipe` JSON-LD; use it if present, otherwise parse the HTML ingredient list. Record in the report which method each site needed.
- Keep **only**: title, category, ingredient lines (grouped by section), servings, total time, URL. **No procedure text, no images.**
- **Sections**: drop accompaniment sections (*tilbehør*, FR-37.5) and report what was dropped. Keep the other sections (e.g. *kødsauce*, *mornaysauce*) as part of the recipe.

## Step 3 — Danish mappings (FR-37.3 … FR-37.7, FR-37.10)

Create one mapping per new source (they may share a Danish base if that keeps them simpler; your call, document it).

- **Name matching**: resolve Danish ingredient names first against the catalog's **existing Danish translations** (`seed_translations.json` → `seed_key`), normalized with the project's diacritics/slug rules; then through curated aliases. Adjectives and preparation words (*kogende*, *hakket*, *finthakket*, *friskkværnet*, *revet*…) must not block a match.
- **Units** (conversion into the **catalog entry's unit**, at generation time):
  - `spsk` → same as Italian *cucchiaio* in the existing measure table (grams; 15 ml for ml-counted entries);
  - `tsk` → **q.b.**; if the resolved catalog entry is **not** q.b., use its `qb_fallback` quantity (reuse the existing mechanism; add entries as needed and list them in the report);
  - `dl` → ml/l; `fed` → as *spicchio*; `stk` → pieces;
  - containers with a weight hint (`1 dåse … (ca. 140 g)`) → the hinted weight;
  - fractions (`½`, `1½`, `3½`) parsed correctly;
  - compound lines (`salt og friskkværnet peber`) split into separate ingredients.
- **Course**: dinner main-course categories (*aftensmad*, *hovedret* and the sites' equivalents) → **Unico**. Anything else is **discarded and counted**, not guessed.
- **Difficulty**: empty when the site doesn't provide it. **Time**: existing thresholds. **Servings** → `people`.
- **Dish names**: kept as-is, never translated.
- **New ingredients**: only when nothing in the catalog is the same purchase. For each, propose reparto, unit, q.b., and **it/en/da names**, and list them in the report for review. Do **not** write them to the assets in this phase.

## Step 4 — Run the PoC and write the report

- **Sample**: per site, 3 recipes: **Valdemarsro** — `https://www.valdemarsro.dk/frikadeller/` plus 2 dinner recipes picked from the sitemap; **Arla** — `https://www.arla.dk/opskrifter/lasagne/` plus 2 dinner recipes picked from the sitemap. The two named pages contain known edge cases (compound line, tilbehør section, can with weight hint, fractions).
- Run the generator in **report-only** mode on these 6 dumps.
- **Report** (Markdown, outside `assets/`, not committed) containing:
  1. per recipe: every original ingredient line → outcome (catalog match / Danish-name match / alias / proposed new / **unresolved**), original quantity + unit → converted base-4 quantity, and the final kept/discarded verdict with reasons;
  2. dropped sections and discarded categories;
  3. proposed new catalog ingredients with reparto/unit/q.b./it/en/da;
  4. new `qb_fallback` entries added;
  5. extraction method per site (JSON-LD or HTML) and sitemap size per site;
  6. the GZ regression comparison from Step 1;
  7. a short honest assessment: how much manual alias curation per recipe this took, and what that projects to for a larger batch.

## Tests

- Unit tests for the new parsing/conversion rules: Danish units, fractions, weight hints, compound lines, section dropping, seed-key namespacing (and GZ keys unchanged).
- The existing generator/import/seed-integrity tests must stay green.

## Stop point

**Stop after the report.** Do not ship a batch, do not touch `assets/`, do not update the requirements or `CLAUDE.md` yet: those updates come with the full-batch phase, after the product owner's go/no-go. Summarize for the product owner: the report's path, the headline numbers (kept/discarded per site, resolved lines %, new ingredients proposed), and the decisions you need from them.
