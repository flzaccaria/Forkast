# Forkast — Design Brief

*v0.2 · Draft for implementation · Complementary to: Functional Requirements v0.3, Flow Map v1.0, ADR v1.0*

> **Purpose of the document.** Define a coherent visual system for Forkast and translate it into tokens and rules that can be applied directly in code (Flutter). It is not a pixel-perfect mockup: it is the *shared base* that avoids aesthetic decisions taken screen by screen. Where a choice is still open, it is marked as `[TO DECIDE]`.

> **Changes from v0.1.** Section 5 (Brand/logo) rewritten on the final approved construction. Curve direction and height of the F resolved. Production SVG assets delivered separately (`forkast-wordmark.svg`, `forkast-mark.svg`, `forkast-app-icon.svg`).

---

## 0. Guiding principle

Forkast is a **self-service household tool**, not a management app or a nutrition platform. The aesthetic must feel warm, tidy and readable one-handed at the supermarket (that is the real use case declared in the ADR). Cross-cutting rule: **the primary color earns its space** — used sparingly, not to fill surfaces.

---

## 1. Color palette (tokens)

A single color system, applied as tokens. No colors decided ad hoc in individual screens.

| Token | Hex | Use |
| --- | --- | --- |
| `primary` | `#D85A30` | Coral/terracotta. Logo, main action button, active state. **Accents only.** |
| `primary-pressed` | `#B8431F` | Pressed/hover state of the primary. |
| `ink` | `#2C2C2A` | Main text (dish names, items, titles). |
| `ink-muted` | `#5F5E5A` | Secondary text: metadata, units of measure, "q.b.", subtitles. |
| `surface-page` | `#FAF8F3` | Page background (warm ivory, **not** pure white). |
| `surface-card` | `#FFFFFF` | Cards and rows: pure white, so they "float" on the ivory background. |
| `border` | `#E7E3DA` | 0.5px borders, separators. |
| `success` | `#2E7D52` | **Reserved:** completed purchase checks. |
| `warning` | `#C9871F` | **Reserved:** "Aggiorna lista" (Update list) notice (regeneration, FR-21). |

**Dark mode:** invert `surface-page → #1A1917`, `surface-card → #232220`, `ink → #F2EFE9`, `ink-muted → #A3A099`. The coral `primary` stays unchanged (readable on both backgrounds).

---

## 2. Typography

- **One font, two weights:** regular (400) and medium (500). No bold mid-sentence.
- **Hierarchy:**
  - Screen title — ~22px / 500
  - Dish name · list item — ~16px / 500, color `ink`
  - Quantity · unit · metadata — ~13px / 400, color `ink-muted`
- **Separate by weight and color, not by size.** Dish name in `ink` medium, quantity in `ink-muted`: the eye immediately tells the two information layers apart.
- **Sentence case** everywhere (no Title Case, no all caps).

---

## 3. Spacing and density

- List/dish rows: height ~56px, generous inner padding. Readable while walking, one-handed.
- Vertical rhythm in 8px steps (8 / 16 / 24).
- Cards breathe: padding ~16px vertical, ~20px horizontal.
- Avoid "spreadsheet" density: more air = less of a management-app feel.

---

## 4. Iconography

- **A single icon family, outline style, thin stroke.**
- **List departments** `[linked to open point: ordering by department]`: a micro-icon per department (fruit and vegetables, dairy, pantry…) makes the list scannable across the aisles. It requires the category attribute on `ingredient` (absent today — see ADR §7).
- **"Quanto basta" (to taste):** not the bare text "q.b.", but a soft pill (`border` background, `ink-muted` text). It communicates "no quantity" without making you read it twice.

---

## 5. Brand / logo — FINAL

**Concept.** An "F" built as a **fork seen from the side**: the handle is the vertical stem, the **four tines** are four horizontal bars coming out to the right. The four tines recall the app's base-4 people. The handle ends with a **soft curve to the left**, like a fork "bent with the mind" (a wink at the spoon scene in The Matrix).

**Final construction (approved variant):**
- **Four horizontal bars**, thin and close together, with rounded ends, at the top.
- **Handle** = vertical stem that starts at the top and continues **bare** below the bars down to the baseline, then **curves to the left** with a rounded tip (`stroke-linecap: round`). No rounded "cap" at the top: the upper edge is sharp.
- **Vertical alignment (in the wordmark):** the **second tine from the bottom** is aligned with the height of the "k". The F rises slightly above the lowercase letters (the presence of an initial); the stretch of bare handle below the bars makes its F silhouette clear-cut.
- **Stroke thickness:** equal to that of the letters of "orkast" (the F belongs to the same family, no jump in weight).
- **Color:** coral `primary`. App icon version: mark in **white** on a rounded `primary` tile.

