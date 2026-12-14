# Automated smoke set

Automation of cases **SM-1 … SM-17** of `docs/Forkast_Browser_Test_Suite.md`.
The manual checklist remains the source of truth: here is the part worth
running on its own at every deploy.

Two test files, in execution order (`workers: 1`, no parallelism):

- **`smoke.spec.ts`** — SM-1…SM-14 + BT-06/07/08, a single session.
- **`pairing.spec.ts`** — SM-15/SM-16 (04/08/2026): **two browser contexts**
  in the same run = two real devices. A bootstraps and generates the code, B
  redeems it via the `?code=` deep-link, then data propagation is verified in
  both directions **without ever reloading the page** (the reload would mask a
  mute PowerSync→drift bridge — the "devo refreshare per vederlo" ("I have to
  refresh to see it")). It automates BT-53/53b/53c/53d/53e/54, i.e. the whole
  class of the 04/08 incident: pairing broken since v0.7.1, poisoned
  post-pairing queue, re-seed livelock, cross-device reactivity.
  **SM-17** (05/11/2026, migration 00034) adds a third context, C, with the
  **bootstrap gate closed**: without a code C must land on the join screen
  (not the startup error screen, not an endless spinner), and with A's code it
  must get in and receive A's data. The gate is closed **only for C, in the
  browser**: `openApp(browser, { gateChiuso: true })` answers C's
  `rpc/bootstrap_household` with the exact response PostgREST gives when the
  gate is closed (HTTP 400, `P0001`, `bootstrap_closed`, verified on the local
  stack), CORS preflight included. The real gate stays open, because closing it
  for the run would block every other virgin profile of the suite. The redeem
  is real. The server half is pgTAP Group 15. ⚠️ **SM-17 was written without a
  run against a deploy**: if it goes red on its first run, suspect the locators
  (the join-screen text, the `Unisciti` button) before the app.
  The paired household it leaves behind has 3 memberships (A, B, C) + the
  `[QA]` marker: `scripts/cleanup_qa_households.sql` accepts it (predicate
  "≤ 3 memberships", raised on purpose: 1 → 2 on 04/08/2026, 2 → 3 for SM-17).

> **Status as of 29/09/2026: SM-15 and SM-16 green** (4.8 min in all, local
> run against the published app). Since August SM-16 had been failing on two
> things that were not reactivity: a **selector** (`attendiDownloadFermo` looked
> for a node that *started* with "Download", but since 10/08 Flutter merges the
> rows of the Sincronizzazione (Sync) panel into a single `group`) and the
> **~5-minute first launch**, which was almost entirely one query of the
> Ingredienti (Ingredients) catalog (a LEFT JOIN that could not use the
> PowerSync index — see CLAUDE.md). The note below stays as the case's history.
>
> **Status as of 04/08/2026**: **SM-15 green** and stable (~50 s, eight
> consecutive runs). **SM-16 still red**: it is the reproduction of an open
> problem — a change made on one device does not appear on the other without
> reloading the page. One cause was found and fixed (the throttle of the
> fallback in `database.dart` *discarded* notifications instead of deferring
> them) and a self-inflicted cause was removed (`DELETE FROM ps_crud` at
> pairing, which leaves the PowerSync client no longer applying checkpoints),
> but the case is not green yet: it must be re-run on the build without the
> purge and, above all, **verified on two real phones** — where there aren't
> two 30k-row imports competing for the machine. Do not silence the case: it is
> the only automated coverage of that behavior.
>
> **Update 05/08/2026**: the red of the evening of 04/08 ("Curcuma mai
> arrivata, dopo il reload non c'è → bug di SCRITTURA/SYNC", i.e. "Curcuma
> never arrived, it's not there after the reload → WRITE/SYNC bug") was a
> **false verdict of the test, not an app bug**: the `attendiCodaVuota` gate
> false-passed and the ingredient was simply queued behind ~30k rows of the
> FR-36 import. It took **two rounds** to get it out of the way, and both count
> as lessons:
>
> 1. The gate filtered nodes with `hasText: /Upload/` and did
>    `.toContain('Inattivo')` on the join. The `flt-semantics` containers
>    concatenate the entire screen, so the match fired on the "Inattivo" (Idle)
>    of the **Download** row with the upload still "In corso…" (In progress…).
>    In the same run `statoSync` always returned `[]`, because it looked for
>    `^Inattivo$` leaves that don't exist: the ListTiles merge title and value
>    into a single node ("Upload\nInattivo"). Both fixed — but the case stayed
>    red.
> 2. Read **correctly**, the Upload row still flickers to "Inattivo" between
>    one HTTP batch and the next: the gate passed in the pause, and a
>    re-confirmation after 4 s wasn't enough to see it. The enriched diagnosis
>    (sync status of the **sender**, not only of the reader) captured it: at
>    the failure A had Upload **In corso…** and B Upload Inattivo — i.e. the
>    reader was perfectly fine and the writer hadn't sent yet.
>
> **The SDK's `uploading` flag describes the single batch, not the queue**: as
> an oracle of "I've finished uploading" it is not reliable, and the
> Sincronizzazione panel must not be used as a gate. Today `attendiCodaVuota`
> measures the **network** — no REST write (`POST`/`PATCH`/`DELETE` on
> `/rest/v1/`) for 30 consecutive s, read from the responses the fixture already
> records per context. The panel stays only as diagnostics in the error
> message.
>
> 3. And even so **it isn't enough on its own**: network silence is ambiguous —
>    it means "I've finished uploading" *or* "I haven't started yet". The first
>    launch has **two phases** and the queue gate covers only the second:
>    during the ~134 s in which the FR-36 import writes locally, REST writes
>    are few, the gate passes in 30 s and hands the test an app with the SQLite
>    worker saturated. Symptom in the following run: the ingredient form open,
>    the name already typed **and visible in the snapshot**, and the save not
>    completing within 15 s. That's why `waitForRecipeImport` — removed on 04/08
>    as "fragile and adding no guarantees" — **was put back, before** the queue
>    gate: it proves the import has finished WRITING, while `attendiCodaVuota`
>    proves the queue has finished UPLOADING. Both are needed, in this order.
> 4. But the import gate must be put **only on A**. On B the import doesn't
>    happen at all: after the redeem B's membership points to A's household,
>    so `stillCurrent()` in `main.dart` is false and the whole seed/import
>    chain is skipped (it restarts at the next launch). The recipes reach B
>    **only via sync-down**, i.e. after A has imported *and* uploaded ~30k
>    rows: waiting for them on B means waiting for the slowest chain in the
>    system, and it is **circular** with the queue gate that follows. That is
>    how the step died at 600 s (05/08) and at 420 s on 04/08 — and it is the
>    reason why back then it had been removed altogether instead of restricted
>    to A.
>
> Final order: `waitForRecipeImport(A)` → A's queue empty (while it's full
> PowerSync doesn't apply checkpoints and B can't receive anything) → B's queue
> empty.

## Why it exists

The manual suite's protocol says "always in a **new incognito window**",
because the local PowerSync store (OPFS `drift_db/forkast.db` when
`crossOriginIsolated` is `true`) drags state across deploys and masks
first-sync bugs. In practice that requirement is fragile: it depends on
remembering it, and resetting the store by hand isn't even always possible — if
the app is open, OPFS is locked and `removeEntry()` fails with
`NoModificationAllowedError`.

With Playwright the problem disappears by construction: `browser.newContext()`
is an empty profile — no OPFS, no service worker, no Supabase token in
`localStorage`. Each run does a real household bootstrap, which is exactly what
BT-01 / SM-5 / SM-6 want to observe.

On top of that, they become asserts instead of eyeball judgments:

| Before (manual) | Now |
| --- | --- |
| SM-1: run an `Invoke-WebRequest` and look at the headers | `expect(h['cross-origin-opener-policy']).toBe('same-origin')` |
| SM-2: open the console and type `crossOriginIsolated` | `expect.poll(...).toBe(true)` |
| SM-3: look for the worker in the Network tab and judge whether it stays pending | assert on the status of the collected responses |
| SM-6: "zero 400" reading the Network tab by eye | assert on all `/rest/v1/ingredient` |

## Usage

```bash
cd test/browser
npm install
npx playwright install chromium

# FORKAST_URL is mandatory: the deploy to test (YOUR instance — every run
# creates a household on the Supabase project behind that URL). Without it, the
# suite doesn't start and says so.
export FORKAST_URL=https://forkast.<subdomain>.workers.dev/
npm test                    # sampled recipe batch (if the deploy has one)
FORKAST_SEED=completo npm test   # full recipe batch: real volume
npm run test:headed         # to see what happens
npm run report              # HTML report
node report.mjs > smoke.md  # markdown to paste into the checklist
```

`report.mjs` also produces the already-formatted row for the **"Run
history"** table at the bottom of
`docs/Forkast_Browser_Test_Suite.md`.

## In CI

`.github/workflows/browser-smoke.yml`. The summary ends up in the run's step
summary; traces, videos and screenshots of the failures stay as an artifact for
14 days.

Trigger: `workflow_run` on the `Deploy` workflow — it
runs after every **successful** deploy — plus `workflow_dispatch` for manual
launches (Actions → "Browser smoke set" → Run workflow, with URL, cleanup and
data volume as parameters). Calibration closed, first CI run green.

It doesn't block the deploy — by then it has already happened. Its job is to
tell you to look.

Notes on the workflow's mechanics, so they don't get "simplified" away:

- The test step has `continue-on-error: true` and the gate is the final step
  **"Esito"** (Outcome). That's why `report.mjs` exits 0 even with failures:
  otherwise you'd have two red steps for the same failure and the summary
  marked as an error. With `--fail-on-error` it goes back to acting as a gate
  (useful locally).
- `npm ci` **without** a fallback to `npm install`: `package-lock.json` is
  committed on purpose. A silent fallback would bring back into play a version
  of `@playwright/test` different from the one `playwright install` downloaded
  the browsers for, and that mismatch shows up as red tests, not as an
  installation error.

## The delicate point: Flutter CanvasKit

Forkast is Flutter web with CanvasKit: the visible DOM is a `<canvas>`, so by
default **there is nothing to select**. Flutter exposes a semantics tree
(`<flt-semantics aria-label="…">`) only when it detects an assistive
technology, and the trigger is a click on the hidden
`<flt-semantics-placeholder>` button.

`fixtures/forkast.ts` → `enableSemantics()` looks for it recursively, shadow
roots included, clicks it and waits for `flt-semantics` nodes to appear. From
then on `getByRole` / `getByLabel` / `getByText` work normally.

**If a Flutter version changes that markup, it is the only point to update.**
The failure is explicit, with a message that says so, not a mute timeout.

## Data volume: sample or full (10/10/2026)

> **Deploy without a batch (17/10/2026).** The generated batch is no longer in the repository, so a build made from the
> repository (CI included) doesn't have one: the app doesn't find it in the `AssetManifest` and imports nothing. The
> suite notices on its own (`isRecipeBatchCsv`: the CSV URL returns `index.html` with 200, because the Worker serves
> the SPA for every missing path), doesn't install the routes, `waitForRecipeImport` returns immediately and the summary
> says **«nessun batch ricette nel deploy»** (no recipe batch in the deploy). `FORKAST_SEED` matters only for a deploy
> that **includes** a batch. The rest of this section describes that case.

A virgin profile imports the FR-36 recipe batch: **3,961 recipes and ~42,000 ingredient rows**. Those rows go
through PowerSync several times — upload and replication, sync-down on every device (two in `pairing.spec.ts`),
and again when the cleanup deletes the household — and a few runs were enough to exhaust the Free plan's quota.

That's why **by default the app receives a sample**: 4 recipes per source (`RICETTE_PER_FONTE`), 12 in all,
~155 ingredient rows. How it works (`fixtures/campione.ts`, hooked into `openApp`):

- `context.route()` intercepts the two import CSVs (`assets/assets/import_ricette*.csv`), downloads the **real
  ones from the deploy** and answers with the subset. The app doesn't change, no switch is reachable in
  production, and the household stays real: bootstrap, catalog and family dishes are the usual ones.
- Recipes are chosen **by hash of the `seed_key`**, per source: always the same ones until the shipped batch
  changes, so a red run reproduces by re-running. Not at random, for the same reason.
- ⚠️ **The two CSVs must be filtered together.** The import validator rejects the ingredient rows of a recipe
  absent from the batch ("ricetta sconosciuta" (unknown recipe)) and `importRecipesSafely` swallows the
  exception: a filter on the first file alone would import zero recipes without a message. If the sample
  breaks, `waitForRecipeImport` fails citing the cause instead of the generic "catalogo instabile" (unstable
  catalog).
- `waitForRecipeImport` waits for the last recipe **of this run's batch**, read from the deploy's CSV (no
  longer from the local copy): it holds for both modes.
- The build's service worker (Flutter 3.44) uninstalls itself and has no `fetch` handler, so it doesn't
  bypass the routes. If a Flutter release went back to a worker that serves assets from the cache, the routes
  wouldn't see the requests and the app would import the full batch: the `[seed]` log and the timings would
  show it immediately (you'd need `serviceWorkers: 'block'` in the context).

**The real volume is turned back on without touching code**, and that is the point of the flag:

| where | how | when |
| --- | --- | --- |
| repository variable `BROWSER_SMOKE_SEED` | Settings → Secrets and variables → Actions → Variables: `completo` or `campione` | decides the automatic run after every deploy (without the variable: campione) |
| input `seed` of the manual launch | Run workflow → `completo` | a single run at real volume, without changing the default |
| `FORKAST_SEED` | `FORKAST_SEED=completo npm test` | reproducing a volume problem locally |

A value other than `campione`/`completo` is an error, not a default: a typo must not produce a cheap run
passed off as a real-volume run. The run's summary declares the mode, and the row for "Run history"
reports it.

⚠️ **The sample is not a cap and must not be used to turn the suite green again.** It is the volume that in
July surfaced four real bugs (section below). A full run is launched before releases that touch queries,
streams, import or sync, and whenever the app "seems slow"; as long as the flag is on `completo`, every run
consumes the quota as before — turn it on for a few runs, then turn it off again. Offline and at zero cost,
`import_recipes_test` imports a real batch if one is present locally in `assets/` (otherwise it skips it,
saying so) and `powersync_query_plan_test` runs on the synthetic batch: SQLite's plans don't depend on the
volume, because nobody runs `ANALYZE`.

## Status after the FR-36 recipe batch (31/07/2026) — **16/16 green on the FULL batch**

> Since 10/10/2026 this is the behavior of the **completo** (full) mode (section above): by default the suite
> runs on a sample and the timings below don't apply.

Each run starts from a virgin profile — that's the point of the suite — so it **imports the whole recipe
batch**: 2,810 dishes and ~27,600 ingredient rows, which then end up in the upload queue to Supabase.

For a few days the batch was **cut** to 1,537 recipes (`--max-per-portata 300`) because the suite was
unusable. The cut was then **reverted**: the slowness wasn't the volume, it was four real defects of the app
that the volume merely made visible.

| batch | run | green cases |
| --- | --- | --- |
| 2,810 recipes, before the fixes | 7.5 min | 7/16 |
| 1,537 recipes (cap), before the fixes | ~3.4 min | 11/16 |
| 1,537 recipes + fixes | 1.7 min | 16/16 |
| **2,810 recipes (shipped) + fixes** | **~3.4 min** | **16/16** |

**The lesson, not the number:** cutting the data had moved three cases from red to green without fixing
anything. If the suite goes red again here, look for the bug — don't put the cap back.

The four defects, all found starting from SM-10 (see BT-260/261/262/204 in the manual suite):

1. **`PlanRepository` read the household with `getSingle()`.** `ensureHousehold` (bootstrap.dart) doesn't
   write household and membership locally: `bootstrap_household()` creates them server-side and they arrive
   via sync-down. Between the RPC and the first checkpoint the row **isn't there**, and the window at first
   launch is long because the upload queue also holds the whole recipe batch. Effects: the dinner screen
   stayed on the spinner forever (`ensurePlanDay` → `defaultGuests` → `Bad state: No element`) — i.e. the
   SM-10 failure — and the Piano (Plan) lost the week start day with an uncaught async exception, **which was
   the `pageerror: Error` "still to be identified" noted for days**. Now both degrade to the schema defaults.
   Regression: `plan_repository_test`, group "household non ancora sincronizzato" (household not yet synced).
2. **`DishPickerScreen` passed the query to the stream while creating it inside `build()`**: every keystroke
   created a new stream and `StreamBuilder` went back to `hasData == false`, so the picker stayed on the
   spinner for the whole typing. Same defect already fixed in `DishesScreen`.
3. **`DayScreen` and `ListScreen` recreated their streams on every `setState`**: the dinner's dishes flickered
   when the guest count changed, and the shopping list vanished at every regeneration.
4. **`_ensureDay()` without try/catch**: any throw left `_loading` true forever. Now the error is on screen
   with a Riprova (Retry) button — and that is how cause (1) surfaced in one minute instead of in another
   session of attempts.

What you need to know so as not to misread a red:

- **`waitForRecipeImport()` is mandatory** before every case that touches the Piatti (Dishes) catalog
  (default 420 s), and **SM-7 raises its own timeout to 540 s**. Without it, the case dies by a timeout OF THE
  TEST and the message points to the wrong place: the screen shows "Nessun piatto trovato" (No dishes found)
  and it looks like a search defect.
- **The timeouts are CEILINGS, not predictions**, and the numbers measured on the full batch are these:

  | what | measured | limit |
  | --- | --- | --- |
  | recipe import (2,810) | ~134 s | 420 s (`waitForRecipeImport`) |
  | SM-5, upload of the new ingredient | ~5 s | 300 s |
  | SM-7, new dish visible in the catalog | **~15 s** | 120 s |
  | full run | ~3.4 min | 600 s per case (config) |

  SM-7's 15 s are why the original 10 s were no longer enough: on returning from the editor the catalog is
  recreated (three queries over 2,810 dishes) while the upload queue still occupies the SQLite worker. The
  real time is **printed at every run**, so a worsening shows before the case turns red.
- ⚠️ **The environment variable is `FORKAST_URL`, not `APP_URL`.** `APP_URL` is the build's `--dart-define`;
  passing it to Playwright gives no error, it is simply ignored and the suite runs **against the deploy** —
  looking as if it runs locally. Typical symptom: the logs talk about a recipe batch different from the one
  you just built.

## Calibration — done (29/07/2026, reconfirmed on 31/07/2026)

29/07: the suite was run against the deploy — **16/16 green** (SM-13
included, after migration `00024` was applied).

31/07: re-run on a local build with the FR-36 batch and the three fixes listed
above — **16/16 green in 1.7 min, SM-14 included**. SM-14 (recipe source
filter, FR-35) was the only case that had never gone through calibration: now
it has, and it passes without touching the locators (the filter sheet's chips
answer to the `.or()` `checkbox`/`button` already in place).

⚠️ `freshness.spec.ts` **fails on purpose locally**: it checks HSTS,
`Referrer-Policy` and `Permissions-Policy`, which are set by the Cloudflare
Worker and not by a makeshift static server. Locally you run `smoke.spec.ts`;
the freshness gate is judged only against the deploy.

What calibration taught about Flutter's semantics tree — it is the map to
re-read if a Flutter release changes the markup and half the suite turns red:

| What | How it really appears | Trap |
| --- | --- | --- |
| Bottom nav | `tablist` with `tab` children | they are **not** `button`s: looking for them as such ends in a mute timeout |
| FAB (`+`) | `role="button"` **without an accessible name** (FABs have no `tooltip`) | the `fab()` helper takes the last button without text |
| Week arrows, guests stepper | same, `IconButton` without tooltip | they are targeted by position: `[prev, next]`, `[−, +]` |
| Text fields | `<input>` child of a semantics node, **without** an accessible name: `labelText` does not become `aria-label` | they are targeted by index |
| Typing into a field | `typeInto()`: real click + `pressSequentially` | `fill()` works **only** on fields with `autofocus`. Elsewhere the text stays in the DOM, Flutter doesn't see it and it vanishes at the first rebuild: the symptom is a save that says "empty field" on a filled field. Its Ctrl+A can get lost and the text then appends to what was there, so it checks the final value and retries once (a ⚠️ in the log) |
| Verifying that the text ARRIVED | the **consequence** of the action (the sheet closing, the `Aggiungi (1)` count, the row appearing) | ⚠️ **`toHaveValue` does not count as proof**: it reads the DOM `<input>`, not the `TextEditingController`. When the input connection isn't attached the two diverge, and the assert passes while the framework has the field empty — that is how SM-16 failed on 08/08/2026, with the snapshot showing `textbox "Nome": "[QA] Curcuma 115455"` and the validator rejecting the save. For the ingredient form use `scriviNomeESalva()` (oracle = the sheet closing, a single retry, noisy in the log) |
| Catalog rows | `role="button"`, name = row text | the ListView window mounts few rows: to see the one just created **you have to search** |
| Dish picker rows | `role="checkbox"` | they are not buttons |
| Dish inside a dinner, Lista (List) rows | name exposed as `aria-label`, not as text | `getByText`/`hasText` don't see them → helper `semAny()` |
| A dish **on the Piano tab** (FR-46, 30/10/2026) | two different things carry its name. The grid row is **one** `button` whose name holds the day number **and** the dishes. The «Stasera» card has its own `button` per dish (name = the dish only), and it opens the **dish detail**, not the dinner | use `rigaPiano(page, dayOfMonth, dish)` in `smoke.spec.ts`, **never** `semAny(dish)`. The card shows tonight's dinner whatever week is visible, so `semAny` is satisfied by the card: an assertion passes with an empty grid, and a click opens the detail. Right after «Oggi»/‹ › the grid is briefly empty (the StreamBuilder still holds the previous window's map), so `.last()` resolved to the card. SM-11 waited 10 minutes on the detail for «Commensali» (run of 30/10/2026). `rigaPiano` also waits until the new window's data has arrived |
| Lista rows — gestures (FR-44, 10/10/2026) | the **tap** checks the row (with hide-checked by default the row **disappears** and the snackbar «✓ name — Annulla» (Undo) appears); the edit sheet is behind a **long press** | a case that wants the sheet (quantity, remove, exclude) **cannot** do `click()`: `locator.click({ delay })` is not a long press — you need `tap` with `touchscreen` held down, or you go through the checkbox/the snackbar. No smoke set case opens the sheet today (SM-10/11 only read) |
| «Salva» (Save) in the dish editor | **two** buttons with that name: app bar and fixed bottom bar (T4, 10/10/2026) | `getByRole('button', { name: 'Salva' }).first()` remains the app bar one (geometric order, from the top); both save. SM-7's input count (3 → 4) doesn't change: the bar is a button |
| Snackbar | live region **outside** the `flt-semantics` tree | found with `getByText`, not with a locator on `flt-semantics` |
| Row of a ListTile with a value (e.g. Impostazioni (Settings) → Sincronizzazione) | title and value **merged into a single node** ("Upload Inattivo"), or separate leaves | the containers concatenate the **entire screen**: `filter({ hasText })` also hooks the ancestors, so a `.toContain(valore)` can pass thanks to the value of **another row** (the false green of `attendiCodaVuota`, 04/08) and an anchored `^valore$` match never hooks anything (`statoSync` always `[]`). Read the **shortest** node that contains the title |
| Dish picker confirm | the name contains the count: `Aggiungi (1)` | it is the real synchronization point: it exists only once the selection has reached the framework |
| Piatti view "Miei · Preferiti · Tutti" (Mine · Favorites · All) (FR-41, calibrated on 10/10/2026) | `SegmentedButton`: each segment is a **`button`** with the view's name ("Preferiti" without the star icon) | helper `scegliVistaPiatti()`, **exact** name (otherwise "Tutti" also catches "Cerca in tutti" (Search all)). It is a device preference, **shared** between the catalog and the Piano's picker, and the default is "Miei": imported recipes are only in "Tutti". `waitForRecipeImport` switches to "Tutti" and then puts back "Miei" |
| Star on catalog rows (FR-41) | `IconButton` with tooltip → button **with a name** ("Aggiungi ai preferiti" (Add to favorites) / "Togli dai preferiti" (Remove from favorites)) **next to** the row button, not inside it | it took the chevron's place: an "unnamed button" in the row no longer exists. ⚠️ It must stay a **sibling** node: Flutter web exposes a tappable node with children as `group`, not as `button`. The first version had the star inside the row's `InkWell`, and SM-7 (run of 10/10/2026) couldn't find the row even though it was on screen: the snapshot said `group "[QA] Piatto …"` with `button "Aggiungi ai preferiti"` inside. Regression: `dish_catalog_row_test`, "the row is one tappable leaf node". Tapping the row opens the dish's **detail card** (FR-40), no longer the editor: the editor is behind "Modifica" (Edit) |

To inspect the tree by hand, with the app stopped on the right screen:

```js
// in the browser console, after enableSemantics
[...document.querySelectorAll('flt-semantics')]
  .map(e => `${e.getAttribute('role')} | ${e.getAttribute('aria-label')} | ${e.textContent?.slice(0,40)}`)
```

### The lesson of the first CI run

Positional selectors (`textField(page, n)`, `locator('flt-semantics > input').last()`)
hook an element that **already exists**: Playwright has nothing to wait for
and types into the *underlying* screen if the sheet isn't mounted yet. Locally
the sheet arrives before the click and you never see it; on the GitHub runner —
slower, no GPU — SM-7 timed out because the stamp had ended up in the editor's
"recipe URL" field instead of in the picker's search.

Rule, for every field targeted by position: **first a synchronization point
on the new surface**.

- `attendiFoglio()` — waits for the `searchbox`es to be **zero**. When a modal
  is open Flutter removes the screen below from the tree, so "no search" means
  that the sheet without a SearchBar (ingredient form, dish editor) is the one
  actually mounted.
- Where the new surface *has* a search (the ingredient picker), target it by
  role — `getByRole('searchbox', { name: 'Cerca un ingrediente' })` — and the
  race disappears altogether.
- The input count is an excellent oracle: in the dish editor it goes from 3
  fields to 4 when the ingredient row is added (the editor does **not** expose
  the ingredient's name in the semantics tree, so looking for it by name doesn't
  work). The number is **coupled to the editor's fields**: it was 2→3 as long as
  there were only name and recipe URL, and it became 3→4 with the "Sorgente"
  (Source) field (FR-35). Whoever adds a field updates it in `smoke.spec.ts`,
  otherwise SM-7 types the quantity into the wrong field and dies later, on
  save.
- The "unnamed button" helpers must be **looked up inside the right
  container**: on the dinner screen the last anonymous button is the ✕ that
  removes the dish, not the guests `+`. The stepper is looked up inside
  `role="alertdialog"`, otherwise on a slow machine the test deletes the state
  it is verifying.

### BT-07 and console errors

BT-07 judges **only** the logs of the first load. Errors that appear later,
during the flow, are printed as a note.

The only one there was (`pageerror: Error`, minified stack, "still to be
identified") **was closed on 31/07/2026**: it was `PlanRepository.weekStartDay()`
raising `Bad state: No element` because the household row hadn't yet arrived
via sync-down, called from `plan_screen.dart` with a `.then()` without
`catchError`. See point 1 at the top of this file. Today the note prints
nothing — if it starts printing something again, that something is new.

## Data created by the tests

Each run:

- creates a **new household** on the Supabase project the build points at
  (virgin profile ⇒ new anonymous user ⇒ new bootstrap);
- seeds it with the standard catalog (~410 ingredients + seed dishes) and imports the recipe batch — a sample of
  12 recipes by default, all 3,961 in completo mode (see "Data volume");
- adds an ingredient and a dish with the `[QA]` prefix and a per-run suffix.

The `[QA]` prefix on the names serves to make leftovers recognizable — and it is
exactly the signal the cleanup relies on.

### Automatic cleanup

`scripts/cleanup_qa_households.sql` removes orphan households. It runs on its
own as the last step of the workflow (`if: always()`, so also when the tests
fail — a failed run still leaves the household behind).

```bash
psql "$SUPABASE_DB_URL" -f scripts/cleanup_qa_households.sql                  # dry-run
psql "$SUPABASE_DB_URL" -v apply=true -f scripts/cleanup_qa_households.sql    # deletes
```

It deletes a household only if **all three** hold: it contains an ingredient or
a dish `[QA]%`; it has **at most one** membership (a paired family household
has ≥2, so it is excluded by construction); and it is older than 2 hours
(`-v min_age_hours=N`). This last condition means that **a run does not clean
up after itself**, but the leftovers of the previous runs: it is intended, and
it is what makes it impossible for two concurrent runs to delete each other's
household.

There is a safety cap (`-v max_delete=N`, default 50): if the predicate ever
widened through a future mistake, the script stops instead of emptying the
family database. And a tripwire: if a table with `household_id` that is not in
the deletion order shows up, it aborts naming it instead of leaving orphan
rows.

⚠️ **Known limitation**: a run that dies **before SM-5** creates no `[QA]`
marker, so its household remains and must be removed by hand. It is
deliberate — the marker is the only safe signal; a looser heuristic would risk
deleting the freshly bootstrapped device of a real user.

It is still preferable to point `FORKAST_URL` at a staging deploy with its own
Supabase project, once you have one.

## What remains manual

Not everything can be sensibly automated, and these remain in the checklist:

- **Multi-device pairing** (BT-50…54): it needs a second real device; two
  Playwright contexts are in fact two distinct devices, so it is doable but it
  is a separate piece of work.
- **BT-51** (framing the QR with the phone) and **BT-72** ("Aggiungi a Home"
  (Add to Home Screen)).
- **BT-202** (day change at midnight): requires manipulating the clock.
- **BT-55…60b**: already covered at the Postgres level by `supabase/tests/`
  (pgTAP); the HTTP/PostgREST layer remains a manual check with `curl`.

## Human check (CAPTCHA, P1.3)

A build with `TURNSTILE_SITE_KEY` sends every virgin profile to `/captcha.html` first. A real Turnstile widget doesn't
pass in automated Chromium, so `openApp` routes `https://challenges.cloudflare.com/turnstile/v0/api.js` to a fake
that calls back at once with Cloudflare's dummy token `XXXX.DUMMY.TOKEN.XXXX`. Supabase accepts it only while its
CAPTCHA protection is **off**, or when it is configured with Turnstile's **test** secret key
(`1x0000000000000000000000000000000AA`). With CAPTCHA on and a real secret key, every case that bootstraps a
virgin profile fails at the first sign-in, on purpose: run the suite against a staging instance
(`docs/DEPLOY.md` §13, step 4).

