# Forkast — Test Plan (QA)

**Weekly Menu & Shopping List App — web version**

_Version 0.4  ·  20 June 2026  ·  Complementary to Requirements v0.5, Flow Map v1.1, ADR v1.1_

## 1. Purpose and test environment

This plan lists the test cases for validating the web version of Forkast against the functional requirements (FR-1…FR-22), the calculation rules and the architectural decisions. Each case states what to verify, the steps and the expected result; use the outcome column to note pass/fail and the defects found.

Priorities of this phase, in order: (1) correctness of the calculations — rescaling and aggregation; (2) two-layer list — override, restore, regeneration notice; (3) synchronization between the two phones for simultaneous use. Offline use at the supermarket was deprioritized as a deliberate choice: where the shopping is done the signal is reliable, so the related cases remain as optional, non-blocking checks. High-priority cases in amber.

Priority legend: **High** = run first · **Low** = optional check · — = standard.

## 2. Dish management

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-01 | — | Create a dish with a name, a course, several attributes and 3+ ingredients chosen from the catalog. | The dish appears in the catalog; ingredients and quantities (base 4) are saved. (FR-1, 3, 14) |
| TC-02 | — | Edit a dish already used in a week: change an ingredient and a quantity. | The changes persist; if that week's list had been generated, the "Aggiorna" (Update) notice appears. (FR-1, 21) |
| TC-03 | — | Delete a dish not assigned to any plan. | Deletion allowed; the dish disappears from the catalog. (FR-1) |
| TC-04 | — | Create "Hamburger" base 4: 4 buns, 600 g meat, 4 fresh tomatoes, salt q.b. | Quantities stored in base 4; the salt is marked "quanto basta" (to taste), with no quantity. (FR-2, 6) |

## 3. Ingredient catalog

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-05 | — | Create an ingredient with its unit and use it in two different dishes. | It is the same catalog item in both dishes. (FR-4) |
| TC-06 | — | Mark an ingredient as "quanto basta". | It appears with no quantity field; it will not be rescaled. (FR-6) |
| TC-07 | — | Try to change the unit of an ingredient already used in a dish. | The action is blocked or not available. (FR-16) |
| TC-08 | — | Try to delete an ingredient used in one or more dishes. | Protected deletion; the screen shows where it is used. (FR-17) |
| TC-09 | — | Merge two duplicate items: once with the same unit, once with different units. | Merge succeeds when the units match; prevented if the units differ. (FR-18) |

## 4. Weekly planning

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-10 | — | Assign several dishes to the same dinner. | All the dishes appear for that day. (FR-7) |
| TC-11 | — | Set the default guests to N in the settings, then plan a dinner. | The value N is proposed automatically. (FR-8) |
| TC-12 | — | Override the guests of a single evening. | It applies to all the dishes of that evening; the global default stays unchanged. (FR-8) |
| TC-13 | — | Assign the same dish to two days with different guests (e.g. 6 and 2). | The two assignments coexist with distinct numbers. (FR-9) |
| TC-14 | — | "Copia settimana precedente" (Copy previous week) on an empty week. | It copies dishes and guests, not the list (which regenerates from the plan). (FR-19) |
| TC-15a | — | "Copia settimana precedente" on a NON-empty week — choose **Sostituisci** (Replace). | The app asks to choose between "Sostituisci" and "Aggiungi" (Add). Choosing "Sostituisci": the existing plan is deleted and replaced with the dishes and guests of the previous week. (FR-19) |
| TC-15b | — | "Copia settimana precedente" on a NON-empty week — choose **Aggiungi**. | The app asks to choose between "Sostituisci" and "Aggiungi". Choosing "Aggiungi": the dishes of the previous week are appended to the dishes already present, day by day; the existing guests do not change. (FR-19) |
| TC-16 | — | Change the start of the week (Monday/Sunday) in the settings. | The plan grid realigns correctly. (FR-20) |

## 5. Shopping list: generation, rescaling, aggregation

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-17 | — | Generate the list from a plan with several dinners. | The rows derived from the plan appear. (FR-10) |
| TC-18 | High | Oracle: Hamburger for 6 (Monday) + Mixed salad for 2 (Wednesday), both with "pomodori freschi" (fresh tomatoes). | A single row "pomodori freschi: 7" (6 from the hamburger + 1 from the salad); meat 600 g × 1.5 = 900 g; salt q.b. with no quantity. (FR-11, 12) |
| TC-19 | High | Rounding of a whole-piece product: 1 lettuce × 1.5. | Rounded up to 2, consistently (deterministic rule). (§5 ADR) |
| TC-20 | — | A "quanto basta" ingredient present in several dishes of the week. | It appears only once, with no quantity, regardless of the guests. (FR-6) |

