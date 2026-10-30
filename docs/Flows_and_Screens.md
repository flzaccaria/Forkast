# Flow and Screen Map — Weekly Menu & Shopping List App (Forkast)

*v1.3.2 • 30 October 2026 • Companion to the Functional Requirements v0.8 (0.9.4)*

## 1. Purpose

This document is the navigable index of the app's screens and of their connections. It accompanies the Functional Requirements v0.8: the requirements say what the app must do, this map says where and how one moves between the screens. In this phase only **dinners** are handled.

## 2. Areas and main navigation

The app is organized into **four sections** in data-flow order (FR-23), reachable from a bottom navigation bar with four items: **Ingredienti · Piatti · Piano · Lista** ("Ingredients · Dishes · Plan · List"). The **default landing section is Plan** (the order is narrative, the default follows daily use).

**Settings** is not an item of the bar: it is reached from the gear icon in the app bar and holds the configuration (default guests, week start, language) and the management of devices (pairing, sync) and of the course vocabulary.

> **Change from v1.1.** The bar went from three to four items: **Ingredients** management — previously nested under Settings → «Gestione ingredienti» ("Ingredient management") — is now a top-level section. The shopping list has become **global** (a single one per household, no longer per week).

## 3. Screen inventory

| Area | Screen | Purpose | Requirements |
| --- | --- | --- | --- |
| Ingredients | Ingredient catalog | List, case/accent-insensitive search, filters (department, recurring) | FR-4, 5, 22, 28 |
| Ingredients | Ingredient editor | Name, unit (closed enum, locked after use), department, q.b., «sempre in lista» ("Always in list") + default quantity | FR-4, 5, 16, 22, 28 |
| Ingredients | Merge / deletion | Merging duplicates with matching units; protected deletion (shows where it is used) | FR-17, 18 |
| Dishes | Dish catalog | **Miei · Preferiti · Tutti** ("Mine · Favorites · All") view at the top; list with course/difficulty/time chips and «da quanto» ("Last made") (only if planned), star on the row; search by name, course/difficulty/time/source filters | FR-1, 15, 24, 25, 35, 39, 41 |
| Dishes | «Cosa posso fare?» ("What can I make?") (catalog mode) | The ingredients you have (removable chips) in place of the search; dishes ordered by coverage with an expandable «Manca N» ("N missing"); catalog filters and view in AND; «Pianifica…» ("Plan…") on every result; ephemeral selection | FR-38, 43 |
| Dishes | **Dish detail** (read-only) | Name, chip with the source, «da quanto», ingredients in base 4 («Le quantità sono per 4 persone» ("Quantities are for 4 people")), «Apri la ricetta originale» ("Open the original recipe"); star; «Pianifica…» and «Modifica» ("Edit") actions | FR-40, 41, 43 |
| Dishes | «Pianifica per…» ("Plan for…") sheet | The 7 evenings of the Plan window with the dishes already there; past evenings not selectable; forward week by week | FR-20, 40 |
| Dishes | Dish editor | Name, course, difficulty, time, Recipe URL, ingredients in base 4, q.b. Reached from «Modifica» on the detail, or from the «+» for a new dish. «Salva» ("Save") in the app bar **and** in a fixed bar at the bottom | FR-1, 2, 3, 6, 14 |
| Dishes | Ingredient picker | Search in the shared catalog (typeahead); creation of a new item with an anti-duplicate check; in «Cosa posso fare?» multiple selection, without creation | FR-3, 4, 13, 38 |
| Plan | Weekly plan | **«Stasera»** ("Tonight") card at the top: today's dinner, whatever week is shown; week of dinners (‹ › arrows and **horizontal swipe** on the body); copy previous week; «Sorprendimi» ("Surprise me") (with the Miei/Preferiti/Tutti scope sheet) / «Annulla» ("Undo"); history | FR-7, 9, 19, 20, 26, 27, 30, 42, 46 |
| Plan | Dinner of the day | Guests per evening (overridable default) and dishes | FR-8, 9 |
| Plan | Dish selection | Multiple selection with the catalog's tools: same Miei/Preferiti/Tutti view, same filter sheet, same rows (chips, «da quanto») | FR-7, 15, 41 |
| Plan | Week history | Past weeks, read-only (days, dishes, guests) | FR-30 |
| List | Shopping list (global) | Items aggregated by department (store route), rescaling, q.b., checks (**tap on the row**, with «Annulla» in a snackbar; **long press** to edit), hide checked; screen kept on while it is on screen | FR-10, 11, 12, 21, 22, 23, 32, 33, 44, 45 |
| List | Add item | Manual addition **from the catalog** (typeahead) + quantity; override with restore | FR-13, 21 |
| List | List history | Append-only log of the events (manual additions/removals) | FR-34 |
| Settings | Settings | Default guests, week start, theme, language | FR-8, 20 |
| Settings | Course vocabulary | Courses: usage, reordering, protected deletion | FR-14 |
| Settings | Device pairing | Show code + QR / enter code | — |
| Settings | Sync status | PowerSync status (connection, last sync) | — |