**Wordmark.** Fork-F as the initial + "orkast" in lowercase, weight 500, color `ink`. The F is **attached to "orkast"** with the same natural spacing as the other letters (no extra space). The handle curving to the left acts as a small tail under the F.

**Placement.** Wordmark **always at the top left** on every screen (an explicit requirement of the product owner, PO).

**Usage rule.** The **bare** mark (without "orkast") reads as an F only where the context makes it obvious that it is Forkast. Elsewhere use the **full wordmark** or the **tile icon**. Extra-compact version (favicon, narrow rows): as an alternative there is a variant with the whole F at the height of the "k" — it is not the one chosen for the wordmark, but it is the fallback if maximum compactness is needed.

**Delivered assets (SVG, scalable):**
- `forkast-wordmark.svg` — full wordmark.
- `forkast-mark.svg` — mark on its own.
- `forkast-app-icon.svg` — app icon, white mark on a coral 512×512 tile.

**Production notes:**
- In `forkast-wordmark.svg` the text "orkast" is a `<text>` in a sans font: **convert it to paths (outline)** with the chosen brand font for identical rendering everywhere.
- For store submission: iOS applies its own mask (provide a full-bleed square); Android adaptive icons require separate foreground/background (safe area ~66%).
- The handle strokes have `stroke-linecap: round`; the curve is a single path, easy to adjust in amplitude.

---

## 6. Screen-by-screen notes

### Top bar (global)
Forkast wordmark at the top left; settings icon at the top right. Three-item navigation bar at the bottom (Piatti / Piano / Lista, i.e. Dishes / Plan / List), each with icon + text; active item in `primary`.

### Dish catalog (FR-1, FR-15)
- Search bar **always visible** at the top (with 50+ dishes search is the primary means, not a hidden magnifying glass).
- Tag filters as horizontally scrolling chips below the search.
- Dish row: name prominent (`ink` 500), tags (course + attributes) as small colored chips below.
- Leave room on the right for future difficulty/time micro-icons.

### Dish editor (FR-1, 2, 3, 6, 14)
- The densest screen → the most at risk. Group into sections separated by air: *Name and tags* → *Ingredients (base 4)*.
- A **persistent** reminder "le quantità sono per 4 persone" (Quantities are for 4 people) below the title of the ingredients section (a soft note, not a tooltip that disappears: the concept is counterintuitive and must always be kept in mind).

### Weekly plan (FR-7, 9, 19, 20)
- Show the **real dish names** on each day, not a count ("Lun · Hamburger, Insalata" (Mon · Hamburger, Salad) >> "2 piatti" (2 dishes)).
- Current day highlighted.
- "Copia settimana precedente" (Copy previous week) button prominent **only when the week is empty**; otherwise it retreats into the menu.

### Shopping list (FR-10, 11, 12, 21)
- **Showcase screen.** Grouped by department with sticky headers.
- Checks with satisfying feedback: row dimmed + struck through when checked, so the eye jumps to what is missing.
- "Aggiorna" (Update) notice (FR-21) as a **soft banner** at the top (`warning` color), not an intrusive pop-up: it informs, it does not interrupt.
- A distinctive mark on **manual items** vs generated rows (it makes clear what survives regeneration — the two-layer structure, ADR-004).

---

## 7. Microcopy and tone

The tone of the copy is part of the aesthetic. Forkast is warm, not bureaucratic.
- Empty states with a warm sentence instead of emptiness. E.g. empty list: *"Ancora niente in lista. Pianifica qualche cena e ci penso io."* (*"Nothing in the list yet. Plan some dinners and I'll take care of it."*)
- Brand tagline: *"Pianifica le cene, salta i pensieri."* (*"Plan the dinners, skip the worrying."*)

---

## 8. Decisions

| Topic | Status |
| --- | --- |
| Coral primary color `#D85A30` | **Confirmed** |
| Logo construction and height | **Confirmed** (variant 2: second tine at the level of the «k») |
| Direction of the handle curve | **Confirmed** (left) |
| Department icons | `[Dependency]` Requires the category attribute on `ingredient` (absent today — ADR §7) |

---

*Forkast — Design Brief v0.2*
