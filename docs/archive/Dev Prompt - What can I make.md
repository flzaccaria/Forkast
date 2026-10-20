# Forkast — Dev Prompt: "What can I make?" (FR-38)

*For Claude Code on the repo. Implements Requirements Addendum v0.9, FR-38. Read the addendum first. Independent of the multi-source import PoC.*

> **Goal.** In the dish catalog, let the user pick the ingredients they have and see which dishes they can make, **ordered by coverage**, with **q.b. ingredients ignored** and **quantities ignored**.
>
> **Constraints.**
> - Local-first, as everywhere: all computation on the local database, no server work.
> - **No schema change, no migration, no sync-rule change**: the selection is ephemeral UI state (FR-38.6). If you find you need one, stop and flag it.
> - Grep before building: the dish catalog already has a filter/sort state reused by "Sorprendimi", a shared ingredient picker, a diacritics-insensitive search, and a per-dish "last planned" pipeline. **Reuse them; do not build parallel versions.**
> - Do not commit or push unless the product owner asks (per `CLAUDE.md` git workflow).
> - If anything here contradicts `CLAUDE.md` or an ADR, **stop and flag it**.

---

## W1 — Coverage logic (pure, tested)

A pure function, independent of drift-generated types (same style as the existing dish filter), in `lib/core/`:

- Input: the selected ingredient ids; for each dish, the set of its ingredient ids **excluding q.b. ingredients** (FR-38.3).
- For each dish: `have = required ∩ selected`, `missing = required \ selected`, `coverage = |have| / |required|`.
- **Shown**: only dishes with `|have| ≥ 1` and `|required| ≥ 1` (FR-38.4).
- **Order**: coverage descending, then fewer missing, then name (locale-aware, like the catalog).
- Output per dish: coverage, missing count, missing ingredient ids (for display).

## W2 — Data for the computation (performance matters)

With the shipped batch (~2.8k dishes, ~27.6k `dish_ingredient` rows) this must stay instant.

- Build **one** in-memory index `dishId → Set<non-q.b. ingredientId>` from a **single** query (join with the ingredient's q.b. flag), **created once** and not inside `build()` (see the `StreamBuilder` note in `CLAUDE.md`: a stream created per rebuild resets the UI).
- Recompute coverage **in memory** when the selection changes. No SQL per tap or keystroke.
- Build the index only when the mode is opened, not at app start (respect the progressive tab mounting and startup warm-up described in `CLAUDE.md`).

## W3 — UI in the dish catalog

- An entry point in the dish catalog to enter **"What can I make?"** mode (label localized; Italian: "Cosa posso fare?").
- In the mode: a bar of **selected-ingredient chips** (removable), and an "add ingredient" action using the **existing shared ingredient picker** (multi-add; the picker's "create new ingredient" path is **not** offered here: you can only have what exists in the catalog).
- The list shows the matching dishes in coverage order, each with coverage and **"missing N"**, expandable to the missing ingredients' localized names.
- The **existing catalog filters** (course, source, difficulty, time, not-made-since) apply on top (FR-38.5): reuse the existing filter state, AND semantics.
- Empty states: no ingredient selected yet (prompt to add one); no dish matches (suggest removing filters).
- Leaving the mode clears the selection; nothing is persisted or synced (FR-38.6).
- Tapping a dish opens the normal dish detail (FR-38.7). **Out of scope**: adding missing ingredients to the shopping list.
- Visual style per the design brief and existing catalog components.

## W4 — Localization

New strings in all three ARB files (it/en/da); ingredient and dish names through the existing display-name resolution (dish names are never translated).

## Tests

- **Unit** (`test/`): q.b. ingredients excluded even when missing; binary match (quantities irrelevant); ordering (coverage, then missing count, then name); dishes with zero matches hidden; all-q.b. dishes hidden; composition with each existing filter; selection change recomputes without rebuilding the index.
- **Browser test suite**: add BT cases per the maintenance convention in `CLAUDE.md` (columns incl. "Previene"), at least: select 2 ingredients → ordered results with correct "missing N"; combined with the source filter; leaving the mode clears the selection; large-catalog responsiveness.

## Documentation (mandatory)

1. Fold **FR-38** into the consolidated requirements document and bump its version.
2. Update **`CLAUDE.md`**: where the coverage logic lives, the index-once/compute-in-memory rule, the "ephemeral, never persisted" rule (and why: pantry management is out of scope), the new tests in the key test suites list, and the BT area in the maintenance note.
3. Update the flow map (`docs/`) with the new mode in the dish catalog.

## Done when

The mode is reachable from the dish catalog; selecting ingredients shows dishes sharing at least one of them, ordered by coverage with q.b. ignored; existing filters compose; the list stays responsive on the full catalog; nothing is persisted or synced; tests green; requirements, `CLAUDE.md` and flow map updated.