## 4. Navigation map

### Ingredients

- Ingredient catalog → Ingredient editor (tap an item or «+ nuovo» ("+ new")).
- Filters: department, «Ricorrenti» ("Recurring") (items with «sempre in lista»).
- The unit is **locked** once the ingredient is used in ≥1 dish; deletion is **protected** if it is in use.

### Dishes

- Dish catalog → **Dish detail** (tap a dish) → **«Modifica»** → Dish editor. The catalog's «+» opens the Editor of a new dish directly (FR-40).
- At the top of the catalog, below the search: **Miei · Preferiti · Tutti** (FR-41). Default «Miei»: family dishes, created by hand, with source «famiglia» ("family"), and favorites; the imported recipes are in «Tutti». The choice stays on the device and is the same as in the Plan's Dish selection. If the chosen view finds nothing but «Tutti» does, **«Cerca in tutti»** ("Search all") appears.
- On the row: name, course/difficulty/time chips, «da quanto» **only** if the dish has been planned (FR-39), and the **star** in place of the chevron (FR-41). The source is not on the row: it is in the filter sheet and in the detail.
- **Dish detail** (read-only): star and «Modifica» at the top; «Apri la ricetta originale» prominent if there is a valid link; ingredients in base 4. The **«Pianifica…»** button opens the «Pianifica per…» sheet → tap an evening → snackbar «Pianificato per …» ("Planned for …"); the dish appears in the Plan with the default guests.
- Dish editor → Ingredient picker («+ aggiungi ingrediente» ("+ add ingredient")), which lets you create a new catalog item with an anti-duplicate warning.
- Catalog filters: course, difficulty, time, source (FR-15/35). «Meno recenti» ("Least recent") sorting (FR-24/25).
- In the editor: course (single, optional), difficulty and time (optional scales), **Recipe URL** field (opened in the external browser only for valid http/https). «Salva» is in the app bar **and** in a fixed bar at the bottom, in the thumb zone; quantity fields select everything on focus.
- Returns: the Picker confirms and returns to the Editor; the Editor saves and returns to the Detail (or to the Catalog, for a new dish); if the dish was deleted from the Editor, the Detail closes too.
- **«Cosa posso fare?»** (FR-38): a chip in the Catalog's bar turns the mode on, and tapping it again closes it. It is a mode of the Catalog, not a separate screen.
  - On entry the **Ingredient picker** opens straight away in multiple selection, without «crea nuovo» ("create new"): you confirm with «Aggiungi (N)» ("Add (N)").
  - In place of the name search, the **chips of the chosen ingredients** appear (✕ to remove them) together with «Aggiungi ingrediente» ("Add ingredient"). The chips of q.b. ingredients are dimmed: they don't count.
  - The list shows the dishes that use at least one of the ingredients, **ordered by coverage**. Each row shows «Hai tutto» ("You have everything"), or «N di M ingredienti · Manca/Mancano K» ("N of M ingredients · K missing"), which expands into the names of the missing ones.
  - The Catalog's **filters** and the Miei/Preferiti/Tutti view apply here too. «Ordina per» ("Sort by") disappears from the filter sheet, because the order is the coverage.
  - Tap on a dish → **Dish detail**, with the ingredients you have marked by a check. On return the selection is intact.
  - **«Pianifica…»** (on the row of every result and in the detail, FR-43) → «Pianifica per…» sheet → an evening. The dish goes into the Plan and, in the List, the ingredients **of that dish** that you have are already **checked**: with the default funnel only those to buy remain visible. An ingredient you have but that is **also** needed by another dinner already planned stays to buy, and the snackbar says so.
  - On leaving the mode the selection is **reset**: it is neither saved nor synced. **Switching tabs** also closes the mode: going back to Dishes you find the normal catalog.

