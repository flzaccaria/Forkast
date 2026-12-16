# Forkast — Browser Test Suite (manual E2E)

**Regression checklist for the deployed web app.** It does not run in `flutter test`: it covers infrastructure, sync,
RLS, reactivity and localization — things that can only be verified live. Keep it in the repo and update it with every feature.

_v1.0 · June 2026 · URL: your deployment (`https://forkast.<subdomain>.workers.dev/`, the same value as `FORKAST_URL`)_

---

## How to use it (protocol — always read)

1. **Always in a NEW INCOGNITO window.** The local PowerSync store (IndexedDB) drags old state along between
   deploys: a "dirty" profile masks first-sync bugs and has you testing yesterday's poisoned queue.
   Incognito = new device, every time.
2. **Open DevTools → Network BEFORE loading**, with **Preserve log** on. Filter on Fetch/XHR.
3. **Run the SMOKE SET after EVERY deploy.** The rest of the suite when you touch that area.
4. For every FAIL, note the exact status/message from Network or what you see on screen. Not "it doesn't work": the `code`/`message`.

### The "freshness gate" — check that you are testing the right deploy

Before blaming the code, confirm that the browser is serving the new build:

- **Console:** `crossOriginIsolated` → must be `true`. If `false`, you are on an old build/SW → Application →
  Service Workers → Unregister + Storage → Clear site data (or incognito).
- **Headers from the server** (PowerShell, bypasses the cache with a random URL):
  ```powershell
  (Invoke-WebRequest "$($env:FORKAST_URL)?nocache=$(Get-Random)" -Method Head -UseBasicParsing).Headers
  ```
  `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: credentialless` must appear.

---

## 🔴 SMOKE SET — re-run on EVERY deploy (~5 min)

| ID | Check | Expected | Prevents (historical bug) |
| --- | --- | --- | --- |
| **SM-1** | COOP/COEP headers in the response (command above) | Both present | headers lost → DB doesn't start |
| **SM-2** | Console: `crossOriginIsolated` | `true` | old SW/build served |
| **SM-3** | `powersync_db.worker.js` in Network | 200, doesn't stay "pending" forever | worker that doesn't start |
| **SM-4** | Open the Ingredienti ("Ingredients") catalog | It populates, no endless spinner | stale store / DB not initialized |
| **SM-5** | Create an ingredient → look at the Supabase `ingredient` table | The row appears (on first launch it can take a few minutes: it is queued behind the ~27,600 rows of the FR-36 import, which PowerSync uploads in order) | upload queue stuck |
| **SM-6** | Network during the first sync: POST `/rest/v1/ingredient` | Status 201, **zero 400s** | 23502 rounding_kind, RLS 403 |
| **SM-7** | Create a dish | It appears in the catalog within ~2s **without a refresh** | broken stream reactivity |
| **SM-8** | Ingredient used in a dish → try to delete it | Deletion blocked (snackbar) | FR-17 protected delete |
| **SM-9** | Ingredient used in a dish → open edit | Unit dropdown disabled | FR-16 unit locked |
| **SM-10** | Copia settimana precedente ("Copy previous week") onto an empty week → Lista ("List") | Dishes copied + List regenerates | FR-19 copy week |
| **SM-11** | Change guests 4→6 → Lista | Quantities rescaled without a refresh | guests → reactive rescaling |
| **SM-12** | Open the app → active tab | The active tab is **Piano** ("Plan") (not Ingredienti) | default landing tab (v0.7) |
| **SM-13** | Plan a **Sunday** dinner, the one **two weeks ahead** (empty) → wait ~15s (one sync round) | The dish is still there | `plan_day.day_of_week` with `CHECK 0..6` against the client convention `DateTime.weekday` 1..7 → Sunday was rejected, skipped as a fatal error and reverted by the sync-down (fix: migration 00024). Two weeks ahead because SM-10 puts the same dish on **today's** dinner and copies it to the following week: on a Sunday the picker showed it as "Già in questa cena" ("Already in this dinner"), disabled, and the case hung for 10 minutes (red run of 11/10/2026) |
| **SM-14** | Create the SM-7 dish with source `ricetta di famiglia` → Piatti ("Dishes") → filters → "Sorgente" ("Source") → `Ricetta di famiglia` → Conferma ("Confirm") | In the filter sheet the source chip carries the **curated label** `Ricetta di famiglia` (not `Ricetta Di Famiglia`, the humanized slug); with the filter active **only** that dish remains ("1 piatto" ("1 dish")) | FR-35: `recipe_source` not persisted (migration `00025` not applied), missing canonicalization (label → key: one source → two chips) or filter ignored. Since FR-39 (09/10/2026) the catalog row no longer shows the source: the curated label is checked on the filter chip, no longer on the row in SM-7. Since 16/12/2026 the oracle is the family label: recipe sites are no longer curated in the code |
| **SM-15** | **Two devices** (two virgin profiles): A creates an ingredient and a dinner → generates the code → B redeems it via the `?code=` deep link | The redeem succeeds; A's data appears on B within ~2 min | the whole class of 04/08/2026: pairing broken since v0.7.1 (00026), poisoned queue, re-seed livelock — `test/browser/pairing.spec.ts` |
| **SM-16** | Continuation: A creates another ingredient while B is looking at the catalog (and vice versa) | It appears on the other device within ~30s **WITHOUT a reload** | cross-device reactivity with no coverage: data in SQLite but UI frozen — the "devo refreshare per vederlo" ("I have to refresh to see it") (reported 04/08/2026). **The bugs it found**, two in the same fallback of `database.dart`: (04/08) the throttle *discarded* the notification instead of deferring it, and on an idle device the change stayed invisible forever; (05/08) the listener reacted only to `lastSyncedAt`, which the SDK advances only on a sync **complete across all priorities** — with the two buckets a freshly paired device doesn't get there for minutes, so the guard exited before even consulting the throttle and the priority-1 checkpoints stayed invisible until a reload. Fix: the trigger is `newestCheckpoint` (maximum of complete and partial) and the throttle applies to `uploading || downloading`; both halves are needed, only one of them makes things worse. ⚠️ The case first waits for both devices to have finished the first-launch load: with ~30k rows queued PowerSync does not apply checkpoints, and without that synchronization point the test blames reactivity for a volume problem. **Two** gates in sequence are needed, and they are the two distinct phases of first launch: (1) `waitForRecipeImport` — the FR-36 import has finished WRITING locally (~134 s with the SQLite worker saturated), **only on A**: after the redeem `stillCurrent()` in `main.dart` is false on B and the seed/import chain is skipped, so waiting for the recipes on B means waiting for A to have imported *and* uploaded ~30k rows — the slowest chain in the system, and circular with the next gate; (2) upload queue idle — no REST writes for 30 s, first on A (while it is full PowerSync applies no checkpoints) then on B. ⚠️ **Don't read the queue from the Sincronizzazione ("Sync") screen**: the SDK's `uploading` flag describes the single batch, not the queue, and blinks to "Inattivo" ("Idle") between one batch and the next — it produced two false greens (04 and 05/08/2026) with completely false "bug di SCRITTURA/SYNC" ("WRITE/SYNC bug") verdicts. And the queue gate alone is not enough: network silence is ambiguous ("I'm done" vs "I haven't started"). **Green since 29/09/2026**, after two fixes that had nothing to do with reactivity: the third gate (`attendiDownloadFermo`) looked for a node that *started* with "Download", but since 10/08 Flutter merges the rows of the Sincronizzazione panel into a single `group` ("Connesso … Download In corso… Upload Inattivo …" ("Connected … Download In progress… Upload Idle …")) — the case failed with "il pannello non si è aperto" ("the panel did not open") with the panel open; and the first launch took ~5 minutes because of an Ingredients catalog query (see the row "`ing` grown but `Catalogo` frozen" below) |

| **SM-17** | **Third virgin profile C** with the bootstrap gate **closed** (simulated for C only: its `rpc/bootstrap_household` gets the closed-gate answer, the redeem is real) → open the app without a code → then the `?code=` deep link with a new code from A → **Unisciti** ("Join") | Without a code: the join screen ("Questa app è già configurata per una famiglia…" ("This app is already set up for a family…")), **not** "Errore di avvio" ("Startup error"), no tab bar. With the code: the shell opens (Piano tab), the pairing screen does **not** reopen over it, the URL has no `?code=`, A's ingredient appears | migration 00034 (05/11/2026): with the gate closed, a new device that showed the generic startup error, an endless spinner or an empty app would leave the family no way to add a phone. The trap is the startup sequence in `main.dart` after the redeem, which no Dart test reaches. BT-347/348. ⚠️ Written without a run against a deploy: on a first red run, suspect the locators first |

If SM-1/2/3/4 fail: it's **infrastructure**, stop and fix that before testing the features.

⚠️ **Calibration: two lessons from run #25 (08/08/2026, 8 PASS · 2 FAIL · 9 SKIP).** Neither FAIL was the bug the error message pointed to, and in `mode: 'serial'` they were enough to leave 9 cases **not run** — not green, unknown.

- **A wait cannot sit below an already-measured cost.** SM-5 checked within 15 s that the row appeared in the catalog, while CLAUDE.md documents ~15 s of latency precisely while the first-launch queue drains: it failed by construction on a cold runner. The trace proves it — the save had gone through **24 s earlier** (the click on the searchbox, which exists only once the sheet is closed, waited 24.3 s), so neither the write nor the queue — i.e. the invariant SM-5 protects — was in question. Now it is a 90 s ceiling, as the upload poll in the same case already does.
- **How to read the "Diagnostica reattività" ("Reactivity diagnostics") (BT-54b).** Settings → Sincronizzazione shows a single row of it, and `statoSync()` copies it into SM-16's failure message — so the next red run is already a diagnosis. Format: `Bridge N (ing M, ult hh:mm:ss [tabelle]) · Fallback N (ult hh:mm:ss) · Catalogo N emissioni (ult hh:mm:ss, R righe)`. The possible outcomes and what they mean, in order along the chain:

