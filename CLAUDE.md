# CLAUDE.md — Weekly Menu & Shopping List App

> Context file for Claude Code. Read at every session. Keep it concise and up to date.
> Complete sources of truth: `docs/Requisiti Funzionali v0.8.md`, `docs/Mappa_Flussi_e_Schermate_v1.3.md`, `docs/ADR_Architettura_v1.2.md`.
> If a request contradicts this file or an ADR, **stop and flag it** instead of deciding on your own.

---

## What the project is

An app (iPhone, Android, Web) for a couple/family: plan the week's **dinner** menu and generate the **shopping list** with quantities proportional to the number of guests.

Scope of this phase: private, family use, **dinners only**, **two devices + web**. Accounts, invites, and formal sharing are deferred, but the architecture must not preclude them.

**Distribution (phase 1)**: installable **PWA only** ("Add to Home Screen"), no App Store / Play Store publishing. No `ios/` native project exists in the repo; `android/` is scaffold only, not a store distribution channel. See FR spec §2.

---

## Guiding constraint (non-negotiable)

The app is used **at the supermarket, offline**. It must be **local-first**: always read/write to the local database (instant) and sync in the background when there is network. Never block the UI waiting for the server.

---

## Tech stack

| Layer | Choice | Notes |
| --- | --- | --- |
| Client | **Flutter** + **drift** (local SQLite) | iOS, Android, Web (Cloudflare Workers). |
| Backend | **Supabase** (Postgres), **EU region** | Relational: needed for catalog integrity. |
| Sync | **PowerSync** | Replicates Postgres ↔ local SQLite; offline upload queue. |
| Auth (phase 1) | Supabase **anonymous sign-in** per device | No account/email for now. |

Mandatory initial setup (ADR-002, ADR-008):
- Create the Supabase project in the **EU region** from day zero.
- Configure the WAL for small projects (e.g. lower `max_wal_size`) to avoid disk bloat on idle instances.

---

## Architectural principles (the ADRs in a nutshell)

1. **Local-first** (ADR-001). SQLite on the device = source of truth for the UI. The backend is a sync hub and durable archive, not an intermediary for every read.
2. **Sync the inputs, derive the outputs** (ADR-004). Do NOT sync what is computable. The generated list is a function of (plan + dishes + catalog).
3. **Conflicts: simple** (ADR-003). Last-write-wins per field + **client-generated UUIDs** on every insert + idempotent flags. **No CRDT.**
4. **Household as the aggregate root** (ADR-005). Every entity carries a `household_id`. It is also the key of the PowerSync sync bucket and the future authorization boundary.
5. **Privacy by design** (ADR-008). Data minimization, no analytics with personal data, data in the EU.

---

## Data model (the backbone)

Every table carries a `household_id`. Every insert uses a **client-generated UUID**.