### Plan

- **«Stasera» card** at the top (FR-46), pinned to **today** while the arrows move the grid: tap a dish → Dish detail (recipe link); tap the header → Dinner of the day. With nothing planned tonight: «Scegli…» → Dish selection → back to the Plan with tonight planned (backing out creates nothing); «Sorprendimi stasera» → scope sheet → tonight only gets one dish (a snackbar offers «Annulla»). «Today» changes at midnight.
- The grid shows the **calendar window** of 7 consecutive dates starting on the «Inizio settimana» ("Week starts on") day (FR-20 v0.8.2): with a start ≠ Monday it straddles two ISO weeks, and the dates always ascend. Header = range of the window + number of the ISO week of its Monday.
- Weekly plan → Dinner of the day (tap a day; the dinner belongs to ITS ISO week, even when the window spans two).
- Dinner of the day → Dish selection («+ aggiungi piatto» ("+ add dish")): multiple-choice rows with the Catalog's tools (Miei/Preferiti/Tutti view, filter sheet, chips and «da quanto»); no «Cosa posso fare?».
- «Copia la settimana precedente» ("Copy previous week") from the Plan — prominent when the window shown is empty; with a non-empty window the user chooses **sostituisci** ("Replace") or **aggiungi** ("Add") (FR-19). It copies the previous window (7 days back) onto the one shown, day by day.
- «Sorprendimi» opens a small sheet: **Miei** (default), **Preferiti** or **Tutti** (FR-42; the last choice stays marked). Tapping an item fills the empty days of the **window shown** with one dish each, from that scope (FR-26/27); «Annulla» removes the auto-assigned dishes from the shown days only.
- History icon in the week header → Week history (read-only, FR-30; by ISO weeks Mon→Sun, independent of the week start).
- **Horizontal swipe on the body** of the grid: next week (to the left) or previous week (to the right), exactly like the ‹ › arrows. On the body and not from the edge: that is where iOS's «back» lives.

### List

- The **List is global** and single per household: it aggregates **all future dinners** (planned days with date ≥ today) and updates itself as the days go by. There is no navigation by week.
- **Row gestures (FR-44)**: **tap = check** (the checkbox does the same). With the funnel set to «nascondi» ("hide") (the default) the row disappears and a snackbar «✓ nome — **Annulla**» ("✓ name — Undo") brings it back with one tap. **Long press** = edit sheet (quantity, remove, exclude recurring, restore). A removed row cannot be checked: the tap opens the sheet, where «Ripristina» ("Restore") lives.
- **Screen kept on (FR-45)** as long as the List is the tab on screen and the app is in the foreground; it is released when switching tabs or going to the background.
- **Automatic and invisible regeneration** (FR-21): when the plan (or the «today» horizon) diverges from the saved snapshot, the generated rows regenerate silently — no «Aggiorna» ("Update") warning, no user action. The manual layer (checks, overrides, manual items, recurring exclusions) persists.
- Toolbar at the top: **funnel** (show/hide checked, FR-32/33), **eye** (list history / audit log, FR-34), overflow menu → «Reset spesa» ("Reset shopping") (clears checks and recurring exclusions, FR-31).
- «+ aggiungi voce» ("+ add item") opens the ingredient picker **from the catalog** (FR-13): an item that references the catalog flows into the generated aggregation (grouped by department, summed with any plan/recurring rows); only legacy free-text items appear in a separate «manuali» ("manual") section.
- Items are grouped by **department** in the order of the in-store route (FR-23); «sempre in lista» ingredients always appear, with the «Escludi dalla lista» ("Exclude from list") action (FR-28/29).

### Settings