| What you read | Where the chain is broken | Where to look |
| --- | --- | --- |
| `Catalogo` has **as many rows as the writer's** | Almost certainly **neither sync nor reactivity**: the row arrived and the stream delivered it, the screen is not showing it. "ult 60s fa" is not a frozen stream: the panel is read after a 60 s wait | `TESTO NELLA RICERCA` in the message and the trace's frames. On 09/11/2026 a lost Ctrl+A left `935590935590` in the search box, and the verdict blamed reactivity |
| `Catalogo` **re-emitted recently** but the rows don't include the new one | **It's not reactivity**: the UI was re-querying, the data was not in the database → SYNC problem | the reader's `Download` field and the bridge's `ing` counter (if it stays still while the `dish_ingredient` ones grow, it's the bulk bucket hogging — BT-54c) |
| `ing` grown but **`Catalogo` frozen** | The notification arrives, the invalidation doesn't restart the query | `notifyUpdates` → `StreamQueryStore`; to look at: the catalog stream was a LEFT JOIN with `GROUP BY` on `dish_ingredient`, and the suspicion was right — **measured on 29/09/2026 at ~27 s per run** on the web (PowerSync's index is on an expression and a LEFT JOIN doesn't use it). Now it's a correlated subquery taking milliseconds; if this row shows up again, check the query plan with `powersync_query_plan_test` |
| `ing` **did not grow** after a local write | PowerSync never reported the change: `db.updates` silent | `_listenPowerSyncUpdates` and the `ps_data__*` → logical name mapping |

  ⚠️ **"it's there after the reload" does NOT prove the UI was stale**, and for two runs it produced the wrong verdict. The reload path alone costs up to ~150 s (up to 90 s of `page.reload` + 60 s of new waiting): in that window a row that simply had not arrived yet has time to arrive. Hence `diagnosticaRiga`'s verdict is based on the diagnostics, not on the reload — and when it cannot read them it **declares the uncertainty** instead of inferring.

  ⚠️ The times are **relative** ("ult 3s fa" ("last 3s ago")), not clock times: the app formats in local time and the CI runner runs in UTC, so an `hh:mm:ss` would force a comparison between two clocks that nobody has verified. It is volatile and resets at every launch, so it must be read **before** the reload — `diagnosticaRiga` does that, and it is the only reason the data still exists when it's needed.
- **`toHaveValue` does not prove that Flutter received the text.** SM-16 had an explicit guard on the field's value: it passed, and right after that the save was rejected for "nome vuoto" ("empty name") with the snapshot showing the typed name. It reads the DOM, not the `TextEditingController`: when the input connection doesn't attach, the two diverge. The only oracle on the framework's state is the **consequence** (the sheet closes only if the validator read a name). See `scriviNomeESalva()` in `fixtures/forkast.ts`, now shared between `smoke.spec.ts` and `pairing.spec.ts` — the two files had taken different paths and the hardening had ended up in only one.

### Automated version of the smoke set

The SMOKE SET also exists as a Playwright suite in **[`test/browser/`](../test/browser/)** — the same IDs (SM-1…SM-17) in the
test titles, plus BT-06/07/08 and the freshness gate. It doesn't replace this table: it runs it.

```bash
cd test/browser && npm ci && npx playwright install chromium
npm test                                          # produzione, batch ricette a campione
FORKAST_SEED=completo npm test                    # batch ricette completo (volume reale)
FORKAST_URL=https://staging.example/ npm test     # altro target
node report.mjs results.json > smoke.md           # markdown for "Run history"
```

The advantage isn't only speed: the protocol above mandates "always a new incognito window" because
PowerSync's OPFS store drags state along between deploys, and that requirement depends on remembering it. With
Playwright every `newContext()` is a virgin profile **by construction**, so every run does a real household
bootstrap — which is precisely what BT-01/SM-5/SM-6 want to observe. On top of that SM-1, SM-2, SM-3 and SM-6
become assertions on headers and statuses instead of eyeball readings of the Network tab.

⚠️ **Two things to know before trusting the green:**

- **Calibrated on the deploy on 29/07/2026 (16/16) and re-run on a local build on 31/07/2026: 16/16 green in
  1.7 min, SM-14 included.** A FAIL is now a regression, not calibration noise. SM-14 (source filter,
  FR-35) was the only case never run: now it has been, with no locator tweaks. ⚠️ Cases that type into a field targeted
  **by position** need a synchronization point on the surface just opened: without it, they pass locally
  and on a (slower) CI runner they type into the screen underneath — that is how SM-7
  crashed on its first run on GitHub. Details and rule in `test/browser/README.md`. The conventions of the Flutter semantics tree the selectors rely on
  (bottom nav = `tablist`/`tab`, FAB with no accessible name, text fields that must be typed with real keyboard
  events and not with `fill`, dish picker rows = `checkbox`, names exposed as `aria-label` and not as
  text) are documented at the top of `test/browser/smoke.spec.ts`: that's where to go back if a Flutter release
  changes the markup.
- **Observation CLOSED (31/07/2026):** the uncaught Dart exception that appeared during the smoke flow
  (`pageerror: Error`, minified frames) was `PlanRepository.weekStartDay()` → `getSingle()` on a
  `household` row **not yet arrived via sync-down** (`ensureHousehold` doesn't write it locally: the
  server creates it and it arrives via PowerSync). `plan_screen.dart` calls it with `.then()` without `catchError`, so
  it ended up as an unhandled async error. Same cause as the SM-10 failure — see BT-260/262. Today
  household reads degrade to the schema defaults; BT-07 still prints non-boot errors as a note,
  but no longer prints any.
- **Every run creates a new household** on the Supabase project the build points at, with an ingredient and a dish marked
  `[QA]`. They are removed by `scripts/cleanup_qa_households.sql`, which runs as the last step of the workflow (even when the
  tests fail: a failed run still leaves the household behind). It deletes only if all three
  conditions hold — `[QA]` marker, **at most one** membership (a paired home has ≥2), age > 2h — so
  a run doesn't clean up itself but the leftovers of the previous ones. A run that died **before SM-5** leaves no
  markers: that one must be removed by hand.
- ⚠️ **The run's recipe batch is a SAMPLE, unless flagged (10/10/2026).** A virgin household would import
  the whole FR-36 batch — 3,961 recipes, ~42,000 ingredient rows — and those rows go through PowerSync several
  times (upload, sync-down on every device, deletion at cleanup): a few runs exhausted the quota
  of the Free plan. By default the suite serves the app **4 recipes per source** (12 in all, chosen by hash of the
  `seed_key`, so always the same ones), filtering the two import CSVs with Playwright routes: the app doesn't
  change and the household stays real. The **real volume** is switched back on without touching code — repository
  variable `BROWSER_SMOKE_SEED=completo`, the `seed` input of the manual launch or `FORKAST_SEED=completo`
  locally — and should be used before releases that touch queries, streams or the import: it's the volume that in July
  surfaced four real bugs. The report states the mode of every run: **a green on the sample
  says nothing about behavior at scale.** In full mode the earlier notes apply: SM-5/SM-6 observe
  an upload queue saturated with recipes (an intermittent failure there should be looked at first as volume, not
  as a sync regression) and the `[QA]` cleanup deletes tens of thousands of rows per household.
  ⛔ **Don't** regenerate the shipped batch smaller to lighten the suite: that's the cap CLAUDE.md
  says not to reintroduce. Details in `test/browser/README.md`, "Data volume".

In CI: `.github/workflows/browser-smoke.yml`, hooked via `workflow_run` to the Worker deploy (it runs only on
successful deploys) plus `workflow_dispatch` for manual launches. It doesn't block the deploy — by then it has already happened.

Still **manual** and not automated: multi-device pairing (BT-50…54), BT-51 (QR with the phone),
BT-72 ("Aggiungi a Home" ("Add to Home Screen")), BT-202 (day change at midnight, requires manipulating the clock), the HTTP
layer of BT-55…60b (already covered at the Postgres level by `supabase/tests/`) and the **CSV recipe import**
(BT-235…242): BT-236 requires two paired devices and several restarts, BT-241/242 want a clean profile and
the time of a full import — all things beyond the reach of the smoke set, which must stay at ~5 minutes.
The mechanism is in any case covered at unit level (`test/data/import_recipes_test.dart`, which imports into a
database the **synthetic batch** committed in `test/fixtures/recipe_batch/` and, if present locally, a real
batch too) and the same CSVs are validated by `seed_integrity_test`. Since 17/10/2026 the generated batch **is no longer
in the repository** (third-party site content, everyone generates their own with `tool/recipe_import.dart`): a build made
from the repository contains none, the startup import is a no-op and the smoke set skips the `waitForRecipeImport` gate
(it notices because the CSV URL returns `index.html`).

---

## 1. Infrastructure & first sync

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-01 | 🔴 | New incognito → load the app | bootstrap: `auth/v1/signup` → `rpc/bootstrap_household` → seed | household bootstrap |
| BT-02 | 🔴 | Network: look for `POST /rest/v1/household` | **Must not exist** (the RPC creates the household) | local household insert → 403 |
| BT-03 | 🔴 | Network: POST to `/rest/v1/ingredient` during the seed | Status 201, **no 400/403** | 23502, RLS recursion 42P17 |
| BT-04 | 🟡 | Count the seed upload POSTs | **Few** requests (bulk upsert), not ~190 | slow row-by-row upload |
| BT-05 | 🟡 | Create an ingredient, check Supabase `ingredient` | Row present within ~30s | queue blocked by a fatal op |
| BT-05a | 🔴 | Clean first launch → open **Piatti** after the seed | The dish catalog is populated (e.g. Pasta al ragu', Okonomiyaki…) with course and ingredients; the courses (Primo/Secondo/Unico) appear in the vocabulary | dish importer `seed_dishes.dart` (must run after the ingredient seed) |
| BT-05b | 🟡 | Restart the app several times / open a second paired device | Dishes do **not** get duplicated | idempotency by `dish.seed_key` |
| BT-06 | 🟡 | HTML document response: security headers | `X-Content-Type-Options: nosniff`, `Strict-Transport-Security`, `Referrer-Policy`, `Permissions-Policy`, `Content-Security-Policy-Report-Only` present; COOP/COEP unchanged | P2.2 security headers in the Worker |
| BT-07 | 🟡 | Browser console on first load | **Zero** blocking CSP violations (we're in Report-Only: any reports must not correspond to resources that are really needed) before switching to enforce | P2.2 CSP tuned for CanvasKit/Supabase/PowerSync. Concrete reports already found: (a) the passkeys script from a GitHub release in `<head>`, outside the allowlist — **resolved**, see BT-08 (a resource to remove, not to allowlist); (b) `connect-src` to `https://fonts.gstatic.com` (Flutter loads Roboto/NotoSansSymbols via fetch), **resolved 15/12/2026**: allowlisted in `connect-src` + `font-src`. With `CSP_ENFORCE` on, a violation is a blocked resource and fails the case (BT-363) |
| BT-08 | 🔴 | Network at cold start, filter on external hosts | No requests to `github.com` / `release-assets.githubusercontent.com`; only self, `*.supabase.co`, `*.journeyapps.com`, gstatic, and `challenges.cloudflare.com` (Turnstile, loaded only by `/captcha.html` when the build has `TURNSTILE_SITE_KEY`, P1.3). In the console `typeof PasskeyAuthenticator === 'object'` (the same-origin stub is loaded) and the `flutter-view` mounts | Blocking third-party script in `<head>` (passkeys bundle from a GitHub release, `passkeys` is only transitive via supabase_flutter): a supply-chain/availability dependency at every cold start and an origin outside the CSP, which would have broken the boot when switching to enforce. **Deleting the tag is not enough**: `PasskeysWeb.registerWith()` runs at every boot from the plugin registrant and calls `PasskeyAuthenticator.init()` unconditionally → without the global the boot dies with `TypeError: … reading 'init'` and the `flutter-view` doesn't mount. Replaced by `web/passkeys_stub.js` (same-origin, covered by `script-src 'self'`) |

## 2. Reactivity (same device, NEVER refresh)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-10 | 🔴 | Create a dish | It appears in the Dishes catalog within ~2s | watch() that doesn't re-emit |
| BT-11 | 🔴 | Add a dish to the plan → go to Lista | The list updates by itself within ~2s | non-reactive regeneration |
| BT-12 | 🟡 | Check (**tap on the row**) and override (**long press** → «Modifica quantità» ("Edit quantity")) on a List row | Change visible immediately, persists | incomplete List stream (gestures: FR-44) |
| BT-13 | 🔴 | Open Settings → change language → watch the mounted screen | All labels (title, section headers, items) translate **in place** without navigating away; no LateInitializationError in the console; check IT↔EN↔DA in both directions | LateInitializationError on rebuild from locale change → mounted screen not re-localized |

## 3. Calculation (the oracle)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-20 | 🔴 | Hamburger (4 tomatoes pz, 600g meat, salt q.b.) for 6 + Insalata (2 tomatoes) for 2 | tomatoes **7 pz** in one row, meat **900 g**, salt q.b. with no qty | rescaling/aggregation |
| BT-21 | 🟡 | egg (1, Pezzo intero ("Whole piece")) for 6 | **2 eggs** (1×1.5 → ↑ whole), not 1.5 | rounding allowlist |
| BT-22 | 🟡 | potatoes (1 kg, Peso ("Weight")) for 5 | **1,3 kg** (↑ 0.1), with the **comma**, not the dot | granularity + IT separator |
| BT-23 | 🟡 | milk (500 ml, Volume) for 3 | **380 ml** (375 → ↑ 10) | volume granularity |

## 4. Two-layer list (FR-21)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-30 | 🟡 | Add an item from the catalog (FAB "Voce manuale" ("Manual entry")) | If it's not in the plan it appears as an extra row in the right department; if it's already in the list it is summed (see BT-210/211) | manual layer / FR-13 v0.7.1 |
| BT-31 | 🟡 | Quantity override on a generated row, then "ripristina" ("restore") | Override persists; restore goes back to the calculated value | override reversibility |
| BT-32 | 🟡 | Check off items, then change the plan | List regenerates; checks and manual items survive | invisible regeneration |

## 5. Seed localization

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-40 | 🔴 | Change language IT→EN→DA, look at the seed **names** in the catalog | They change (e.g. Aglio→Garlic→Hvidløg) | missing seed_key→locale link |
| BT-41 | 🟡 | Same thing in the shopping **List rows** | Names translated there too | translation not applied everywhere |
| BT-42 | 🟡 | Same thing in the dish editor's **ingredient picker** | Names translated there too | same |
| BT-43 | 🟡 | An ingredient created by hand (no seed_key) | Stays unchanged in all languages | name_modified / fallback |
| BT-44 | 🟡 | Ingredient used in **only 1** dish → try to delete it; then the same with an ingredient used in **2** dishes. Repeat in IT / EN / DA | The snackbar agrees: "usato in 1 piatto" ("used in 1 dish") in the singular, "usato in 2 piatti" ("used in 2 dishes") in the plural, with the tail of the sentence inflected too | missing ICU plurals in `ingredientsUsedInCount` / `tagsInUse`: they printed "1 piatti" ("1 dishes") |
| BT-367 | 🟡 | Switch to EN, then DA: look at a piece quantity on the List (e.g. onions), in a dish detail and in the dish editor; hover or long-press the ⚙ in the app bar | Pieces read "pc" in English and "stk" in Danish ("pz" in Italian); the ⚙ is labelled "Settings" / "Indstillinger" | unit symbol and settings tooltip hard-coded in Italian: the English List read "5 pz" and the ⚙ was "Impostazioni" for screen readers (found in the README demo GIF, 16/12/2026) |

## 6. Pairing & multi-device sync (two sessions)

> You need a **second device or a second separate session** (phone, or second profile/incognito). Two normal
> tabs share identity and store, so they do NOT count as "two devices".

> **RLS now has an automated suite** (`supabase/tests/`, pgTAP, runs in CI on every PR touching `supabase/**` —
> see CLAUDE.md "Test RLS"). The cases BT-55/56/57/58/59/60b below are marked **automated** where pgTAP proves
> the same behavior at the Postgres level — don't delete them: pgTAP doesn't go through the PostgREST/HTTP layer
> (status code, error body), so these BTs remain the only way to verify it live.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-50 | 🔴 | Device A: generate a pairing code | 6 digits + countdown + QR image, no 400/403 | create_pairing_code, household 403 |
| BT-51 | 🟡 | Scan the QR with the phone | Opens the PWA with the code field prefilled (not a Google search) | APP_URL in the build |
| BT-52 | 🟡 | After pairing, refresh on the phone | Stays in the app, does **not** go back to "Abbina" ("Pair"); URL without `?code=` | replaceState deep-link |
| BT-53 | 🔴 | Device B enters the code → joins | B sees **only** A's data (no extra empty set of "its own") | double household |
| BT-53b | 🔴 | Freshly installed device B (launched, seed catalog+dishes generated) enters the code → joins | Success (adopts A's household); "Questo dispositivo ha già dati propri" ("This device already has its own data") does **not** appear | migration 00020: the `device_has_data` guard also counted the seed dishes → no device could ever pair; now it ignores `seed_key IS NOT NULL` — `supabase/tests/06_pairing_seed_dishes.sql` |
| BT-53c | 🔴 | Freshly installed device B (launching is enough: the global List creates itself when the tab mounts, second frame) → pairing with the code | Success; no "Abbinamento non riuscito" ("Pairing failed") | migration 00026: the teardown of the abandoned household didn't clean the list chain — since 00021 the list is born by itself ~1s after first launch, its NO ACTION FK made `DELETE FROM household` fail → **no new device could pair** (found live 04/08/2026, first real pairing after v0.7.1) — `supabase/tests/09_redeem_list_chain.sql` |
| BT-53d | 🔴 | Device B: let 2-3 min pass from first launch (the seed/import chain queues thousands of rows) → THEN do the pairing → watch the Sincronizzazione screen | Upload goes back **to idle within ~1 minute** and the family's data arrives right after; no hours of "Upload in corso" ("Upload in progress") | post-pairing poisoned queue (04/08/2026): the redeem deletes the bootstrap household, the ~30k queued seed rows were rejected by the server ONE BY ONE (per-row fallback), also blocking downloads. Double fix: `discardUploadQueue()` on household change + client-side skip in the connector of PUTs to foreign households (zero HTTP) — `powersync_connector_test`, group "skip client-side" |
| BT-53e | 🔴 | Freshly paired device B, **restart the app** (or pair and let it run): watch Sincronizzazione in the first 2 minutes | The first checkpoint is applied (plan/catalog appear within seconds) and Upload stays **idle**: the seed chain does NOT restart for the family household | re-seed livelock (04/08/2026, final act): without the local `household` row (it arrives with the first checkpoint) `seedCatalogIfNeeded` saw an empty catalog + unknown `seeded_at` and re-seeded the family household (~30k rows rejected as duplicates, one by one) → queue never empty → downloads never applied → household row never arrived → re-seed at restart. Fix: the startup chain **waits for the local household row** before deciding (main.dart, documented gate) |
| BT-53f | 🟡 | Freshly installed device B: open a dinner **without adding dishes** (creates empty `week_plan` + `plan_day`); then on B **generate a code** (Mostra codice ("Show code")) and right after enter A's code on B | It joins **without** a dialog; no "Abbinamento non riuscito" | migration 00031: (1) the `device_has_data` guard counted any `week_plan`, and opening a dinner is enough to create one → device blocked without having anything to lose; (2) B's still-live code, with a NO ACTION FK on `household`, made the teardown fail (23503) — exactly the "provo nell'altro verso" ("I'll try the other way round") of whoever got stuck. `supabase/tests/12_redeem_discard.sql` |
| BT-53g | 🟡 | Device B used **before** pairing: create a dish by hand and plan 2 dinners; then enter A's code → in the dialog first **Annulla** ("Cancel"), then repeat and **Elimina e unisciti** ("Delete and join") | The dialog lists "1 piatto creato a mano" ("1 dish created by hand"), "2 cene pianificate" ("2 planned dinners") and the suggestion to do the opposite; Annulla changes nothing (B stays on its own data, the code stays valid); after the confirmation B sees **only** A's data, its own disappear by the first sync, Sincronizzazione goes back to idle. The other way round (A enters B's code) the dialog shows **A's** numbers: that's where you notice the wrong direction | migration 00031, reported 11/10/2026: new phone used before pairing → `device_has_data` in both directions and no way out from the app. `pairing_screen_test`, `supabase/tests/12_redeem_discard.sql` |
| BT-54 | 🔴 | Change on A → watch B (and vice versa), without refresh | It propagates within a few seconds in both directions | sync bridge / queue — **automated**: SM-16 in `test/browser/pairing.spec.ts` (two contexts, assertions without reload in both directions) |
| BT-54b | 🟡 | **On the same device**: create an ingredient → stay on the catalog, don't reload | The row appears **within a few seconds**, without reload | Seen once (run #26, 10/08/2026) and **not reproduced** in run #27, where the same step passed. It stays as a case because the symptom — seeing your own write only after a reload — is what the user would report. ⚠️ If it happens again, the `database.dart` fallback can't save it: it fires only when a checkpoint advances, and a device that is only uploading receives none. Diagnosis: Settings → Sincronizzazione → **"Diagnostica reattività"** row (see below) |
| BT-54c | 🟡 | Freshly paired device, **while it is still downloading** (Sincronizzazione → Download "In corso…"): make a change on the other device and watch | ⚠️ **Behavior to be decided.** Today the change **does not arrive** until the bulk bucket has finished — with the FR-36 batch that's ~10 minutes | Observed in run #27 (10/08/2026) and **it is not a reactivity bug**: the reader's stream re-emitted 56 times, the last one a second earlier, but returned 334 rows against 335, and the bridge had received **a single** event on `ingredient` in the whole session (10 minutes earlier) against 59 on `dish_ingredient`. The data was not in the database. Priority 1 guarantees a fast **first** checkpoint (BT-277), not the subsequent deltas while the bulk bucket is streaming. To be assessed whether it is acceptable or whether the sync rules should be revised — **a product/architecture decision, not one to close in a test** |
| BT-55 | 🔴 | With an anonymous JWT (e.g. `curl` with anon key + access token) do `GET /rest/v1/pairing_code?select=*` | 0 rows / `permission denied` — no other family's code readable | P0.1 pairing_code without RLS (migration 00015) — **automated at the Postgres/RLS level**, `supabase/tests/01_pairing_code.sql`; this BT remains for the HTTP/PostgREST layer (real status/body), not covered by pgTAP |
| BT-56 | 🔴 | With an anonymous JWT, `POST /rest/v1/membership` with a `household_id` you are NOT a member of | Rejected (403 / `42501`); bootstrap and code redeem keep working | P0.2 self-join in membership_insert (migration 00016) — **automated**, `supabase/tests/02_membership_insert.sql`; BT kept for the HTTP layer |
| BT-57 | 🟡 | Redeem loop with ~6 wrong random codes from the same device | After 5 failed attempts in 10 min → `too_many_attempts` (~15 min lockout); the UI message is "Troppi tentativi" ("Too many attempts"), not the generic one | P1.1 brute-force throttle (migration 00017) — **automated**, `supabase/tests/05_pairing_hardening.sql`; BT kept for the UI message (out of pgTAP's reach) |
| BT-58 | 🟡 | Device A generates a code, then generates a second one; try to redeem the **first** | The first code is no longer valid (only one active per household) | P1.1 single-active-code (migration 00017) — **automated**, `supabase/tests/05_pairing_hardening.sql` |
| BT-59 | 🟡 | With an anonymous JWT, `PATCH /rest/v1/membership?id=eq.<tua>` with `{"role":"owner"}` | Rejected (`membership_immutable_field`); the role doesn't change | P2.1 anti-escalation (migration 00018) — **automated**, `supabase/tests/04_membership_anti_escalation.sql`; BT kept for the HTTP layer |
| BT-60b | 🟡 | With an anonymous JWT, `DELETE /rest/v1/membership?id=eq.<unico membro>` on your single-device household | Rejected (`cannot_remove_last_member`); bootstrap/pairing intact | P2.1 no last-member delete (migration 00018) — **automated**, `supabase/tests/04_membership_anti_escalation.sql`; BT kept for the HTTP layer |

## 7. Deletion and protections (FR-16/17)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-60 | 🟡 | Delete a dish (trash can in the editor) → watch the other device | It disappears live on both | delete propagation |
| BT-61 | 🟡 | Delete a dish that is in a plan | Warning "usato in N cene" ("used in N dinners") before proceeding; then the List shows "Aggiorna" ("Refresh") | protected delete / FR-21 |
| BT-62 | 🔴 | Create a dish with an ingredient → go to Ingredienti → try to delete that ingredient | Snackbar "Usato in N piatti" ("Used in N dishes"), deletion blocked | FR-17 protected ingredient delete |
| BT-63 | 🟡 | Same ingredient → tap "Dove è usato" ("Where it's used") | Shows the list of dishes that use it | FR-17 usage info |
| BT-64 | 🟡 | Create a course, assign it to a dish → try to delete it | Snackbar "Usato in N piatti", deletion blocked | FR-14 protected tags |
| BT-65 | 🟡 | Delete a course **not** used in any dish | It is deleted successfully | false positive on tag deletion |

## 8. Web-specific (low priority)

| ID | Pri | Steps | Expected |
| --- | --- | --- | --- |
| BT-70 | ⚪ | Change data, then F5 | Data persists on reload |
| BT-71 | ⚪ | Two tabs open, changes in both | No data loss |
| BT-72 | ⚪ | "Aggiungi a Home" (iPhone/Android), open from there | Full screen, correct bar/title |

## 9. Ingredients — constraints and management (FR-16/18)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-80 | 🔴 | Create an ingredient (e.g. "Farina", g) → use it in a dish → go back to Ingredienti → open edit | The **unit** dropdown and the **q.b.** toggle are disabled; helper text "unità bloccata" ("unit locked") | FR-16 unit locked |
| BT-81 | 🟡 | Create an ingredient **not** used in any dish → open edit | Unit dropdown and q.b. toggle stay **enabled** | false positive on unit lock |
| BT-82 | 🟡 | Create two ingredients with the same unit (e.g. "Pomodoro A" pz, "Pomodoro B" pz), use both in a dish → merge A into B | Merge succeeded: A disappears, B has the summed quantities in the dish | FR-18 duplicate merge |
| BT-83 | 🟡 | Create two ingredients with **different** units (e.g. "Latte" ml, "Latte" pz) → try to merge | Merge blocked: snackbar "le unità devono coincidere" ("units must match") | FR-18 merge guard |
| BT-84 | 🔴 | On a plan with guests, generate the List so that the source ingredient appears in a generated row (`list_generated_row`) or has a check/override; then merge the source into the target. After the merge wait for the sync (or reload on a second device/tab) | The source ingredient doesn't reappear in the catalog after the sync; the ingredient count stays decreased by 1. (Also check in Supabase that the row was actually deleted, not only locally) | ghost duplicate after merge: delete rejected by an FK on Supabase (list_generated_row/list_override/list_recurring_exclusion) and classified as fatal by `isFatalUploadError`, the source row survives server-side and reappears at the next sync-down |

## 10. Dish catalog — filters (FR-14/15)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-90 | 🟡 | Create a dish with difficulty "Facile" ("Easy") and time "Veloce" ("Quick"), another with "Difficile" ("Hard") and "Lento" ("Slow") | Both visible in the catalog with the correct badges | difficulty/time not saved |
| BT-91 | 🟡 | In the filter bar, select difficulty "Difficile" | Only the "Difficile" dish stays visible | broken difficulty filter |
| BT-92 | 🟡 | Select time "Veloce" | Only the "Veloce" dish stays visible | broken time filter |
| BT-93 | 🟡 | Assign a course (e.g. "Primo") to a dish → filter by that course | Only the dishes with that course stay visible | broken course filter |
| BT-94 | 🟡 | Combine two filters (course + difficulty) | Intersection: only the dishes satisfying both | combined filters |
| BT-350 | 🟡 | Two paired devices of a household that existed **before** the build with "Leftovers": open the app on both → Piatti → «Miei» → search "Leftovers" → open it → plan it on a future dinner → Lista | **One** "Leftovers" on each device, with no reset, even after a few minutes; the card shows no ingredients; the dinner shows the dish; the list gains no rows | seeded dish without ingredients: a new CSV row must reach already-seeded households, converging on one row (`UNIQUE(household_id, seed_key)`, 00023) |

## 11. Weekly plan — navigation, guests, copy (FR-19/20)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-100 | 🟡 | Piano → right arrow | The header shows the next week (ISO number + dates) | week navigation |
| BT-101 | 🟡 | Go forward 3 weeks → tap "Oggi" ("Today") | Goes back to the current week | Oggi button |
| BT-102 | 🔴 | Plan 2 dinners in the current week → go to the next week (empty) → "Copia settimana precedente" | The dishes and the number of guests appear **immediately in the current view, without navigating away and back**; the List updates | FR-19 copy onto empty; non-atomic copyWeek → interleaved write notifications left the card on "Nessun piatto" ("No dishes") until the week was reopened (fix: `copyWeek` wrapped in `_db.transaction()`, a single final commit/notification) |
| BT-103 | 🟡 | Also plan a dish in the target week → "Copia settimana precedente" | Dialog asks "Aggiungi" ("Add") or "Sostituisci" ("Replace"); choose Aggiungi → the dishes add up | FR-19 copy onto non-empty |
| BT-104 | 🔴 | Open a plan day → change guests from 4 to 6 → go to Lista | Quantities rescale (e.g. 600 g → 900 g for 6 guests) **without refresh** | guests UI → reactive rescaling |
| BT-105 | 🟡 | Same as BT-104, then set guests back to 4 | Quantities go back to the base values | bidirectional rescaling |
| BT-228 | 🔴 | Plan a dish on the **Sunday** dinner → stay on the screen ~15s (one sync round) → go back to Piano | The dish stays on the Sunday dinner, as for the other six days | **Bug 29/07/2026:** `plan_day.day_of_week` was born (00001) with `CHECK (day_of_week BETWEEN 0 AND 6)`, while the client uses the `DateTime.weekday` convention (1 = Monday … 7 = Sunday, see `lib/core/week.dart`). The Sunday row violated the CHECK: class-23 error → `isFatalUploadError` classifies it as permanent and **skips** it so as not to block the queue → the server never receives it and the next sync-down reverts it locally. Effect: the Sunday dinner (dishes *and* guests) disappeared by itself after a few seconds, with no errors on screen; Monday→Saturday worked. Fix: migration `00024`, SQL regression in `supabase/tests/08_plan_day_dow.sql` |
| BT-186 | 🔴 | Open the app in a new incognito window (clean IndexedDB), with dishes already planned on the backend for the current week and the next → watch the first load of the Piano view, then navigate 27→28→29 with the arrows and come back with "Oggi" | At cold start the cards immediately show the planned dishes (no leftover empty card); at every week change the cards reflect only the selected week, with no stale content from the previous week | stale Plan cards on navigation/cold start (daily stream recreated at every rebuild instead of being memoized per weekPlanId) |
| BT-260 | 🔴 | With the full catalog (FR-36 batch, ~1,500 recipes): Piano → open a dinner → "Aggiungi piatto" ("Add dish") → type a few letters in the picker's search | The dish list **stays on screen** and narrows as you type; it never goes back to a spinner, and the search finds results even when typing without accents (`ragu` → "Ragù") | `DishPickerScreen` passed the query to the stream (`watchAll(query:)`) **creating it inside `build()`**: every keystroke produced a new stream, and `StreamBuilder` on a different stream discards the previous snapshot and goes back to `hasData == false`. With ~1,500 recipes + an active PowerSync upload queue, the picker stayed on the spinner for the whole typing and looked stuck — that's how SM-10 failed. Same defect already fixed in `DishesScreen`; here the SQL `LIKE` also made the search accent-sensitive (FR-23) |
| BT-261 | 🟡 | Dinner with 2-3 dishes → change the guests → watch the dish list below | The dishes **don't flash**: no intermediate spinner on guest change | `watchDayDishes` created inside `build()`: every `setState` (including the guest change) created a new one and the list went back to loading |
| BT-262 | 🟡 | Force an error when opening a dinner (e.g. household not yet synced on a freshly paired device) | "Impossibile aprire questa cena" ("Could not open this dinner") appears with the detail and a **Riprova** ("Retry") button; no endless spinner | `_ensureDay()` without try/catch: a throw left `_loading` true forever — screen stuck, no visible error, nothing to act on |
| BT-275 | 🟡 | Full catalog (FR-36 batch) and planned dinners → cold-start the app → watch the Plan; then IMMEDIATELY tap Piatti, before the catalog has appeared; repeat letting >5 s pass before the tap | The Plan cards populate first (they don't wait for the catalog); Piatti tapped immediately mounts anyway and populates; tapped after the warm-up (~5 s) it's already ready | tabs all mounted in the same frame by the `IndexedStack`: the Ingredients/Dishes queries (catalog ×3 + GROUP BY on ~27.6k `dish_ingredient`) entered the SQLite worker queue before the Plan's and competed with the first-sync burst. Now `app_shell` mounts Plan immediately, List on the next frame, Ingredients/Dishes after ~5 s (a tap brings the mounting forward); the `main.dart` seed/import chain starts with a ~3 s delay and the bootstrap (Supabase init ∥ PowerSync WASM ∥ translations) is parallelized with logged timings `boot[...]` (visible in `--profile`) |
| BT-187 | 🔴 | Open the app in a new incognito window with dishes already planned on the backend for the current week → **stay still on the Piano view without touching anything** (no arrows, no "Oggi") → wait at least 10-15s for the first sync (`hasSynced`) to complete | The cards populate by themselves with the planned dishes as soon as the first sync ends, without any navigation interaction | cold-start hydration: drift streams opened before the first sync completed stayed stuck on the first empty result because the PowerSync→drift bridge's per-table notification can get lost during the initial burst (see the `statusStream`/`hasSynced` fallback in `_listenPowerSyncStatus`) |

## 12. Navigation and landing (FR-23 v0.7)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-120 | 🔴 | Open the app in incognito (first launch) | The active tab is **Piano**, not Ingredienti | A: default landing on the wrong tab |
| BT-121 | 🟡 | Look at the tab order in the navigation bar | Ingredienti · Piatti · Piano · Lista (from the left) | A: tab order inverted |

## 13. Recipe link on the dish (FR-14/P9)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-130 | 🟡 | Create a dish with a recipe URL (e.g. `https://example.com/ricetta`) → save → reopen it | The "Link alla ricetta" ("Recipe link") field shows the saved URL | C: recipe_url not persisted |
| BT-131 | 🟡 | Dish with URL → tap on the open icon | The external browser opens with the URL | C: url_launcher doesn't work |
| BT-132 | 🟡 | Create a dish **without** a recipe URL | The field stays empty, no open icon | C: field mandatory by mistake |
| BT-133 | 🟡 | Enter `javascript:alert(1)` (or `file:///etc/passwd`) as the URL → tap open | Opens **nothing**; SnackBar "Link non valido: usa un indirizzo http(s)" ("Invalid link: use an http(s) address") | P2.3 recipe_url scheme allowlist |
| BT-134 | ⚪ | Enter `example.com/ricetta` without a scheme → tap open | Opens `https://example.com/ricetta` (scheme added) | P2.3 prepend https only if safe |

## 14. Ingredient autocomplete in the dish editor (D3)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-140 | 🟡 | In the dish editor, tap "Aggiungi" ingredient → type "pomo" | The list filters showing only ingredients with "pomo" in the name | D3: filter not active |
| BT-141 | 🟡 | Type "pomodroi" (typo) → tap "Crea nuovo ingrediente" ("Create new ingredient") | Warning dialog "Ingredienti simili: Pomodori" ("Similar ingredients: Pomodori") → the user can cancel or create anyway | D3: missing anti-duplicate |
| BT-142 | 🟡 | Select an existing ingredient from the catalog | The row inherits unit/q.b. from the catalog; no new entry is created | D3: selection creates a duplicate |
| BT-143 | 🔴 | Create a dish with 2 ingredients (A and B) → reopen it in "Modifica piatto" ("Edit dish") → add a 3rd ingredient C, set its quantity → save → reopen the dish | All 3 ingredients (A, B, C) are present with their quantities | ingredient loss in the dish editor: batch() after DELETE in the same transaction on PowerSync web |

## 15. Departments and grouping (FR-22/23)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-110 | 🟡 | Create 3 ingredients in different departments (Ortofrutta ("Fruit & Vegetables"), Carne ("Meat"), Dispensa ("Pantry")) | Department visible on the ingredient card | department not saved |
| BT-111 | 🟡 | In Ingredienti, turn on "Raggruppa per reparto" ("Group by department") | The items group under sticky department headers, in the order of the supermarket route | department grouping |
| BT-112 | 🟡 | Use the ingredients in a dish → go to the shopping List | The rows are grouped by department, same department sequence | list grouping |
| BT-113 | 🟡 | Create an ingredient **without** a department | It appears under "Senza reparto" ("No department") (or at the bottom of the list) | null department fallback |

---

## Maintenance (important)

This suite is **alive**: every feature or fix that touches an area below must add/update a BT case.

**Convention for every new case:**
- Sequential ID `BT-NN` in the right section.
- **"Prevents"** column: the bug/feature the case protects (so it doesn't get deleted by mistake and it's clear why it exists).
- Priority: 🔴 = goes into the SMOKE SET (critical regression, every deploy) · 🟡 = standard · ⚪ = optional.

**If the case is in the SMOKE SET, also touch `test/browser/smoke.spec.ts`.** The two are the same thing written
twice: the test carries the ID in its title (`SM-7 — …`) precisely so that the generated report reads like the table
above. A 🔴 case added here and not there is a smoke set lying about its own coverage; a test that
changes behavior without updating the row here makes the manual checklist unreliable. If the case cannot
sensibly be automated (second device, clock, camera), say so explicitly in the
"still manual" list at the end of the smoke set's automated section, instead of leaving it silently uncovered.

**To paste into the repo's `CLAUDE.md`**, so the agent keeps it up to date by itself:

```
There is a manual browser test suite in docs/Forkast_Browser_Test_Suite.md for behaviours that can only be checked
live (infrastructure, COOP/COEP headers, PowerSync sync, RLS, stream reactivity, localization, multi-device
pairing). Rule: when you write code that touches one of these areas — schema/migration, powersync_connector,
bootstrap, RLS/policy, the db.updates bridge, list regeneration, localization, deploy/wrangler/headers — add or
update the corresponding BT case in that file, with the "Prevents" column citing the bug/feature. If the change
introduces a critical regression, mark the case 🔴 (smoke set). Don't remove BT cases without an explicit reason.
```

## Plan history and shopping reset (P12, FR-30/31)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-150 | 🟡 | Plan dishes in week 25, move forward to week 26, go back to 25 via the left arrow | Week 25's dishes are still visible | FR-30: history retention |
| BT-151 | 🟡 | Piano → history icon (clock) | The history view opens with the past weeks in descending order | FR-30: history navigation |
| BT-152 | 🟡 | History: tap a past week | It expands showing dishes and guests per day (read-only) | FR-30: history detail |
| BT-153 | 🟡 | Lista → ⋮ menu → "Reset spesa" ("Reset shopping"), confirm | All checks disappear **and** the excluded recurring items come back on the list; generated rows, overrides and manual items stay | FR-31 v0.7.1: shopping reset (checks + reactivate recurring) |

## How long since we last made it (P13, FR-24/25)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-160 | 🟡 | Create a dish, plan it 3 weeks ago, open the Piatti catalog | "3 settimane fa" ("3 weeks ago") appears under the dish | FR-24: how long since |
| BT-161 | 🟡 | Create a dish without planning it, open the catalog | **No** recency line appears under the dish (no "mai" ("never")) | FR-24 + FR-39 (09/10/2026): "mai" used to appear, which on the ~4k never-cooked imported recipes was noise on every row. The "Meno recenti" ("Least recent") sort and the "Non fatto da…" ("Not made for…") filter still treat never-planned as the oldest (BT-162/163) |
| BT-162 | 🟡 | Turn on the filter "Non fatto da oltre 2 settimane" ("Not made for over 2 weeks") | Only dishes with ≥2 weeks or never appear | FR-25: weeks filter |
| BT-163 | 🟡 | Turn on the "Meno recenti" sort | Dishes sorted by ascending date, never-planned at the top | FR-25: sorting |

## Sorprendimi ("Surprise me") (P14, FR-26/27)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-170 | 🟡 | Plan with 2 full days and 5 empty ones → tap "Sorprendimi" | Only the 5 empty days get filled; the 2 full ones stay unchanged | FR-26: doesn't overwrite |
| BT-171 | 🟡 | After Sorprendimi, check that there are no repeated dishes in the week | Every dish appears at most once | FR-26: no repetitions |
| BT-172 | 🟡 | After Sorprendimi, tap "Annulla" ("Undo") | The auto-assigned dishes disappear; the manual ones stay | FR-27: undo |
| BT-173 | 🟡 | With few dishes in the catalog (fewer than the empty days), tap "Sorprendimi" | Partial fill + warning snackbar | FR-26: partial fill |
| BT-351 | 🟡 | "Leftovers" never planned → "Sorprendimi" on a week with empty days, with «Miei» and then «Tutti» (+ "Sorprendimi stasera"); then add "Leftovers" to a dinner by hand | It is never proposed, even though it is never planned; it can be picked by hand as usual | FR-27: Leftovers exist only if something was cooked before, and "never planned" sorts first |

## Recurring / Sempre in lista ("Always in list") (P15, FR-28/29)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-180 | 🔴 | Ingredienti → edit → turn on "Sempre in lista" with qty 500g, generate the list | The ingredient appears in the list with at least 500g (summed if also in a dish) | FR-28: recurring in list |
| BT-181 | 🟡 | Recurring q.b. ingredient, generate the list | It appears as a reminder without quantity | FR-28: recurring q.b. |
| BT-182 | 🟡 | Same recurring ingredient (200g) + in a dish (300g for 4, 4 guests) → generate | A single row with 500g | FR-28: aggregation |
| BT-183 | 🟡 | Lista → **press and hold** the recurring row (a tap checks it, FR-44) → "Escludi dalla lista" ("Exclude from list") | The ingredient disappears from the global list | FR-29 v0.7.1: exclusion |
| BT-184 | 🟡 | After the exclusion, change the plan / regenerate several times | The ingredient stays excluded (the exclusion **persists** across regenerations); it comes back only after "Reset spesa" | FR-29 v0.7.1: exclusion persists until the reset |
| BT-185 | 🟡 | Ingredienti → "Ricorrenti" ("Recurring") filter | Shows only the ingredients with "Sempre in lista" on | FR-28: recurring filter |

## Global list (FR-10/12/21 v0.7.1)

> The List no longer navigates by week (the old FR-32 is superseded): it is **a single global list** aggregating all future dinners (date ≥ today). Cases BT-200…204 on week navigation were removed with the v0.7.1 revision.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-200 | 🔴 | Plan dinners in **two different weeks** (this one and the next) → open Lista | A **single** list shows the aggregated ingredients of **all** future dinners; no per-week navigation header/arrow | FR-10: global list |
| BT-201 | 🔴 | Add a dish to a future dinner (any week) → Lista | The list updates by itself including the new ingredients, without refresh | FR-10/21: global regeneration |
| BT-202 | 🟡 | Plan a dinner **for today**, then leave the app open past midnight (or reopen it the next day) | That dinner's ingredients **leave** the list by themselves; checks/overrides/manual items stay | FR-10: date≥today horizon + regeneration on day change |
| BT-203 | 🟡 | A dinner **from yesterday** with an ingredient not present in any future dinner | That ingredient does **not** appear in the list | FR-10: past dinners excluded |
| BT-204 | 🟡 | Change the plan (add a dish to a future dinner) → go back to Lista and watch the regeneration | The list **stays on screen** and updates in place; it doesn't disappear leaving a spinner | `watchList()` created inside `build()`: `_generate()` does two `setState`s (spinner on/off) and each regenerated the stream, so at every regeneration the shopping list disappeared — exactly when the SQLite worker is busiest and the wait longest |

## Manual additions from the catalog (FR-13 v0.7.1)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-210 | 🔴 | Lista → FAB "Voce manuale" → type part of a name | Suggestions from the catalog appear (substring, accent-insensitive); selecting an item inherits department and unit | FR-13: catalog lookup (no free text by default) |
| BT-211 | 🔴 | Add by hand an ingredient **already present** in the list (from the plan) with a quantity | **A single** row, quantity **summed** (no duplicate), grouped in the correct department | FR-12/13: manual item aggregation |
| BT-212 | 🟡 | Add by hand a **q.b.** ingredient from the catalog | It appears as q.b. without quantity, in the correct department; no quantity prompt | FR-13: manual q.b. |
| BT-213 | 🟡 | In the picker type a new name → "Crea «xyz»" ("Create «xyz»") | If similar ones exist (fuzzy) it asks for confirmation, then opens the new-ingredient mini-form (department/unit/q.b.); free text goes **only** through here | FR-13: deliberate creation + anti-duplicate |

## Hidden checked items, funnel and audit log (List tab Addendum, FR-32/33/34 v0.7.1)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-220 | 🔴 | With the funnel on "nascondi" ("hide") (default), check off an item (tap on the row or on the checkbox, FR-44) | The item **disappears** from the view and the list gets **shorter**; `list_check` is NOT touched (it stays checked underneath); the snackbar «✓ nome — Annulla» ("✓ name — Undo") appears (BT-318) | FR-32: hide-checked is only a view |
| BT-221 | 🟡 | Check off **all** the items of a department (with hide on) | That department's **header** disappears too | FR-33: empty department header hidden |
| BT-222 | 🔴 | Tap the **funnel** → "mostra spuntati" ("show checked") | The checked items reappear struck through and can be **unchecked**; tap again → they're hidden again | FR-33: funnel toggle |
| BT-223 | 🟡 | Set "mostra" ("show"), close and reopen the app | The preference is **remembered** (per device, not synced: the other device may differ) | FR-33: `shared_preferences` pref |
| BT-224 | 🔴 | Add an item by hand, then remove another → tap the **eye icon** | The audit log shows an `Aggiunto` ("Added") event and a `Rimosso` ("Removed") one with snapshot name/quantity and local time, newest at the top | FR-34: append-only audit log |
| BT-225 | 🟡 | On Device A add an item → look at the **eye icon** on Device B | The event appears on B too (household-shared log) | FR-34: log sync |
| BT-226 | 🟡 | Delete the ingredient of a logged item → reopen the audit log | The event stays **readable** thanks to the name/quantity snapshot | FR-34: durable snapshot |
| BT-227 | ⚪ | Change the plan (automatic regeneration) and check/uncheck items | **No** event generated by the automatic churn nor by check/uncheck | FR-34: scope limited to user actions |
| BT-280 | 🟡 | With the funnel on "nascondi" (default): plan a dish on a future evening → **check off** one of its ingredients (it disappears) → plan **the same dish** next week too | The ingredient **becomes visible again**, unchecked, with the **summed** quantity (e.g. 500 g → 1000 g) | The need doubled correctly but `list_check` survived the regeneration, and the funnel (default: hide) made the row disappear **without any signal** — reported 08/08/2026 ("ho aggiunto la pizza a settimana prossima e gli ingredienti non sono comparsi" ("I added the pizza to next week and the ingredients didn't show up")). See `staleManualIngredientIds`. ⚠️ **It is not 🔴 for a precise reason**: the defect lives entirely in `ListRepository.generate()` + a pure function, with nothing browser-specific, and it is covered end-to-end by `list_stale_checks_test`. Putting it in the smoke set would mean adding to `smoke.spec.ts` a case never calibrated on a deploy — and a locator FAIL in there can't be told apart from a real regression, which is exactly the guarantee that suite sells |
| BT-281 | 🟡 | Check off an ingredient of a dinner **today/tomorrow** → let the day pass (or move the dinner into the past) → re-plan the same dish on a future evening | The row comes back on the list **unchecked** and visible | Orphan check on a rolling list: the row was reborn already checked and stayed invisible forever (until "Reset spesa") |
| BT-328 | 🟡 | Default funnel → **+** → add from the catalog **Carote 500 g** → **check off** the row (it disappears) → on a future evening plan a dish with carrots (e.g. Polenta e brasato: 200 g for 4 servings) → go back to Lista. Then add **Latte** and **Pane** by hand, check off only the Latte → ⋮ → **Reset spesa** (funnel on "mostra spuntati") | The Carote **come back** visible, unchecked, with **200 g** (the dish only), **not 700**. After the reset the **Latte is gone**, the Pane **is still there** | Eternal manual items on the global list: an item added by hand and already bought never left (the ✕ exists only on free-text items, the reset kept them), it **added up** with every future dish using the same ingredient, and the cleared check (BT-280) brought it back to the surface — reported 17/10/2026 («700 g di carote» ("700 g of carrots") with a 200 g dish), verified on the household's data. See `boughtManualItemIds`; test `list_stale_checks_test` group G (G1 is the reported case). 🟡 for the same reason as BT-280 |
| BT-333 | 🟡 | Mark a catalog ingredient **q.b.** (e.g. "Biscotti per bambini", unit pz, "a piacere"). Default funnel → **+** → add it from the catalog (no quantity is asked) → **check off** the row (it disappears). Later → **+** → add the **same** q.b. item again | The item **reappears** in the list, unchecked (not only in the audit log). Control: a **recurring** q.b. item (FR-28) checked off and **not** re-added **stays hidden** until "Reset spesa" | A q.b. row carries no quantity, so `staleManualIngredientIds` (keyed on "need grew") never flags it: the old check is never cleared and the folded-in row stays hidden under the default funnel — the add lands in the audit log but the list looks unchanged (reported 16/11/2026, "biscotti per bambini"). Fix is temporal: `reAddedManualIngredientIds` flags an ingredient whose manual item postdates its check (inverse of `boughtManualItemIds`); `generate()` unions it into `stale`. The recurring control guards against over-clearing (FR-29/31). Tests `list_stale_checks_test` group H, `list_generation_test` group "reAddedManualIngredientIds". 🟡 for the same reason as BT-280 |
| BT-282 | 🟡 | **Remove** a generated row (long press → bottom sheet → "Rimuovi dalla lista" ("Remove from list")) → plan a new dinner that requires that same ingredient | The row **comes back** to normal (no longer struck through as "rimosso" ("removed")) | The `removed` override was permanent: a new dinner could no longer make the ingredient reappear |
| BT-283 | 🟡 | Check off an item, then change the plan **without touching that ingredient** (another dinner, another ingredient) | The checked item **stays checked** (and hidden) | Opposite regression: clearing the checks at every regeneration would violate FR-21 and restart the shopping from scratch at every plan change |

## Recipe source and CSV import (Recipe import addendum, FR-35/36)

> BT-235…242 and BT-297…303 apply only to a build that **includes** a recipe batch in `assets/`: since
> 17/10/2026 the batch is not in the repository, so a build made from the repository (CI included) has none and
> those cases don't apply. For a build without a batch, BT-329 applies.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-230 | 🟡 | Dish editor → fill in "Sorgente" with `ricetta di famiglia` → save → reopen the dish | The field shows `Ricetta di famiglia` (curated label) and in the catalog's filter sheet, "Sorgente" section, there is the `Ricetta di famiglia` chip with the book icon. The catalog **row** doesn't show the source (FR-39) | FR-35: `recipe_source` not persisted / migration `00025` not applied |
| BT-231 | 🟡 | On a household where an imported source exists (e.g. slug `sitoricette`, label `Sitoricette`): a second dish typing `Sito Ricette`, a third typing `sito-ricette`, a fourth typing `Ricette di mamma` | The second and third land on the **existing** source (a single `Sitoricette` chip in the filter); the fourth appears as its own source, with no migration | FR-35: extensible vocabulary + canonicalization onto a source already in the household (16/12/2026, `recipeSourceKey(existing:)`): without it a spelling variant would produce two filters for the same source |
| BT-366 | 🟡 | Household with an imported source (slug `sitoricette`): edit one of its dishes, leave "Sorgente" as shown (`Sitoricette`) and save; then in a hand-made dish type `SitoRicette` | The filter still shows **one** chip for that source, with all its dishes | FR-35 (16/12/2026): with no curated label for recipe sites, the save must fold a spelling onto the source already stored (`recipeSourceKey(existing:)`), or reopening + saving would split one source into two chips |
| BT-232 | 🔴 | Piatti → filters → "Sorgente" section → select a source → Conferma | **Only** that source's dishes remain (dishes without a source are excluded); the "filtri attivi" ("active filters") badge lights up and "Azzera filtri" ("Clear filters") empties it | FR-35: source filter |
| BT-233 | 🟡 | With **no** dish having a source, open the Piatti filters | The "Sorgente" section **doesn't appear** (no empty section) | FR-35: options derived from the catalog (`watchDistinctSources`) |
| BT-234 | 🟡 | Dish with source **and** URL → tap on the open icon | The original recipe opens in the external browser; the source stays just a label | FR-35: source and link are complementary, not alternatives |
| BT-235 | 🔴 | On an **already seeded** household (app used for days), launch a build that ships the batch → wait for the import → open Piatti | ~2,800 recipes appear with course/difficulty/time and the `Site IT` badge; the pre-existing catalog is **intact** and the run-once seed is **not** re-run | FR-36: import decoupled from `household.seeded_at` |
| BT-241 | 🔴 | First launch on a clean profile with the full batch: watch the app during the import (~30,000 rows) | The app stays **usable** (the import is fire-and-forget, it doesn't block the first frame); dishes appear progressively; no UI freeze | import via `batch()` instead of row by row: with single inserts on web it would be tens of thousands of round trips to the SQLite worker and the startup would stay busy for minutes |
| BT-242 | 🟡 | After the import, Supabase → `dish` table: count the rows; then watch a paired **second device** | The recipes reach Supabase and, via sync-down, the second device with no errors in the queue (the queue holds ~30k rows; it can take quite a while) | batch volume: PowerSync upload queue stuck or fatal errors skipping rows |
| BT-236 | 🔴 | Restart the app 2-3 times, then repeat on a second paired device | The imported recipes **don't get duplicated** (neither locally nor on Supabase), not even with two devices importing the same batch offline | FR-36: idempotency by `(household_id, seed_key)` + deterministic id (with random ids two devices would create two copies). **Manual, not automatable**: requires two paired devices and several restarts |
| BT-237 | 🟡 | Open an imported recipe "for 6" in the editor | The quantities shown are in **base 4** (e.g. 300 g in the CSV → 200 g), and the note "Le quantità sono per 4 persone" ("Quantities are for 4 people") is consistent | FR-36: rescaling `× 4/dosi_per` + centralized rounding |
| BT-238 | 🟡 | If the batch mentions a new ingredient, open Ingredienti after the import | The ingredient exists **only once**, with department and unit from the seed (not "Senza reparto", not a free unit) | FR-36: creation of missing ingredients, idempotent by `seed_key` |
| BT-239 | 🟡 | Rename an imported recipe → restart the app | The changed name **stays** (the import doesn't overwrite an existing row) | FR-36(e): imported dishes ordinary and editable |
| BT-240 | ⚪ | Build with a deliberately broken batch (unit outside the enum or `dosi_per=0`) → launch | The app **starts normally**; the console shows "Import ricette non valido" ("Invalid recipe import") with the list of problems and **no** row written | FR-36: explicit error, validation before the transaction, import not fatal at startup |
| BT-329 | 🟡 | Build made from the repository (**without** a batch in `assets/`), `--profile` build → first launch on a clean profile → console; then Settings → Manutenzione ("Maintenance") → «Rilancia import ricette» ("Re-run recipe import") | In the console `importRecipes: RecipeImportResult(no recipe batch bundled in this build)`; no errors, catalog and family dishes seeded as always. The SnackBar says «Questa build non include un pacchetto di ricette» ("This build includes no recipe batch"), **not** «Import non riuscito» ("Import failed"). In Network **no** request to `assets/assets/import_ricette.csv` | Batch removed from the repository (17/10/2026): absence must be read from the `AssetManifest`, not from a failed load — on the Worker a missing asset answers `index.html` with a 200 (`not_found_handling = "single-page-application"`), and the «loaded» CSV would be HTML |
| BT-330 | ⚪ | Deploy from scratch **without real data**: copy `test/fixtures/recipe_batch/*.csv` into `assets/` → build → first launch → Piatti → **Tutti** ("All") view | The **8** «(esempio)» ("(example)") recipes appear with course, and the `Esempio` source chip in the filter sheet; «Risotto al limone (esempio)» has 320 g of rice (480 g for 6 → base 4). Never on an instance with real households: the recipes would be imported there | Import path on a real build with the synthetic batch (phase 4 of the release): proves that the fixture's format is the app's |
| BT-316 | 🟡 | (Owner's instance only, 10/10/2026.) After the deploy of migration `00030`: Piatti → **Tutti** view → filters → "Sorgente" section | Three hand-typed variants of one imported source (a domain, a variant with an extra letter, a section name) are gone; their dishes appear under that source on **both** devices, and the ones created by hand stay in "Miei" ("Mine") | Migration `00030`: hand-typed sources that split the same source into four chips. Since 16/12/2026 the file is a no-op without the literal values (no site names in the repository), already applied where it mattered |

## Import from other sources (Addendum v0.9, FR-37)

> The shipped batch combines Site IT and the Danish recipes (Site DK-A, Site DK-B). The conversion rules are
> covered by the Dart tests (`test/tool/`); here we verify what can only be seen in the app.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-297 | 🟡 | Piatti → filters → "Sorgente" section | Besides the Italian source, the chips of the **two Danish sources** appear (humanized slugs since 16/12/2026: the code no longer curates site labels); selecting one leaves only that source's recipes | FR-37.9: `recipe_source` not carried by the batch |
| BT-298 | 🟡 | Settings → language **English**, then **Italiano** → Piatti → search `Frikadeller` and open it | The dish name stays **"Frikadeller"** in every language; the **ingredients** instead get translated (e.g. `Carne macinata mista` / `Mixed mince` / `Blandingsfars`) | FR-37.7: dish names never translated; a recipe `seed_key` that collided with an ingredient's would inherit its translation (shared namespace, see `CLAUDE.md`) |
| BT-299 | 🟡 | Open the Site DK-B recipe **"Lasagne"** (source Site DK-B) in the editor | Among the ingredients there is **no** "Tomatsalat" (it was the Tilbehør section); the tomato paste is **140 g** (from the stated weight "1 dåse (ca. 140 g)"), the milk **0.6 l** | FR-37.5 (side dish inside the dish) and FR-37.4 (weight hint ignored: "1 dåse" would have become 400 g) |
| BT-300 | 🟡 | Plan **"Bøf stroganoff"** (Site DK-B) for a future dinner → Lista | **No** water appears in the list (`Kildevand` / `Acqua naturale`); celeriac, potatoes and kale from the "Grov selleri-kartoffelmos"/"Grønkålschips" section appear | product owner (PO) decisions on the PoC: `vand` rows skipped; sections with their own name kept |
| BT-301 | 🟡 | Household already populated with the Site IT batch → build that ships the extended batch → wait for the import → Piatti → `Site IT` filter | The Site IT recipes are **all** there (~2,810, none gone, no duplicates); the Danish ones are **added** | the generator's `--apply` rewriting the CSV with only the run's sources: without `PreservedRows` a Danish-only batch would have taken the Site IT recipes away from new devices. Also guarded by `test/tool/recipe_import_test` (Site IT count in the shipped CSV) |
| BT-302 | 🟡 | First launch on a clean profile, `--profile` build → console. **Note T in CLAUDE.md** («Measured cost on web») | `importRecipes: RecipeImportResult(created: 3961, …) in T ms` with T in the order of **30 s** (29.6 s on 29/09/2026: `--profile` build, headless Chromium locally); the app stays usable during the import | first-launch cost of the largest batch. A T of minutes is almost certainly a query of the open screens re-running at every block, not the import: before the fix it was 283 s, 93% of it in the Ingredients catalog's usage count (a LEFT JOIN that couldn't use PowerSync's index) |
| BT-303 | 🟡 | **Normal** launch (batch already imported), `--profile` build → console, then tap the tabs right away | `importRecipes: RecipeImportResult(created: 0, skipped: 3961, …) in T ms` with T of **a few tens of ms**; no UI blocking in the seconds after launch | fast path of the no-op import (29/09/2026): it used to build the full plan (~42k CSV lines, ~50k SHA-1 ids) and read all the dishes to find out there was nothing to do — ~520 ms measured on the web, on the main thread, at every launch |
| BT-365 | ⚪ | (Local tool, 16/12/2026.) Fresh clone: `tool/mappings/` holds only `example.json`. Run `dart run tool/recipe_crawl.dart --site nope`; then copy `example.json` to `tool/mappings/<site>.json`, set `source` and `crawl.base` to a real site, run `--site <site> --sitemap` | The first command refuses and lists the configured sites (only `example`); after the copy the sitemap listing works with **no code change**; `git status` shows the new mapping as ignored | FR-37.2 crawler made generic: site names and parameters moved out of the code into the git-ignored mappings (no site named in the public repository) |

## Cosa posso fare? ("What can I make?") (Addendum v0.9, FR-38)

All 🟡, and not by oversight. The mode writes nothing (no sync, no data at risk). The rules live in a pure module covered by `what_can_i_make_test`, and the wiring to the UI by `test/ui/what_can_i_make_screen_test.dart`. A 🔴 case would have to be added to `smoke.spec.ts` without ever having been calibrated on a deploy: the same reason as BT-280.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-290 | 🟡 | Piatti → **"Cosa posso fare?"** chip → in the picker check two common ingredients (e.g. `Uova`, `Zucchine`) → "Aggiungi (2)" ("Add (2)") | The picker opens **by itself**, multiple-choice, **without** "Crea nuovo ingrediente". In place of the search the two chips appear. The results are **sorted by coverage**: first "Hai tutto" ("You have everything"), then "N di M ingredienti · Manca/Mancano K" ("N of M ingredients · K missing"), and at equal coverage those with fewer missing come first. Tap "Mancano K": the localized names of the missing ones appear, **without** the q.b. ones. The "N piatti" ("N dishes") count adds up | FR-38.2/3/4: ordering, count and names of the missing, q.b. excluded from the comparison |
| BT-291 | 🟡 | With the mode active → filters → Sorgente `Site IT` (then add Tempo ("Time") `Veloce`) → Conferma | Only that source's (and quick) dishes remain, **still in coverage order**. In the filter sheet the "Ordina per" ("Sort by") section **is not there**. With zero results: "Nessun piatto con questi ingredienti rispetta i filtri attivi" ("No dish with these ingredients matches the active filters") + "Azzera filtri" | FR-38.5: the mode composes with the existing filters (AND), without a second filter system |
| BT-292 | 🟡 | Pick 2-3 ingredients → tap the "Cosa posso fare?" chip again (exit) → re-enter. Keep the Network tab (Fetch/XHR) open | On exit the name search and the full catalog come back. On re-entry the selection is **empty**: the picker reopens with no checks and, if you close it, the screen asks for the ingredients. **No** REST writes (`POST`/`PATCH` on `/rest/v1/`) while you use the mode, and nothing appears on the other device | FR-38.6: ephemeral selection, never persisted nor synced (outside pantry management) |
| BT-293 | 🟡 | Full catalog (FR-36 batch, ~2,800 recipes) → mode → add and remove very common ingredients in quick succession (`Cipolle`, `Uova`, `Patate`) | After the first load of the index the list reorders **immediately** at every tap: no spinner, no list stuck on the previous result | an index rebuilt or a SQL query per tap (W2), or a stream created inside `build()`: with the full batch it would be the same "stuck screen" as BT-260 |
| BT-294 | 🟡 | Pick **only** q.b. ingredients (e.g. `Sale fino`, `Pinoli`) | The chips are **dimmed**, with the explanation on long press. The screen keeps asking for an ingredient, with the note on q.b. It does **not** say "nessun piatto" ("no dish") | FR-38.3: q.b. ones always count as available and don't narrow anything |
| BT-295 | ⚪ | In the mode tap a result → the **dish detail** opens → "Modifica" ("Edit") → add or remove one of the dish's ingredients → save, go back to the detail, then to the catalog | The detail opens (FR-40), with the ingredients you have marked by a check mark; "Modifica" opens the normal editor. On return that dish's coverage reflects the change and the selection is intact | FR-38.7 + index re-subscribed on return (`_reloadAfter`), as the same precaution as the catalog stream. Since 09/10/2026 the tap opens the detail, no longer the editor (FR-40) |
| BT-296 | 🟡 | In the mode, with 2-3 ingredients chosen → tap the **Piano** tab → go back to **Piatti** | The mode is **closed**: name search and full catalog, "Cosa posso fare?" chip off. Re-entering the mode the selection is empty. Whereas opening a dish (BT-295) or Settings and coming back does **not** close anything | FR-38.6 (decided with the PO on 28/09/2026): the selection ends on tab switch. `app_shell`'s `IndexedStack` keeps the hidden tab alive without notifying it, so without `DishesScreen(isCurrentTab:)` the selection would survive the tab switch |

## Audit 01/08/2026 — fix regressions (sync, calculation, catalog)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-263 | 🔴 | Plan 2 dinners with ≥3 distinct ingredients → open Lista → change the plan → let it regenerate | The list shows ALL the aggregated rows after every regeneration, not only the last | `generate()` used `batch()` after the DELETE in the same transaction — the shape that on the web backend committed only the last statement; with 1-2 rows the symptom was invisible |
| BT-264 | 🔴 | Week with a 3-dish day → "Copia settimana precedente" onto a NON-empty week → "Sostituisci" | All 3 dishes appear on the target day (even after a reload) | `addDishes` used `batch()` inside `copyWeek`'s transaction, after the replace's DELETE |
| BT-265 | 🔴 | PWA in background >1h (token expired) → reopen → check off 2-3 items in the list → wait for the sync | The checks DO REACH Supabase (late at most); no silent revert at sync-down | 401/403 classified as fatal: every queued row was skipped as permanent and then reverted — the supermarket checks vanished with no errors |
| BT-266 | ⚪ | Delete an imported dish → Settings → "Rilancia import ricette" → wait for sync → reload | The re-imported dish STAYS (same deterministic id) | the upsert-first/delete-after grouping collapsed delete-then-recreate of the same id into "deleted" |
| BT-267 | 🔴 | "Sempre in lista" ingredient never used in a dish → delete it from the catalog → wait ~15s | It stays deleted: it does NOT reappear at the sync round | `deleteIfUnused` didn't clean the list references: the FK rejected the DELETE server-side and the sync-down resurrected the ingredient |
| BT-268 | 🟡 | Add "Latte intero" to the list by hand → merge "Latte intero" into "Latte" → wait ~15s | The duplicate stays merged; the manual item follows the target | `merge()` repointed everything EXCEPT `list_manual_item` — the FK rejected the DELETE and the "merged" one reappeared |
| BT-269 | 🟡 | Dish with 0.2 kg of an ingredient (base 4) → dinner for 6 → Lista | 0.3 kg, NOT 0.4 | plain ceil on binary drift: 0.2×1.5 = 0.30000000000000004 → 0.4 kg (+33%) |
| BT-270 | 🟡 | Device A: exclude a recurring item from the list → look at Device B; then "Reset spesa" on B | B regenerates by itself (the recurring item disappears); after the reset the recurring item COMES BACK immediately on both | `watchPlanHash` didn't observe `list_recurring_exclusion` and the reset didn't regenerate |
| BT-271 | 🟡 | Dish with source "Ricetta di famiglia" ("Family recipe") → reopen it in the editor → Salva ("Save") without touching anything → filters | The source stays ONE (`famiglia`), a single chip | the label→slug round trip corrupted the key into `ricetta-di-famiglia` and split the filter in two |
| BT-272 | 🟡 | Week starting on Sunday (Settings) → look at the header of the Plan and of the History | Plan: range = first/last dates of the WINDOW shown (Sun→Sat), week number = ISO week of the Monday in the window. History: always ISO Mon→Sun | `_rangeLabel` passed `week_start_day` as the weekday to `dateOfIsoWeek`: header shifted up to 6 days ahead of the real dates |
| BT-273 | ⚪ | "Sorprendimi" → remove BY HAND the auto-assigned dish from the dinner | The "Annulla" button turns off by itself | the stream observed only `week_plan`, not `plan_day_dish` |
| BT-274 | 🟡 | Settings → "Inizio settimana" ("Week starts on") → Sunday → go back to Piano (without reload); then change it from the OTHER device | The grid IMMEDIATELY becomes the Sun→Sat window with **ascending dates** (e.g. Sun 2 → Sat 8, the Sunday BEFORE the ISO Monday), in both cases; header = window range | two bugs: (1) `weekStartDay` read one-shot in `didChangeDependencies` — with the Plan in an IndexedStack "l'impostazione non faceva niente" ("the setting did nothing") until a reload; now `watchWeekStartDay()` (stream). (2) the old reordering of the ISO week showed the CLOSING Sunday at the top: "dom 9" ("Sun 9") above "lun 3" ("Mon 3"), dates out of sequence (reported 04/08/2026); now the view is a window of 7 consecutive dates (`planWindow`), straddling two ISO weeks |
| BT-276 | 🟡 | Week start = Sunday, dinner planned on the Saturday of the visible window → "Sorprendimi" → "Annulla"; then "Copia settimana precedente" | Sorprendimi fills ONLY the visible days (including the straddling Sunday, which falls in the previous ISO week); Annulla empties only those; the copy brings the previous window onto the visible one day by day | the Plan actions operated on the whole ISO week: with the shifted window they would also have filled/emptied/copied days not shown (e.g. the closing Sunday out of view). Window-aware primitives in `PlanRepository` (`surpriseMeWindow`, `undoSurpriseMeWindow`, `copyWindow`), test `plan_repository_test` group "finestra spostata" |

## Faster sync 04/08/2026 — bucket priorities and upload batches

> Context: a re-pair with the FR-36 batch (~30k rows) left the phone "downloading" for minutes before showing
> ANYTHING (reported 04/08/2026 on a real Android device). The sync rules now have **two buckets with priorities**
> (menu-first: everything except `dish_ingredient` at priority 1; since 05/12/2026 they are two **Sync Streams** with the
> same priorities, see "Sync Streams" below) and the connector drains the upload queue in blocks of 1000
> (previously 100), with the SINGLE HTTP request however capped (250 rows/upsert, 100 ids/delete): a monolithic POST of
> 1000 rows died with "Failed to fetch" on a weak mobile network and, retried identical, kept the first sync stuck (04/08). ⚠️ The file in the repo is the **source of truth**: the `sync-config` job of `deploy.yml` applies it to the Cloud instance on every
> push to `main` touching `powersync/**` (no manual changes in the dashboard: they would be overwritten). Changing the
> buckets makes existing devices re-sync the redefined buckets too (one-time cost).
> Storage note: since SDK 2.2.0 **new** web databases use OPFS (fast); a DB created with older SDKs stays on
> IndexedDB (slow) until the site data is cleared.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-277 | 🔴 | Pair a clean device with a household with the full batch (or virgin profile + bootstrap) → look at Piano/Piatti as soon as the app starts | Menu, dish catalog and list appear within **seconds** (priority-1 checkpoint); `dish_ingredient` (~27.6k rows) keeps downloading behind without blocking the UI | single bucket without priorities: nothing on screen until the whole ~30k-row checkpoint is downloaded and applied — minutes of "empty" app (the bug experienced on 04/08/2026) |
| BT-278 | 🟡 | Same scenario: open Lista right after the first render, then wait for the sync to complete | The list may be born **partial** but regenerates **by itself** when `dish_ingredient` completes (the fingerprint diverges → FR-21); no user action | list generated on partial data that stays wrong after the sync ends |
| BT-279 | 🟡 | Device A: exclude a recurring item + add/remove a manual item → Device B: watch the list and the eye icon (audit log) | Exclusion and events arrive on B (overlaps BT-270/BT-225, which remain the operational cases) | sync rules in the dashboard lacking `list_recurring_exclusion`/`list_event`: the repo lacked them until 04/08/2026 — exclusions and log **didn't sync at all**. Automatic tripwire: `test/sync_rules_test.dart` (every table of the client schema must appear in the rules) |

## Sync Streams (05/12/2026)

> Context: PowerSync deprecated the Sync Rules format (`bucket_definitions`, warning in the dashboard: "will be removed in
> the next major version of the PowerSync Service"). `powersync/sync-rules.yaml` is now a Sync Streams config
> (`edition: 3`): two auto-subscribed streams, `by_household` (priority 1) and `by_household_bulk` (priority 3, only
> `dish_ingredient`), every query filtered on `my_households` (`membership WHERE device_id = auth.user_id()`). Same data and
> priorities as before, checked offline with the service's compiler. Deploying it makes **every device re-download
> everything once**. Two-device propagation after a deploy is automated by SM-15/16; this case is the one-off check of
> what only a human can see.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-353 | 🟡 | After the "Deploy" run that ships a sync-config change (or by hand): (a) PowerSync dashboard → the instance → Sync Streams: the deployed config and its status; (b) on a phone already in use, open the app and watch Settings → Sincronizzazione, then Piano; (c) make a change on device A and watch device B **without reloading**; (d) Lista → eye icon (audit log): times of past events; Piatti → a dish planned weeks ago: «N settimane fa»; (e) run "PowerSync keep-alive" by hand | (a) No deprecation warning; the config shows as active once processing ends (the previous one keeps serving until then). (b) One full re-download: the menu appears within seconds (priority 1) while `dish_ingredient` keeps downloading, then "Connesso"; no data lost, no duplicate. (c) The change arrives within seconds (as SM-16). (d) Times and "weeks ago" as before the deploy: timestamps now arrive as ISO 8601 with a `T`, the format drift already writes. (e) Green; the log reads `default streams: by_household, by_household_bulk` and 0 buckets | A stream without `auto_subscribe: true` syncs **nothing**, silently (the app calls `connect()` and never subscribes by name); a query not filtered on `my_households` would send a household's data to every authenticated identity (the keep-alive turns red with `payload`); `edition: 3` changing the timestamp format the app reads. Shape tripwires: `test/sync_rules_test.dart` |

## CAPTCHA on anonymous sign-in (P1.3, 14/12/2026)

> Context: anonymous identities are free to mint, so the per-device pairing throttle (00017) could be sidestepped.
> With Supabase's CAPTCHA protection on, the **first** anonymous sign-in of a device needs a Cloudflare Turnstile
> token. Turnstile can't render inside the app (COEP blocks its iframe), so a device with no session goes to
> `/captcha.html` (served by the Worker **without** COOP/COEP) and comes back with `?captcha_token=`, which the app
> spends at once and strips from the URL. A build without `TURNSTILE_SITE_KEY` signs in as before. The keep-alive
> never signs in to Supabase any more (it signs its own token for PowerSync), so CAPTCHA can't turn it red.
> Setup and order: `docs/DEPLOY.md` §13. The smoke set replaces Turnstile with a fake that sends Cloudflare's dummy
> token: it passes only while CAPTCHA is off or on an instance with Turnstile's **test** secret key.
> Logic pinned by `test/core/captcha_test.dart`; the redirect, the `?code=` round trip, the token in the sign-in body,
> its removal from the URL and the retry screen were checked end to end in Chromium against a local build
> (14/12/2026, Turnstile and Supabase stubbed).

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-357 | 🟡 | With `TURNSTILE_SITE_KEY` set and deployed: a **private window** on Chrome desktop, then a brand-new iPhone Safari tab (and the installed PWA after "Aggiungi a Home", if you can spare a fresh one) → open the app; then repeat with a pairing link `…/?code=123456` | The app goes to `/captcha.html` ("Un attimo: controlliamo che tu non sia un robot", in the browser's language), Turnstile passes (usually without a click), the app starts normally (BT-01: anonymous `auth/v1/signup` with `gotrue_meta_security.captcha_token` in the body → `rpc/bootstrap_household`). The URL bar ends **without** `captcha_token`. With the pairing link the "Inserisci codice" screen opens pre-filled, as before. DevTools on `/captcha.html`: response **without** `Cross-Origin-Embedder-Policy`; on `/`: still `crossOriginIsolated === true` | A Turnstile iframe blocked by COEP inside the app (why the page exists); the Worker dropping isolation on the app document by mistake (PowerSync WASM needs it); a pairing `?code=` lost on the detour; a spent token left in the URL and resent on reload |
| BT-358 | 🟡 | CAPTCHA **on** in Supabase (§13 step 5): `curl -s -w "\n%{http_code}\n" -X POST "https://<ref>.supabase.co/auth/v1/signup" -H "apikey: <publishable key>" -H "content-type: application/json" -d '{}'`; then on an already-set-up phone: close and reopen the app, make a change, watch it reach the other phone | The curl answers **400** with `"error_code":"captcha_failed"`: an anonymous identity can't be minted without a human check. The set-up phones notice nothing: they keep their session (token refresh is exempt from CAPTCHA) and sync as before | P1.3 itself: free anonymous identities sidestepping the per-device pairing throttle. And the regression the other way: CAPTCHA logging out or blocking devices that already have a session |
| BT-359 | 🟡 | (a) On `/captcha.html` wait more than 5 minutes after the check passes without letting the app load (e.g. DevTools → Network → Offline right after the redirect, then back online and reload); (b) the same with the Supabase secret key deliberately wrong on a **staging** instance | The app shows "La verifica anti-robot non è andata a buon fine o è scaduta" with **"Ripeti la verifica"**; the button goes back to `/captcha.html` and, with a fresh token (a), the app starts. No loop: without a tap, nothing redirects by itself | An expired or refused token ending on the generic startup error with no way out but clearing site data, or an automatic redirect loop |
| BT-360 | 🟡 | After switching the keep-alive to its own token (`docs/powersync_keepalive.md`, "Set up or rotate the signing key"): run "PowerSync keep-alive" by hand; then, with CAPTCHA on, run it again | Both runs green as BT-304/BT-352; log `signed a 15-minute token for "forkast-keepalive" (kid forkast-keepalive-YYYYMMDD, aud https://<instance>.powersync.journeyapps.com)` (the instance URL: `authenticated` is refused with `PSYNC_S2105`, 14/12/2026); **one** request only (no Supabase in the run). The PowerSync log shows the connection with user id `forkast-keepalive` | The keep-alive turning red the day CAPTCHA goes on (`captcha_failed` on its password sign-in), and with it a silent deprovisioning a week later; a key pair whose halves come from different keygen runs (`auth`, HTTP 401) |
| BT-361 | 🟡 | After `node scripts/setup.mjs staging` (DEPLOY §14): the next Deploy run, then the Browser smoke set it triggers. Open the deploy (two calls: `production`, `staging`), the smoke run's log and summary; then on prod `SELECT is_open FROM bootstrap_gate;` | Deploy: both calls green; the staging `web` job deploys `--name <name>-staging`, its `sync-config` always deploys. Smoke: runs in the `staging` Environment, target = the staging URL, SM-5/SM-15/SM-17 green **with CAPTCHA on** (the run's virgin profiles go through `/captcha.html` with the test keys); gate and QA cleanup act on staging. Prod's gate stays closed and is never opened by the run | decision of 14/12/2026 (smoke set on staging): CAPTCHA in prod making every smoke profile fail at sign-in; QA households in the family database; a smoke run's gate/cleanup acting on a different database than the one it tested; a staging failure blocking a production deploy |
| BT-362 | 🟡 | After the deploy that applies `00035` (P4): in prod's SQL Editor run `SELECT c.relname FROM pg_class c WHERE c.relnamespace='public'::regnamespace AND c.relkind IN ('r','p') AND has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE');` and `SELECT d.defaclobjtype FROM pg_default_acl d, aclexplode(d.defaclacl) a WHERE d.defaclrole='postgres'::regrole AND d.defaclnamespace='public'::regnamespace AND a.grantee='anon'::regrole;`; then use the app on a set-up phone (a change reaches the other phone) | Both queries return **0 rows**. The app works as before: it never queries as `anon` | P4: the legacy `anon` grants of a pre-30/05/2026 project (every privilege, TRUNCATE included, on the 17 synced tables, and on every new object by default). And the regression the other way: a revoke that reached `authenticated` and broke sync |
| BT-363 | 🟡 | After setting `CSP_ENFORCE=true` (DEPLOY §5.4), first on the `staging` Environment: redeploy; `curl -sI <staging URL>/` shows `content-security-policy:` and no `-report-only`; the staging smoke set is green (BT-07 included); then in a private window on staging the captcha check passes and the app syncs. Only then set it as a repository variable for production and repeat the `curl` + a private-window open on prod | Enforcing the CSP blocks something the app needs (a font, CanvasKit, Supabase/PowerSync, Turnstile) and the app or the first sign-in breaks; or the switch doesn't reach the header |
| BT-364 | 🟡 | With `STAGING_ENABLED=true`, a push that deploys: in the Deploy run, `staging` finishes before `production` starts. A run where staging fails (e.g. a re-run with a staging secret temporarily wrong, or just the next real red): `production` shows as skipped. With `STAGING_ENABLED` unset: `staging` skipped, `production` runs | A migration or build that breaks staging reaching prod anyway (side-by-side deploy until 15/12/2026); or, the other way, prod never deploying when staging is off |

## iOS PWA — safe area and viewport (bug reported 01/08/2026)

> Instrumentation for the phone: open the app with **`?debugInsets=1`** — live overlay with `env()`, `padding`, `viewPadding`, `viewInsets` and size; no console needed. The cases must be run on a REAL iPhone, in (a) a Safari tab and (b) the installed PWA.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-280 | 🔴 | Standalone PWA: cold-start it → look at the bottom nav and the FAB | Nav and FAB ABOVE the home indicator; the app bar below the status bar; no content cut by the notch | the Flutter web engine ignores `env(safe-area-inset-*)`: without `viewport_fix.js` + `SafeAreaMediaQuery`, SafeArea is a no-op and the full-bleed covers the controls |
| BT-281 | 🔴 | Open a form (new ingredient) → keyboard up → type → close the keyboard → repeat 4-5 times | The layout ALWAYS goes back in place: no content "slid" under the bars | the layout-viewport scroll that iOS doesn't rewind on blur — the reported intermittency; recovery in `viewport_fix.js` + body `position:fixed` |
| BT-282 | 🟡 | Safari tab: scroll to collapse the bar → go back to the top → rotate the device → rotate back | Header and bottom nav stay inside the visible area at every transition | insets not recomputed on rotation (`forkast-safearea-changed` event) |
| BT-283 | 🟡 | Send the app to the background → reopen it (even after minutes) | No residual shift; with `?debugInsets=1` the values come back consistent | stale scroll restored by iOS on resume (recovery on `visibilitychange`) |
| BT-284 | 🟡 | Ingredient picker from the List (keyboard up from the opening) | The "Crea «…»" item and the bottom of the list are NOT covered by the keyboard | `viewInsets.bottom` not applied to the picker sheet |
| BT-285 | ⚪ | Android/desktop: full round of the manual smoke set | No regression: on non-iOS `__forkastSafeArea` is 0 and the override is a passthrough | the iOS fix spilling over onto the other platforms |

## Maintenance: update app and re-import (Settings)

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-250 | 🔴 | With the app open, publish a new deploy → Settings → Manutenzione → "Aggiorna l'app" ("Update the app") → Conferma | The app reloads and **runs the new build** (the just-published features are there); local data stays | PWA stuck on an old `main.dart.js`: the server serves the new assets but the code that reads them doesn't run, so the new features "don't exist" with no error at all. You need to unregister the SWs **and** empty CacheStorage: only one of the two is not enough |
| BT-251 | 🟡 | On iPhone/Android (native app, not PWA) open Settings → Manutenzione | The "Aggiorna l'app" item **doesn't appear** (no inactive item) | `canForceAppUpdate` via conditional import: on native there's no service worker to update |
| BT-252 | 🔴 | Household already populated → Settings → "Rilancia import ricette" | SnackBar "Nessuna ricetta nuova: sono già tutte in catalogo" ("No new recipes: they are all in the catalog already"); **no duplicates** in Piatti | FR-36 idempotent by `seed_key`: a manual re-import must never duplicate |
| BT-253 | 🟡 | Freshly paired device B, before the ingredient catalog is synced → "Rilancia import ricette"; then retry once the sync has happened | Before: "Nessuna ricetta nuova" ("No new recipes") (the import exits because of the empty catalog, writes nothing); after the sync: import run with the count | guard on the empty catalog: without it, a freshly paired device would create a parallel catalog |
| BT-254 | 🟡 | During the re-import watch the menu item | It shows a spinner and can't be tapped until it finishes | double tap → two concurrent imports |
| BT-255 | 🔴 | Publish a new deploy → on the phone close the PWA completely and reopen it (cold start, with network) | Within a few seconds the app reloads **by itself** and runs the new build (check: a just-published feature is there); local data stays | silent auto-update (04/08/2026): PWA stuck on a weeks-old build = "la sync è rotta" ("sync is broken") with no error at all — the most expensive failure to diagnose so far. `maybeAutoUpdate` compares `APP_BUILD_ID` with `/build_id.txt` (no-store) and calls `forceAppUpdate()`; anti-loop in sessionStorage; offline → no-op |
| BT-256 | 🟡 | With the app open, restart/redeploy the PowerSync instance (sync rules redeploy) → do NOT touch the phone for ~3 minutes | The sync recovers **by itself**: "ultima sincronizzazione" ("Last sync") becomes fresh again without a manual reload | `SyncWatchdog` (04/08/2026): after a redeploy the streams drop and the SDK's backoff kept the client "Forbundet" ("Connected") but stuck for tens of minutes; the watchdog does disconnect+connect when there is an error + no checkpoint for >2 min (pure logic in `sync_health_test`) |
| BT-257 | 🟡 | Settings → Manutenzione → "Versione build" ("Build version") row: read it on both devices, then tap with the app already updated; tap again right after a new deploy | The row shows `#N · sha · data` (equal on updated devices — it's the spoken comparison that was missing on 04/08); tap when up to date → "Sei già alla versione più recente" ("You're already on the latest version"); tap with a new build published → it updates and reloads | visible versioning + smart check: the manual check ignores the auto-update's anti-loop (the tap is explicit intent) and doesn't touch SW/cache when not needed; "Aggiorna l'app" stays as the blunt fallback at the bottom |

## PowerSync keep-alive (Free plan) and closing sign-ups (07/10/2026)

> Context: on the PowerSync Free plan an instance **with no deploy and no client connections for more than 7 days is
> deprovisioned**; restoring it is a redeploy, which reprocesses everything and re-syncs every device (~30k rows with the
> recipe batches). `.github/workflows/powersync-keepalive.yml` (Mondays 04:17 UTC, plus by hand) connects as a
> real PowerSync client with an identity **without a household**: `/sync/stream` with a token it signs itself → first
> checkpoint (zero buckets, zero rows) → **connection held for 7 minutes** → disconnect. (Until 14/12/2026 it signed in
> to Supabase with email/password; CAPTCHA, P1.3, made that impossible: see "CAPTCHA on anonymous sign-in" below.) The hold is the 05/12/2026 fix: PowerSync Cloud
> counts connections from a metric exported every 5 minutes, which only sees connections open at that instant, so the
> old sub-second run was never counted and the instance was deprovisioned while every run was green (BT-352). While the
> Email provider is on, public sign-ups stay closed only thanks to the `before_user_created` hook (migration `00028`). Runbook:
> `docs/powersync_keepalive.md`; one-time setup: `docs/DEPLOY.md` §7. Neither case is in the smoke set: they don't
> concern the deployed bundle, but Supabase/PowerSync/GitHub config.
>
> BT-315 (10/10/2026) protects the **quota** of the same Free plan from this suite's runs: see "Automated
> version of the smoke set", the bullet on the sample.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-304 | 🟡 | GitHub → Actions → "PowerSync keep-alive" → *Run workflow* (`main`) → open the run; then PowerSync dashboard → instance → logs at the time of the run | `unit` and `keepalive` jobs green; summary «✅ … first checkpoint in N ms — 0 buckets, 0 rows; default streams: by_household, by_household_bulk. Connection held for ~420 s»; in PowerSync a sync connection with client id `forkast-keepalive` (user agent `forkast-keepalive/1`) and **no** operations downloaded; the instance shows as active | Free plan deprovisioning after >7 days without connections (a holiday is enough): restoring is a redeploy with full reprocess and re-sync of all devices. And the keep-alive silently downloading data: if the identity ends up in a household or the sync rules acquire a bucket not tied to `membership`, the script fails with stage `payload` instead of carrying on. Rejected alternative: scheduled redeploy of the sync rules (it counts as activity but causes precisely the reprocess) |
| BT-352 | 🟡 | On a day nobody in the family opens the app: GitHub → Actions → "PowerSync keep-alive" → *Run workflow* (`main`); note the start time. When it ends, PowerSync dashboard → the instance → metrics/usage → concurrent connections over that window | The `keepalive` job takes **~7–8 minutes** (not seconds); log: `holding the connection for 420 s` then `disconnected after 420 s`. The concurrent-connections chart shows **≥ 1** in the run window (with no family device online, that 1 is the keep-alive). Then, over weeks: no deprovisioning e-mail even after 7+ days without family use | Instance deprovisioned with every keep-alive run green (reported 05/12/2026): the run lasted under a second, and the service reports open connections to PowerSync Cloud only every 5 minutes (`powersync_concurrent_connections`, an up/down counter), so the connection was never counted. If the chart stays at 0 despite the hold, PowerSync measures activity some other way: the next suspect is *data synced*, and that's a design change (runbook) |
| BT-305 | 🟡 | With the hook wired (Authentication → Hooks → Before User Created → `public.hook_before_user_created`): `curl -s -w "\n%{http_code}\n" -X POST "https://<ref>.supabase.co/auth/v1/signup" -H "apikey: <publishable key>" -H "content-type: application/json" -d '{"email":"<un tuo alias +bt305>","password":"<random lunga>"}'`; then a new incognito window → load the app | The signup answers **403** `{"code":403,…,"msg":"Sign-ups are closed: only anonymous device sign-in is allowed."}` (or 400 `email_provider_disabled` if the Email provider is still off — before step 4 of the setup); **no** new user in Authentication → Users and no email received. The app in incognito still does the bootstrap (BT-01: anonymous `auth/v1/signup` → `rpc/bootstrap_household`). If the email signup answers 200 → **turn off the Email provider immediately** and delete the created user | Email provider on for the keep-alive identity = public email sign-ups: the global "Allow new users to sign up" switch can't be turned off because it also blocks anonymous access (GoTrue checks the same flag). The hook is the only gate, and it's also on the path of **every** bootstrap: a broken hook or one that rejects the anonymous payload would block every new device. The hook's logic and grants: pgTAP Group 11; the dashboard wiring can only be verified this way. Verified end to end on the local stack on 07/10/2026 (`supabase/config.toml` wires it the same way) |
| BT-315 | 🟡 | GitHub → Actions → "Browser smoke set" → *Run workflow* with `seed` = **predefinito** (default) (variable `BROWSER_SMOKE_SEED` not set) → summary and log of the "Smoke set" step; PowerSync dashboard → usage before and after. Then again with `seed` = **completo** (full) | Default run: summary with «dati **campione**» ("data: sample") and the note that the run doesn't measure the real volume; in the log `[seed] batch ricette a CAMPIONE: 12 di N (site-it 4, site-dk-a 4, site-dk-b 4)`; SM-7 and SM-15/16 pass all the same (the import wait targets the sample's last recipe); PowerSync usage grows by a few thousand operations, not by ~50k. Full run: «dati **completo**» ("data: full") and `[seed] batch ricette COMPLETO: N ricette` | PowerSync Free plan quota exhausted by the suite's runs: every virgin profile imported the whole FR-36 batch (~50k rows across dishes, ingredients and tags), which went through PowerSync on upload, on sync-down on every device and at cleanup. An inconsistent sample (ingredient rows of removed recipes) would make the import fail **silently** on the app side: `waitForRecipeImport` reports it with the cause. And the full mode disappearing or becoming unreachable without code: it's the one that finds volume bugs (July 2026) |
| BT-331 | 🟡 | (a) Repository **without** the `FORKAST_URL` variable (a fork, or before setting it): GitHub → Actions → "Browser smoke set" → *Run workflow* with an empty `url`. (b) Set the variable to your deploy and run again. (c) Locally: `npm test` without `FORKAST_URL` | (a) Only the **no-target** job runs, green, with the notice «Smoke set skipped — set the repository variable FORKAST_URL…»; the `smoke` job is *skipped*, no household created. (b) The `smoke` job runs against that URL and the summary names it as the target. (c) The suite doesn't start: `FORKAST_URL is not set: point it at your deployed Worker…` | Configuration hygiene for the public release (18/10/2026): the owner's instance URL was the default of the workflow and of the fixtures, so a fork would have tested — and filled with QA households — someone else's instance. A silent default in place of the error would bring it back |
| BT-332 | 🟡 | (a) Supabase → SQL Editor → the grants query of `docs/DEPLOY.md` §2.5. (b) On a virgin profile (new household): add an ingredient, wait for "Connesso" ("Connected") in Settings → Sincronizzazione ("Sync"), then reload the page. (c) Supabase → Logs → API at the time of (b) | (a) `app_can_write` = `true` for the 17 synced tables, `false` only for `pairing_code`, `pairing_attempt` and `bootstrap_gate` (00034). (b) The ingredient is still there after the reload. (c) No `42501` / "permission denied for table" on `/rest/v1/` | Supabase stopped granting new tables in `public` to the API roles (new projects since 30/05/2026, new tables of existing projects from 30/10/2026). Until migration `00032` (19/10/2026) the grants were not in the migrations: on a from-zero deploy every write got `42501`, the connector skipped it as permanent and the change vanished at the next sync, with no error on screen. pgTAP Group 13 pins the grants on the local stack; this case checks the live project. Most useful right after a from-zero deploy (DEPLOY §2.5) |

## Catalog at scale (FR-39…FR-43, 09/10/2026)

> Context: the catalog went from ~40 family dishes to **3,961 recipes** (FR-36/37), but the UI was designed
> for 40. These cases protect the changes that realign it to the new scale.
>
> All 🟡: none has been run on a deploy yet, and an uncalibrated 🔴 in `smoke.spec.ts` would be noise
> (the same reason as BT-280 and the FR-38 section). The logic is covered by the Dart tests: `dish_scope_test`,
> `surprise_me_test`, `catalog_at_scale_repository_test`, `list_stale_checks_test` (group F), and the widget tests
> `dish_detail_screen_test`, `dish_picker_screen_test`, `dish_catalog_row_test`. The only effect on the smoke set is
> the **"Miei"** default: imported recipes are no longer in the initial view, so `waitForRecipeImport` switches to
> "Tutti" and then puts "Miei" back (helper `scegliVistaPiatti`, segment role not yet calibrated). The SM-7
> dish is created by hand, so it's "Miei" even with the Site IT source: SM-7, SM-10, SM-13 and SM-14
> find it in the default view.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-306 | 🟡 | Full catalog (FR-36/37 batch) + a family dish cooked a few weeks ago → Piatti → **Tutti** view → scroll; then open the filters | The rows of never-cooked imported recipes show **only** name and course/difficulty/time chips: no "mai", no source badge. The family dish still shows "N settimane fa" ("N weeks ago"). In the filter sheet the "Sorgente" section is still there | FR-39: row noise at 4k recipes ("mai" and the same source repeated on every imported row, ~2 extra lines of text per item). The return of the badge or of "mai" on the row |
| BT-307 | 🟡 | Piatti → tap an imported recipe with a link → read the dish detail → "Apri la ricetta originale" ("Open the original recipe") → back → "Modifica" → back. Then the **+** at the bottom | The detail is read-only (no fields): name, course/difficulty/time chips **and source**, "N settimane fa" only if the dish has been planned, ingredients in base 4 with units and the q.b. pill, the line "Le quantità sono per 4 persone". The link shows the domain and opens the site in the external browser. "Modifica" opens the editor. The **+** still opens the editor of a new dish, without going through the detail | FR-40: with 4k recipes the landing was an editable form; now browsing is the default and editing a deliberate action. A non-`http(s)` link (e.g. `javascript:`) does **not** appear as a row (P2.3, `parseRecipeUri`) |
| BT-308 | 🟡 | Settings → week start **Sunday**, default guests **6** → a dish's detail → "Pianifica…" ("Plan…") → choose the last day of the sheet → Piano tab | The sheet shows the 7 dates of the Plan window (Sunday to Saturday), with the dishes already present per evening and past days **disabled**; the arrows go to the following weeks (not the past ones). Snackbar "Pianificato per sab …" ("Planned for Sat …"). In the Plan the dish is on that Saturday with **6** guests. Repeating on the same day → "Già pianificato per …" ("Already planned for …"), no duplicate | FR-40: planning from the detail. Shifted window (FR-20) with ISO coordinates per day, guests from the default read in a degrading way (never `getSingle()` on the household row, CLAUDE.md) |
| BT-309 | 🟡 | Piatti with the imported batch → look at the default view → **Tutti** → reload the page → **Preferiti** ("Favorites") with no stars | Default **Miei**: family dishes, those created by hand and the favorites; no imported recipe. "Tutti" shows the recipe book and **stays selected** after the reload (device preference, not synced: the other device keeps its own). An empty "Preferiti" explains how to add some and offers "Cerca in tutti" ("Search all"). A search that "Miei" doesn't find offers the same "Cerca in tutti" | FR-41: with ~4k recipes the catalog opened on the whole recipe book instead of on the family's dishes |
| BT-310 | 🟡 | **Tutti** view → star a Site DK-A recipe → **Miei** view → on the other device, within ~30 s, open Piatti → Miei | The starred recipe appears in "Miei" on **both** devices (the star is household data, synced). The star stays lit right after the tap, without going back off for an instant | FR-41 + migration `00029` (`dish.is_favorite`): if the client goes to production before the migration, the upload gets PGRST204 and the queue stops **for all tables** until the migration lands (by design, CLAUDE.md "Deploy ordering"). The "goes back off" was a real risk: an UPDATE through the PowerSync views doesn't make drift re-emit by itself, so the star is confirmed with a direct read |
| BT-311 | 🟡 | Empty week → **Sorprendimi** → in the sheet choose **Miei** → Annulla → Sorprendimi → **Preferiti** with a single star → Annulla → reopen Sorprendimi | With "Miei" family/own dishes come in, no never-tried imported recipe. With "Preferiti" it fills one day and says so ("Riempito 1 giorno su 7…" ("Filled 1 day of 7…")). On reopening, the sheet already has the **last** choice marked. "Tutti" brings back the previous behavior (never-made recipes too) | FR-42: with "never planned" at the top and ~3.9k never-cooked recipes, Sorprendimi proposed strangers instead of rotating the home dishes |
| BT-312 | 🟡 | Piano → a dinner → "Aggiungi piatto" → look at the picker → **Tutti** view → filters → course "Unico" + "Meno recenti" → Conferma → search | The picker has the same Miei/Preferiti/Tutti view as the catalog (the **same** preference: changing it here changes it in Piatti too), the same filter sheet, and rows with chips and recency. The rows stay checkboxes; "Aggiungi (N)" works as before | FR-15 in the picker (M4): it was a flat alphabetical list of ~4k checkboxes, with only name search, at the very moment you decide |
| BT-313 | 🟡 | List after a shopping reset → Piatti → "Cosa posso fare?" → choose 5 ingredients → on a "N di M · Mancano K" result tap **"Pianifica…"** → today → **Lista** tab (funnel "mostra spuntati" on) | Snackbar "Pianificato per … · N ingredienti che hai già sono spuntati" ("Planned for … · N ingredients you have are checked"). In Lista the dish's ingredients you had are **checked**, the missing ones aren't. With the default funnel (checked hidden) **only the missing ones** stay visible. A few seconds later (automatic regeneration) the checks are still there | FR-43: the "what I have at home → what I cook → what I buy" loop closes by planning. ⚠️ The order plan → regenerate → check is the feature: a check written before the regeneration gets cleared by `staleManualIngredientIds` (the need has just appeared). Test: `list_stale_checks_test` group F |
| BT-314 | 🟡 | Like BT-313, but with an owned ingredient (e.g. mozzarella) that is **also** needed by another already-planned dinner | That ingredient stays **unchecked**, with the summed quantity, and the snackbar adds "1 ingrediente che hai resta in lista: serve anche a un'altra cena" ("1 ingredient you have stays on the list: another dinner needs it too") | FR-43: checks are per ingredient, not per dinner: checking it would also hide the other dinner's need — the silently disappearing row that FR-21 was revised against. It errs toward visibility |

## Touch ergonomics (FR-44/FR-45, 10/10/2026)

> Origin: a touch UX review with the PO of the app used one-handed at the supermarket (Requirements §17). No schema, no sync rules: the logic is covered by `list_screen_touch_test`, `qty_field_test`, `plan_swipe_test`, `dish_editor_save_bar_test`, `screen_wakelock_test`. What remains here are the things only a real phone tells you: screen that doesn't turn off, vibration, keyboard and home indicator, edge swipe. **No 🔴 case, for the same reason as BT-280**: a case never calibrated on a deploy in the smoke set can't be told apart from a real regression. No smoke-set case touches a List row to *edit* it (SM-10/11 only read), so `smoke.spec.ts` doesn't change; SM-7 still finds «Salva» with `.first()` (it's the app bar one).

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-317 | 🟡 | Lista with the default funnel → **tap a row** (not the checkbox) | The row gets checked and **disappears** (hide checked); the checkbox does the same; rows are ≥ 56 px tall | FR-44: the most frequent gesture has the biggest target (before, only the checkbox checked and the tap opened editing) |
| BT-318 | 🟡 | Right after: snackbar «✓ nome — **Annulla**» → tap Annulla | The row **comes back**, unchecked; two checks in quick succession: the snackbar shows **the latest** | FR-44: without undo an accidental tap makes an item disappear with no signal — the snackbar is part of the gesture, not polish. `list_screen_touch_test` |
| BT-319 | 🟡 | **Press and hold** a row | The sheet opens (Modifica quantità / Rimuovi / Escludi / Ripristina); a tap **never** opens it | FR-44: editing is a deliberate action |
| BT-320 | 🟡 | **Removed** row (sheet → Rimuovi) → tap the row | The sheet opens with «Ripristina valore calcolato» ("Restore calculated value"); no check | FR-44: a removed row can't be checked, the tap falls back to the sheet |
| BT-321 | 🟡 | iPhone PWA (or Android Chrome): Lista on screen → leave the phone still past the auto-lock timeout; then go to Piano and repeat; then put the app in the background and go back to Lista | On Lista the screen **stays on**; on Piano it turns off as usual; coming back from the background the lock is re-acquired | FR-45: `wakelock_plus` only with Lista current + app in the foreground (`isCurrentTab` from the shell, as in FR-38.6) |
| BT-322 | 🟡 | Android Chrome: check off an item, use the guests stepper, a filter chip, «Sorprendimi»; confirm an «Elimina piatto» ("Delete dish") | Light click on selections, firmer impact on the destructive confirmation. On iOS Safari/PWA **no vibration and no error** (the visual — the ripple on the row — is there on both) | T3: `HapticFeedback` was missing; web vibration doesn't exist on iOS |
| BT-323 | 🟡 | Dish editor with many ingredients, keyboard open on a quantity; iOS standalone | «Salva» is also in a **bottom bar**, above the keyboard and above the home indicator (not covered); the one in the app bar stays | T4: «Salva» only at the top right after scrolling a long list |
| BT-324 | 🟡 | Piano → horizontal swipe **on the body** of the grid, left and right; then swipe **from the left edge** on iOS | The body changes week (like ‹ ›); from the edge it's the system/Safari back navigation, **not** a week change, and the app doesn't break | T4: edge-anchored swipe conflicting with iOS back |
| BT-325 | 🟡 | Dish editor → tap the quantity field of a row with «600» (and the override in Lista, the manual add, a recurring item's default quantity) | Decimal keyboard; the value is **all selected**: typing «9» gives «9», not «6009» | T5: select on focus (on web Flutter already does it; now it's explicit and identical on native) |
| BT-326 | ⚪ | Piatti: Miei/Preferiti/Tutti segments and «Pianifica…» on the results row | Full-size targets (no `VisualDensity.compact`) | T5: «no compact density» rule |
| BT-327 | 🟡 | BT-07 after the first check in Lista (the wake lock loads `wakelock_plus`'s `no_sleep.js` on first use) | No CSP violation: the script is same-origin (`script-src 'self'`); a `media-src` report would appear **only** on a browser without the Screen Wake Lock API (fallback to a `data:` video), not on the target devices | FR-45 vs CSP P2.2 |

## List regeneration on two devices (30/10/2026)

> Origin: reported 30/10/2026 — "many items (maybe all?) appeared twice in the list, and after a few minutes the duplicates went away". Reconstructed from the Supabase edge logs: the two phones regenerated the list at the same time (the iPhone saw the Android's new dish before the Android's new list rows), and with **random ids** each one deleted only the rows it knew, so the server kept **both** new lists. The fingerprint is computed over the inputs, so a doubled list looked correct and stayed until an unrelated regeneration. Fix: `list_generated_row` ids are **deterministic per (list, ingredient)** and regeneration writes **by difference**; the connector goes row by row only on *delete then rewrite* of the same id (a *put then delete* used to trigger it too: 63 list rows became ~130 requests and 15 s, the window that let the other phone regenerate); the List screen **repairs** a list with two rows for one ingredient. Logic covered by `list_regeneration_convergence_test`, `list_screen_duplicates_test`, `powersync_connector_test` (group "delete-then-recreate"). **No 🔴 case**: the race cannot be triggered on demand, so in the smoke set it would be a coin toss, not a regression signal. If it happens again, the edge-log forensics are the way in (Supabase → Logs → API, filter `list_generated_row`).

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-333 | 🟡 | Two paired devices, Lista open on both. On A add a dish to a future dinner; **within a few seconds** on B change the guests of another future dinner. Watch both for a minute, no refresh | Every ingredient appears **once** on both, also during the minute; quantities equal on the two devices | duplicated list (30/10/2026): two concurrent regenerations with random ids left both snapshots on the server |
| BT-334 | 🟡 | Device B in the background (or locked) for a while with Lista open; meanwhile on A add a dish to a future dinner; reopen B on Lista | Within a few seconds B shows A's list; no item doubled, not even briefly | the 30/10/2026 wake-up: B regenerated from stale data before receiving A's changes (first, partial duplicates of that day) |
| BT-335 | 🟡 | On A add **two** dishes in quick succession, then Settings → Sincronizzazione | Upload goes back to idle within **a few seconds** | connector per-op fallback triggered by *put then delete* of the same row (two regenerations in one upload batch): ~130 requests, ~15 s |
| BT-336 | 🟡 | **Once, after the first deploy with this fix**: open the device that was not used since before the deploy (its upload queue may still hold rows written by the old version) → Lista | If doubled items appear, they disappear by themselves **within seconds**, with no action | rows with random ids from an old queue: the fingerprint can't see them; `watchHasDuplicateGeneratedRows` + regeneration in `list_screen.dart` |

## «Stasera» card (FR-46, 30/10/2026)

> Origin: the daily-moments UX review with the PO (Requirements §18): tonight's dinner was four taps away. No schema, no sync rules: the logic is covered by `plan_tonight_card_test` (full/empty, tap targets, «Sorprendimi stasera» + «Annulla», pinned to today while the grid moves, midnight and resume through an injected clock), `plan_repository_test` (group "Sorprendimi stasera") and `week_test` (`planDayOf`). **No 🔴 case**, for BT-280's reason. The card sits **above** the grid, so the smoke set's Piano locators were checked against it rather than changed: it never says «Nessun piatto» (SM-10 picks today's row by number + «Nessun piatto» with `.first()`), never «Oggi» (SM-11/13 click the header's «Oggi» by substring, in strict mode), and has no icon-only button (the week arrows are found as the only two unnamed buttons). `plan_tonight_card_test` pins the first two; if SM-10/11/13 go red right after a change to the card, look there first.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-337 | 🟡 | Plan a dish for **tonight** → Piano | At the top, the «Stasera» card: today's date · guests, the dish name(s). Tap a dish → its **detail**, with «Apri la ricetta originale» when it has a link | FR-46: tonight's dinner and its recipe were four taps away |
| BT-338 | 🟡 | Tap the card's **header** («Stasera» + date) | Today's dinner screen (guests, add/remove dishes) | FR-46: the header is the way to change tonight |
| BT-339 | 🟡 | Nothing planned tonight → the card reads «… · niente in programma» → **«Scegli…»** → pick a dish → «Aggiungi (1)» | Back on the Piano, the card shows the dish and today's row too. Do it again and **back out** of the selection without picking: nothing changes, no empty dinner appears | FR-46: «Scegli…» goes straight to the selection; the dinner is created only when something is picked |
| BT-340 | 🟡 | Tonight empty, other days of the week planned or empty → **«Sorprendimi stasera»** → choose a scope | Only **tonight** gets a dish (the other empty days stay empty), not one already planned this week; the scope sheet marks the last choice; snackbar with **«Annulla»** → tonight empties again. Without the snackbar, the footer's «Annulla» removes it as well | FR-46: one-day Sorprendimi on the same rules as FR-27/42, auto-assigned |
| BT-341 | 🟡 | Card full → ‹ › to the next week, two weeks ahead, back with «Oggi» | The card keeps showing **tonight** throughout, without flashing empty or to a spinner | FR-46: the card is pinned to the date; its source switches between the grid's read and its own |
| BT-342 | 🟡 | Two paired devices, both on Piano: on A plan tonight's dinner | B's card shows it **without refresh** | FR-46 reactivity: the card reads the same stream as the grid (or today's own) |
| BT-343 | ⚪ | Leave the PWA on Piano across **midnight** (or in the background overnight, then reopen in the morning) | The card shows the **new** day; the grid stays on the week it was showing | FR-46: local-midnight timer + re-check on resume (a suspended PWA runs no timer) |

## Security Advisor remediation (migration 00033, 30/10/2026)

> Origin: a live Supabase Security Advisor run on the hosted project. It found `public.rls_auto_enable()` and its event
> trigger `ensure_rls` on prod only, created out of band and callable as `/rpc` by `anon`. It also found `anon` EXECUTE
> on `bootstrap_household`, `create_pairing_code` and `auth_household_ids`, and an unpinned `search_path` on
> `membership_guard`. `00033` brings the trigger into the repo, locked down, and fixes the rest. None of it was
> exploitable. pgTAP Group 14 covers the Postgres side; these cases cover what only the live project shows: the
> PostgREST layer, the advisor itself, and drift between prod and the migrations. Not in the smoke set: BT-01 and SM-15/16
> already exercise bootstrap and pairing on every deploy.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-344 | 🟡 | After the deploy that ships `00033` (the `migrate` job of "Deploy" green): `curl -s -w "\n%{http_code}\n" -X POST "https://<ref>.supabase.co/rest/v1/rpc/<fn>" -H "apikey: <publishable key>" -H "content-type: application/json" -d '{}'` for `fn` = `bootstrap_household`, `create_pairing_code`, `auth_household_ids`, `rls_auto_enable`; then a new incognito window → load the app; then pair it with a code from an existing device | Each curl answers **401** `{"code":"42501",…,"message":"permission denied for function <fn>"}`. The incognito window bootstraps as before (BT-01: anonymous `auth/v1/signup` → `rpc/bootstrap_household` 200) and pairing works (BT-50/53). Verified the same way on the local stack on 30/10/2026 | `anon` could EXECUTE three privileged RPCs and the out-of-band `rls_auto_enable()`: `REVOKE … FROM PUBLIC` never removed the by-name `anon` grant of a pre-30/05/2026 project. Nothing was reachable without a JWT, but it was surface. The second half guards against the opposite mistake, revoking from `authenticated` too, which would break every new device |
| BT-345 | 🟡 | Supabase → **Advisors → Security Advisor** → *Rerun linter* | Only the findings that `docs/DEPLOY.md` §2.7 lists as by design: *RLS Enabled No Policy* on the two pairing tables and `bootstrap_gate` (00034); *Signed-In Users Can Execute SECURITY DEFINER* on exactly `bootstrap_household`, `create_pairing_code`, `redeem_pairing_code`, `auth_household_ids`; *Anonymous Access Policies* on the synced tables; *Leaked Password Protection*. **No** *Public Can Execute SECURITY DEFINER*, **no** *Function Search Path Mutable* | The 30/10/2026 findings coming back. *Anonymous Access Policies* (lint 0012) is about anonymous-sign-in users, i.e. every device, not the `anon` role: it stays until accounts exist (CLAUDE.md, "Open points", P4) |
| BT-346 | ⚪ | Run `scripts/schema_fingerprint.sql` in the Supabase SQL Editor; locally `supabase db reset --no-seed`, then run the same file with `psql` against the local DB; compare the per-kind hashes | Equal for every kind except those the script's header lists as expected (`relation_acl`, `function_acl`, `default_acl`: prod's legacy grants; `extension`, `role`, `schema`: platform services). After `00033`, `function` and `event_trigger` **match** | Objects created on prod by hand and never committed. `rls_auto_enable` lived only on prod until `00033`, invisible to every test, because pgTAP runs on the migrations. Worth running after any dashboard change and before relying on a from-zero deploy |

## Bootstrap gate (migration 00034, 05/11/2026)

> Owner decision: the instance is single-tenant. `bootstrap_gate` is a server-only, single-row flag; while it is
> **closed**, `bootstrap_household()` refuses to create a household for a device that has none (`bootstrap_closed`,
> HTTP 400), and the app shows a **join screen** instead (`PairingScreen.joinGate`). Pairing is not gated, so a code
> still lets a new device in. Devices that already have a household are never affected: the app finds the local
> membership without calling the RPC, and the RPC's "already a member" path comes before the gate. The owner closes
> and reopens it with one SQL statement (`docs/DEPLOY.md` §8). pgTAP Group 15 pins the server side; `bootstrap_test`
> and `join_gate_test` the Dart side; BT-347/348 are SM-17. BT-349 needs the **real** gate closed, so it is manual.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-347 | 🔴 | Gate closed (or SM-17's simulation). Virgin profile / new phone: open the app **without** a code | The join screen: title "Unisciti alla famiglia" ("Join the family"), the explanation and the path "Impostazioni → Abbina un dispositivo → Genera codice", a code field and **Unisciti**. No "Mostra codice" ("Show code") tab. **No** "Errore di avvio" ("Startup error"), no spinner that never ends, no tab bar | closing the gate on a client that treats `bootstrap_closed` as a generic `BootstrapException`: the new phone sees an error screen with no way forward. Also a spinner forever (the startup future pending under the spinner branch) or an app with no household. Automated: SM-17 |
| BT-348 | 🔴 | Continuing from BT-347: on a device of the family, Impostazioni → Abbina un dispositivo → Genera codice; on the new phone scan the QR (it opens the app with `?code=`) or type the code → **Unisciti**. Then reload / close and reopen the PWA | The app opens on the family's data (plan, catalog) within ~2 minutes; the pairing screen does **not** open again over it; the URL has no `?code=`. After the reload it goes straight to the app: no join screen, no pairing screen, no error, even if the membership had not synced down yet | the sequencing trap: the redeem succeeds server-side but the startup does not carry on to the app (or carries on with the old `?code=` and reopens the pairing screen). And the relaunch before sync-down hitting the closed gate: the RPC's "already a member" path must come first (pgTAP Group 15, part E). Automated: SM-17 (the reload half stays manual) |
| BT-349 | 🟡 | Supabase SQL Editor: `UPDATE bootstrap_gate SET is_open = false, updated_at = now() WHERE id;`. (a) On a phone already set up: close and reopen the app. (b) `curl -s -w "\n%{http_code}\n" -X POST "https://<ref>.supabase.co/auth/v1/signup" -H "apikey: <publishable key>" -H "content-type: application/json" -d '{}'` → take `access_token` → `curl … -X POST ".../rest/v1/rpc/bootstrap_household" -H "apikey: …" -H "Authorization: Bearer <token>" -d '{}'`; then `curl … -X PATCH ".../rest/v1/bootstrap_gate?id=eq.true" … -d '{"is_open":true}'`. (c) `UPDATE bootstrap_gate SET is_open = true, updated_at = now() WHERE id;` → a new incognito window | (a) Opens normally, nothing about the gate. (b) The RPC answers **400** `{"code":"P0001",…,"message":"bootstrap_closed"}`; the PATCH answers **403** `42501` "permission denied for table bootstrap_gate". (c) The new window bootstraps its own household (BT-01), at once, with no redeploy. Leave the gate as you found it | the gate blocking devices that already have a household; a client able to read or flip the gate (it must live only in the RPC, since "authenticated" is anyone who opened the URL); a reopen that needs a restart or a deploy. Verified on the local stack on 05/11/2026 (same answers) |

## Deploy pipeline and first install (11/12/2026)

> Context: the deploy used to be three independent workflows (web, migrations, sync rules) running in parallel on the
> same push, so "migration before the client that writes its column" held by timing, not by construction. It is now one
> workflow, `deploy.yml`: `migrate` → `sync-config` (only when `powersync/` changed) → `web`, chained with `needs:`,
> Flutter pinned and cached, and pushes touching only docs/tests/tooling deploy nothing. A from-zero install is
> `node scripts/setup.mjs` (`docs/DEPLOY.md` §0); its pure helpers are pinned by `node --test scripts/setup.test.mjs`,
> the calls to the services only by running it.

| ID | Pri | Steps | Expected | Prevents |
| --- | --- | --- | --- | --- |
| BT-354 | 🟡 | (a) Push a change to `lib/` only: Actions → "Deploy". (b) Push a change to `docs/` only. (c) Push a change to `powersync/sync-rules.yaml`. (d) Run "Deploy" by hand with "Also deploy the PowerSync sync config" ticked. (e) A run where `migrate` fails (e.g. a wrong `SUPABASE_DB_URL` on a fork) | (a) Three jobs in order: `migrate` green (no-op `db push`), `sync-config` green with its deploy steps skipped, `web` green; the "Set up Flutter" step restores from cache on the second run (seconds, not ~40 s). Then "Browser smoke set" starts after it. (b) No "Deploy" run at all. (c) `sync-config` validates and deploys. (d) Same as (c). (e) `sync-config` and `web` are skipped: nothing goes live | A web build live before the migration that adds its column (`PGRST204`, the upload queue stalls for every table); a sync config deployed on every push (each deploy re-syncs every device); docs-only pushes spending CI minutes and a smoke run; an unpinned Flutter changing the build under the same commit |
| BT-355 | 🟡 | With **new** Supabase, PowerSync (one empty project) and Cloudflare free accounts, from a fresh clone of the public repo: follow `docs/DEPLOY.md` §0, run `node scripts/setup.mjs` accepting every default; then run it a second time; then `node scripts/setup.mjs gate status`, `gate close`, `gate open` | First run creates the private repo (`origin`, original as `upstream`), the Supabase project (EU, JWKS non-empty, legacy keys off), the PowerSync instance (EU) and the workers.dev subdomain; ends with "Done." and "Deploy" (green) and the keep-alive (green, BT-352). Second run asks nothing and changes nothing visible. Auth: anonymous sign-in on, hook wired (BT-305 passes), PowerSync Client Auth holds Supabase Auth **and** the keep-alive's public key, the `POWERSYNC_KEEPALIVE_JWK` secret is set, no keep-alive user in Supabase. The app opens at the printed URL, bootstraps, syncs (BT-01…). `gate` prints the state and BT-349's checks hold after `gate close`. **Already covered by `setup.mjs staging` (14/12/2026)**: Supabase project creation, the pooler URI, migrations, auth config, `max_wal_size`, grants check, `powersync_role`, pull + deploy on an existing PowerSync instance, secrets/variables on an existing repository; three bugs fixed there (PRs #48–#50). **Still exercised only by this case**: the Supabase browser sign-in (Enter → verification code, no token pasted; 15/12/2026), PowerSync instance creation (`link cloud --create`) with the keep-alive's inline key, the workers.dev subdomain registration, the private repository creation + first push (needs the `workflow` scope, 15/12/2026 hint), the keep-alive's first run on a new instance | A first install that needs an hour of dashboard steps, each a chance to get one wrong (an unencoded password in the pooler URI, the transaction pooler, a hook not wired, a grant missing, PowerSync on the legacy JWT secret); a re-run that rotates the keep-alive key without updating the secret (the key pair is kept in `.setup.local.json`) |
| BT-356 | 🟡 | With prod's gate closed (`node scripts/setup.mjs gate status` → closed): let a Deploy trigger "Browser smoke set" (or run it by hand). During the run: `gate status`. After it: `gate status` again, and open the run's log. Repeat once with a run cancelled from the Actions tab while "Smoke set" is running | During the run: open. After it (green, red or cancelled): **closed**, with "Gate di bootstrap richiuso." in the "Ripristina il gate di bootstrap" step; SM-5/SM-15 green. With the gate **open** before the run (a fresh install), it is still open after it and the restore step is skipped | decision of 14/12/2026 (CLAUDE.md, "Smoke set vs the closed bootstrap gate"): a smoke run leaving the family's instance open to anyone with the URL, or one closing a fresh install's gate before its first device is set up; SM-5/SM-15 red on a closed instance |

## Run history (fill in at every round)

| Date | Build / Version ID | Smoke | Notes / fail |
| --- | --- | --- | --- |
| 15/12/2026 | BT-355, fresh Supabase/PowerSync/Cloudflare accounts, Windows | n/a | First real run from zero: reached "Done.", Deploy and keep-alive green. Fixed on the way: Supabase browser sign-in instead of a token (#55), no organization on a new Supabase account (#56), PowerSync's ACCESS_DENIED read as "no project" + a project's only instance used without asking (#57), a PUBLIC `origin` used as the owner's repository (#57). The PowerSync dashboard can't create a project without an instance, so `link cloud --create` is now only a fallback |
| | | | |