- `household` — container for all data. Owns settings: `default_guests` (FR-8, default 4), `week_start_day` (FR-20, `DateTime.weekday` convention, 0 = unset → falls back to Monday), `seeded_at` (guard against re-seeding). `auto_regen` removed in v0.7 (migration `00013`): regeneration is always automatic and invisible (FR-21 v0.6).
- `membership` — links a device (tomorrow a user) to a household. Basis for pairing.
- `ingredient` — shared catalog. Owns `unit` (from closed enum, FR-5), `is_qb` flag ("to taste"), `always_in_list` (FR-28, recurring), `default_qty` (optional default quantity for recurring).
- `tag` — `portata` (course, single) group, with color and order. Old `attributo` tags archived in DB (v0.6).
- `dish` + `dish_tag` — reusable dish; one course. Has optional `difficulty`, `time_estimate`, `recipe_url` (TEXT nullable, FR-14/P9, migration `00013`) and `recipe_source` (TEXT nullable, FR-35, migration `00025`) fields. `recipe_source` is the source identifier of an imported recipe (e.g. `giallozafferano`), shown as a badge on the dish detail and filterable in the catalog (not on the catalog row since FR-39); paired with `recipe_url` to jump to the source. `is_favorite` (BOOLEAN DEFAULT false, FR-41, migration `00029`) is the household's star: synced, nullable in the PowerSync/drift schema (the FR-36 import never sets it — null reads as "not a favorite"). Deliberately **not** an enum/FK: the vocabulary lives in `lib/core/recipe_source.dart` and is controlled-but-extensible, so a new site needs neither a migration nor a code change. **One seeded dish per `(household_id, seed_key)`** — a partial `UNIQUE` index (migration `00023`, `WHERE seed_key IS NOT NULL`) mirrors `ingredient`/`tag`'s `UNIQUE(household_id, name)`, so a second device's duplicate seed upload is rejected + reverted like ingredients; user-created dishes (`seed_key` null) are unconstrained. Client-side, `PlanRepository` also converges duplicate `week_plan` rows from cross-device races (oldest wins, losers merged) instead of throwing on `watchSingleOrNull`.
- `dish_ingredient` — ingredient row of the dish, `qty_base4` (ignored for `is_qb`).
- `week_plan` → `plan_day` (with the evening's `guests`) → `plan_day_dish` (with `auto_assigned` flag, FR-26). **`plan_day.day_of_week` follows the client's `DateTime.weekday` convention: 1 = Monday … 7 = Sunday** — the same convention as `week_start_day` and `lib/core/week.dart`. The original schema (`00001`) constrained it with `CHECK (day_of_week BETWEEN 0 AND 6)`, so **every Sunday row was rejected on upload**: a class-23 error, which `isFatalUploadError` correctly treats as permanent and *skips* to keep the queue moving — so the server never got the row and the next sync-down reverted it locally. Symptom: a Sunday dinner (dishes *and* guests) silently disappeared after a few seconds, while Mon–Sat worked. Fixed by migration `00024`; regressions: `supabase/tests/08_plan_day_dow.sql` (SQL) and **SM-13** in the browser smoke set. Never write a weekday as 0..6.
- `shopping_list` — **global per household** (not per-week, v0.7.1); `generated_at`; **fingerprint/hash over all future plan days (date ≥ today)**. One row per household; `list_generated_row`/`list_override`/`list_manual_item`/`list_check`/`list_recurring_exclusion` all attach to this single global list.
- `list_generated_row` — derived snapshot row (ingredient, rescaled qty, unit).
- `list_override` — reversible modification of a generated row, tied to the `ingredient_id`. Global.
- `list_manual_item` — manually added item referencing a catalog `ingredient_id` (via typeahead/lookup, FR-13 v0.7.1); additive/persistent; free text (`ingredient_id` null) only via explicit new-ingredient creation (legacy rows may still be free-text). Global.
- `list_check` — idempotent check for (list, ingredient); persists across regenerations. Global.
- `list_recurring_exclusion` — suppression of a recurring ingredient on the global list (FR-29 v0.7.1). Tied to `(shopping_list_id, ingredient_id)`. **Persists across regenerations**; cleared only by "Reset spesa" (FR-31).
- `list_event` — **append-only audit log** of the shopping list (FR-34 v0.7.1; household-synced via the PowerSync bucket): `created_at` (timestamp), `action` (`added`/`removed`; the column CHECK also allows `checked`/`unchecked` for forward-compat but the app never emits them), `ingredient_id` (nullable, `ON DELETE SET NULL`), name/qty/unit **snapshot** (stays readable after the ingredient is deleted), optional `device`. Only **user** add/remove actions are logged (see Invariants); retention-capped client-side.

---

## Invariants and rules to respect in the code

- **Quantities in base 4** (FR-2). Dishes define quantities for 4 people.
- **Rescaling** (FR-11): `qty_finale = qty_base4 × (commensali ÷ 4)`, excluding `is_qb`.
- **Aggregation** (FR-12): sum per catalog item; consistent because an item has a single unit.
- **A SINGLE rounding rule**, in a **shared and tested module** (§5 ADR). E.g. whole-piece products → round up. It must be deterministic. `rounding_kind` is nullable (migration `00012`); `roundForUnit` coalesces NULL to `'weight'`.
- **Unit locked** (FR-16): not editable once the ingredient is used in ≥1 dish. Enforced **in the UI** (the forbidden action isn't even shown) + reconciliation in sync.
- **Protected deletion** (FR-17): an ingredient in use cannot be deleted; show where it is used.
- **Merging duplicates** (FR-18): only when units match.
- **Global shopping list** (FR-10 v0.7.1): a **single list per household** aggregating **all future planned dinners** (plan days with **date ≥ today**); past dinners are excluded. The horizon boundary is `date ≥ today` (a dinner leaves the list the day after it was cooked) — computed from the plan's ISO year/week + weekday (`isPlanDayInHorizon` in `lib/core/week.dart`), evaluated in Dart (not SQL). Regeneration spans all future plan days **and also refreshes as the horizon (today) advances** (checked on open + a local-midnight timer in `list_screen.dart`).
- **Two-layer list** (FR-21): on the single global list — generated (recreatable snapshot) + manual/override/checks (persistent, **global**). Override reversible via "restore".
- **Regeneration automatic and invisible** (FR-21 v0.6/v0.7.1): when the plan (or the horizon) diverges from the saved fingerprint, the generated layer regenerates silently. No banner, no user action, no setting. Global manual layer (checks, overrides, manual items, recurring exclusions) persists — **with one exception, below.**
- **A check describes a need, not an ingredient** (FR-21, rivisto 08/08/2026). `staleManualIngredientIds` (`lib/core/list_generation.dart`, pure + tested) is consulted inside `generate()`: an ingredient whose need **grew**, that **(re)appeared** in the list, or that **left** it gets its `list_check` and its *removal* override dropped. Everything else still persists across regenerations, as FR-21 says. Why it had to change: since v0.7.1 the generated layer is a **global rolling list** whose rows come and go with the horizon (`date ≥ today`), while `list_check`/`list_override` are permanent keys on `(list, ingredient)` — a shape inherited from the per-week list, where a check could not outlive its own week. It now outlives everything, and the symptom is mute: plan the same dish again, the quantity doubles correctly, but the row stays checked and the **default** hide-checked funnel makes it vanish with no signal ("ho aggiunto la pizza a settimana prossima e gli ingredienti non sono comparsi"). ⚠️ **Quantity overrides deliberately survive** — a typed-in quantity is a user's decision, not an observation about the shopping trip, and the row stays visible with the "modificato" label. Only the *removal* override is cleared. Cross-device is best-effort (ADR §6): each device compares its own local snapshot, so a sync window can clear a check early — erring toward visibility is the right direction here. Regression: `list_stale_checks_test` (A…E, the reported scenario end-to-end), `list_generation_test` group "staleManualIngredientIds"; BT-280. **Corollary (FR-43)**: code that plans a dish *and* sets checks must regenerate in between, or the regeneration wipes the checks it just wrote — use `ListRepository.planDishCheckingOwned`, which owns that order (group F).
- **Manual adds from the catalog** (FR-13 v0.7.1): manual items reference a catalog `ingredient_id` (typeahead/lookup, reusing the dish-editor autocomplete primitive `lib/ui/widgets/ingredient_picker.dart`); a catalog-referenced item is folded into the generated aggregation (`guests: 4`, identity scaling) so it is **grouped by reparto together with the generated rows** (never a separate "manual" sublist), inherits reparto/unit (FR-22) and **sums** with any plan/recurring row of the same ingredient into a single row (FR-12) instead of duplicating. Only legacy free-text items (`ingredient_id` null) render in the separate manual section. `lib/core/list_generation.dart` is unchanged — manual/recurring items are just extra `ListLineInput`s.
- **Hide-checked is a view filter** (FR-32/33 v0.7.1): checked items are hidden **by default** so the list shortens as you shop; a **funnel** toggles show/hide. It is a per-device preference (`shared_preferences`, key in `lib/core/list_view.dart`), remembered across sessions and **not synced**. It does **not** delete or alter `list_check` (with "show", checked rows reappear struck-through and can be un-checked). Grouping runs on the filtered set (`applyCheckedFilter`), so a fully-checked department loses its header too.
- **List audit log** (FR-34 v0.7.1): `list_event` is **append-only** and household-synced; entries carry a name/qty **snapshot** and are **retention-capped** (`ListRepository.kListEventRetentionDays` = 30 days, `kListEventMaxCount` = 200 events/list, pruned on each new event). **Scope**: only user add/remove actions are logged — manual add (`addManualItem`), manual remove (`removeManualItem`), generated-row removal (`removeGeneratedRow`), and restore of a previously-removed generated row (`restoreGeneratedRow` → `added`, an undo is a new event). **Not logged**: automatic regeneration churn (`generate`), quantity edits, and check/uncheck. Logging hooks live in `ListRepository`; an eye icon in the list tab opens `list_history_screen.dart`.

- **CSV recipe import** (FR-36): a **repeatable, idempotent, source-agnostic** bulk import into an **already-seeded** household, keyed by `(household_id, seed_key)` — **NOT** gated by `seeded_at`. It never fetches external sites (reads bundled CSV only), rescales the source servings to base 4 through the centralized rounding rule, and creates missing catalog ingredients. A **deterministic id** derived from `(household_id, seed_key)` prevents duplicates across re-runs and devices. `seedCatalogIfNeeded`/`seedDishesIfNeeded` (run-once via `seeded_at`) and this import (repeatable via `seed_key`) are **two distinct paths** — see the dedicated section below.

- **"Cosa posso fare?" is ephemeral and computed in memory** (FR-38). The ingredient selection is UI state only: no table, no migration, no sync rule. Leaving the mode or switching tab clears it. **Never persist it** — a saved "what I have at home" is a pantry, and pantry management is out of scope. The coverage index is **one** query, read when the mode opens. A selection change re-ranks in memory and never queries. q.b. ingredients never enter the comparison. See the dedicated section below.

> Offline-first note: cross-device invariants are **best-effort** (UI + reconciliation), not global transactions. This is an accepted limitation (§6 ADR). Do not promise transactional guarantees across devices.

---

## Repository layer

All data access goes through `lib/data/repositories/`: `HouseholdRepository`, `IngredientRepository`, `DishRepository`, `TagRepository`, `PlanRepository`, `ListRepository`. Each repo takes `(AppDatabase, householdId)` and filters every query by household (ADR-005). Repositories own business rules (FR-16 unit lock, FR-17 protected delete, FR-18 merge). Never bypass them with raw drift queries in UI code.

---

## Household settings (FR-8/20)

`HouseholdRepository` (`lib/data/repositories/household_repository.dart`) manages two household-level settings:

- **Default guests** (FR-8): `setDefaultGuests(int)` — applied when a new `plan_day` is created. Range 1–99.
- **Week start day** (FR-20, reworked 04/08/2026): `setWeekStartDay(int)` — `DateTime.weekday` convention (1=Monday…7=Sunday). Schema default 0 falls back to Monday. The plan grid shows a **shifted window**, not a reordered ISO week: 7 consecutive calendar dates starting on the chosen day (Sunday start around Tue Aug 4 → Sun Aug **2** … Sat Aug **8**), computed by `planWindow()` in `lib/core/week.dart`. Dates always ascend. **The data unit stays the ISO week**: with start ≠ Monday the window straddles two ISO weeks and every `PlanWindowDay` carries its own `(year, week, dayOfWeek)` — never assume the window is one `week_plan`. The previous behavior (reordering the ISO week's 7 days, FR-20 v1) was a display bug: it showed the *closing* Sunday first, so day numbers came out of sequence ("Sun 9" above "Mon 3"). The header names the ISO week of the window's Monday (a window always contains exactly one) and shows the window's date range. Sorprendimi/Annulla/"Copia settimana precedente" operate on the **visible window** via `PlanRepository`'s window primitives (`watchWindowOverview`, `surpriseMeWindow`, `undoSurpriseMeWindow`, `copyWindow`, `hasPlannedDishesWindow`, `watchHasAutoAssignedWindow`); the per-ISO-week APIs (`copyWeek`, `surpriseMe`, …) delegate to the Mon→Sun window of that week. Regression: `week_test` group "planWindow", `plan_repository_test` group "finestra spostata"; BT-274.

**Auto-regen removed** (v0.7): the `auto_regen` field and `setAutoRegen()` were removed (migration `00013`). Regeneration of the generated shopping list layer is always automatic and invisible when the plan hash diverges (FR-21 v0.6). There is no user-facing setting — `_autoRegenIfNeeded()` in `list_screen.dart` fires unconditionally.

UI: Settings screen (`lib/ui/settings/settings_screen.dart`) → Planning section → Default guests dialog (+/− buttons), Week start day radio dialog. Language picker at the bottom.

### Settings → Manutenzione

Two recovery actions, both born from a real debugging session where the app looked broken and there was nothing to act on:

- **"Aggiorna l'app"** (`lib/core/app_update.dart`, conditional import, **web only** — hidden on native, where no service worker can serve a stale bundle). Unregisters every service worker, empties CacheStorage, then reloads. Both steps are needed and in that order: unregistering stops the worker controlling future requests but leaves the already-stored responses, so a plain reload could still pick the old `main.dart.js` out of CacheStorage; clearing the caches without unregistering is equally useless, because the worker rebuilds them. It is the programmatic form of DevTools' "Unregister + Clear site data" — **the only procedure that fixes "the server has the new build, the browser runs the old one"**, which on a phone-installed PWA was otherwise unexplainable to a user.
- **"Rilancia import ricette"** — re-runs `importRecipesFromCsv` on demand and reports the outcome in a SnackBar. Safe by construction (FR-36 is idempotent per `seed_key`: at worst it does nothing). Covers the cases where the startup run legitimately could not work: a freshly paired device whose catalog had not synced yet at launch (the import bails and defers to "next launch"), or a new batch you want now without a cold restart.

⚠️ **Neither can rescue the build that is already running** — a button shipped in build N+1 does not exist in build N. They are for the *next* time. When the running bundle is stale, the only way in is still the manual DevTools route (or reinstalling the PWA).

### Self-healing (added 04/08/2026, after a full day lost to both failure modes)

- **Silent auto-update at cold start** (`maybeAutoUpdate` in `app_update_*.dart`, web only): compares the compiled `AppConfig.buildId` (`--dart-define=APP_BUILD_ID=<github.sha>` in deploy.yml) with `/build_id.txt` published by the same deploy (fetch `no-store`); on mismatch runs `forceAppUpdate()` unattended. Decision logic is pure (`lib/core/auto_update_decision.dart`, tested): rejects non-sha responses (an HTML error page must never trigger an update) and has a sessionStorage **anti-loop** (a target already attempted is not retried — without it, an inconsistent edge cache would reload forever). Offline → no-op, the app starts locally as always. Product decision: silent, no banner. BT-255.
- **Visible build versioning** (04/08/2026): deploy.yml also injects `APP_BUILD_NUMBER` (= `git rev-list --count HEAD`, needs `fetch-depth: 0` on checkout — the default depth of 1 would count 1) and `APP_BUILD_DATE`; `AppConfig.buildLabel` renders "#158 · 5b4b243 · 2026-08-04 16:42 UTC" ("dev" locally). Settings → Manutenzione shows it as the FIRST row; tapping it runs `checkForUpdate()` — same comparison as the auto-update but it **ignores the anti-loop marker** (an explicit tap always retries) and reports the outcome (up-to-date / updating / unavailable). "Aggiorna l'app" (blunt SW+cache wipe) stays as the LAST row: with shas equal it does nothing useful except in pathological mixed-cache states, which is exactly why it survives. BT-257.
- **`SyncWatchdog`** (`lib/data/sync_watchdog.dart`): after a PowerSync instance redeploy the open streams die (`Failed to fetch` on `/sync/stream`) and the SDK's growing backoff can leave a client "connected" but applying no checkpoints for tens of minutes — the only cure was a manual reload. The watchdog checks every 60 s + on app resume, and runs `disconnect()`+`connect()` when `shouldResetSync` says so (pure, tested in `sync_health_test`): error present (or disconnected) AND no checkpoint applied for >2 min, debounced 2 min, never during a healthy first sync or a slow handshake. Reconnecting also re-reads credentials (helps the >1h-background JWT expiry). BT-256.

---

## Dish deletion flow

`lib/ui/dishes/confirm_delete_dish.dart` — `confirmAndDeleteDish()` checks `DishRepository.plannedDinnerCount()` before confirming. If the dish is used in ≥1 planned dinner, shows the count in the dialog ("Usato in N cene"). On confirm, `DishRepository.delete()` cascades: removes `dish_ingredient`, `dish_tag`, `plan_day_dish` rows in a single transaction. The shopping list regenerates from the plan (ADR-004).

---

## Dish & portata seeding — importer

`lib/data/seed_dishes.dart` → `seedDishesIfNeeded(db, householdId, {dishesCsvOverride, mappingCsvOverride})` seeds the dish catalog + `dish_ingredient` rows from `assets/seed_piatti_template.csv` (`nome,portata,difficolta,tempo,ricetta_url`) and `assets/seed_piatti_ingredienti_template.csv` (`piatto,ingrediente,quantita`). Wired in `main.dart` **after** `seedCatalogIfNeeded` in an awaited chain, because dishes resolve ingredients **by name** against the local catalog.

- **Idempotency is per-dish**, keyed by `dish.seed_key = dishSeedKey(name)` (slug, e.g. `Pasta al ragu'` → `pasta-al-ragu`, mirroring the ingredient seed_key/L2 convention). A dish already present — seeded here on a prior launch or arrived via sync-down — is skipped, so it is safe to run on every startup.
- **Guard**: returns early if the local ingredient catalog is empty (e.g. a paired device before the first sync-down) — nothing to resolve against; retries next launch.
- **Portata tags**: find-or-created by name (unique per household), ordered by `_portataOrder` (`Antipasto, Primo, Secondo, Contorno, Unico, Dolce`). **This is the only place portate get seeded** — there is no other default vocabulary.
- **Ingredient resolution**: exact name match with an accent/case-insensitive fallback (`_norm`). Unresolved rows are `debugPrint`-logged and skipped — never fatal.
- **q.b. rows**: empty `quantita` → `qty_base4 = null` (ignored for `is_qb`, FR-2).
- ⚠️ **The quantity column carries NO unit, and nothing used to check it against the ingredient's.** The importer resolves the ingredient by name and stores the number as-is, so a row written in grams for an ingredient the catalog counts in `pz` sails through: `Barbeque,Peperoni,250` shipped for months and the shopping list read **"250 pz di peperoni"** (reported 08/08/2026; same slip on `Zucchine`, `Melanzane`, `Lasagne`, and the mirror case `Carote,2` meaning *two carrots* on a gram ingredient). Both files were audited and fixed; conversions use the piece weights already curated in `tool/gz_mapping.json` (`Peperoni` 200 g, `Melanzane` 300 g, `Carote` 80 g…), never invented. Tripwire: `seed_integrity_test` group "quantità coerenti con l'unità", over **both** the seed mapping and the FR-36 batch — a `pz` ingredient may not exceed **50** (legit maxima on the committed assets: 8 and 40). ⚠️ **Only the `pz` direction is guarded, on purpose**: in the other direction no threshold separates the error from the truth (2 g of grated ginger is a real quantity), so those are found by eye. Verified to fail on the pre-fix data before shipping.
- **Cross-device**: best-effort (ADR §6); no global transaction guards a concurrent seed on a freshly paired device, but the pairing flow normally delivers dishes via sync-down before this would run.
- **Tests**: `seed_dishes_test` (logic, idempotency, portata reuse, a real-asset end-to-end proving **0 unresolved** mapping rows); the CSV data itself is guarded by `seed_integrity_test`.

---

## CSV recipe import (FR-36) — a second, repeatable seeding path

`lib/data/import_recipes.dart` → `importRecipesFromCsv(db, householdId, {overrides})` bulk-imports curated recipes from `assets/import_ricette.csv` (`seed_key,nome,portata,difficolta,tempo,recipe_url,recipe_source,dosi_per`) + `assets/import_ricette_ingredienti.csv` (`ricetta_seed_key,ingrediente,quantita_origine`; empty = q.b.) into an **already-seeded** household.

**Two distinct paths — don't conflate them.** `seedCatalogIfNeeded` / `seedDishesIfNeeded` are **run-once per household** (gated by `household.seeded_at`). This import is **repeatable and idempotent per row** (keyed by `seed_key`) and is **NOT** gated by `seeded_at`: shipping a new batch of recipes is just shipping new CSV rows.

- **Trigger (decided)**: bundled CSV + idempotent import **at startup**, not a manual/dev action. Wired in `main.dart` as the last link of the awaited seed chain (`seedCatalogIfNeeded` → backfills → `seedDishesIfNeeded` → `importRecipesSafely`), because recipes resolve ingredients **by name** against the local catalog. `importRecipesSafely` swallows+logs a bad batch so a broken release can never blank the launch screen.
- **Idempotency / concurrency**: **deterministic ids** — `deterministicId(kind:, householdId:, key:)` in `lib/core/deterministic_id.dart` (UUID v5 over a frozen namespace) for dishes, newly created ingredients, portata tags and `dish_ingredient` rows. A re-run recomputes the same id and finds the row present; two devices importing the same batch offline insert the **same** id, so the loser's upload collides on the PK (class 23 → `isFatalUploadError` skips it) and the sync-down leaves exactly one row. **Never switch these to `Uuid().v4()`** — that reintroduces the cross-device duplicate this replaces. The namespace constant is frozen: changing it re-imports everything as new content.
- **Existing recipes are SKIPPED, not overwritten.** FR-36(b) wants convergence on one row, FR-36(e) wants imported dishes ordinary and **editable** — refreshing fields on every launch would silently undo a rename. So correcting a shipped recipe means shipping it under a **new `seed_key`**, not editing the old CSV row.
- **Every launch after the first is a no-op, and must stay cheap** (29/09/2026). `importRecipesFromCsv` first compares the recipe CSV's seed keys (~4k lines) with `existingDishSeedKeys` (the `seed_key` column alone) and returns if nothing is missing, **before** loading the ~42k-line ingredient CSV or building the plan. Without that short-circuit it built the full plan (name resolution + ~50k SHA-1 ids) and read every dish row to find nothing to do: ~350 ms natively, **~520 ms of main thread on the web at every launch**. `seedDishesIfNeeded` has the same early exit, before its write transaction. The full validation still runs whenever anything is missing, and on every batch in CI (`seed_integrity_test`). BT-303.
- **Base-4 rescale**: the CSV carries `dosi_per`; `scaleToBase4()` (`lib/core/scaling.dart`, pure + tested) does `qty × (4 / dosi_per)` then the **same** centralized `roundForUnit`. Quantities are stored in base 4 like every dish (FR-2); guest scaling stays at planning time (FR-11). q.b. rows carry no quantity.
- **Missing catalog ingredients** are created from `assets/seed_ingredienti.csv` (reparto/unit/qb/seed_key taken from there, never guessed), idempotently by `seed_key`.
- **Fail loudly, never guess** (`RecipeImportException`): unit outside the enum, missing reparto, `dosi_per ≤ 0`, difficoltà/tempo outside their enums, non-http(s) `recipe_url`, unresolvable ingredient, a quantity on a q.b. entry, duplicate or non-slug `seed_key`, a recipe with no ingredient rows. **All** problems are collected and validation runs **before** the transaction, so a bad batch writes nothing.
- **Structure**: `buildRecipeImportPlan(...)` is pure (no drift types, no I/O — it takes `CatalogIngredient` records) and holds all validation + resolution + rescaling; `_applyPlan` only writes. That's why the plan is reusable as the asset validator.
- **Bulk insert uses `db.batch()`** — mandatory at the shipped scale, not an optimization: ~2.8k dishes and ~27.6k `dish_ingredient` rows inserted one-by-one is that many round-trips to the SQLite worker, and on web the launch would be busy for minutes. It is safe here (unlike `DishRepository.update`, whose `batch()` lost inserts because it followed a `DELETE` **on the same table in the same transaction**): this path only inserts. Portata tags are find-or-created *before* the batch, since that step reads and writes.
  - **Tried and measured, no gain — don't redo it as an optimization** (29/09/2026): `drift_sqlite_async` sends the worker one request per run of consecutive rows sharing the same SQL, so writing each block **table by table** instead of recipe by recipe cuts the requests from ~12.000 to ~60. A/B on a fresh profile (same machine, same batch): **283 s** recipe by recipe, **296 s** table by table. The worker requests are not the bottleneck; the change was reverted.
- **Status**: shipped batch = **3.961 recipes** — **2.810 from GialloZafferano** (uncapped, ~27.600 ingredient rows) + **1.151 Danish dinners** from FR-37 (**530 Valdemarsro + 621 Arla**, 14.674 ingredient rows, 29/09/2026) — **42.293 ingredient rows** in all. The catalog grew 235 → 333 (GZ) → **414** (+81 for the Danish batch); every added ingredient carries it/en/da; **dish names are not translated** (see the shared-seed_key note under Localization). Generated by `tool/recipe_import.dart` (formerly `tool/gz_import.dart`) — see below. First launch on a fresh device: **~30 s of import, ~1,5 min including the upload** (measured 29/09/2026 — see "Measured cost on web" below); an already-populated device imports only the 1.151 new ones.
- ⚠️ **A cap was tried and then removed — don't re-add it as a fix.** For a few days the batch shipped capped at `--max-per-portata 300` (1.537 recipes), because with the full batch the app looked sluggish and the browser smoke suite went from ~1 min to 7,5 min with cases timing out. That diagnosis was **wrong**: the symptoms were four real defects that the volume merely made visible — `PlanRepository` reading `household` with `getSingle()` before sync-down delivered it, and three screens creating their `Stream` inside `build()` (dish picker, day screen, list screen). With those fixed the **full** batch runs the suite **16/16 in ~3,4 min**. What genuinely costs at this scale is only the **first launch**: ~134 s of import plus the upload queue draining behind it (measured: a newly created dish takes ~15 s to surface in the catalog while that queue runs). If the suite goes red again here, look for a bug before reaching for the cap. (Since 10/10/2026 the browser suite runs on a **sample** of the batch by default, to save PowerSync quota — that is test data, not a cap on what ships, and the full volume is one flag away: see "Automated smoke set".)

---

## `tool/recipe_import.dart` — generatore del batch (multi-sorgente, FR-37)

```bash
dart run tool/recipe_import.dart --source <dir-json> [--source <dir-json>]... \
  [--report-only] [--apply] [--max-per-portata N] [--report-md <file>]
dart run tool/gz_import.dart --source <dir-json> ...   # nome storico: stesso generatore, stessi default
```

Converts directories of normalized recipe dumps (`{source, title, category, ingredients:[[nome,qty(,sezione)]], url, difficulty, time, people}` — `source` absent = `giallozafferano`, `category` a string or a list) into `assets/import_ricette*.csv`, extending `assets/seed_ingredienti.csv` + `assets/seed_translations.json` with the ingredients the batch needs. **Re-runnable**: a second batch is a re-run, not manual work. Logic in `tool/recipe_import/` (`generator`, `resolver`, `quantity`, `mapping`, `catalog`, `danish`, `report`, `report_md`).

- **Written in Dart on purpose**: it imports `Unit`, `reparti`, `Difficulty`/`TimeEstimate`, `slugify` and `recipeSourceKey` from `lib/core/`, so the generator cannot emit a batch the app's own importer would then reject. (It can NOT import `lib/core/scaling.dart` — that pulls Flutter, and the tool runs under `dart run`; the report's base-4 preview is a copy pinned to `roundForUnit` by `test/tool/rounding_preview_test.dart`.)
- **One mapping per source** (FR-37.1), `tool/mappings/<source>.json`; the historic exception is GialloZafferano, still at `tool/gz_mapping.json`, **unchanged**. Same schema for all (aliases, new_ingredients, measures, piece_weights, categories, difficulties, time_thresholds, bare_number_grams_threshold, qb_fallback) plus optional fields the GZ mapping doesn't have: `language` (`da` → Danish quantity grammar + names matched against the catalog's **Danish** names in `seed_translations.json`), `extends` (Valdemarsro and Arla share `da_base.json`), `inherit` (reuses GZ's `piece_weights`/`qb_fallback` — catalog facts, not source facts), `descriptor_words`/`descriptor_guards`, `skip_names`, `require_density`/`densities`, an `ml` value on a measure.
- **Each source resolves against the committed catalog + ITS OWN proposed entries**, so a Danish proposal can never change how a GZ recipe resolves.
- **Seed keys** (FR-37.8): `<source>-<slug(title)>` for every new source; **GZ keys are the bare slug, unchanged** (they are shipped — FR-36 idempotency; `test/tool/recipe_import_test` recomputes every shipped one). A key already shipped by *another* source is refused, not silently skipped by the importer.
- ⚠️ **`--apply` rewrites only the sources in the run** and copies every other source's shipped rows byte for byte (`PreservedRows`). This is load-bearing: **the GZ JSON dumps no longer exist** (`C:\Users\flzac\Projects\GialloZafferano\Recipes` is gone), so the 2.810 GZ rows can't be regenerated — a Danish-only run that rewrote the whole CSV would have dropped them from every new device. Never "simplify" the writers back to "write what this run kept".
- **Curated data lives in the mappings**, not in the code. GZ: ~430 **aliases** (GZ name → existing catalog entry — `Latte intero`→`Latte`, `Spaghetti`→`Pasta spaghetti`, `Tuorli`→`Uova`), ~98 **new ingredients** (with reparto/unit/qb/`seed_key`/en/da), the **measure table** (`cucchiaio` 12 g, `spicchio` 5 g, `pizzico`→q.b. …), **piece weights** (both directions: a `pz` ingredient given in grams and a metric one counted by piece), category/difficulty maps and the time thresholds (≤30 / ≤60 min). Danish: see the next section.
- **Aliases beat new ingredients.** The first GZ pass added ingredients for everything unmapped and reached ~1.050 recipes; curating aliases instead reached **2.813 with fewer new entries** — most "missing" names are the same purchase under another label. Same rule for the Danish sources: a new entry only for a distinct purchase that recurs.
- **Discard, never guess.** A recipe is kept only if *every* ingredient resolves and *every* quantity converts. A half-imported recipe is worse than an absent one: the shopping list would be silently incomplete. The console report ranks every drop reason; `--report-md` adds, for small samples, a line-by-line trace per recipe and, for large runs, a **curation queue** (every unresolved name ranked by recipes blocked, and how many it would unlock *alone*) — the document to read when deciding what to add to a mapping.
- **Two rules that are approximations, and are declared as such** (both in the mapping, both reviewable):
  - `bare_number_grams_threshold` (50): GZ sometimes loses the unit (`"Pesce spada": "500"` = 500 g, `"Gamberi": "12"` = 12 prawns). Above the threshold the metric reading always wins, *even when a piece weight exists* — without that precedence `"Patate": "800"` would become 800 potatoes.
  - `qb_fallback`: sources mark "q.b." per **use** (icing sugar to dust, butter to grease, flour to dredge), the app marks it per **ingredient** (FR-6 `is_qb`). Emitting an empty quantity for a weighed ingredient is *not* an option — `aggregateList` sums a null `qtyBase4` as `?? 0`, so the list would read "Farina 00: 0 g". Without the fallback ~760 GZ recipes would be dropped.
- `--max-per-portata N` caps the batch **per portata**, not globally: an alphabetical cut would empty the smaller courses.
- **Regression gate of the FR-37 refactor**: the generator at commit `6c90f05` and the refactored one produce a **byte-identical** report and four asset files on 2.838 synthetic GZ dumps (2.810 rebuilt from the shipped CSVs + 28 edge cases covering every discard reason and parser branch). The real GZ dumps were not available to repeat it on.
- **Chunked insert is load-bearing.** The dishes go in at `_dishChunkSize` (200) per transaction, not all at once. A single ~33k-row transaction holds the SQLite worker for its whole duration and on web **every read queues behind it** — during the import the catalog search stopped filtering and screens showed stale data, with no error: the app just looked broken. Chunking is safe *by construction*, not by luck: the import is idempotent per `seed_key` with deterministic ids, so a half-finished import resumes next launch.
- **Measured cost on web (release build, local, 2026-07-31)**: the 2.810-recipe GZ batch takes **~134 s** to import — `importRecipes: RecipeImportResult(created: 2810, …) in 133706 ms`, i.e. ~48 ms per recipe. **Re-measured 2026-09-29 with the full 3.961-recipe batch** (`--profile` build, local, headless Chromium, fresh profile, production Supabase/PowerSync): **283–296 s**, growing faster than the batch — and **almost none of it was the import**. A Chrome trace showed the main thread idle and the SQLite worker saturated, and a per-query count put 93% of the worker time in one query that re-ran after every block: the ingredient usage count's LEFT JOIN (see "A PowerSync index is on an EXPRESSION" under Audit). With that fixed: **import 29,6 s** (~7,5 ms per recipe), **upload drained 87 s after launch** (~50.800 rows in ~310 requests; it starts ~5 s in and runs alongside the import). The ~20 blocks of inserts themselves cost ~1 s each. **When the first launch gets slow again, profile before guessing**: `startTracing` on the worker thread + a drift `QueryInterceptor` counting time per SQL answered in two runs what reasoning about round-trips got wrong.
- ⚠️ **`debugPrint` does NOT reach the browser console in a release web build** (verified: the line above appears in a `--profile` build, not in `--release`). Don't hand out "look for X in the console" as a production diagnostic — build `--profile` first, or add a UI surface.
- **Tests**: `import_recipes_test` (the addendum's four acceptance cases, the failure contract, `splitCsvLine`, **plus a real-asset end-to-end** that imports the whole shipped batch into a database — the only place the deterministic ids are exercised at scale, where a collision surfaces as a primary-key failure rather than a validation problem); `seed_integrity_test` runs the real validator over the committed CSVs with an **empty** local catalog, so every referenced ingredient must resolve from `seed_ingredienti.csv` alone, and checks that no recipe `seed_key` collides with a seeded dish; `test/tool/` covers the generator, the Danish grammar, the crawler and the committed mappings (`mapping_integrity_test`). BT-235…240 and BT-297… in the browser suite.

### Danish sources (FR-37) — rules and decisions

The curated Danish vocabulary is `tool/mappings/da_base.json`; `valdemarsro.json` / `arla.json` extend it with site-only words (`pastaost`, `mælkesauce`). Decided with the PO after the PoC (28/09/2026) — `docs/PoC Report - FR-37 multi-source recipe import.md` has the evidence:

- **Course**: only dinner main-course categories (`Aftensmad`, `Hovedret(ter)`, `Middag`) → `Unico`; everything else is discarded **and counted** (FR-37.6). About half of each site is out of scope by this rule.
- **Accompaniments** ("Tilbehør", "Til servering", "Server med"…) are dropped at crawl time (FR-37.5). Sections with **their own name** (Arla's "Grov selleri-kartoffelmos" under a stroganoff) are **kept** — PO decision.
- **Water is skipped, not bought** (`skip_names`: `vand` and its prepared forms, also before a preposition — "vand til at fylde bradepanden"); so are kitchen tools listed as ingredients (toothpicks, string, baking paper). A skipped line is not a failure and the recipe stays. GZ is **not** changed: its shipped rows keep `Acqua naturale`.
- **Cumin is its own entry (`Cumino`)**, not `Curry` as in `gz_mapping.json`; **`Bacontern` is `Pancetta a cubetti`**, not `Pancetta`. The GZ aliases are **deliberately left as they are** (PO: "don't fix GZ").
- **Names**: alias → the catalog's Danish name → the same after dropping **leading** adjectives one at a time, then all of them (`dampede grønne bønner` must find `Grønne bønner`, not `bønner`) → regular singular/plural (`citron` → `Citroner`) → a "part" suffix (`basilikum|blade`, `grønkål|s|blade`) → the head before a preposition (`champignoner i halve og kvarte`) → compound `og` (**every** part must resolve — `salt og cayennepeber` is never shortened to `salt`) → first alternative of `eller` → trailing words.
- **Guards**: `hakket`/`hakkede` before a Macelleria/Pescheria entry is **mince**, a different product — refused, needs an alias (`hakket svinekød` → `Carne macinata mista`, the GZ precedent). `røget` is guarded the same way. `rød/grøn/gul peber` are explicit aliases to `Peperoni`: stripping the colour would make a bell pepper black pepper. Non-food catalog names never match (`pærer` = pears **and** light bulbs, `svampe` = mushrooms **and** sponges).
- **Units**: `spsk` 12 g / **15 ml** on a volume entry; `tsk` = q.b. (→ `qb_fallback` on a weighed entry, otherwise discard); `fed` = *spicchio*; `stk` = explicit pieces; `dåse` 400 g unless a weight is given; a **weight hint** (`1 dåse (ca. 140 g)`, `à 400 g` per unit) beats a container and a volume, but not an explicit weight; a measure written in the name (`2` · `Små hakkede fed hvidløg`) moves to the quantity.
- ⚠️ **Volume → weight only with a declared density** (`require_density`, Danish mappings only): Danish recipes measure flour, rice, oats, sugar in **dl**, and "1 dl = 100 g" is 2.5× the truth for oats — the "250 pz di peperoni" family of silent errors. The GZ path keeps its historic 1 g ≈ 1 ml.

## `tool/recipe_crawl.dart` — export una tantum dai siti (FR-37.2)

```bash
dart run tool/recipe_crawl.dart --site <valdemarsro|arla> --sitemap          # elenco URL dalle sitemap
dart run tool/recipe_crawl.dart --site <sito> --sample 50 [--seed 42] [--out <dir>]
dart run tool/recipe_crawl.dart --site <sito> --all                         # tutto, riprendibile
dart run tool/recipe_crawl.dart --site <sito> --reextract                   # dump rifatti dalla cache, 0 richieste
```

A **local developer tool** — the app never contacts the sites (FR-36 unchanged). Politeness is in `tool/recipe_import/polite_fetch.dart` and non-negotiable: `robots.txt` re-read every run; recipe URLs **only** from the sitemaps it declares (no link following); **one connection, ≥ 5 s between requests, also across runs** (last request time persisted per site); stop at the first 403/429/503 or at 3 errors in 10 requests (a lone 500 is a broken page — skipped and counted, not a reason to stop: Valdemarsro, 29/09/2026); an **honest user agent** (`ForkastRecipeExport/0.1 (personal, non-commercial …)`) that never names a browser or a known crawler — Valdemarsro blocks `GPTBot` by name. Only title, category, ingredient lines (by section), servings, total time and URL are kept: **no procedure, no images** (tested).

- **Everything fetched lives in `tool/.cache/`, which is git-ignored**: pages, sitemaps, dumps, the list of non-recipe pages. A stopped crawl resumes where it was (same command). ⚠️ **After changing the extractor, run `--reextract`**: it rebuilds every dump from the cached pages with zero requests — a crawl in progress keeps the extractor it started with.
- ⚠️ **Servings only in persons or portions** (`parseServings`): "4 personer", "4 pers.", "6 portioner". A yield of "1 tærte", "12 stk", "2 glas" — or a bare number, which Arla uses for pieces — is **not** a serving count: read as "per 1" it made the base-4 rescale ×4 every quantity (a vegetable tart with 20 eggs, found by the plausibility scan). Such recipes get `people: 0` and are discarded, like the GZ dumps without servings. The page's visible label wins over metadata (it carries the unit).
- **Valdemarsro**: no JSON-LD `Recipe` — schema.org **microdata** in the HTML; sections are `<li class="ingredient-header">`. Its microdata `totalTime` holds the **working** time (Frikadeller: 10 min vs 45): the visible "Tid i alt" wins. About half of its sitemap URLs are blog posts, recognized by the missing ingredient list.
- **Arla**: JSON-LD `Recipe` for metadata, but the script tag says `application/ld&#x2B;json` (a literal `ld+json` match misses it), and its `recipeIngredient` is **flat** — using it would have put the tilbehør "500 g tomatsalat" inside the lasagne. Sections come from the HTML `RecipeIngredientList` data-model, which also separates amount and name.

---

## Diacritics-insensitive search

`lib/core/diacritics.dart` — `removeDiacritics(String)` strips accents for case- and accent-insensitive matching. Covers Latin-1/Latin Extended-A (Italian, Danish, English). Danish `æ/ø/å` mapped to `ae/oe/aa`. Used in ingredient search filters.

It also owns **`slugify(String)`** — the single implementation of the project's kebab-case slug convention (accents stripped, lowercased, non-alnum runs → one hyphen, edges trimmed). `dishSeedKey` and `recipeSourceKey` both delegate to it, so the ingredient/dish `seed_key` (L2) and `recipe_source` (FR-35) can never drift apart. **Changing `slugify` changes every existing key** — don't.

---

## Do / DON'T

**DO**
- Always write locally first, then let PowerSync sync.
- Filter every query by `household_id`; set the access rules (RLS) accordingly.
- Isolate rescaling + rounding in a pure, tested module.
- The list snapshot regenerates automatically when the plan changes (v0.6).

**DON'T**
- No CRDT / Automerge / Yjs.
- Don't sync the generated rows as if they were primary data: derive them.
- Don't tie data to a single device: always to the household.
- No analytics with personal data; no email/PII in this phase.
- Web target is supported. Database opening uses conditional imports (`open_database_native.dart` / `open_database_web.dart`) to avoid `dart:ffi` on the web.

---

## PowerSync → drift notification bridge (fragile, do not remove)

`AppDatabase._listenPowerSyncUpdates` (`lib/data/database.dart`) subscribes to `PowerSyncDatabase.updates` and calls `notifyUpdates()` on the drift database for every sync-down change. This bridge is **required** for real-time UI updates across devices: without it, drift `.watch()` streams do not re-fire when another device's changes arrive via PowerSync sync, because those writes happen in a separate SQLite isolate whose update notifications may not reach drift's `StreamQueryStore` through `SqliteAsyncDriftConnection` alone.

If this subscription is removed or broken, the UI will appear to sync (data arrives in SQLite) but will **not refresh** until the user manually navigates away and back.

**Reactivity diagnostics (`lib/data/sync_diagnostics.dart`, aperto 10/08/2026)**: an in-memory, never-synced counter chain — bridge events (total + those touching `ingredient`), fallback fires, and **emissions actually reaching the ingredient catalog's StreamBuilder** — surfaced as one line in Settings → Sincronizzazione. It exists because SM-16 kept reporting "reactivity bug" for failures the run artifacts could not explain, and **its first run overturned that diagnosis**: the reader's catalog stream had re-emitted 56 times, the last one 1 s earlier, returning **334 rows against the writer's 335** — the UI was alive and re-querying, the row simply was not in its database (BT-54c). ⚠️ **"present after a reload" does NOT prove the UI was stale** — the reload path alone costs up to ~150 s, long enough for a row that was merely late to arrive; that inference is what produced two wrong verdicts. `diagnosticaRiga` now decides from these counters and, when it cannot read them, **declares uncertainty** instead of guessing. The three places the chain can break have completely different fixes — see the table under "Tarature" in `docs/Forkast_Browser_Test_Suite.md`. ⚠️ It is a **UI** surface on purpose: `debugPrint` is mute in a release web build, and `diagnosticaRiga` already prints this panel into SM-16's failure message, so the numbers arrive by themselves on the next red run. ⚠️ Note the fallback below **cannot** cover this case: it only fires when a checkpoint advances, and a device that is only uploading gets none. The counter for the catalog lives in the **stream** (`.map`), not in the `builder`, or it would count rebuilds instead of re-queries.

**Table name mapping**: PowerSync stores data in internal tables prefixed `ps_data__` (e.g. `ps_data__ingredient`). The SDK strips this prefix before emitting update events (see the `D2` helper in `web/powersync_db.worker.js`), so the names arriving at the bridge are already the logical/friendly ones (e.g. `ingredient`). The bridge filters them against `allTables` to avoid notifying for internal PowerSync tables that have no drift counterpart. If PowerSync ever changes this stripping behavior, the bridge will silently stop matching — watch for it.

---

## `batch()` inside `transaction()` on the PowerSync web backend — don't

Two separate bugs, months apart, same root cause. `DishRepository.update()` already carried the note ("batch() after DELETE on the same table only commits the last statement"); `create()` had the same shape and a **worse, quieter** symptom: the dish was written, but stayed **invisible to queries until a page reload**. The catalog simply did not show the dish you had just saved — no error, no SnackBar.

It hid for a long time because `DishesScreen` used to recreate its query stream on every search keystroke, so typing to find the new dish re-queried and made it appear. That side effect is also why **SM-7 passed for the wrong reason**: it never actually verified reactivity. Removing the per-keystroke stream recreation (see below) exposed it, and SM-7 now fails when this regresses.

**Rule: inside `_db.transaction()`, write rows with individual awaited `insert()` calls, never `batch()`** — unless the batch is the *only* statement in that transaction (which is why the FR-36 import can and must use it: thousands of rows, nothing else in the transaction).

## Streams belong in `didChangeDependencies`, never in `build()`

Creating a `Stream` inside `build()` gives `StreamBuilder` a **different stream instance** on every rebuild, and `StreamBuilder` **discards the previous snapshot** when its `stream` changes — so it falls back to `hasData == false` and the UI reverts to its loading state. With a few dozen rows nobody notices; with the FR-36 batch it reads as "the screen is stuck".

Fixed (31/07/2026) in three places, all the same shape:

- **`DishPickerScreen`** passed the search query into `watchAll(query:)` *and* built the stream in `build()`, so every keystroke both re-queried ~1.5k dishes and reset the list to a spinner. It now creates the stream once and filters in memory with `normalizeForSearch` (same as `DishesScreen`/`IngredientsScreen`, and accent-insensitive as FR-23 wants — SQLite's `LIKE` is not).
- **`DayScreen`** rebuilt `watchDayDishes()` on every `setState`, so changing guests flashed the dish list back to a spinner. Memoized per `planDayId`.
- **`ListScreen`** rebuilt `watchList()` on every `setState`, and `_generate()` does two of them (spinner on/off) — so the shopping list vanished at each regeneration, exactly when the SQLite worker is busiest.

Rule: hoist the stream to a field assigned in `didChangeDependencies` (or memoize it by key, like `plan_screen`'s `_ensureOverviewStream`). Regressions: BT-260/261/204.

Related: a field assigned in `didChangeDependencies` must be `late`, **not `late final`**. That callback re-fires on every inherited-dependency change (theme, locale, household), and the second assignment to a `late final` throws `LateInitializationError` — leaving the widget half-built with nothing on screen to say why. Fixed in `day_screen`, `dish_editor_screen`, `dish_picker_screen`, `tags_screen`. One-shot work in that callback (like `DayScreen._ensureDay()`) also needs its own guard, or it re-runs and overwrites state the user just changed.

## Tab mount order is a startup-latency invariant (app_shell)

`AppShell` builds its tab list in `build()`: three `const` screens plus `DishesScreen(isCurrentTab:)`, which must know when it is left (FR-38.6, see "Cosa posso fare?"). It mounts the four `IndexedStack` tabs **progressively**, in priority order **Piano → Lista → Ingredienti → Piatti** (`_mountOrder`): Piano on the first frame, Lista on the second, Ingredienti/Piatti only after a ~5 s warm-up (`_warmupDelay`); a tab tapped early mounts immediately, and once mounted they stay alive as before. Don't "simplify" back to `children: _screens`: with all four born in the same frame, initial queries hit the serialized SQLite worker in children order (Ingredienti, Piatti first), so the landing tab queued behind the dish catalog — the heaviest read in the app with the FR-36 batch. The warm-up delay (not just one-frame staggering) matters too: the dish catalog (3 queries × ~2.8k rows) and ingredient usage (GROUP BY over ~27.6k `dish_ingredient`) otherwise still ran inside the first ~100 ms, contending with the first sync burst. Companions in `main.dart`: the bootstrap gate runs Supabase init ∥ PowerSync WASM open ∥ translations load **in parallel** (`Future.wait`; step timings logged as `boot[...]`, readable in `--profile` builds only — debugPrint is silent in release web), and the seed/import chain starts after a ~3 s delay (its full-table reads + ~1.7 MB CSV parsing must not contend with the tabs' first queries); `migrateUnitsToEnum` runs inside that chain as its first step. Regression: BT-275.

## Audit 01/08/2026 — invariants added by the bug hunt

A multi-agent audit + manual verification pass fixed 16 confirmed defects. The non-obvious rules they left behind:

- **Every list-table reference must be cleaned before deleting/merging an ingredient.** Supabase FKs are NO ACTION: a leftover reference (incl. `list_manual_item`, the one `merge()` forgot) rejects the server DELETE, `isFatalUploadError` skips it, and the sync-down **resurrects** the ingredient with no visible error. `deleteIfUnused` and `merge` now both clean/repoint `list_generated_row`, `list_manual_item`, `list_override`, `list_check`, `list_recurring_exclusion` in one transaction. Regression: `ingredient_rules_test`, group "riferimenti lista".
- **`watchPlanHash` must compute the SAME line set as `currentPlanHash`** — recurring exclusions included (it observes `list_recurring_exclusion` via customSelect). The list screen uses the emitted hash directly (no double recompute); "Reset spesa" also calls `onRegenerate()` explicitly.
- **`roundForUnit` uses a fuzzy ceil** (`value - 1e-9`): plain ceil amplified binary FP drift — `0.2 kg × 6 guests = 0.30000000000000004` rounded up to **0.4 kg**, 33% extra. A true excess (0.301) still rounds up. Regression: `scaling_test`, group "drift floating-point".
- **`planHash` canonicalizes doubles with `toStringAsFixed(6)`**: `300.0.toString()` is "300.0" on the VM but "300" on dart2js, so the same plan hashed differently per platform — a native phone and the PWA would regenerate each other's list forever via sync.
- **`ensurePlanDay` picks the oldest row deterministically** (orderBy createdAt,id + limit 1) instead of `getSingleOrNull`, which threw "Too many elements" in the cross-device sync window where two devices created the same dinner offline.
- **`watchHasAutoAssigned` is a customSelect with explicit `readsFrom`** on all three plan tables — the old `watchWeekPlan().asyncMap()` shape only re-emitted on `week_plan` changes, so manually removing an auto-assigned dish never turned the "Annulla" button off. Memoized per (year, week) in `plan_screen` (`_ensureAutoAssignedStream`).
- **`recipeSourceKey` folds curated LABELS back onto their key** (`_labelSlugToKey`): the editor displays "Ricetta di famiglia" and re-normalizes on save — without the fold, reopening + saving a dish silently rewrote `famiglia` → `ricetta-di-famiglia` and split the filter into two chips. Regression: `recipe_source_test` round-trip over every known source.
- **Settings read by long-lived screens must be STREAMS, not one-shot reads.** The tabs live in an `IndexedStack`: their State survives navigation, and `didChangeDependencies` does NOT re-fire on returning from Settings — a one-shot `weekStartDay()` read meant changing the week start day did nothing until a full reload (and a change synced from the other device never arrived). `PlanRepository.watchWeekStartDay()` + subscription in `plan_screen`. Regression: `plan_repository_test`, group "watchWeekStartDay"; BT-274.
- **Week range labels must describe real dates.** In the history screen `_rangeLabel` always uses `DateTime.monday` (its unit IS the ISO week): passing `week_start_day` as the weekday argument to `dateOfIsoWeek` shifted the header up to 6 days forward. In the plan screen (window model, 04/08/2026) the range is the window's first→last date and the week label is the ISO week of the window's Monday — both always consistent with the grid rows.
- **The status-fallback in `database.dart` is throttled — but it DEFERS, never drops, and only throttles while uploading** (fixed 04/08/2026). Notifying ALL tables on every checkpoint re-ran every open `.watch()` hundreds of times while the upload queue drained (BT-187 is why the fallback exists at all), so a throttle was added — but it `return`ed *after* `lastSyncedAt` had already been advanced, so the throttled checkpoint was **lost forever**: on an idle device (no further checkpoint coming) a change made on the other phone stayed invisible until a page reload. That is the "devo refreshare per vederlo" the user reported, and SM-16 reproduces it. Policy is now pure and tested (`lib/data/sync_notify_policy.dart`, `sync_notify_policy_test.dart`): first sync → notify now; **device idle (normal use) → notify now**; busy within the gap → **defer via Timer**, never skip. `decideFallbackNotify` has no "skip" outcome by construction, and a test pins that.
  - **A SECOND bug in the same fallback, found 05/08/2026 — the trigger, not the throttle.** The listener only reacted when `SyncStatus.lastSyncedAt` changed, and the SDK documents that field as *"time that a last sync has **fully** completed"*: it advances only when the cycle closes across **all** priorities. Since the two-bucket sync rules (04/08) a freshly paired device streams the priority-3 bulk bucket (`dish_ingredient`, ~27.6k rows) for minutes, so no full sync ever completes, `lastSyncedAt` never moves, and the guard `return`ed **before `decideFallbackNotify` was even consulted** — the throttle fix above was correct but unreachable. Priority-1 checkpoints (everything the UI shows) were landing in SQLite the whole time, invisible until a reload. Fix: the trigger is now `newestCheckpoint(full, partials)` — the max over `lastSyncedAt` **and** `priorityStatusEntries`, deliberately **agnostic to the priority numbers** (`powersync/sync-rules.yaml` is the source of truth and may change); with no partial entries it degrades to the old value, so there is no regression. Compared with `isAfter`, not `!=`, to keep the signal monotonic.
  - ⚠️ **The throttle condition had to widen with it**: during that bulk download `uploading` is **false**, so reacting to partial checkpoints without widening would notify ALL tables on every one of them for the whole stream — exactly the "app impastata" load the throttle exists to prevent. The parameter is therefore `busy: status.uploading || status.downloading`, not `uploading`. Both halves are required; shipping either alone makes things worse. Regression: `sync_notify_policy_test` groups "throttle durante il download (bucket bulk)" and "newestCheckpoint"; SM-16 is what isolated it (A's queue provably idle, the row present on B only after a reload).
- **`_planGatherSql` has a week lower bound** (`year*100+week >= current`): plans are never deleted (FR-30), so the unbounded join scanned the whole history on every plan notification, growing forever. The bound is a safe superset; the exact `date ≥ today` filter stays in Dart.
- **`dish_ingredient` has an index on `ingredient_id`** (PowerSync schema): usage lookups (FR-16/17) scanned ~27.600 rows without it.
  - ⚠️ **A PowerSync index is on an EXPRESSION, and a LEFT JOIN cannot use it** (found 29/09/2026). Every PowerSync table is a view whose columns are `CAST(json_extract(data, '$.col') AS …)` over `ps_data__<table>`, and every schema index is an index on that expression. SQLite does not use it for a column on the right of a LEFT JOIN, so `watchAllWithUsage` (ingredients `LEFT JOIN dish_ingredient … GROUP BY`) scanned all ~42k `dish_ingredient` rows **once per ingredient**: ~27 s of SQLite worker per run on the web, re-run on every write to either table while the Ingredienti tab is mounted. It was **93% of the first-launch import** (profiled: main thread idle, worker saturated, 261 s of 281 in that one query) and it also hit every dish edit in normal use. Now a correlated `COUNT` subquery (7 s → 2 ms natively). **Rule: to use a PowerSync index, filter with `WHERE` or a correlated subquery, never through the right side of a LEFT JOIN.** In-memory drift tests use real columns and cannot see this; `powersync_query_plan_test` rebuilds the PowerSync shape from `forkastSchema` (`test/support/powersync_shape.dart`: JSON views, expression indexes, `INSTEAD OF` triggers so repositories write through it unchanged), loads the **shipped batch**, calls every repository read and fails if any plan **scans `dish_ingredient`**. Verified to catch both the old usage count and the old coverage index join. **Add any new repository read to its list.**
- **The startup seed chain re-checks the household before each step** (`stillCurrent()` in main.dart): pairing mid-import otherwise kept writing thousands of rows into the abandoned household — all destined to be FK-rejected and reverted.
- **Import validator rejects non-finite quantities** (`!isFinite`): `double.parse` accepts "NaN"/"Infinity", and NaN is false in every comparison, so it sailed past `<= 0`.

## iOS PWA — safe area & viewport (fragile, load-bearing)

**The Flutter web engine does NOT read `env(safe-area-inset-*)`** — verified on 3.44.2: `viewPadding` is hardcoded to zero in `flutter_web_sdk`, so on web `SafeArea` and `MediaQuery.padding` protect nothing. With `viewport-fit=cover` content extends under the notch and home indicator. The fix is a three-piece chain — remove any piece and iOS layout breaks again:

1. **`web/viewport_fix.js`** (same-origin, before `flutter_bootstrap.js`, covered by `script-src 'self'`): measures `env()` with a CSS probe → `window.__forkastSafeArea()`, emits `forkast-safearea-changed` on rotation/toolbar changes, and **recovers residual scroll** — on iOS Safari, focusing a DOM input scrolls the layout viewport and blur doesn't always scroll it back, leaving the whole canvas shifted under the system bars *intermittently* (that was the reported bug). `window.scrollTo(0,0)` on keyboard close / focusout / return from background.
2. **CSS in `web/index.html`**: `html,body` fixed + `inset:0` + `overflow:hidden` + `overscroll-behavior:none` — prevents the layout-viewport scroll at the root, tracks the dynamic Safari toolbar without `100dvh`.
3. **Dart** — `lib/core/safe_area_insets.dart` (conditional import; native = zero/no-op) reads the JS probe into a `ChangeNotifier`; `SafeAreaMediaQuery` (`lib/ui/widgets/safe_area_media_query.dart`), mounted in `MaterialApp.builder`, injects it into `MediaQuery` with native-like semantics (`viewPadding` = max(framework, env); `padding` = viewPadding − viewInsets, clamped ≥ 0). AppBar/NavigationBar/FAB/SafeArea then behave as on native, full-bleed preserved.

- `apple-mobile-web-app-status-bar-style` is **`black-translucent`** — true full-bleed in standalone. It is safe ONLY because of the chain above (the top inset is compensated); if the chain is removed, revert to `black`.
- **Debug instrumentation for a real iPhone** (no console needed): open the app with `?debugInsets=1` → a live overlay shows `env()`, `padding`, `viewPadding`, `viewInsets`, size; `viewport_fix.js` also logs visualViewport events to the console with the same flag.
- The viewport meta also carries `interactive-widget=resizes-content` (Chrome/Android keyboard behavior; iOS ignores it).

## Dish catalog search — filtered in memory, on purpose

`DishesScreen` creates `watchAllWithTagsAndLastPlanned()` **once** (no query) and filters in `_applyFilterAndSort` with `normalizeForSearch`. It used to pass the query down to SQL and rebuild the stream per keystroke; each rebuild fires **three** queries over the whole catalog (dishes + tag join + last-planned), so typing 8 characters queued 24 of them. With ~40 dishes nobody noticed; with the ~2,800 of the FR-36 batch the new result stopped arriving in useful time and the screen showed the previous list under a header already counting the new query — indistinguishable from "search is broken".

In-memory filtering is what `IngredientsScreen` has always done (and why *its* search never had the problem), is instant on a few thousand rows, and additionally makes dish search **accent-insensitive** as FR-23 wants — which SQLite's `LIKE` was not.

## PowerSync upload connector — per-op error handling

`SupabaseConnector` (`lib/data/powersync_connector.dart`) flushes PowerSync's upload queue to Supabase. The `processCrudBatch` helper groups ops and classifies errors:

- **Fatal / permanent** (`isFatalUploadError`): Postgres class 22 (data exception), class 23 (integrity constraint), `42501` (insufficient privilege / RLS denial). These are **logged and skipped** — retrying would block the entire queue forever.
- **Transient**: any other `PostgrestException` rethrows immediately; PowerSync will retry the batch.
- ⚠️ **HTTP `401`/`403` are deliberately TRANSIENT** (changed 01/08/2026 — they used to be fatal, and that was a real data-loss bug): a 401 also fires when the JWT has merely **expired** (PWA resumed after >1h in background). Supabase refreshes the token moments later, but the upload had already run with the stale one — every queued row got 401, was "skipped" as permanent, and the next sync-down reverted it locally: the checks made at the supermarket vanished with no error. Treating them as transient lets PowerSync retry with the already-refreshed token; a genuinely permanent 401/403 stalls the queue instead (stalled-and-recoverable beats silently-dropped, same principle as PGRST204). Structural RLS denial is still fatal via `42501`.
- **Foreign-household PUTs are skipped client-side, with ZERO HTTP** (04/08/2026): after a pairing the redeem **deletes** the device's bootstrap household server-side, so every op still queued for it (catalog seed, interrupted FR-36 import — up to ~30k rows) is doomed by construction: the server rejects each one (FK/RLS) and the per-row fatal fallback paid ~one HTTP request per row — hours of "Upload in corso" that also blocked checkpoint apply (downloads don't apply while the queue is non-empty). ⚠️ **Do NOT "fix" this by emptying PowerSync's queue** (`DELETE FROM ps_crud`) — tried and reverted 04/08/2026: touching the client's internal state outside its API leaves it waiting for a write-checkpoint that never comes, so the device stays "Connected", reports no error and **stops applying every subsequent checkpoint** until a page reload (reproduced by SM-16 — and it is what made the reactivity hunt so confusing). The fix is connector-side only: it drops any PUT whose payload `household_id` (or row id, for the `household` table) differs from `CurrentHousehold.id` (`lib/data/current_household.dart`, set at bootstrap and at household switch) — PATCH/DELETE are not filtered: on missing rows PostgREST makes them harmless no-ops. The batch still completes, so the queue advances. Regression: `powersync_connector_test`, group "skip client-side degli household abbandonati"; BT-53d.
- **Op grouping & the delete-then-recreate guard**: ops are grouped by table+type (bulk upserts parent→child, bulk deletes child→parent) — but if the SAME `table/id` appears in both a delete and an upsert/patch, the whole batch falls back to strict per-op queue order (`_processInOrder`). With FR-36's deterministic ids the scenario is real: delete an imported dish, then "Rilancia import ricette" recreates the same id in the same offline session; grouped execution would run the upsert first and the delete last, ending with the dish deleted server-side and revoked locally.
- **`_tableOrder` has a schema tripwire**: every table in `forkastSchema` must appear in the connector's FK order (test in `powersync_connector_test`). `list_recurring_exclusion` was missing for months and only worked by accident of the fallback index.

This per-op approach is critical: without it, a single RLS-rejected stale write (e.g. a household row the device no longer owns) would jam the queue and block all subsequent operations.

- **Upload batch size vs request size — two different knobs.** `uploadData` drains the queue with `getCrudBatch(limit: 1000)` (default 100) to cut queue cycles, but the single HTTP request is capped separately: `_maxRowsPerUpsert` (250 rows/POST) and `_maxIdsPerDelete` (100 ids/DELETE — the ids travel in the **URL**, 1000 UUIDs ≈ 37 KB of query string). The caps are load-bearing: a monolithic 1000-row POST (~0,5–1 MB) died with `ClientException: Failed to fetch` on a weak mobile network, PowerSync retried the SAME oversized request forever, and **first sync never completed** (live incident 04/08/2026 — the sync screen showed "Forbundet" + Upload stuck "in progress", last error on `POST /rest/v1/dish?columns=…`). A network error must not be reproducible-by-size, or retry can't save you. Regression: `powersync_connector_test`, group "chunking delle richieste HTTP".

### Sync rules — two buckets with priorities (menu-first sync, 04/08/2026)

`powersync/sync-rules.yaml` defines **two buckets**: `by_household` (priority 1 — everything the UI renders: plan, dishes, tags, ingredients, list tables) and `by_household_bulk` (priority 3 — **only** `dish_ingredient`, ~90% of the row volume with the FR-36 batch). PowerSync applies the priority-1 checkpoint first, so a freshly paired device shows the menu in seconds while the ~27.6k `dish_ingredient` rows stream in behind. Born from a real incident (04/08/2026): a re-pair left the phone "downloading" for minutes with nothing on screen.

- A dish can exist locally before its ingredient rows arrive: accepted — the list fingerprint diverges when they land and FR-21's silent regeneration self-heals (BT-278).
- **The repo file is the source of truth**: `.github/workflows/powersync-deploy.yml` (paths-filtered on `powersync/**`, same pattern as db-migrate.yml) validates and deploys it to the Cloud instance via the official CLI (npm `powersync`, pinned) on every push to main — never say "apply it manually in the dashboard", and don't edit rules in the dashboard (the next deploy from the repo overwrites them). Secrets: `POWERSYNC_ADMIN_TOKEN` + `POWERSYNC_INSTANCE_ID`. Redefining buckets makes existing devices re-sync the affected buckets (one-time cost per device).
- The rules previously omitted `list_recurring_exclusion` and `list_event` — recurring exclusions and the audit log **never synced across devices**. Tripwire: `test/sync_rules_test.dart` asserts every table in `forkastSchema` appears in the rules (and that the bulk bucket holds only `dish_ingredient`). BT-277…279.
- **Web storage note**: since SDK 2.2.0 a *new* web database uses OPFS (fast); a DB created by an older SDK stays on IndexedDB (slow) until the site data is cleared. Nothing to configure in `open_database_web.dart` — but a long-lived device can legitimately be on the slow path.

### Deploy ordering: a migration adding a column must land BEFORE the client that writes it

`db-migrate.yml` (paths-filtered on `supabase/migrations/**`) and `deploy.yml` (every push) both trigger on push to `main` as **independent parallel jobs** — nothing sequences them. If the Worker goes live before the migration, the client uploads a column Postgres doesn't have yet and PostgREST answers `PGRST204` / `42703`.

That code is **deliberately not** in `isFatalUploadError`, and must not be added: "column doesn't exist" is genuinely transient (the migration fixes it), so classifying it fatal would permanently *skip* those rows and lose data. The safe behaviour is what happens today — PowerSync retries, and the queue **stalls for every table** until the migration lands. Stalled-and-recoverable beats silently-dropped.

Practical rule when shipping a schema change: watch that **"Apply DB migrations to Supabase" goes green before the deploy finishes**. The migration job is short (checkout + CLI + `db push`) and the deploy does a full Flutter web build, so in practice the migration wins — but that is timing, not a guarantee. If a deploy ever lands first, the fix is simply to let the migration run: the queue drains by itself, nothing is lost.

---

## PowerSync keep-alive (Free plan) — `.github/workflows/powersync-keepalive.yml`

The PowerSync Free plan **deprovisions an instance after more than 7 days with no deploy and no client connection**. Restoring it means a redeploy, which **reprocesses everything and re-syncs every device** (~30k rows with the recipe batches). Family use keeps the instance alive; a holiday doesn't. So a scheduled job (Mon + Thu 04:17 UTC, plus `workflow_dispatch`) behaves like a **real PowerSync client**: sign in → open the sync stream → wait for the first `checkpoint_complete` → disconnect → sign out. Runbook: `docs/powersync_keepalive.md`. One-off setup: `docs/setup.md` §6.

- **Invariant: no household, read-only, never bootstrap.**
  - The identity is a persistent Supabase user (email/password, created by an admin in the dashboard) with **no `membership` row**. Every bucket in `powersync/sync-rules.yaml` is keyed on `membership … token_parameters.user_id`, so it receives **zero buckets**.
  - `scripts/powersync_keepalive.mjs` makes exactly three requests: `/auth/v1/token`, `/sync/stream`, `/auth/v1/logout`. No PostgREST, no RPC (never `bootstrap_household` / `redeem_pairing_code`), no upload. Its unit test pins this list.
  - **Any bucket or data line fails the run** (stage `payload`) instead of downloading silently. Either the identity joined a household, or the rules grew a bucket not keyed on membership. If a global bucket is ever intended, update the script deliberately.
  - Never sign into the app with these credentials.
  - pgTAP Group 10 pins the RLS half: no membership ⇒ zero rows over PostgREST too.
- **Raw sync protocol, not the SDK** (decision 07/10/2026).
  - The request is `POST /sync/stream` with `Authorization: Token <jwt>` and an NDJSON response, sending the headers the JS SDK sends (`AbstractRemote`). The token is the app's (`SupabaseConnector.fetchCredentials`); only the sign-in differs (password vs anonymous).
  - Why: zero dependencies (Node ≥ 20) — no native SQLite or PowerSync core extension, and no `npm install` in a job whose only purpose is keeping something else alive. The payload is also checkable line by line; with an SDK, "zero rows" would mean querying its local database afterwards.
  - Cost: the protocol is defined by the service's `protocol-types.ts` and the SDKs, not by a stable public spec. A breaking change shows up as a red `protocol` stage; unknown line types are ignored for forward compatibility.
- **Email provider + `before_user_created` hook (migration `00028`) — a load-bearing pair.**
  - Password login needs the Email provider on. The global "Allow new users to sign up" switch cannot close email sign-ups, because GoTrue's anonymous sign-in checks the same flag (verified in `supabase/auth` source).
  - So `public.hook_before_user_created` refuses every self-service sign-up that isn't anonymous: an allowlist on `user.is_anonymous`, failing closed with 403. It covers `/signup`, magic link/OTP and OAuth.
  - The admin API ("Add user") never calls hooks; that is how the identity is created.
  - **The hook must stay wired while Email is on.** To unwire it, turn Email off first.
  - It is on the critical path of **every** device bootstrap: a hook that errors also refuses anonymous sign-in (BT-01 would catch it). Group 11 pins its logic and grants; BT-305 checks the dashboard wiring.
  - `supabase/config.toml` wires it the same way locally. It was verified end to end on the local stack on 07/10/2026: anonymous sign-in OK; email and OTP sign-up 403 with no user created; admin create OK; the script's sign-in/sign-out OK.
- ⚠️ **CAPTCHA (P1.3) will break it.** Supabase CAPTCHA guards `/token?grant_type=password` as well as `/signup`. Only the refresh-token, PKCE and id_token grants are exempt, and the only bypass is admin credentials (never put `service_role` in CI). Enabling P1.3 means redesigning the keep-alive's sign-in in the same change; the runbook has the option already weighed.
- **Rejected: a scheduled redeploy of the sync rules.** It counts as activity, but each redeploy triggers the very reprocess and full re-sync this job exists to avoid.
- **Schedule gotchas.**
  - Twice a week means gaps of 3–4 days. One dropped or red run is tolerated; two in a row may not be. After a red run, dispatch it by hand.
  - A failed scheduled run emails whoever last edited the `cron:` line.
  - ⚠️ **In a public repository GitHub silently disables scheduled workflows after 60 days without repository activity.** This repo is private today, so the rule doesn't apply. If it is ever made public, watch the Actions tab for the "disabled" banner and re-enable with `gh workflow enable powersync-keepalive.yml`; any commit resets the timer.
  - On `push` only the `unit` job runs: the push that ships the workflow lands before the secrets exist.
- **Regression coverage:** `scripts/powersync_keepalive.test.mjs` (`node --test`, also the workflow's `unit` job), pgTAP Groups 10/11, BT-304/305.

## Web deploy — Cloudflare Worker & cross-origin isolation (fragile, non-obvious)

The web build is served by a **Cloudflare Worker** (`worker/index.js` + `wrangler.toml`), **not** Cloudflare Pages / plain static hosting. This is load-bearing: PowerSync's SQLite runs as WASM in the browser and needs `SharedArrayBuffer`, which requires the page to be **cross-origin isolated**. These points each cost real debugging time — do not "simplify" them away:

- **COOP/COEP are injected by the Worker on every response** — `Cross-Origin-Opener-Policy: same-origin` + `Cross-Origin-Embedder-Policy: credentialless` (+ `Cross-Origin-Resource-Policy: same-origin`). They cannot live in a static `_headers` file; the Worker is the mechanism. `credentialless` (not `require-corp`) is deliberate: it keeps cross-origin resources like CanvasKit (gstatic) loading without their own CORP header. See the P2.2 CSP/security-headers bullet under "Security hardening" for the rest of the document-only headers set here.
- **`run_worker_first = true` (wrangler.toml), NOT `serve_directly`.** With Wrangler 4.x, `run_worker_first = true` under `[assets]` is what makes the Worker run *before* the static asset server, so it can attach headers to every asset response. The older `serve_directly` key is **silently ignored by Wrangler 4.x** — if you see it anywhere, it does nothing; don't rely on it.
- **`dart run powersync:setup_web` must run before EVERY `flutter build web`.** It downloads PowerSync's SQLite WASM + web-worker JS into `web/`. Skipping it fails **at runtime** (the app loads, then sync/DB init blows up), not at build time, so it's easy to miss locally. It's wired into `.github/workflows/deploy.yml` and the README, but a local `flutter build web` won't remind you.
- **`APP_URL` dart-define** is what makes QR pairing payloads encode the full PWA link (`https://<APP_URL>?code=123456`) instead of the raw 6 digits (`lib/config.dart`). Point it at the `*.workers.dev` deployment (current: `https://forkast.your-subdomain.workers.dev`).
- **`web/passkeys_stub.js` must stay, and must load before `flutter_bootstrap.js`.** `index.html` used to pull a **blocking third-party script from a GitHub release asset** (`corbado/flutter-passkeys` `bundle.js`) on every cold start — a supply-chain/availability dependency and an origin outside the P2.2 CSP allowlist, so it would have broken the boot the moment the CSP is flipped to enforce. The app has **no passkey flow**: `passkeys` is only a *transitive* dep of `supabase_flutter`, and auth is Supabase anonymous sign-in. But the tag **cannot simply be deleted**: `PasskeysWeb.registerWith()` is emitted into Flutter's generated web plugin registrant (no opt-out), runs on every web boot, and calls `PasskeyAuthenticator.init()` **unconditionally** — its own "SDK not loaded" guard never fires, because reading a missing property returns `undefined` instead of throwing. With no global, plugin registration dies with `TypeError: Cannot read properties of undefined (reading 'init')` and **the Flutter view never mounts** (verified: no `flutter-view`, zero Supabase calls). The stub is same-origin, so `script-src 'self'` already covers it and the CSP needs no change. Covered by **BT-08**.
- **Freshness gate when debugging a deploy:** in the browser console `crossOriginIsolated` must be `true`, and the server response must carry the COOP/COEP headers — a stale service worker / IndexedDB masks this. See `docs/Forkast_Browser_Test_Suite.md`.

Formalized as **ADR-011** in `docs/ADR_Architettura_v1.2.md`.

---

## RLS recursion fix — `auth_household_ids()` (migration `00006`)

The original RLS policies in `00001` used inline sub-selects on `membership` (e.g. `household_id IN (SELECT household_id FROM membership WHERE device_id = auth.uid())`). On the `membership` table itself this caused **infinite recursion** (Postgres error `42P17`), which silently broke cross-device sync — it had never worked before this fix.

Migration `00006` introduces `auth_household_ids()`, a `SECURITY DEFINER` function that reads `membership` bypassing RLS, and rewrites every table's policies to call it. The function is `STABLE` and granted only to `authenticated`.

---

## Security hardening (threat model: anon key is public)

The anon key ships in the bundle and the identity is an anonymous Supabase user (`device_id = auth.uid()`), so **anyone can obtain an `authenticated` JWT**. RLS + the `SECURITY DEFINER` RPCs are the *only* real access control. Every policy must be read as "`authenticated` ≈ all of the internet".

- **`pairing_code` RLS lockdown** (migration `00015`, P0.1): the table shipped **without RLS**, so any holder of the anon key could `SELECT` every household's active codes and redeem onto an arbitrary household. Fix: `ENABLE ROW LEVEL SECURITY` with **no policy** (deny-all for non-owner) + `REVOKE ALL … FROM anon, authenticated`. `create/redeem_pairing_code()` are `SECURITY DEFINER` (run as owner, bypass RLS), so pairing still works with no table grant. `pairing_code` is also excluded from PowerSync (never synced), so the lockdown cannot break sync.
- **`membership_insert` self-join closed** (migration `00016`, P0.2): the `00006` policy allowed `device_id = auth.uid()`, which let any device insert itself into **any** household by UUID — a pairing bypass / household takeover. Fix: `WITH CHECK (household_id IN (SELECT auth_household_ids()))` only. Bootstrap and pairing insert membership inside `SECURITY DEFINER` functions (bypass RLS); the client never inserts membership locally (it arrives via sync-down), so removing the branch breaks neither.
- **Membership anti-escalation** (migration `00018`, P2.1): a `BEFORE UPDATE/DELETE` trigger `membership_guard()` makes membership rows **immutable from the client** (no `role`/`device_id`/`household_id` change) and blocks deleting the **last member** of a household. The trigger is SECURITY INVOKER and enforces **only for the `authenticated`/`anon` roles**; the `SECURITY DEFINER` RPCs run as the owner and are exempt — critical because `redeem_pairing_code` legitimately deletes a device's old, last (empty-household) membership while re-homing it. No `owner` role was introduced (phase-1 = trusted family); a full role model is deferred (see Open points). Limitation: a member can still remove *another* (non-last) member — acceptable in the family phase, revisit before opening wider.

- **Worker security headers** (`worker/index.js`, P2.2): document (HTML) responses now carry `Content-Security-Policy-Report-Only` (tuned for CanvasKit + Supabase + PowerSync), `Strict-Transport-Security` (2y, preload), `Referrer-Policy: strict-origin-when-cross-origin`, and a minimal `Permissions-Policy`; `X-Content-Type-Options: nosniff` is on every response; `frame-ancestors 'none'` is inside the CSP. The COOP/COEP/CORP isolation headers (required by PowerSync WASM) and the `.worker.js`/`.wasm` critical-asset path are unchanged. **CSP ships report-only on purpose** — flip the header name to `Content-Security-Policy` to enforce once the console shows no blocking violations (the CSP allows `'wasm-unsafe-eval'`, gstatic, and `blob:` workers, which Flutter/PowerSync need). Wildcard origins (`*.supabase.co`, `*.journeyapps.com`) keep it deploy-agnostic; narrow them to exact hosts when enforcing.

- **Uniform `WITH CHECK`** (migration `00019`, P3.2): `list_recurring_exclusion`'s UPDATE policy had `USING` but no `WITH CHECK` (an update could rewrite `household_id` out of scope). Added, aligning every write policy across all tables.
- **Self-service sign-up allowlist** (migration `00028` + a dashboard step): the `before_user_created` Auth Hook `public.hook_before_user_created` refuses every sign-up that isn't anonymous (403, fail closed). It exists because the Email provider is on for the PowerSync keep-alive identity, and the global sign-up switch can't be turned off without blocking anonymous bootstrap. EXECUTE belongs to `supabase_auth_admin` only, so it is not callable as `/rpc`. See "PowerSync keep-alive".
- **Secret hygiene & CI** (P3.2): `.gitignore` now covers `env.json`, `env.*.json`, `.env`, `.env.*`, `.dev.vars*` (none were ever committed — verified). The deploy workflow (`.github/workflows/deploy.yml`) is renamed to reflect it deploys a **Worker** (not Pages). The manual-approval gate (`environment: production`) is left as a **commented TODO** in the workflow: it requires a GitHub Environment named `production` (Settings → Environments) with "Required reviewers" — create it and uncomment the line to gate every deploy. Until then the deploy runs on every push to `main` (unchanged).

> **Invariant for future migrations**: never re-introduce a `device_id = auth.uid()` write path on `membership`, and never create a table without RLS. New tables get RLS + policies with an explicit `WITH CHECK` on every write (`SELECT/INSERT/UPDATE/DELETE`). Privileged cross-household writes go through a `SECURITY DEFINER` RPC, not a permissive policy.

---

## Household bootstrap & device pairing — DONE

Both operations use server-side `SECURITY DEFINER` functions because RLS blocks a device that is not yet a member from writing to `household`/`membership` (chicken-and-egg). See `docs/bootstrap_household.md` for the full rationale.

### Bootstrap (first launch)
- Postgres function `bootstrap_household()` (`supabase/migrations/00007_bootstrap_household_membership.sql`): creates `household` + `membership` atomically for `auth.uid()`, idempotent.
- Client: `lib/data/bootstrap.dart` → `ensureHousehold(db, deviceId)` checks the local DB first (offline-fast path); if no membership is found, calls `rpc('bootstrap_household')`. The rows arrive on the device via PowerSync sync (read, not write).
- Offline fallback: if the RPC fails for network, `BootstrapException` is thrown; the app shows an error screen and retries on next restart. The first launch always requires network (anonymous sign-in).

### ⚠️ The `household` row is NOT local until sync-down — never read it with `getSingle()`

`ensureHousehold` deliberately does **not** write `household`/`membership` locally (RLS chicken-and-egg): the server creates them and they arrive via PowerSync **sync-down**. So there is a real window — from the RPC to the first checkpoint — in which `householdId` is valid but **its row does not exist in the local DB**. At first launch that window is long, because the upload queue also carries the whole FR-36 recipe batch (~27.600 rows).

`getSingle()` throws `Bad state: No element` in that window, and the failures are silent, not loud:

- `PlanRepository.defaultGuests()` ← `ensurePlanDay` ← `DayScreen._ensureDay()` → the dinner screen **stayed on its spinner forever** (`_loading` never cleared). This was the SM-10 failure that stayed open for days.
- `PlanRepository.weekStartDay()` called from `plan_screen.dart` with a bare `.then()` → **unhandled async error**. This was the "1 uncaught Dart exception, still to be identified" noted in the browser suite.

Rule: **every household read degrades to the schema default** (`defaultGuests` 4, `weekStartDay` 0 → Monday) instead of throwing. `PlanRepository._householdOrNull()` and `HouseholdRepository.watch()/get()` (now nullable) are the only readers; keep it that way.

**EXCEPTION — the startup seed chain must NOT degrade: it WAITS (04/08/2026).** "Degrade to default" is right for display, catastrophic for the seed decision: on a freshly *paired* device the local catalog is empty and `seeded_at` is unknowable until the household row syncs down, and treating that as "not seeded" made `seedCatalogIfNeeded` re-seed the FAMILY household from scratch (catalog → dishes → FR-36 import, ~30k rows). The server rejected them one by one as duplicates, the never-empty upload queue blocked checkpoint apply, so the household row never arrived and the next launch re-seeded again — a complete livelock ("Upload in corso" forever, the day's final boss). The chain in `main.dart` now **waits for the local `household` row** (it arrives with the priority-1 checkpoint, in seconds, carrying the real `seeded_at`) before any step; no network → the chain just doesn't run and retries next launch. A postponed seed is recoverable, a wrong one is not. Regression: BT-53e. Regression: `plan_repository_test`, group "household non ancora sincronizzato"; BT-262 in the browser suite.

Corollary for UI: a screen whose `didChangeDependencies` kicks off async work must **surface** a failure, not sit on a spinner. `DayScreen` now shows the error plus a Riprova button — that is what turned a multi-session mystery into a one-minute diagnosis.

### Pairing (second device)
- Postgres functions `create_pairing_code()` and `redeem_pairing_code(p_code)` (`supabase/migrations/00002_pairing.sql`, hardened in `00017`): encapsulate the only other privileged writes. `pairing_code` stays server-side, excluded from PowerSync, and is RLS-locked (migration `00015`).
- **Brute-force hardening** (migration `00017`, P1.1): the 6-digit code stays (easy to dictate) but is now generated from `gen_random_uuid()` (core CSPRNG — not pgcrypto's `gen_random_bytes`, which sits in the `extensions` schema and won't resolve under `search_path = public`). On create, the household's previous code is invalidated (**one active code per household**) and stale codes are swept. `redeem_pairing_code` is **throttled** per device via the server-only `pairing_attempt` table (RLS-locked, never synced): 5 failed attempts in a 10-min window → 15-min lockout (`too_many_attempts`). **Contract change**: redeem now returns the household UUID on success and **NULL on an invalid code** (a RAISE would roll back the failure counter); `PairingService.redeemCode` maps NULL → "codice non valido". ⚠️ **The throttle is per-device (`auth.uid()`); anonymous sign-in mints identities for free, so it is only fully effective combined with P1.3 (CAPTCHA/attestation on anon sign-in).**
- Join model: the second phone **adopts the inviter's household** and abandons its own (empty) bootstrap one; blocked if it already has its own data.
- **The teardown must clean the WHOLE list chain** (migration `00026`): 00020's teardown assumed "no week_plan ⇒ no list", but since `00021` the **global** shopping list needs no plan — and it is created with **no user action at all**: AppShell mounts the Lista tab on the second frame and `ListScreen` auto-generates the list when `watchList()` emits null, so **every** bootstrapped device owns a `shopping_list` row within ~1s of first launch. Its NO ACTION FK made `DELETE FROM household` fail (23503) and the whole redeem abort: **pairing was structurally broken for every new device from 00021 until 00026** (found live 04/08/2026, the first real pairing attempt since v0.7.1). The teardown now deletes `list_*` → `shopping_list` → `dish` → `ingredient` → `tag` → `household`, mirroring `tests.household_tables_delete_order()`. **Any new `household_id` table must be added to this teardown too.** Regression: `supabase/tests/09_redeem_list_chain.sql`; BT-53c.
- **Seeded dishes are not "data"** (migration `00020`): the `device_has_data` guard originally counted *any* `dish` row, but every device seeds the dish catalog on first launch (`seed_dishes.dart`), so **no device could ever pair** — it always hit `device_has_data`. Fixed: the guard now blocks only on genuinely user-created content — a dish with `seed_key IS NULL`, or any `week_plan` (seeding never creates plans). Seeded dishes (`seed_key` set) are ignored. The abandoned-household cleanup also now deletes the old household's seed `dish` rows (cascading `dish_tag`/`dish_ingredient`) **before** `DELETE FROM household`, because `dish.household_id` has no `ON DELETE CASCADE` and a leftover seed dish would FK-block the teardown. Regression: `supabase/tests/06_pairing_seed_dishes.sql`.
- Client: `lib/data/pairing_service.dart` (`rpc()` wrapper), `PairingScreen` (show code + QR / enter code), `householdId` switchable at runtime via `AppScope.onHouseholdChanged`.
- **QR payload**: `https://<APP_URL>?code=123456` (compile-time `APP_URL` via `--dart-define`, defined in `lib/config.dart`; fallback: raw 6 digits if `APP_URL` is empty). `APP_URL` should point to the Cloudflare Workers deployment (e.g. `https://your-app.workers.dev`). The system camera reads the QR, opens the PWA, the `?code=` param pre-fills the code field and opens the "Inserisci codice" tab. Manual entry remains the primary input method.
- **Deep-link flow**: `main.dart` reads `Uri.base.queryParameters['code']` → `AppShell(pairingCode:)` → `PairingScreen(initialCode:)` opens on the entry tab with code pre-filled. After the code is consumed, **the `?code=` param is stripped from the URL bar** via `history.replaceState` (web-only, `lib/core/clear_url_query_web.dart`; no-op on native via conditional import). This prevents re-triggering the pairing flow on page refresh.
- **Email ready**: seam documented in `PairingService` to graft in email invites when the anonymous identity becomes a real account, without restructuring.

---

## Design system

**Visual system v0.2 applied** — source of truth: `Forkast_Design_Brief_v0.2.md`.

- Centralized theme in `lib/ui/theme.dart` (light + dark). All colour/typography tokens flow from `ForkastTokens` extension and `ThemeData`. No hardcoded colours in screens.
- Wordmark SVG (`assets/forkast-wordmark.svg`) in every screen's app bar via `lib/ui/widgets/forkast_app_bar.dart`.
- Four-voice bottom nav in data-flow order: **Ingredienti / Piatti / Piano / Lista** (v0.7: reordered per FR-23). Default landing tab: **Piano** (index 2) — the order is narrative, the default follows daily use. Outline icons, active state in `primary`.
- Outline icon family throughout all screens (single family, thin strokes).
- "q.b." rendered as a tenue pill (border background, ink-muted text), not bare text.
- **Dependency noted**: department micro-icons in the shopping list require the `category` attribute on `ingredient` (ADR §7). Grouping by department is active where `category` is set; the micro-icons themselves are not yet implemented.

---

## Unit enum (FR-5, v0.6)

`lib/core/unit.dart` — closed set of units: `grammi` (g), `chilogrammi` (kg), `millilitri` (ml), `litri` (l), `pezzo` (pz). Each unit derives its `roundingKind` (`weight`, `volume`, `whole`), removing the need for the user to pick a rounding strategy separately. `ingredient.rounding_kind` is nullable in both drift and Supabase (migration `00012`); `roundForUnit` and `scaleAndRound` coalesce NULL to `'weight'`.

- **Storage**: the canonical short form (`g`, `kg`, `ml`, `l`, `pz`) in the `unit` TEXT column.
- **Migration**: `IngredientRepository.migrateUnitsToEnum()` runs at startup (idempotent). Maps common aliases (`gr` → `g`, `grammi` → `g`, `pezzi` → `pz`, etc.). Unrecognized values are logged and mapped to `pz` as fallback.
- **UI**: ingredient form uses a dropdown selector (no free text).
- **Aggregation**: uses the enum dbValue as key — no more "g" vs "gr" mismatch.

---

## Difficulty & time on dishes (FR-14, v0.6)

`lib/core/dish_enums.dart` — two optional single-choice ordered scales:
- **Difficulty**: `facile`, `medio`, `difficile`
- **Time estimate**: `veloce`, `medio`, `lento`

Stored as nullable TEXT columns `difficulty` and `time_estimate` on `dish` (Supabase migration `00009`).

**Old attributes archived**: the `tag` rows with `group = 'attributo'` and their `dish_tag` links remain in the database but are no longer shown in the UI. They are recoverable if a free-form tagging feature is reintroduced. The tags screen now manages only portate ("Vocabolario portate").

**Filters**: the dish catalog filters by portata + difficulty + time (FR-15).

---

## Recipe URL on dishes (FR-14/P9, v0.7)

`dish.recipe_url` — optional TEXT column (Supabase/drift migration `00013`, PowerSync schema updated). Stores a link to an external recipe.

- **Editor**: `DishEditorScreen` shows a URL text field below the name. When non-empty, a tap icon opens the URL in the external browser via `url_launcher`.
- **Validation & scheme allowlist** (P2.3): opening goes through `parseRecipeUri()` in `lib/core/recipe_url.dart` (pure, unit-tested). Only **`http`/`https` with a non-empty host** is ever handed to `launchUrl`; `javascript:`, `data:`, `file:`, `mailto:`, etc. are rejected (a dangerous scheme is never "fixed" by prepending https). A missing scheme gets `https://` prepended. Invalid input → a localized SnackBar (`dishEditorInvalidRecipeUrl`), never a launch. The field still stores arbitrary text; validation is at open-time.
- **SSRF design note (future importer)**: a planned "paste a URL → import recipe (JSON-LD)" feature must **not** fetch arbitrary URLs server-side without SSRF protections — block private/link-local/loopback IP ranges, disallow redirects to internal hosts, enforce a timeout and response-size cap, and keep the `http(s)`-only scheme allowlist. Prefer fetching client-side or via a hardened, allowlisted proxy. Do not send the anon-key/JWT to the fetched origin.
- **Sync**: the field syncs like any other dish column (PowerSync ↔ Supabase). No special handling.

---

## Recipe source on dishes (FR-35, v0.8.1)

`dish.recipe_source` — optional TEXT slug naming where a recipe came from (migration `00025`; drift table + PowerSync schema updated). Complements `recipe_url`: the source labels the dish, the URL jumps to it.

- **Vocabulary**: `lib/core/recipe_source.dart` — `knownRecipeSources` (slug → curated label) is **controlled but extensible**, and explicitly **not** a validation allowlist. `recipeSourceKey(raw)` slugifies and then folds the hyphen-less form onto a known slug, so `GialloZafferano` / `Giallo Zafferano` / `giallo-zafferano` all store as `giallozafferano` — one filter value, not three. An unlisted site keeps its own slug and works everywhere; `recipeSourceLabel` humanizes it (`ricette-di-mamma` → `Ricette Di Mamma`) so a raw slug is never shown.
  The Danish sources of FR-37 (`valdemarsro`, `arla`) got their curated labels with the batch (FR-37.9).
- **Editor**: `DishEditorScreen` has a free-text "Sorgente" field (third text input, after name and recipe URL) that displays the curated label and re-normalizes to the slug on save.
- **Catalog**: the row does **not** show the source (FR-39, 09/10/2026 — on ~4k imported rows it was the same two or three labels repeated, no information); the filter sheet has a "Sorgente" section whose chips come from `DishRepository.watchDistinctSources()` (distinct values actually present, sorted by `compareRecipeSources`: curated first, then alphabetical). The section **hides itself** when no dish carries a source. `DishFilterState.sources` filters OR-within-group / AND-across-groups like the other dimensions, and a dish with no source is excluded once any source is selected.
- **Tests**: `recipe_source_test` (canonicalization, extensibility, labels, ordering), `dish_filter_test` (the source filter), `dish_repository_test` (persistence, `watchAll(recipeSource:)`, `watchDistinctSources`). BT-230…234 + **SM-14** in the browser suite.
- ⚠️ **Adding a field to the dish editor shifts the positional input indices** the browser smoke set depends on. SM-7 asserts the editor goes from **3 inputs to 4** when an ingredient row is added; that literal was `2 → 3` before this field. Update `test/browser/smoke.spec.ts` (and the note in `test/browser/README.md`) with any new field, or SM-7 types the quantity into the wrong box and fails later, on save.

---

## Plan history & shopping reset (FR-30/31, v0.7)

Week plans persist indefinitely (keyed by `(householdId, year, week)`). No cleanup logic.

- **History view**: `lib/ui/plan/history_screen.dart` — scrollable list of past weeks (reverse-chronological). Each row shows week label + date range; tap expands to show day-by-day dishes + guests (read-only). Reuses `PlanRepository.watchWeekOverview()`. Accessed via history icon in plan screen's week header.
- **`PlanRepository.watchPastWeekPlans()`**: stream of `WeekPlan` rows where `(year, week) < current`, ordered descending.
- **Shopping reset** (FR-31 v0.7.1): `ListRepository.resetChecks(listId)` deletes all `list_check` rows **and** all `list_recurring_exclusion` rows for the (global) list in one transaction — re-activating excluded recurring ingredients to start a new shopping cycle. Preserves generated rows, overrides, and manual items. UI: overflow menu ("Reset spesa") in list screen.

---

## List screen: global list (FR-10/13/21 v0.7.1)

The Lista tab shows a **single global shopping list** for the household — no week navigation (the old "browse one week ahead" cap is moot; FR-32/33/34 were reassigned by the "Addendum tab Lista", see below). It aggregates every future planned dinner (date ≥ today) and refreshes itself as days pass. The top toolbar carries a **funnel** (hide/show checked), an **eye** (audit log), and the overflow menu (Reset spesa).

- **`lib/ui/list/list_screen.dart`**: `_ListScreenState` watches the singleton list via `ListRepository.watchList()` (no week params). When it emits `null` (first open), the screen schedules `generate()` — which creates the list row and fills it — then it streams in. There is no `_ListWeekHeader` any more.
- **`_ListContent`** subscribes `watchPlanHash(listId:)` for plan/recurring/manual changes AND schedules a **local-midnight `Timer`** (`_scheduleMidnightCheck`) so a day passing regenerates even with no table change (the horizon depends on the wall clock). Both paths run `_autoRegenIfNeeded`, which compares `currentPlanHash(listId:)` against the saved `plan_hash` and regenerates on divergence.
- **Hide checked** (FR-32/33): `_showChecked` (loaded from `shared_preferences`, default hidden) filters both the generated section and the free-text manual section via `applyCheckedFilter` (`lib/core/list_view.dart`). The funnel `IconButton` toggles + persists it. Filtering before `groupByReparto` makes fully-checked reparto headers disappear.
- **Audit log** (FR-34): the eye `IconButton` pushes `ListHistoryScreen` (`lib/ui/list/list_history_screen.dart`), which streams `ListRepository.watchEvents(listId)` grouped by local day, newest first.
- **Manual add** (`_addManual`): opens the shared `showIngredientPicker` (catalog typeahead + deliberate create), then asks a quantity for non-q.b. ingredients, then `addManualItem(..., ingredientId:)` and regenerates. Catalog-referenced items fold into the generated/aggregated section (grouped by reparto); only legacy free-text items (`ingredient_id` null) render in the separate "manual adds" section (`watchManualItems` filters `ingredient_id IS NULL`).
- **Reset spesa** (overflow menu): `resetChecks(listId)` clears all checks **and** all recurring exclusions in one transaction (FR-31 v0.7.1) — preserves generated rows, overrides, manual items.
- `ListRepository` is global: `generate({asOf})` / `currentPlanHash({listId, asOf})` gather plan lines (horizon-filtered) + recurring + catalog-manual lines; `asOf` is injectable for deterministic tests (defaults to `DateTime.now()`).

---

## "Da quanto non lo facciamo" (FR-24/25, v0.7)

Per-dish "last planned" date, derived at query time (not denormalized). Rationale: the data already exists in `plan_day_dish → plan_day → week_plan`; denormalization would require sync-aware maintenance.

- **`DishRepository.watchLastPlannedMap()`**: custom SQL `MAX(wp.year * 100 + wp.week)` grouped by `dish_id`, filtered to past/current weeks. Returns `Map<String, DateTime>`.
- **`DishRepository.watchAllWithTagsAndLastPlanned()`**: three-way combineLatest (dishes + tags + last-planned map). Returns `List<DishWithLastPlanned>`.
- **Core logic**: `lib/core/last_planned.dart` — `formatLastPlanned(DateTime?, AppLocalizations)` → locale-aware relative time ("3 settimane fa", "mai"). `weeksAgo(DateTime?)` → int for filtering.
- **UI**: dish catalog (`lib/ui/dishes/dishes_screen.dart`) shows the "da quanto" subtitle **only on a dish that was actually planned** (FR-39): "mai" on thousands of never-made imports was noise. Sort and filter below still treat null as the oldest. Regression: `dish_catalog_row_test`; BT-161/306. Filter bar: "Meno recenti" sort (ascending by `lastPlannedDate`, null first) + "Non fatto da oltre N settimane" filter (predefined: 2, 4, 8 weeks).

---

## "Sorprendimi" (FR-26/27, v0.7)

Fills empty dinner days of the current week with one dish each.

- **Pure logic**: `lib/core/surprise_me.dart` — `selectSurpriseDishes()` takes empty days, already-assigned dish IDs, candidate dishes with last-planned dates, optional weekday difficulty/time filters. Algorithm: for each empty day, filter by day-type constraints → remove used → sort by `lastPlannedDate` ascending (null first) → pick top. Returns `SurpriseMeResult` with assignment map and partial-fill flag.
- **`plan_day_dish.auto_assigned`** (BOOLEAN DEFAULT false, migration `00014`): tracks auto-inserted dishes. Survives app restart and sync.
- **`PlanRepository.surpriseMe(year, week)`**: gathers empty days, fetches candidates with last-planned dates, calls `selectSurpriseDishes()`, inserts via `addDishes(autoAssigned: true)`.
- **Scope (FR-42, 09/10/2026)**: `selectSurpriseDishes(scope:)` / `surpriseMeWindow(days, scope:)` narrow the pool to a `DishScope` first, **default `mine`**. Without it, "never planned sorts first" meant one of ~3.9k never-cooked imports instead of a rotation of the family's dishes. The UI asks with a one-tap sheet (`_SurpriseScopeSheet` in `plan_screen.dart`), remembering the last choice per device (`kSurpriseScopePrefKey`). Candidates carry `seedKey`/`recipeSource`/`isFavorite`; their defaults describe a hand-created dish, so old callers/tests see "mine".
- **`PlanRepository.undoSurpriseMe(year, week)`**: deletes `plan_day_dish` rows where `auto_assigned = true` within the week.
- **`PlanRepository.watchHasAutoAssigned(year, week)`**: stream for showing/hiding the undo button.
- **UI**: plan screen (`lib/ui/plan/plan_screen.dart`) — "Sorprendimi" button (wand icon) + "Annulla" (undo, shown when auto-assigned dishes exist). Snackbar for partial fill warning.

---

## "Cosa posso fare?" (FR-38, Requisiti 0.8.3)

A mode of the dish catalog: pick the ingredients you have, see the dishes that use them, ordered by coverage. Comparison is binary (no quantities, FR-38.2). q.b. ingredients count as always available (FR-38.3). The catalog filters apply on top (FR-38.5).

- **Pure logic**: `lib/core/what_can_i_make.dart`, tested, with no drift types (same style as `dish_filter.dart`).
  - `CoverageIndex.fromRows` builds `dishId → non-q.b. ingredient ids`. The q.b. rule lives here, not in SQL.
  - `rankByCoverage<T>(dishes, index:, selectedIngredientIds:, idOf:, nameOf:, where:)` keeps dishes with ≥1 shared ingredient and ≥1 non-q.b. ingredient. Order: coverage desc (integer cross-multiplication, so 1/3 = 2/6 ties) → fewer missing → name via `normalizeForSearch`, the FR-23 key → id. `where` is the catalog's own filter predicate (AND). The function is generic over the caller's dish type.
  - `hasComparableSelection` tells the UI a q.b.-only selection is "nothing to compare": keep prompting, never "no dish".
- **Data**: `DishRepository.watchCoverageIndex()` is **ONE** query: `dish_id`, `ingredient_id` of every `dish_ingredient` row whose ingredient is in the household's **non-q.b.** set (`ingredient_id IN (SELECT id FROM ingredient WHERE … is_qb IS NOT 1)`, ~34k of the ~42k rows with the full batch; on web each row crosses the SQLite worker boundary). It is household-scoped.
  - **Why `IN` and not a join** (29/09/2026): the join looked up the ingredient of every one of ~42k rows; the `IN` set is evaluated once and the q.b. rows never leave the worker. 74 → 55 ms natively, ~730 ms of worker on the web before.
  - **Inner-join semantics, on purpose**: a row whose ingredient hasn't synced yet is left out, instead of surfacing as a nameless "missing".
  - An unset `is_qb` (nullable PowerSync column) reads as not q.b.
- **Index once, rank in memory**: `DishesScreen` subscribes the index and the ingredient catalog **only in `_openWhatCanIMake()`**. Never at startup: the dish tab's late warm-up (`app_shell`) must not pay for this join. Both are cancelled on exit, on household switch and in `dispose`.
  - Every selection change is a `setState` that re-runs `rankByCoverage` over the in-memory index: **never a query per tap or keystroke**. Measured on the full batch (Dart VM, 28/09/2026): build ~1.7 ms, re-rank 1–2.5 ms, even for a 10-ingredient selection matching 2.169 dishes.
  - `_reloadAfter` re-subscribes the index too, the same deterministic re-entry point the catalog stream uses: a dish's ingredients may have changed in the editor.
- **UI** (`lib/ui/dishes/dishes_screen.dart`): a `FilterChip` "Cosa posso fare?" at the right of the toolbar enters and leaves the mode.
  - Entering opens the picker straight away. In the mode the name `SearchBar` is replaced by `_HaveBar`: removable `InputChip`s plus the "Aggiungi ingrediente" `ActionChip`. q.b. chips are tenue, with the reason in the tooltip.
  - Rows are the normal `_DishRow` plus `_CoverageLine`: "Hai tutto", or "N di M ingredienti · Mancano K", expandable to localized missing names. The expansion is local state, so it doesn't re-rank.
  - The filter sheet hides "Ordina per" in the mode (`showSort: false`), because the order is the coverage. The sort already chosen is kept for when the mode is left.
  - Filters compose through `_matchesFilter`, the **same** predicate as the normal list. The name search does not apply in the mode: its bar is hidden, and an invisible filter would be worse.
  - Tapping a row opens the **dish detail** (`DishDetailScreen`, FR-38.7/FR-40) with the selection passed **by value** (`ownedIngredientIds`): the rows the user has get a check mark. Each result row also has **"Pianifica…"** (FR-43, see "Catalog at scale"). Adding the missing ingredients as **manual items** stays out of scope: they would sum with the generated rows (FR-12) and double-count once the dish is planned.
  - The catalog scope (FR-41, "Miei · Preferiti · Tutti") composes with the mode like the filters.
- **Ephemeral, precisely** (FR-38.6): `_have` lives in the State.
  - It is cleared by leaving the mode, by a household switch (the ids belong to the old catalog) and by an app restart.
  - **A tab switch leaves the mode** (decided with the PO, 28/09/2026). The `IndexedStack` keeps a hidden tab fully alive and tells it nothing: no ticker, focus or visibility change reaches it. So `AppShell` passes `DishesScreen(isCurrentTab: _currentIndex == 1)`, and `didUpdateWidget` resets the mode on true → false. This also stops the index from re-querying on a hidden tab.
    - The parameter is **required** on purpose: with a default, a refactor of the shell back to a `const` list would silently bring the old "survives the tab switch" behaviour back.
    - Opening a dish (editor route) or Settings is **not** a tab switch: both are routes above the shell, and the selection survives them.
  - Ingredients deleted or merged away are pruned from it on the next catalog emission.
- **Picker**: `showIngredientMultiPicker` in the shared `ingredient_picker.dart`. See "Autocomplete ingredient picker" below.
- **Tests**:
  - `what_can_i_make_test` (pure): q.b. exclusion, visibility, ordering, composition with each catalog filter, index read exactly once across selections.
  - `dish_repository_test` group "coverage index (FR-38)": one query, quantities irrelevant, household scope, inner join, nullable `is_qb`, reactivity.
  - `test/ui/what_can_i_make_screen_test.dart` (widget): picker without "create", ranked rows with "Manca N", filters on top, exit forgets the selection, a tab switch leaves the mode, opening a dish does not.
  - BT-290…295 in the browser suite, all 🟡: no data at risk, logic covered by the tests above.

---

## Catalog at scale (FR-39…43, Requisiti 0.9.1, 09/10/2026)

The catalog went from ~40 family dishes to 3,961 recipes; this is the UI catching up. Requisiti §16 has the product reasoning. **All the decisions below, including where they depart from the original brief, were confirmed by the PO on 10/10/2026** — don't "restore" the brief's versions.

- **Row (FR-39)**: `DishRowContent` (`lib/ui/dishes/dish_row_content.dart`) is the **one** dish-row renderer, shared by the catalog and the plan's picker: name, portata/difficoltà/tempo chips (portata tags only — archived "attributo" tags stay hidden), recency **only when non-null**, no source chip.
- **Detail (FR-40)**: `DishDetailScreen` (`lib/ui/dishes/dish_detail_screen.dart`), a route above the shell. **Row tap → detail → "Modifica" → editor**; the FAB still opens the editor directly. Shows the source chip, base-4 ingredients (`DishRepository.watchIngredientLines`, a join driven by `WHERE dish_id`), recency (`watchLastPlannedDate`) and the recipe link through `parseRecipeUri` (an invalid URL shows no link row at all). Manual subscriptions, not StreamBuilders, so re-subscribing after the editor keeps the last values on screen; if the dish was deleted from the editor, the detail pops too. The catalog's `_reloadAfter` wraps the detail push.
- **"Pianifica…"**: `planDishFromCatalog` + `showPlanDaySheet` (`lib/ui/plan/plan_day_sheet.dart`): the plan window containing today (`planWindow` + the degrading `weekStartDay()`), each evening with its dishes, past days disabled, forward navigation only. `PlanRepository.planDish(day, dishId)` = `ensurePlanDay` (default guests via the degrading reader) + `addDishes`; returns false when already on that dinner.
- **Scope (FR-41)**: `lib/core/dish_scope.dart` (pure). `DishScope { mine, favorites, all }`. **"Miei" = starred OR hand-created (`seed_key` null) OR no source OR source `famiglia`** — i.e. everything except the imported library (seed_key + a site). This widens the brief's `source IS NULL OR famiglia`: a dish typed in by hand and labelled "GialloZafferano" is still the family's own. One three-segment control (`DishScopeBar`), not "Miei · Tutti" + a "Preferiti" chip: favorites ⊂ mine made two chip combinations identical. Per-device preference `kDishScopePrefKey`, **shared** by catalog and picker, default `mine`; `loadDishScope`/`saveDishScope` swallow storage errors. When the scope empties a non-empty "Tutti" result, both screens offer "Cerca in tutti".
- **Favorites (FR-41)**: `DishRepository.setFavorite`. Star on the catalog row (replaces the chevron; optimistic override map, dropped when the stream shows the stored value) and on the detail.
  - ⚠️ **A write through a PowerSync view does not make drift re-emit by itself.** The UPDATE runs in the view's `INSTEAD OF` trigger, SQLite reports 0 changed rows, and drift's `update`/`delete` notify only when `rows > 0` (drift 2.34, `update.dart`). In the app the PowerSync → drift bridge re-emits later; until then a `.watch()` shows the old row. So **never confirm a local write by waiting for a stream**: the detail's star re-reads with `getDish` (without it the star flicked back — `dish_detail_screen_test` fails if the re-read is removed). Pinned by `catalog_at_scale_repository_test` ("does NOT re-emit by itself"). Very likely the same root cause as the catalog's "doesn't re-emit on local create/delete" (`_reloadAfter`), not yet proven.
- **Picker parity (M4)**: `DishPickerScreen` uses `watchAllWithTagsAndLastPlanned()` (created once per household), the shared `showDishFilterSheet` (`lib/ui/dishes/dish_filter_sheet.dart`, extracted from the catalog), the scope bar and `DishRowContent` inside a `CheckboxListTile` (rows stay `checkbox` for the browser suite). No "Cosa posso fare?".
- **Plan + check what you have (FR-43)**: `ListRepository.planDishCheckingOwned(dishId, day, ownedIngredientIds)` — the **one** operation that owns the order: read-only baseline (`aggregateList` over the same lines `generate` uses) → `planDish` → explicit `generate()` → `setIngredientChecked`. ⚠️ **The order is the feature**: `staleManualIngredientIds` drops the check of anything that appears or grows, which is exactly what planning does — a check written before the regeneration is wiped (here or by the Lista tab's auto-regen). **Only an ingredient this dish brings onto the list is checked**; one already needed by another dinner stays unchecked (checks are per ingredient — checking it would hide the other dinner's need) and the SnackBar says so. The selection is read, never stored. Regression: `list_stale_checks_test` group F (F2 is the trap itself).
- **Tests**: `dish_scope_test`, `surprise_me_test` group "scope", `catalog_at_scale_repository_test` (on the real PowerSync shape), `list_stale_checks_test` group F, widget tests `dish_detail_screen_test`, `dish_picker_screen_test`, `dish_catalog_row_test`; the new reads are in `powersync_query_plan_test`. BT-306…314.

## Recurring / "Sempre in lista" (FR-28/29, v0.7)

Ingredients marked `always_in_list` appear in every shopping list regardless of the menu.

- **Schema** (migration `00014`): `ingredient.always_in_list` (BOOLEAN DEFAULT false), `ingredient.default_qty` (REAL nullable). New table `list_recurring_exclusion` (id, shopping_list_id, ingredient_id, household_id, created_at) for per-week suppression.
- **Aggregation**: recurring ingredients are fed as synthetic `ListLineInput` with `guests: 4` (identity scaling: `scaleQty(qtyBase4: x, guests: 4) = x`). They pass through `aggregateList()` unchanged — if the same ingredient also comes from the plan, quantities sum naturally (FR-12). The pure `list_generation.dart` module is NOT modified.
- **Plan hash**: combined hash of plan-derived lines + recurring lines. `watchPlanHash()` reacts to both plan table changes and `ingredient.always_in_list` / `default_qty` changes.
- **Exclusion on the global list** (FR-29 v0.7.1): `ListRepository.excludeRecurring(listId, ingredientId)` inserts into `list_recurring_exclusion` on the single global list. The exclusion **persists across regenerations** and is cleared only by "Reset spesa" (`resetChecks`, FR-31). `includeRecurring()` deletes the exclusion row.
- **UI**: ingredient form (`lib/ui/settings/ingredient_form.dart`) — "Sempre in lista" toggle + conditional default qty field. Ingredient catalog — "Ricorrenti" filter. List screen — "ricorrente" label on recurring items; "Escludi dalla lista" action in row bottom sheet.

---

## Autocomplete ingredient picker (D3, v0.7 → shared v0.7.1)

The catalog autocomplete primitive lives in `lib/ui/widgets/ingredient_picker.dart` (`IngredientPicker` + `showIngredientPicker`), shared by the dish editor (add ingredient to a dish) and the shopping list (add a manual item from the catalog, FR-13). It provides:

- **Search**: diacritics-insensitive substring matching on the localized display name, via `removeDiacritics()`.
- **Fuzzy matching**: when creating a new ingredient, a Levenshtein distance check (threshold ≤ 2) finds similar existing entries and warns the user before creating a potential duplicate.
- **Anti-duplicate**: creating a new ingredient is a deliberate action. If similar ingredients exist, a confirmation dialog lists them and the user must tap "Create anyway".
- **No unit field on dish row**: the ingredient row in the dish editor inherits unit/qb from the catalog entry. Selecting an existing ingredient references the existing entry (no new catalog rows).
- **Multi-select form** (`showIngredientMultiPicker`, FR-38): used by "Cosa posso fare?". It has the same list and search, but rows are checkboxes and the sheet stays open. It adds a clear (✕) button to the search and an "Aggiungi (N)" confirm that returns the ingredients in the order they were checked. It does **not** offer "create new ingredient": you can only *have* what the catalog knows, and a new entry is in no dish. `repo` is therefore optional on `IngredientPicker`; the single-select `showIngredientPicker` still requires it and is unchanged.

---

## Localization (L1 + L2)

**L1 — UI i18n (it/en/da).** All UI strings externalized via `flutter_localizations` + `intl` + `gen-l10n`. ARB files in `lib/l10n/` (source: `app_it.arb`). Generated code in `lib/l10n/generated/`. Run `flutter gen-l10n` after editing ARB files.

- **Locale provider**: `lib/core/locale_provider.dart` — `LocaleNotifier` backed by `SharedPreferences`. Per-device, NOT synced. Two phones in the same household can use different languages.
- **Language selector**: Settings screen → Language. Hot-swap via `ListenableBuilder` on the notifier; no restart needed.
- **Enum labels localized**: `lib/core/l10n_enums.dart` — extension methods `localizedLabel(AppLocalizations l)` on `Unit`, `Difficulty`, `TimeEstimate`. Reparti: `localizedReparto(String? dbKey, AppLocalizations l)`.
- **Numbers locale-aware**: `formatQty()` in `lib/core/qty_format.dart` now takes a `locale` parameter. Comma in it/da, dot in en.
- **Weekday/month names**: use `intl` `DateFormat.EEEE(locale)` / `DateFormat.E(locale)` / `DateFormat.MMM(locale)` — no hardcoded names.
- **System always metric**: no unit conversion. The `Unit` enum and its `dbValue` are language-neutral; only the display label is translated.

**L2 — Localizable seeded content.**

- **Schema**: `seed_key TEXT` and `name_modified BOOLEAN DEFAULT false` on both `ingredient` and `dish` tables (migration `00011`, drift, PowerSync schema).
- **seed_key**: stable kebab-case slug assigned to each seeded entry. User-created entries have `seed_key = null`. Syncs across devices.
- **Translation bundle**: `assets/seed_translations.json` — `{ "seed-key": { "it": "Nome", "en": "Name", "da": "Navn" } }`. Contains full it/en/da coverage for every seed_key (verified by `seed_integrity_test`).
- **Display-time resolution** (`lib/core/seed_name_resolver.dart`): `SeedNameResolver.instance.resolve(storedName, seedKey, nameModified, locale)` — returns translated name for seeded items, stored name for user-created/modified items. Loaded at bootstrap.
- **Reactive on locale change**: seeded names are resolved at *display* time (not stored per-language), and every render site passes the current locale from `context` (`ingredientDisplayName`/`dishDisplayName` in `lib/core/display_name.dart`, wired through all screens). Because the language picker hot-swaps via `ListenableBuilder` on `LocaleNotifier`, switching language re-runs `resolve()` and the ingredient/dish names re-translate live — no restart, no data write. The aggregation identity is the UUID (below), so this can never merge or split list rows.
- **"Edit disconnects" rule**: when the user renames a seeded ingredient, `name_modified` is set to `true` in `IngredientRepository.update()`. The item stops auto-translating. Editing category/unit/qb does NOT disconnect.
- **Aggregation identity**: shopping list aggregation and dish→ingredient references use `id` (UUID), never the display name string. Language changes cannot break or merge list rows.
- **Dish names are deliberately NOT translated** — product decision, not a gap. The catalog is Italian cooking: "Pasta alla Norma" is the name of the dish in every language, and an English or Danish rendering would be worse, not better. The translation bundle covers **ingredients only** (they're shopping-list entries, where the local word is what you need at the supermarket). Don't "complete" the coverage by adding dish keys.
- ⚠️ **The seed_key namespace is SHARED between ingredients and dishes**, and the decision above is what makes that dangerous. `assets/seed_translations.json` is one flat `key → {it,en,da}` map and `SeedNameResolver.resolve()` has no type dimension, so a **dish** whose `seed_key` equals an **ingredient's** picks up the ingredient's translation and gets renamed in en/da — the dish "Brodo vegetale" would display as "Vegetable stock". It is invisible in Italian, where the stored name and the translation coincide, which is exactly why this needs a tripwire and not a review. Guarded by `seed_integrity_test` ("no recipe seed_key collides with an INGREDIENT seed_key"); `tool/gz_import.dart` drops colliding recipes at generation time. If dish translations are ever wanted after all, give this map a type dimension **first**.
- **Seed CSV**: `assets/seed_ingredienti.csv` now has a `seed_key` column. `seed_catalog.dart` writes it on insert.
- **Seeding guard**: `household.seeded_at` — once set, the catalog seed never re-runs (not on restart, not on paired device). The check is `count > 0 || seededAt != null`.
- **Startup backfills** (idempotent, run in `app_scope` or bootstrap): `backfillSeedKeys()` — matches existing ingredients by Italian name to assign `seed_key` for pre-L2 entries. `backfillRoundingKind()` — fills NULL `rounding_kind` from the unit enum (fixes q.b. items seeded before the fix).
- **Helper**: `lib/core/display_name.dart` — `ingredientDisplayName(ing, locale)`, `dishDisplayName(dish, locale)`.

---

## Open points (flag, don't decide on your own)

### Outstanding security config (manual — dashboard only, no code)
These are **not done**. They cannot be applied from the repo; they are Supabase/PowerSync dashboard changes. Do them before any use beyond the trusted family circle. Log the outcome (date + confirmation) here when completed.

- **P1.2 — JWT asymmetric (JWKS) migration** — status: ⛔ NOT DONE. Follow `docs/auth_jwt_migration.md`: switch Supabase JWT from the shared HS256 secret to asymmetric ES256, configure PowerSync to verify via the JWKS endpoint, then **rotate and remove the shared secret**. Acceptance: PowerSync verifies tokens via JWKS; the shared secret is configured nowhere; a clean device reaches "Connected" with no auth errors. *(Record here: date + "Connected OK on clean device".)*
- **P1.3 — Anti-abuse on anonymous sign-in** — status: ⛔ NOT DONE. Enable CAPTCHA/attestation on anonymous sign-in in Supabase Auth and verify platform rate limits. This is the **prerequisite that makes the P1.1 pairing throttle actually effective** (without it, an attacker mints fresh device identities for free and sidesteps the per-device lockout). Acceptance: anonymous sign-in requires CAPTCHA/attestation; documented choice + date here. ⚠️ **Supabase CAPTCHA also guards password sign-in**, so enabling it turns the PowerSync keep-alive red (`captcha_failed`). Redesign the keep-alive's sign-in in the same change (`docs/powersync_keepalive.md`, "CAPTCHA").

### Resolved
- "Copy previous week" onto a non-empty week (FR-19): the user chooses **replace or add** at copy time.
- Removing a tag in use (FR-14): **protected** (blocked if in use, shows the count), consistent with FR-17.
- Legacy JWT authentication: HS256→ES256/JWKS migration **guide** written in `docs/auth_jwt_migration.md` (dashboard config only, no code changes). ⚠️ The guide exists but the **config is not applied** — tracked as P1.2 under "Outstanding security config" above.
- Ordering the list by aisle: **fixed list** of aisles in `lib/core/reparto.dart`, nullable `ingredient.category` field (migration `00003`); the shopping list is grouped by aisle in the order of the in-store route.
- Whether the course is mandatory: **stays optional** (product decision). A dish can be saved without a course.
- Shopping list only ever showing the current week, with no way to shop ahead for next week (FR-32): resolved by capping List screen browsing at **one week in the future** (perishables make further-ahead planning pointless), not open-ended navigation like the plan screen's history.

---

## Test infrastructure

- **Unit tests** in `test/`: organized by layer (`test/core/`, `test/data/`, `test/ui/` for widget tests, root-level).
- **`AppDatabase.forTesting(connection)`**: constructor that takes any drift `QueryExecutor` (typically in-memory SQLite). No PowerSync, no sync bridge. Allows testing repository logic with a real schema minus PowerSync's table management.
- **Widget tests with a database** (`test/ui/`, since FR-38): wrap the screen in `AppScope(database: AppDatabase.forTesting(NativeDatabase.memory()), …)` + `MaterialApp(theme: forkastLightTheme, …)`. The theme is required: screens read the `ForkastTokens` extension.
  - ⚠️ A drift read started by a tap — typically a one-shot `watchAll().first`, like the picker's catalog — completes on the **real** event loop, not in the tester's fake-async zone. `pumpAndSettle` alone never sees the result, and the test fails with "0 widgets found" as if the UI were broken. Yield with `tester.runAsync(() => Future.delayed(…))` first.
  - A **chain** of reads (the dish editor's preload) needs one real turn per link, alternated with pumps. The `settle` helper does that in a bounded loop: it stops when nothing is loading and no frame is scheduled, and fails in about a second otherwise. It always runs a few rounds first, because a pushed route shows its spinner only from its first frame. Never hand a loading screen to a bare `pumpAndSettle`: it grinds to its fake 10-minute timeout, minutes of real time, and fails far from the cause.
  - `tester.pageBack()` finds the back button by the **English** tooltip "Back". In the Italian-locale tests, tap `find.byType(BackButton)` instead.
  - Don't run two `flutter test` processes at once on Windows: they fight over `build/native_assets/windows/sqlite3.dll`, and the tool crashes with `PathAccessException`.
  - End each test by unmounting (`pumpWidget(SizedBox())` + a pump), so drift's cancelled streams close before teardown.
- **Key test suites**: `scaling_test` (rounding/rescaling), `list_generation_test` (aggregation), `list_repository_test` (global list: horizon `date ≥ today`, catalog-manual aggregation FR-13, reset+recurring FR-29/31, override/checks, audit-log FR-34 scope + retention cap), `list_view_test` (hide-checked view filter FR-32/33), `list_stale_checks_test` (spunte/rimozioni obsolete alla rigenerazione: fabbisogno cresciuto, riga rientrata, riga uscita — e il caso in cui la spunta deve invece persistere; gruppo F: «Pianifica…» da «Cosa posso fare?», FR-43, compresa la trappola dell'ordine), `week_test` (`isPlanDayInHorizon`), `ingredient_rules_test` (FR-16/17/18), `plan_repository_test` (copy week), `tag_repository_test` (protected deletion), `powersync_connector_test` (fatal error classification), `seed_catalog_test`, `seed_name_resolver_test`, `display_name_test`, `qty_format_test`, `dish_repository_test` (CRUD + recipe_url + the FR-38 coverage index), `household_repository_test` (settings), `ingredient_filter_test` (combined filters), `dish_filter_test` (dish catalog filters incl. the FR-35 source filter — also the state "Sorprendimi" reuses), `what_can_i_make_test` (FR-38 coverage ranking: q.b. excluded, zero-match and all-q.b. dishes hidden, coverage → missing → name → id order, composition with every catalog filter, index built once across selections), `what_can_i_make_screen_test` (widget, `test/ui/`: the FR-38 mode end-to-end on an in-memory database), `dish_catalog_row_test` (widget, `test/ui/`: FR-39 row — no "mai", no source chip, recency kept when planned, source still in the filter sheet; FR-41 scope default/persistence, row star, "Cerca in tutti"), `dish_detail_screen_test` (widget, FR-40: card content, link allowlist, star that must not flick back, "Pianifica…" into a Sunday-start window with default guests, "Modifica"), `dish_picker_screen_test` (widget, M4 parity: scope + shared preference, shared filter sheet, checkbox rows), `dish_scope_test` (FR-41 "Miei" rule, scope ⊂ relations, composition with filters), `catalog_at_scale_repository_test` (favorites, detail reads, `planDish`, Sorprendimi scope — on the real PowerSync shape), `recipe_source_test` (FR-35 vocabulary: canonicalization, extensibility, labels), `surprise_me_test` (P14 selection logic + FR-42 scope), `last_planned_test` (P13 weeksAgo), `seed_integrity_test` (cross-checks the committed `assets/seed_*.csv` + `seed_translations.json` **and** `assets/import_ricette*.csv`: valid units/reparti/enums, no duplicates, mapping↔catalog↔dish name integrity, quantities plausible for the ingredient's unit (no grams on a `pz` ingredient), full it/en/da translation coverage, and the recipe batch run through the real import validator with an empty local catalog — reads the real asset files from disk), `seed_dishes_test` (dish importer: logic, idempotency, portata reuse, real-asset end-to-end with 0 unresolved ingredients), `import_recipes_test` (FR-36 CSV recipe import: no duplicates on re-run, base-4 rescale from `dosi_per`, missing ingredient created once, two devices → identical deterministic ids, and the explicit-failure contract), `powersync_query_plan_test` (queries against the real PowerSync shape — JSON views + expression indexes built from `forkastSchema` by `test/support/powersync_shape.dart` — with the shipped batch loaded: no repository read may scan `dish_ingredient`; born from the LEFT JOIN usage count that cost ~27 s per run on the web), `test/tool/*` (FR-37 generator + crawler: Danish grammar — units, fractions, weight hints, compound lines, sections; seed-key namespacing with every shipped GZ key recomputed; water/tool skipping; `--apply` preserving other sources' rows; robots.txt, sitemaps, politeness, extraction on both sites' markup; the report's rounding preview pinned to `roundForUnit`; `mapping_integrity_test` over every committed per-source mapping).
- **Keep-alive client tests** (Node, not `flutter test`): `node --test scripts/powersync_keepalive.test.mjs` — fake `fetch`, no network/secrets; pins the three-request read-only conversation, the zero-bucket assertion, timeouts and secret redaction. Also the `unit` job of `powersync-keepalive.yml`.
- **Browser test suite** (manual): `docs/Forkast_Browser_Test_Suite.md` — E2E checklist for the deployed web app. Covers infra, sync, reactivity, calculation, two-layer list, localization, pairing, deletion, ingredient constraints, dish filters, "Cosa posso fare?" (FR-38), plan navigation/copy/guests, reparti. See Manutenzione section below.
- **Automated smoke set** (Playwright): `test/browser/` — automates SM-1…SM-16 + BT-06/07/08 of the browser suite against the **deployed** app. Since 04/08/2026 it includes **`pairing.spec.ts`** (SM-15/16): two browser contexts in one run = two real devices — A bootstraps and mints the code, B redeems it via the `?code=` deep-link, then data propagation is asserted in BOTH directions **without ever reloading** (a reload would mask a mute PowerSync→drift bridge). It automates BT-53/53b/53c/53d/53e/54 — the whole 04/08 incident class (pairing broken since v0.7.1, poisoned post-pairing queue, re-seed livelock, cross-device reactivity). Its paired household has 2 memberships + the `[QA]` marker: `cleanup_qa_households.sql`'s predicate was raised to **≤ 2 memberships** on purpose (the `[QA]` marker remains the real discriminator). Node/TypeScript, not `flutter test`; run with `cd test/browser && npm ci && npm test`. Key points:
  - **It is the same content as the doc's SMOKE SET table, written twice** — the test titles carry the IDs (`SM-7 — …`) so the generated report reads like that table. Adding a 🔴 case to the doc without adding it here makes the smoke set lie about its coverage; keep the two in sync (the rule is stated in the doc's Manutenzione section).
  - **Flutter/CanvasKit has no DOM to select.** `fixtures/forkast.ts` → `enableSemantics()` clicks the hidden `<flt-semantics-placeholder>` (searching shadow roots) to make Flutter emit its `<flt-semantics aria-label="…">` tree; only after that do `getByRole`/`getByText` work. **If a Flutter release changes that markup, this is the single point to update** — the failure is explicit, not a mute timeout.
  - **Calibrated against the live app (2026-07-29): 16/16 green** (SM-13 included, once migration `00024` was applied). The semantics conventions the selectors depend on are documented in the header of `smoke.spec.ts` and tabulated in `test/browser/README.md`. The non-obvious ones: the bottom nav is a `tablist`/`tab`, **not** buttons; FABs and icon-only buttons have **no accessible name** (no `tooltip`), so they're located as "button with no text" or by position; text fields don't inherit `labelText` as an accessible name and **`fill()` only works on autofocused fields** — everywhere else Flutter never receives the text and it vanishes on the next rebuild, so use `typeInto()` (real click + key events); dish-picker rows are `checkbox` while catalog rows are `button`; a dish inside a dinner and the Lista rows expose their name as `aria-label`, invisible to `getByText` (helper `semAny()`); snackbars live in a live region **outside** the `flt-semantics` tree.
  - **Positional input locators need an explicit sync point.** `textField(page, n)` / `locator('flt-semantics > input').last()` match an element that *already exists*, so Playwright waits for nothing and types into the screen underneath if the new sheet isn't mounted yet. This passes locally and fails on a slower CI runner — exactly how SM-7 broke on its first GitHub run (the stamp landed in the dish editor's recipe-URL field instead of the picker's search). Use `attendiFoglio()` (asserts zero `searchbox` — Flutter removes the screen below from the semantics tree when a modal is up), or target the new surface by role, or assert an input **count** (the dish editor goes 2 → 3 inputs when an ingredient row is added; it does *not* expose the ingredient name in semantics). Same rule for the "unnamed button" helpers: scope them to their container — on the day screen the last unnamed button is the dish-remove ✕, not the guests `+`, so an unscoped stepper click deletes the state the test is verifying.
  - `.github/workflows/browser-smoke.yml` runs on **`workflow_run`** after a successful `Deploy web to Cloudflare Workers` (plus `workflow_dispatch`, with `url` and `cleanup` inputs). It never blocks the deploy — that already happened. Mechanics worth not "simplifying" away: the test step is `continue-on-error: true` and the single gate is the final **"Esito"** step, which is why `report.mjs` exits 0 even on failures (`--fail-on-error` restores gate behavior for local use) — otherwise one failure paints two steps red and marks the summary as an error. `npm ci` has **no** `npm install` fallback: a silent fallback could install a `@playwright/test` different from the one `playwright install` fetched browsers for, and that mismatch surfaces as red tests, not as an install error.
  - **Every run creates a new household** on the Supabase project the build points at (virgin profile ⇒ new anonymous user ⇒ real bootstrap — which is exactly what BT-01/SM-5/SM-6 need to observe), plus a `[QA]`-prefixed ingredient and dish. Cleaned up by `scripts/cleanup_qa_households.sql` (below); a staging target is still preferable.
  - **Recipe batch = a SAMPLE by default** (10/10/2026, `test/browser/fixtures/campione.ts`). Each virgin household used to import the whole FR-36 batch (~50k rows), which went through PowerSync on upload, on every device's sync-down and again at cleanup — a few runs exhausted the Free plan's quota. `openApp` now `context.route()`s the two import CSVs and serves the **deployed** files filtered to 4 recipes per `recipe_source`, picked by hash of `seed_key` (deterministic: a red run reproduces). The app is unchanged and no switch is reachable in production. ⚠️ **Both CSVs must be filtered together**: the validator rejects ingredient rows of a recipe not in the batch, and `importRecipesSafely` swallows it — a one-file filter would import zero recipes silently; `waitForRecipeImport` reports the cause. **Full volume is a flag, never a code change**: repo variable `BROWSER_SMOKE_SEED=completo` (default of the automatic run), input `seed` of the manual run, or `FORKAST_SEED=completo` locally; any other value throws. The report states the mode — a green run on the sample says nothing about scale. Run the full mode before releases touching queries, streams, import or sync: volume is what exposed the four July bugs (see the FR-36 cap note). BT-315.
  - **QA household cleanup**: `scripts/cleanup_qa_households.sql`, run as the workflow's last step (`if: always()` — a failed run still leaves a household) via the existing `SUPABASE_DB_URL` secret. Deletes only when **all three** hold: an ingredient or dish named `[QA]%`, **at most one** membership (a paired family household has ≥2, so it is excluded by construction), and age > `min_age_hours` (default 2). The age guard means **a run never cleans its own household**, only the previous backlog — that is what makes concurrent runs safe. Two safety nets, both regression-tested locally: a `max_delete` cap (default 50) that aborts rather than emptying the family DB if the predicate ever widens, and a **tripwire** that aborts naming any `public` table with a `household_id` column missing from the delete order. **No `household_id` FK has `ON DELETE CASCADE`** (00001), so the order is load-bearing: it mirrors `tests.household_tables_delete_order()` in `supabase/seed.sql` — list_* before `shopping_list` and before `ingredient` (the `ingredient_id` FKs are NO ACTION, not CASCADE), `dish_ingredient`/`dish_tag` before `dish`/`tag`/`ingredient`, the plan chain bottom-up, then `membership`/`pairing_code`, then `household`. A new `household_id` table must be added to **both** lists. Known gap: a run that dies **before SM-5** creates no `[QA]` marker, so its household survives and needs manual removal — deliberate, since a looser heuristic could delete a real user's freshly bootstrapped device.
  - **BT-07 filters `[Report Only]` with a SPACE**, not the header's hyphenated `Report-Only`. That's Chrome's console prefix for a report-only CSP violation; a hyphen-only filter matches nothing and the case fails on the still-open `connect-src` → `fonts.gstatic.com` violation that the doc itself documents as open.

---

## Test RLS (pgTAP)

Dart tests run against in-memory SQLite (`AppDatabase.forTesting`), which has no RLS engine at all — they cannot see a policy regression. RLS is Forkast's actual access-control boundary (anon key is public; identity is an anonymous Supabase user, so `authenticated` ≈ "all of the internet" — see "Security hardening" above), so it gets its own suite: **pgTAP**, running against a real local Postgres via the Supabase CLI, in `supabase/tests/`.

### Running locally

```bash
supabase start       # local Postgres + auth in Docker (first run pulls images)
supabase db reset    # applies supabase/migrations/** in order, then supabase/seed.sql
supabase test db     # runs every supabase/tests/*.sql file via pg_prove
```

Requires Docker running and the Supabase CLI installed. Fully local/offline — no project link, no `SUPABASE_ACCESS_TOKEN`, cannot touch the hosted project.

### What's there

- **`supabase/config.toml`**: CLI scaffold. This repo's Supabase project was set up by hand (migrations pasted into the dashboard SQL Editor, per `docs/setup.md`) and never had one before; `db.major_version` here is a default (15) — confirm it matches Dashboard → Settings → Infrastructure and correct if not. **Auth section (07/10/2026)** mirrors the hosted project's *intended* auth config: `enable_signup = true` (anonymous sign-in checks that same flag), Email on (the keep-alive identity), and `[auth.hook.before_user_created]` wired to `public.hook_before_user_created`. The local stack can therefore exercise the sign-up hook end to end with curl against `127.0.0.1:54321`. CLI `2.109.1` accepts the hook key; `supabase start` with it was verified.
- **`powersync` publication bootstrap** (tail of `00001_initial_schema.sql`): a guarded `DO $$ … CREATE PUBLICATION powersync FOR TABLE … $$` for a from-scratch database. Needed because `00014_surprise_me_and_recurring.sql` does `ALTER PUBLICATION powersync ADD TABLE list_recurring_exclusion`, but no migration otherwise creates that publication — on the hosted project it was created once, out-of-band, by PowerSync's own connect-a-Postgres-source flow (see PowerSync's setup docs), never tracked here. Without this bootstrap, `supabase db reset` fails at 00014 on any clean database. Purely additive (`EXCEPTION WHEN duplicate_object`-guarded) and a no-op against the hosted project, where the publication already exists. **It lives at the end of `00001_initial_schema.sql`, not in its own file:** a separate `00001_powersync_publication.sql` shared migration version `00001` (the CLI derives a version from the leading digits before the first `_`), which made `supabase db reset` violate `schema_migrations`'s PK and `supabase db push` reject the file as out-of-order. Folding it in removed the collision (see `docs/db_migrations_ci.md`).
- **`supabase/seed.sql`**: the `tests` schema — `tests.login_as(device_uuid)` / `tests.login_as_anon()` / `tests.logout()` (GUC-based device impersonation: sets `request.jwt.claims` so `auth.uid()` resolves, plus `SET LOCAL ROLE`, both transaction-scoped so they unwind for free on each test file's own `ROLLBACK`); two fixture households (A/B) with devices, each with a full FK chain across every `household_id` table; `tests.household_tables()` — the table list Group 3 loops over.
- **`supabase/tests/00_sanity.sql` through `05_pairing_hardening.sql`**: Groups 0–5 — meta-tests (every table has RLS enabled; the suite itself isn't silently running with RLS bypassed), P0.1 (`pairing_code` had no RLS), P0.2 (`membership` self-join bypass), per-table household isolation (table-driven), P2.1 (membership anti-escalation trigger), P1.1 (pairing brute-force throttle). Each file is a self-contained `BEGIN…ROLLBACK`.
- **`10_no_membership_sees_nothing.sql`** (Group 10, plan 36): an `authenticated` identity with **no membership** (`device_stranger`) sees zero rows, **unfiltered**, on `household`, `membership` and every `household_tables()` table, and `auth_household_ids()` is empty for it. The meta checks prove the rows exist. Groups 2/3 don't cover this: they filter by a fixture household and skip `household`. It is the RLS half of the PowerSync keep-alive's "no household" invariant. It uses the `tests.count_all(table)` helper in `seed.sql`.
- **`11_signup_hook.sql`** (Group 11, plan 11): `public.hook_before_user_created` (migration `00028`). Anonymous payloads pass; email/phone/OAuth payloads and payloads missing the flag get 403 without raising. Only `supabase_auth_admin` may EXECUTE it; `authenticated` gets 42501. The dashboard wiring is invisible from Postgres (BT-305).

### Rules for future changes

- **Every new `household_id` table** needs an entry in `tests.household_tables()` **and `tests.household_tables_delete_order()`** (and, if it has any non-trivial NOT NULL/FK columns, a branch in `tests.sample_insert_sql()` — see that function's header comment for why a bare table name isn't enough), plus **a fixture row in `tests._seed_household()`** (Part B asserts the owner sees `> 0` rows) — or an explicit, documented exclusion (like `pairing_code`/`pairing_attempt`, which are deny-all and covered by Groups 1/5 instead). **You must also bump `SELECT plan(...)` in `supabase/tests/03_household_isolation.sql`**: it is `(5 + 4) × N tables`, so each added table is `+9` (a stale plan fails pg_prove with "Bad plan" even though every assertion passes — this is exactly how `list_event` first went red). The client-role DML grant in `seed.sql` is `ON ALL TABLES IN SCHEMA public`, so a new table is auto-covered; a new **deny-all** table (RLS + `REVOKE`, like the pairing ones) must be **added to `seed.sql`'s `REVOKE` line** or the grant will re-open it.
- **Asserting a denial in pgTAP:** use `throws_ok(sql, '42501', NULL, 'description')` — the **4-arg** form. `throws_ok(sql, '42501', 'description')` (3-arg) treats the 3rd argument as the expected error *message*, not the test name, so it fails against the real Postgres message. `throws_like(sql, '%pattern%', 'description')` is different — its 3rd arg *is* the description (used in Groups 4/5 to match a `RAISE`d text like `membership_immutable_field`).
- **A missing `WITH CHECK` is not always silently permissive.** For `FOR ALL`/`FOR UPDATE` policies, Postgres defaults an omitted `WITH CHECK` to reuse the `USING` expression (confirmed against the Postgres docs) — so this shape is mostly a consistency/defense-in-depth gap, not automatically an active hole (this is why `00019`'s fix is annotated "no app path issues UPDATEs on this table"). The genuinely dangerous shape is a **`FOR INSERT`-only policy with no `WITH CHECK` at all** — that one really does default to `WITH CHECK (true)`, fully permissive. None currently exist; Group 0 doesn't yet have an automated tripwire for this specific shape (checking `pg_policies` for a NULL `with_check` on an insert-only policy) — worth adding if a new table's policies are ever split per-command.
- **Resolved duplicate-version footgun**: there used to be two pairs of files sharing a migration version — `00001_initial_schema` + `00001_powersync_publication` (both `00001`) and `00006_bootstrap_household` + `00006_fix_infinite_recursion` (both `00006`). The CLI derives a version from the leading digits before the first `_` and requires it unique, so with pinned CLI `2.109.1` this made **both** DB workflows fail: `db reset` violated `schema_migrations`'s PK, `db push` rejected the extras as out-of-order. Fixed by removing the two duplicates: the publication bootstrap was folded into the tail of `00001_initial_schema.sql`, and the dead `00006_bootstrap_household.sql` (never applied to the hosted project — `docs/setup.md`'s manual history skips it — and superseded by `00007`'s `CREATE OR REPLACE` + `00013`'s `DROP FUNCTION`+recreate) was deleted. **Rule stands: never reuse a migration number / never add a second file sharing an existing prefix** — prefer `supabase migration new` (timestamped). If a CI reset ever goes red on ordering, this is the first thing to check.
- **Effective migration order on a clean `supabase db reset`**: 00001 (`00001_initial_schema`, now including the publication bootstrap at its tail) → 00002 → 00003 → 00004 → 00005 → 00006 (`00006_fix_infinite_recursion`) → 00007 → ... → 00021 → 00022 → 00023 → 00024 → 00025 → 00026 → 00027 → 00028 → 00029. `00029_dish_is_favorite` (FR-41, 09/10/2026) is a single additive `ALTER TABLE dish ADD COLUMN IF NOT EXISTS is_favorite BOOLEAN DEFAULT false`, same shape as `00025`: no new table, no RLS/publication change, so Group 3's plan and `seed.sql` are unchanged and it needs no new pgTAP group. Added without a local Docker run — **confirm on the next `db-tests` run**. ⚠️ Deploy ordering: it must land before the client that writes `is_favorite` (see "Deploy ordering"). `00028_hook_block_non_anonymous_signups` only creates the `before_user_created` hook function plus its grants: no table, no RLS or publication change, so Group 3's plan is unchanged. It is pinned by Group 11. **Verified locally 07/10/2026: the full reset (00001…00028 + `seed.sql`) applies clean and the suite is green at 228 tests over 12 files** (Groups 10/11 added 47). `00027_fix_seed_qty_units` is a **data** migration, not a schema one: it repairs the seeded `dish_ingredient` rows whose quantity was written in the wrong unit (the "250 pz di peperoni" bug, 08/08/2026 — the CSV fix alone cannot reach an already-seeded household, because `seedDishesIfNeeded` skips dishes by `seed_key`). One set-based `UPDATE` keyed on `(dish.seed_key, ingredient.seed_key)` scoped per household, guarded by `qty_base4 IS NOT DISTINCT FROM <valore sbagliato>` so it is idempotent and never overwrites a value the user already changed. No new table, no RLS/publication change → Group 3's plan and `seed.sql` are unchanged and it needs no new pgTAP group; on the empty reset DB it is a no-op. Verified locally end-to-end **up to 00026** (04/08/2026: migrations + `seed.sql` apply clean, full pgTAP suite green at 181 tests incl. Group 9 `09_redeem_list_chain`); `00025_dish_recipe_source` was added without a local Docker run — it is a single additive `ALTER TABLE dish ADD COLUMN IF NOT EXISTS recipe_source TEXT` (no new table, no RLS change, no publication change, `dish` policies are table-scoped, sync rules are `SELECT *`), so Group 3's plan and `seed.sql` are unchanged and it needs no new pgTAP group. **Confirm on the next `db-tests` run.** `00023_dish_seed_key_unique` deduplicates seeded dishes and adds a partial `UNIQUE(household_id, seed_key) WHERE seed_key IS NOT NULL` on `dish` (no new table, so Group 3's plan is unchanged); its dedup DO-block is a no-op on the empty reset DB. Covered by `supabase/tests/07_dish_seed_key_unique.sql` (Group 7, standalone plan). `00024_plan_day_dow_1_7` widens `plan_day`'s weekday CHECK from `0..6` to `1..7` to match the client's `DateTime.weekday` convention (no new table, so Group 3's plan is unchanged); covered by `supabase/tests/08_plan_day_dow.sql` (Group 8, standalone plan of 4). `00021_global_shopping_list` drops `shopping_list.week_plan_id` and adds `list_manual_item.ingredient_id`; the collapse DO-block is a no-op on the empty reset DB but folds per-week lists into one on the hosted project. `supabase/seed.sql`'s `shopping_list` fixtures/`sample_insert_sql` were updated to drop `week_plan_id`. `00022_list_event` adds the append-only audit-log table (FR-34) with the standard `auth_household_ids()` RLS + publication; `seed.sql` gained a `list_event` entry in `household_tables()`/`household_tables_delete_order()`/`sample_insert_sql()` + a fixture row.
- **`seed.sql` runs as one pgx batch**: `supabase db reset` sends the whole seed file to Postgres as a single pgx batch, and a trailing **result-returning** statement that calls into the `tests` schema (a bare `SELECT tests._seed_household(...)`) trips the batch's describe/parse step with a misleading `schema "tests" does not exist` (SQLSTATE 3F000) even though every helper created fine. Those calls are wrapped in a `DO $seed$ … PERFORM … $seed$` block (a utility statement, no result set to describe). Applying the same file via `psql` (simple protocol) works either way, so this is a seeding-path quirk, not a SQL bug — keep new seed side effects inside `DO`/`PERFORM`, not bare `SELECT fn()`.
- **`db-tests` pgTAP suite now green** (171 tests after adding `list_event`: Group 3's plan is `(5+4) × 15 tables = 135`, so **every new `household_id` table must bump `plan(...)` in `03_household_isolation.sql`** — a stale count trips pg_prove's "Bad plan" even when the assertions pass). Getting there took three fixes beyond the two infra ones above, all in `seed.sql`/the test files (no migration change — the schema/policies were already correct):
  - **Client-role grants** (`seed.sql`): the migrations create RLS **policies** but never `GRANT` DML to `anon`/`authenticated` — the hosted project has these via Supabase's out-of-band default privileges, a fresh local reset does not, so every probe hit "permission denied for table …" at the privilege-check stage, before RLS. `seed.sql` now reproduces the hosted grant state: `GRANT SELECT,INSERT,UPDATE,DELETE ON ALL TABLES IN SCHEMA public` then `REVOKE ALL ON pairing_code, pairing_attempt` (keeping those two deny-all, as migrations 00015/00017 intend). Kept in `seed.sql`, **not** a migration: it's test-environment role config, and on prod the grants already exist — a migration would be redundant and touch prod.
  - **Missing helper** (`seed.sql`): `00_sanity.sql` called `tests.assert_select_isolated(text)`, which was never defined. Added as a thin `count_visible`-based shim.
  - **`throws_ok` arity bug** (`01`/`02`/`03`): 11 calls were `throws_ok(sql, '42501', 'description')`. pgTAP's 3-arg form with a SQLSTATE 2nd arg treats the 3rd as the expected **error message**, not the test name — so it compared the human description against the real message ("permission denied…" / "new row violates row-level security policy…") and always failed. Converted to the 4-arg `throws_ok(sql, '42501', NULL, 'description')` (assert the code, skip the message). `throws_like(sql, pattern, description)` in `04`/`05` was already correct (its 3rd arg *is* the description) — don't "fix" those.

### What pgTAP does NOT cover

- **PowerSync sync rules** (`powersync/sync-rules.yaml`) — bucket-level filtering in a separate service, not Postgres RLS, not reachable from pgTAP.
- **The PostgREST HTTP layer** — pgTAP proves Postgres raises the right SQLSTATE (e.g. `42501`), not that PostgREST surfaces it as the expected HTTP status/error body. That's still the manual BT-55/56/59/60b curl-based cases in the browser test suite (kept, marked "automated at the Postgres/RLS layer" rather than deleted).
- **P1.2/P1.3** (JWT JWKS migration, CAPTCHA on anonymous sign-in) — both still not done (see "Open points" below), both orthogonal to policy correctness.
- **The pairing throttle's known limitation** — anonymous sign-in mints device identities for free, so pgTAP can prove the per-device counter logic is correct without that proving the throttle closes the real threat model (needs P1.3).

CI: `.github/workflows/db-tests.yml`, a separate job from `deploy.yml` (Flutter/Cloudflare) — triggers on PRs/pushes touching `supabase/**`, needs no secrets (fully local Docker), no `continue-on-error`.

---

## Commands

```bash
flutter pub get          # dipendenze
flutter run              # avvio in debug su device/emulatore
flutter test             # test (includere i test della regola di riscalo/arrotondamento)
flutter analyze          # lint statico
```

## Git workflow

Per scelta del proprietario: **lavora direttamente su `main`** (non creare feature branch per default, nonostante l'euristica standard di Claude Code suggerisca di ramificare quando si è sul branch di default). Commit e push restano **solo su richiesta esplicita**. Eccezione: se l'utente chiede esplicitamente un branch/PR per uno specifico lavoro, seguilo per quel lavoro.


## Manutenzione (importante)

Questa suite è **viva**: ogni feature o fix che tocca un'area qui sotto deve aggiungere/aggiornare un caso BT.

**Convenzione per ogni nuovo caso:**
- ID progressivo `BT-NN` nella sezione giusta.
- Colonna **"Previene"**: il bug/feature che il caso protegge (così non viene cancellato per sbaglio e si capisce perché esiste).
- Priorità: 🔴 = entra nello SMOKE SET (regressione critica, ogni deploy) · 🟡 = standard · ⚪ = opzionale.

```
Esiste una browser test suite manuale in docs/Forkast_Browser_Test_Suite.md per i comportamenti verificabili solo dal
vivo (infrastruttura, header COOP/COEP, sync PowerSync, RLS, reattività degli stream, localizzazione, pairing
multi-dispositivo, vincoli ingredienti FR-16/17/18, filtri piatti FR-14/15, piano settimanale FR-19/20, reparti FR-23).
Regola: quando scrivi codice che tocca una di queste aree — schema/migration, powersync_connector, bootstrap,
RLS/policy, bridge db.updates, rigenerazione lista, localizzazione, deploy/wrangler/header, vincoli ingredienti,
filtri piatti, copia settimana, ospiti, reparti, sorgente ricetta (FR-35), import ricette da CSV (FR-36) e da altre
fonti (FR-37), «Cosa posso
fare?» (FR-38), keep-alive PowerSync e hook di registrazione (00028), catalogo a scala (FR-39…FR-43) — aggiungi o
aggiorna il caso BT corrispondente in quel file, con la colonna "Previene" che cita il bug/feature. Se il cambiamento
introduce una regressione critica, marca il caso 🔴 (smoke set), e allora aggiornalo anche in
test/browser/smoke.spec.ts (i due sono la stessa tabella scritta due volte). Non rimuovere casi BT senza motivo
esplicito.
```