- Reached from the gear icon in the app bar; it is **not** part of the four-item bar.
- Sections: **Pianificazione** ("Planning") (default guests, week start) · **Cataloghi** ("Catalogs") (Course vocabulary) · **Dispositivi** ("Devices") (Pairing, Sync) · **Lingua** ("Language") (IT/EN/DA).

## 5. Cross-cutting connections

- The **Dish catalog** and the Plan's **Dish selection** share the Miei/Preferiti/Tutti view (a single device preference), the filter sheet and the dish row (FR-15/41).
- The **«Pianifica per…»** sheet leads from the Catalog to the Plan without going through the Plan tab (FR-40), and — from «Cosa posso fare?» — all the way to the List, with checks on what you have (FR-43).
- The **Ingredient picker** (typeahead with anti-duplicates) is reused wherever dishes are composed, for the manual addition from the catalog in the List (FR-13) **and**, in multiple selection and without creation, to choose the ingredients in «Cosa posso fare?» (FR-38).
- The **Plan** feeds the **List**: the list is derived from the plan through rescaling (base 4 → guests) and aggregation per catalog ingredient.
- The **«sempre in lista»** ingredients (Ingredients) flow into the List regardless of the menu (FR-28).
- **Settings** provides the default values used elsewhere (guests, week start) and the interface language.

## 6. Localization (IT/EN/DA language)

- **Interface (L1)**: all UI strings are translated into Italian, English and Danish. The language selector is in Settings; the switch is hot (no restart). The language is a **per-device, unsynced** preference: two phones in the same household can use different languages.
- **Seed content (L2)**: the names of the pre-loaded (seed) ingredients and dishes are resolved to the **current language at display time** (not stored per language). When the language changes, seed names are re-translated in real time. Renaming a seed item «disconnects» it from automatic translation; items created by the user stay in the language they were typed in. The identity for list aggregation is the UUID, never the name: changing language cannot merge or split list rows.
- **Numbers and dates** are locale-aware (decimal comma/point, names of days and months via `intl`).

## 7. Design decision log

- In the Editor quantities are always in base 4; the real guests are set in the Plan (separation of the two moments).
- The **course** is single and optional; **difficulty** and **time** are optional ordered scales (FR-14). The old «attributo» ("attribute") tags are archived in the DB but no longer shown in the UI.
- The **Recipe URL** field is optional; opening is allowed only for valid http/https URLs (no `javascript:`/`data:`/`file:`).
- The unit belongs to the ingredient and is locked after use: you change the quantity, not the unit.
- «quanto basta» ("to taste") ingredient: no quantity, not rescaled.
- **Two-layer global list**: generated rows (recomputable) and manual layer (persistent, global); reversible override; **regeneration always automatic and invisible** (the user option for regeneration was removed in v0.7).
- **Nascondi spuntati** ("Hide checked") is a per-device view filter (funnel), it does not delete the checks; **Reset spesa** clears checks and recurring exclusions to start a new cycle.
- The **list history** (eye) is an append-only log of manual additions/removals, with a name/quantity snapshot and a retention cap.
- «Copia settimana precedente» ("Copy previous week") copies dishes and guests, not the list.
- The list is grouped by supermarket department in the order of the in-store route; the department is an optional field of the ingredient (fixed list). Ingredients without a department appear at the end under «Senza reparto» ("No department"); «Altro» ("Other") is a selectable department.
- Protected deletions when an item is in use; merging duplicates only with matching units.
- **«Cosa posso fare?»** is a mode of the Dish catalog, not a section: you decide what to cook with the same filters as always. The comparison is **binary** (no quantities) and **ignores q.b. items**, which always count as available. The selection is **ephemeral**: neither saved nor synced, because a saved list of «what I have at home» would be a pantry, and pantry management is out of scope.