## 5a. Rounding by rounding_kind and granularity (C1/C3)

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-43 | High | Create an ingredient "uovo" (egg) with unit "uovo" and rounding_kind **whole**. Dish with 1 egg base 4, dinner for 6 people. Generate the list. | The list shows **2 uova** (1 × 1.5 = 1.5 → ↑ 2), not "1,5 uova". |
| TC-44 | — | Create an ingredient "vasetto" (small jar) with rounding_kind **whole**. Dish with 3 small jars base 4, dinner for 2 people. | The list shows **2 vasetti** (3 × 0.5 = 1.5 → ↑ 2). Downscaling rounds up all the same. |
| TC-45 | — | Create ingredients with rounding_kind **whole** for units previously outside the allowlist: barattolo (jar), lattina (can), confezione (pack), mazzo (bunch). Dish with 1 of each base 4, dinner for 6. | They all show **2** (1 × 1.5 → ↑ 2). |
| TC-46 | High | Create an ingredient "carne macinata" (minced meat) with unit "g" and rounding_kind **weight**. Dish with 600 g base 4, dinner for 7 people. | The list shows **1.050 g** (600 × 1.75 = 1050 → exact, multiple of 10). Not "1050,5 g" or "1050,0 g". |
| TC-47 | — | Meat 600 g base 4, dinner for 3 people (× 0.75 = 450 g). | The list shows **450 g** (exact, multiple of 10). |
| TC-48 | — | Ingredient "latte" (milk) with unit "ml" and rounding_kind **volume**. Dish with 500 ml base 4, dinner for 3 people. | The list shows **380 ml** (500 × 0.75 = 375 → ↑ 380, to the next 10). |
| TC-49 | — | Ingredient with unit "kg" and rounding_kind **weight**. Dish with 1 kg base 4, dinner for 5 people. | The list shows **1,3 kg** (1 × 1.25 = 1.25 → ↑ 1.3, to the next 0.1). Not "1,5 kg". |
| TC-50 | — | Ingredient with unit "l" and rounding_kind **volume**. Dish with 0.5 l base 4, dinner for 5 people. | The list shows **0,7 l** (0.5 × 1.25 = 0.625 → ↑ 0.7). |

## 5b. Locale formatting of quantities (C2)

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-42 | — | Check the locale formatting of quantities in the list and in the dish editor. Create a dish with 600 g of meat and 1.5 pz of an ingredient, generate the list for 6 people. | Quantities use the comma as decimal separator (e.g. "1,5" not "1.5") and show no trailing zeros (e.g. "900" not "900,0"). The formatting is consistent across the generated list, manual items and the dish editor. |
| TC-51 | — | Generate the list with an ingredient that produces a decimal quantity (e.g. 1.3 kg). | The decimal separator is the comma ("1,3 kg"); no dot ("1.3 kg") and no trailing zero ("1,30 kg"). |
| TC-52 | — | Generate the list with a quantity ≥ 1000 (e.g. 1050 g). | Shown as "1.050 g" (dot for thousands, comma for decimals, locale it_IT). |

## 5c. Grouping by department (FR-22)

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-53 | — | Generate the list with ingredients assigned to different departments (e.g. Ortofrutta (Fruit & Vegetables), Macelleria (Butcher), Dispensa (Pantry)). | The list is grouped by department with headers; the order follows the route through the store (Ortofrutta → Macelleria → … → Altro (Other)). (FR-22) |
| TC-54 | — | Generate the list with an ingredient whose department is **null** (not assigned). | The ingredient appears at the end, under the "Senza reparto" (No department) header, after every department including "Altro". (FR-22) |
| TC-55 | — | Create an ingredient with department **Altro** and another one without a department. Generate the list. | "Altro" appears in its position in the department order (at the bottom of the fixed list); "Senza reparto" appears after "Altro", as the last group. The two groups are distinct. (FR-22) |
| TC-56 | — | Within a department, check the order of the ingredients. | Sorted alphabetically by name within each group. (FR-22) |

## 6. Two-layer list: override, restore, regeneration

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-21 | High | Add a manual item to the list. | It persists as a separate, additive row. (FR-13) |
| TC-22 | High | Override a generated row: change the quantity or remove it. | The change persists and the "ripristina" (restore) command appears. (FR-13, 21) |
| TC-23 | High | Press "ripristina" on an overridden row. | The row goes back to the value calculated from the plan. (FR-21) |
| TC-24 | High | Check some items; then change the plan and press "Aggiorna". | The generated rows are recalculated; checks and manual items survive. (FR-21) |
| TC-25 | High | With automatic regeneration OFF (default): change the plan after generating the list. | The "Aggiorna" notice appears; the list does NOT change until you press it. (FR-21) |
| TC-26 | — | Enable automatic regeneration in the settings, then change the plan. | The list updates by itself. (FR-21) |