- **«Stasera»** (FR-46) is pinned to the date, not to the week shown, and has no time-of-day logic: until midnight «tonight» is today's dinner, even after it has been eaten. «Scegli…» skips the dinner screen: tonight's dinner is created only when a dish is picked.
- **Touch ergonomics** (FR-44/45): in the List the frequent gesture (checking) gets the whole row, the rare one (editing) a long press; the «Annulla» snackbar is part of the gesture, because checked items are hidden by default and an accidental tap would make the item vanish. The screen stays on only with the List in the foreground. No compact density: the targets stay the default ones.
- **Catalog at scale** (FR-39…43, with ~4k recipes): tapping a dish **consults** it, editing it is a deliberate action («Modifica»). The default view is **«Miei»**, not the whole recipe collection. The **star** is household data (synced), the view a device preference. «Miei · Preferiti · Tutti» is a single three-item control, not a switch plus a chip: favorites are always inside «Miei». «Cosa posso fare?» ends by **planning**, not by adding manual items, which would add up with the generated rows (full reasoning in the Requirements §16).

## 8. Remaining open points

- Removing a course in use: **protected** (blocked if in use, shows the count), consistent with FR-17.
- Whether the course is mandatory: **optional** (product decision).
- ~~Ordering the list by department.~~ → Resolved: nullable `category` field, fixed list of departments, grouping in the list (FR-22/23).
- ~~«Copia settimana» ("Copy week") on a non-empty week.~~ → Resolved: the user chooses between replace and add (FR-19).
- ~~Order of the tabs and placement of ingredient management.~~ → Resolved: four-item bar Ingredienti·Piatti·Piano·Lista (FR-23).

---

## Changelog

| Version | Date | Changes |
| --- | --- | --- |
| **v1.0** | 17 June 2026 | Initial version. |
| **v1.1** | 20 June 2026 | List screen: grouping by department (FR-22). Ingredient management: department. §6/§7 updated. References to Requirements v0.5. |
| **v1.2** | 14 July 2026 | Alignment with the current state of the app and with the **Functional Requirements v0.8**. **Navigation**: **four-item** bar (Ingredienti·Piatti·Piano·Lista, FR-23), Settings outside the bar; Ingredients promoted to a top-level section. **Dishes**: difficulty/time and Recipe URL in the editor, filters and «da quanto non lo facciamo» ("how long since we last made it") (FR-14/15/24/25). **Plan**: «Sorprendimi» and Week history (FR-26/27/30). **List**: becomes **global** across all future dinners, automatic and invisible regeneration (the «Aggiorna» warning and the related setting removed), manual addition from the catalog (FR-13), hide checked (FR-32/33), history/audit log (FR-34), shopping reset (FR-31), «sempre in lista» recurring items (FR-28/29). New **§6 Localization** (IT/EN/DA, seed names at display time). File renamed `v1.1 → v1.2`. |
| **v1.2.1** | 28 September 2026 | **Dishes**: new **«Cosa posso fare?»** mode of the Catalog (FR-38, Requirements 0.8.3). New row in §3, flow in §4, reuse of the Ingredient picker in multiple selection without creation (§3, §5), design decision in §7. Source filter (FR-35) added to the Catalog row in §3. File name unchanged. |
| **v1.3** | 9 October 2026 | **Catalog at scale** (FR-39…43, Requirements 0.9.1). New screens in §3: read-only **Dish detail** and the **«Pianifica per…»** sheet. **Dishes**: tap on a dish → Detail → «Modifica» → Editor (the «+» still goes straight to the Editor); **Miei · Preferiti · Tutti** view; star on the row; row without «mai» ("never") or source. **«Cosa posso fare?»**: tap → Detail, «Pianifica…» on the results with what you have checked in the List. **Plan**: Dish selection on a par with the Catalog; scope sheet for «Sorprendimi». §5 and §7 updated. File renamed `v1.2 → v1.3`. |
| **v1.3.1** | 10 October 2026 | **Touch ergonomics** (FR-44/45, Requirements 0.9.2). **List**: tap on the row = check with «Annulla» in a snackbar, long press = edit, taller rows, screen kept on while it is on screen. **Dishes**: «Salva» also in a bottom bar in the Editor; quantity fields with select-on-focus. **Plan**: horizontal swipe between weeks. §3, §4, §7 updated. File name unchanged. |
| **v1.3.2** | 30 October 2026 | **Daily moments** (FR-46, Requirements 0.9.4). **Plan**: «Stasera» card at the top — tonight's dishes to the detail, the header to the dinner, «Scegli…» and «Sorprendimi stasera» when tonight is empty. §3, §4, §7 updated. File name unchanged. |