## 7. Tags and catalog search

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-27 | — | Assign a course (single) and several attributes to a dish. | Single course, multiple attributes; groups with distinct colors. (FR-14) |
| TC-28 | — | Search for a dish by name and filter the catalog by tag. | Search and filters work; they remain usable with 50+ dishes. (FR-15) |
| TC-29 | — | Try to remove a tag currently in use on some dishes. | Check the decided behavior (protected or "unlink from the dishes") — open point to be confirmed. |

## 8. Synchronization between devices

_Synchronization between the two phones is needed for simultaneous use (one adds a dish, the other sees it) and remains relevant. The purely offline cases are low priority: where the shopping is done the signal is reliable._

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-30a | High | Pair the second device by **typing in by hand** the 6-digit code shown by the first one. | The second device joins the household and sees the same data. (ADR-006) |
| TC-30b | High | Pair the second device by **framing the QR** with the system camera. | The camera recognizes the URL (`https://<APP_URL>?code=123456`), opens the PWA, the code field is pre-filled and the "Inserisci codice" (Enter code) tab is active. The user presses "Unisciti" (Join) and the device joins the household. (ADR-006) |
| TC-30c | — | Open the URL `https://<APP_URL>?code=123456` directly in the browser (without the camera). | The PWA opens, the "Inserisci codice" tab is active, the code field is pre-filled with the value of the `code` parameter. (ADR-006) |
| TC-31 | High | Change some data on one device and watch the other one after the sync. | The change propagates; the two devices converge. (ADR-002) |
| TC-32 | Low | (low priority) Take a device offline, check items and add a manual item, then reconnect. | The offline changes persist and resync; nothing is lost. |
| TC-33 | Low | (low priority) Conflict: edit the same row on two devices that are both offline, then bring them back online. | Last-write-wins reconciliation; no corrupted data; concurrent additions (UUID) coexist. (ADR-003) |
| TC-34 | — | Generate the list snapshot on one device and check the other one. | The other device sees the same snapshot; no rounding divergence. (ADR-004) |

## 8a. Pairing: error cases and QR (ADR-006, B1)

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-57 | — | Enter a **wrong** 6-digit code (not generated by anyone) in the "Inserisci codice" tab. | Error "Codice non valido o scaduto." (Invalid or expired code.) The user stays on the screen and can try again. |
| TC-58 | — | Generate a code on the first device, **wait past the expiry** (countdown to 00:00), then enter it on the other one. | Error "Codice non valido o scaduto." The first device shows the code gone (countdown run out). |
| TC-59 | — | Try to pair a device that **already has its own data** (dishes or ingredients created) to another household. | Error "Questo dispositivo ha già dati propri: l'abbinamento li scarterebbe." (This device already has its own data: pairing would discard it.) The operation is blocked. |
| TC-60 | — | Check the **QR code** generated in the "Mostra codice" (Show code) tab: the code and the QR appear together, with the countdown. | The QR is visible below the numeric code; both disappear when the countdown reaches 00:00. |
| TC-61 | — | The code countdown reflects the server's expiry (not a hardcoded value). Generate a code and check that the countdown starts from ~10:00. | The countdown starts from the value returned by the server (≈ 10:00, not exactly 600 hardcoded seconds). |

## 9. Specific to the web version

_Cases introduced by the move to a web app. Data persistence across a refresh (TC-38) must be verified regardless of the signal; offline loading (TC-35) remains optional, consistent with the choice about the signal._

| ID | Priority | What to test / steps | Expected outcome |
| --- | --- | --- | --- |
| TC-35 | Low | (low priority) Open the app, turn on airplane mode and reload the page. | The app loads anyway (PWA/service worker) and the list can still be consulted. |
| TC-36 | — | Add the app to the phone's Home screen and open it from there. | It opens full screen like an app; it works normally. |
| TC-37 | — | Open the app in two tabs at the same time and edit in both. | Consistent behavior, no data loss. |
| TC-38 | High | Change data locally, then refresh the page. | Local data persists across the reload; it is not wiped. |
| TC-39 | — | On iPhone (Safari): open from the Home screen and check the status bar and the title. | Correct appearance (the apple-mobile-web-app meta tags are present in the build). |

## 10. Open points to close with QA

- ~~"Copia settimana precedente" on a non-empty week: confirm whether it replaces, merges or blocks (TC-15).~~ → Resolved: the user chooses between replace and add (TC-15a/TC-15b).
- Removing a tag in use: protected or "unlink from the dishes" (TC-29).
- Persistence of local data on page refresh (TC-38): to be verified regardless of the signal.
- Offline use: deprioritized by choice (reliable signal where the shopping is done); TC-32, TC-33 and TC-35 remain as optional checks.
