# Forkast — PoC report · Multi-source recipe import (FR-37)

> **Follow-up (29/09/2026):** the PO gave the go; the sample and the full batch are in `docs/FR-37 Batch Report - Site DK-A e Site DK-B.md`. This document stays as the record of the PoC as it ran.

*Proof of concept on 6 recipes: 3 Site DK-A, 3 Site DK-B. Report-only: **nothing was imported and no committed asset changed**. 28/09/2026. Implements the PoC step of Requirements Addendum v0.9, FR-37. Next step: the product owner's go/no-go (FR-37, "Delivery steps" §2).*

---

## Summary

| | Site DK-A | Site DK-B |
|---|---|---|
| Recipes in the sample | 3 | 3 |
| **Kept / discarded** | **3 / 0** | **3 / 0** |
| Ingredient lines (after dropping accompaniment sections) | 41 | 50 |
| **Lines resolved** | **41 (100%)** | **50 (100%)** |
| Lines resolved with **no curation** (catalog's Danish names + generic rules only) | 25 (61%) | 31 (62%) |
| Lines dropped with accompaniment sections (FR-37.5) | 10 | 2 |
| Extraction | HTML (schema.org microdata; no JSON-LD `Recipe`) | JSON-LD for metadata + HTML for ingredient sections |
| Recipe URLs in the sitemap (scale) | **2,932** (upper bound: every post; a few are articles) | **3,086** |
| Full crawl at 1 request / 5 s | ≈ 4.1 h | ≈ 4.3 h |

**What it took to reach 100%**: 21 curated aliases (19 shared Danish + 2 Site DK-B-specific), **3 proposed new catalog ingredients**, 2 declared densities, **0 new `qb_fallback` entries** (the one needed was inherited from the Site IT table). The marginal curation cost per recipe fell from 6 new aliases on the first recipe to 1–2 by the fifth and sixth.

**Regression gate (Step 1)**: on 2,838 synthetic Site IT dumps, the new generator's output is **byte-identical** to the old one's: the same report and the same four asset files. The **real Site IT dumps are not on this machine**, so the gate on the shipped data still has to be run (see §6).

**Recommendation**: go, but with **one more, larger sample before the full batch** (about 50 random recipes per site, roughly 5 minutes of polite crawling each). Six hand-picked dinners prove that the pipeline works. They cannot measure the real discard rate or the share of dinner recipes, and they give only weak evidence on the alias curve.

## Decisions needed from the product owner

1. **Go / no-go, and batch size per source.** The current Site IT batch costs ~134 s of first-launch import for 2,810 recipes. By linear extrapolation, each extra 1,000 recipes adds ~48 s plus the sync drain behind it.
2. **Named side-dish sections.** Only explicit accompaniment headings are dropped ("Tilbehør", "Til servering"…). Site DK-B's *Bøf stroganoff* has its sides under their own names ("Grov selleri-kartoffelmos", "Grønkålschips"). They are **kept**, so celeriac, potatoes, kale and water end up in the stroganoff's shopping list. Keep that rule, or treat every named section after the first as a side?
3. **Water on the shopping list.** "1½ liter vand" maps to *Acqua naturale*, following the Site IT precedent (`Acqua → Acqua naturale`), so tap water shows up as something to buy. Keep, or drop water lines for every source? Dropping them would also change Site IT, via a new batch.
4. **Cumin.** The Site IT mapping aliases `Cumino → Curry`, i.e. a different product. The Danish mapping instead proposes a new catalog entry **Cumino** (*Spidskommen*). If you accept it, should the Site IT alias be corrected too? That would only affect future re-generations: already-shipped Site IT recipes keep *Curry* unless a data migration fixes them.
5. **Kale.** "Grønkål" gets a new entry **Cavolo riccio** (*Kale*, *Grønkål*). The alternative is to alias it to the existing *Cavolo nero* (*Sortkål*), which is a different product on Danish shelves.
6. **Approximate "same purchase" aliases**, all following Site IT precedents or stated reasons: *Pastaost* → Parmigiano Reggiano (as `Formaggio grattugiato`), *Bacontern* → Pancetta (as `Bacon`), *hakket svinekød* → Carne macinata mista, which Danish users see as "Blandingsfars" (as `Macinato di maiale`), *Mælkesauce* → Besciamella, *hvid peber* → Pepe nero (as `Pepe bianco`). Ground coriander folds into the fresh-coriander entry (as `Timo secco → Timo`, `Zenzero in polvere → Zenzero`). Accept these as the rule, or ask for separate entries?
7. **The real Site IT regression check.** Please point me to the Site IT dump directory (the generator's default local directory does not exist here) or run the three commands in §6 where the dumps are.

---

## How the pipeline was made source-agnostic (Step 1)

- **One generator, one mapping per source** (FR-37.1). The logic moved from `the first generator script` into `tool/recipe_import/`, with a new entry point `tool/recipe_import.dart`. `the first generator script` stays as the same command with the same options and defaults (it is the documented way to regenerate the Site IT batch).
- **Dump contract.** The same normalized format as before (`title, category, ingredients:[[name, qty]], url, difficulty, time, people`) plus `source` (absent means `site-it`). `category` may now be a list (Site DK-B gives "Hovedretter, Aftensmad"); the first mapped one wins. An optional third element on an ingredient line carries its section, for the report only.
- **Mappings.** `tool/mappings/<source>.json`, same schema as `the Italian source's mapping (`tool/mappings/`, local)`, which stays where it is, unchanged. Optional fields the Site IT mapping does not have, so they cannot change its behavior:
  - `language` picks the quantity grammar and the catalog language names are matched in;
  - `extends` gives Site DK-A and Site DK-B a shared `a local Danish mapping`;
  - `inherit` reuses Site IT's `piece_weights` and `qb_fallback`, which describe the catalog, not the source, so copying them would only let them drift;
  - `descriptor_words` and `descriptor_guards`;
  - `require_density` and `densities`;
  - an `ml` value on a measure.
- **Seed keys** (FR-37.8): `<source>-<slug(title)>` for every new source (`site-dk-b-lasagne`, `site-dk-a-frikadeller`). Site IT keys are unchanged; a test checks this against every one of the 2,810 shipped keys. The existing collision checks remain, plus a new one: a key already shipped by *another* source is refused, because the importer would otherwise skip it silently.
- **Multi-source runs.** `--source` can be repeated, so a mixed batch is one run and cross-source key collisions surface there. Each source resolves against the committed catalog plus *its own* proposed entries, so a Danish proposal cannot change how a Site IT recipe resolves.

## Danish rules (Step 3), in brief

| Rule | Behavior | Where |
|---|---|---|
| Name matching | Alias → the catalog's **Danish** name (`seed_translations.json`), then the same with preparation words removed, then compound (`og`) → alternatives (`eller`, first option) → trailing words dropped one at a time | `resolver.dart` |
| Preparation words | 43 words (*hakket, finthakket, friskkværnet, kogende, revet, stødt, tørret…*) never block a match. **Guard**: "hakket" before a *meat or fish* entry is mince, a different product, so that match is refused and needs an alias | `a local Danish mapping` |
| Compound lines | "salt og friskkværnet peber" → Sale fino + Pepe nero. **Every** part must resolve: a compound is never shortened to its first part. A real shared amount ("200 g ost og skinke") is discarded, never split by guess | `resolver.dart` |
| Non-food names | Excluded from Danish-name matching: *pærer* is both pears and light bulbs, *svampe* both mushrooms and sponges | `catalog.dart` |
| `spsk` | 12 g (same spoon as *cucchiaio*); **15 ml** for a ml/l catalog entry | `a local Danish mapping` |
| `tsk` | q.b.; on a catalog entry that is *not* q.b., the `qb_fallback` quantity applies, otherwise the recipe is discarded | `a local Danish mapping` |
| `dl` / `l` / `ml` | Volume → the catalog's volume unit. **Volume → weight only with a declared density**: "1 dl havregryn" is 40 g, not 100 g | `quantity.dart` |
| `fed`, `stk`, `dåse` | `fed` = *spicchio* (5 g); `stk` = explicit piece count; `dåse` = 400 g when no weight is given | `a local Danish mapping` |
| Weight hints | "1 dåse (ca. 140 g)" → 140 g; "(à 400 g)" is per unit. An explicit weight beats its own hint ("60 g (ca. 1 dl)" = 60 g); a piece-counted entry keeps the count ("3 løg (ca. 225 g)" = 3 onions) | `danish.dart`, `quantity.dart` |
| Fractions | `½`, `1½`, `3½`, `1/2`, `1,5`; ranges take the upper bound | `danish.dart` |
| Course | *Aftensmad*, *Hovedret(ter)*, *Middag* → **Unico**; anything else is discarded and counted | `a local Danish mapping` |
| Difficulty / time | Empty (neither site gives one) / existing 30–60 min thresholds | — |
| Dish names | Kept as published, never translated (FR-37.7) | — |

---

## 1–4. Line-by-line results, dropped sections, proposed ingredients, `qb_fallback`

*Generated by `dart run tool/recipe_import.dart --source tool/.cache/dumps/site-dk-a --source tool/.cache/dumps/site-dk-b --report-only --report-md <file>`.*

#### Headline numbers

| Source | Recipes | Kept | Discarded | Ingredient lines | Resolved | Unresolved name | Qty not convertible | Lines in dropped sections |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| site-dk-b | 3 | 3 | 0 | 50 | 50 (100%) | 0 | 0 | 2 |
| site-dk-a | 3 | 3 | 0 | 41 | 41 (100%) | 0 | 0 | 10 |

How the resolved lines matched (a line split in two, like "salt og peber", counts once per part):

| Source | Danish-name match | Alias | Of which proposed new | Needed a rule (descriptor / trailing words / alternative / compound) |
|---|---:|---:|---:|---:|
| site-dk-b | 32 | 18 | 2 | 24 |
| site-dk-a | 29 | 16 | 3 | 19 |

#### Per recipe, line by line

Legend — *Outcome*: **Danish-name** = matched the catalog's existing Danish name (`seed_translations.json`); **alias** = matched a curated per-source alias; **proposed new** = a catalog entry that does not exist yet and is proposed below; **unresolved** = nothing matched. *For N* is the quantity for the recipe's own servings, in the catalog unit; *base 4* is what the FR-36 importer would store after rescaling and the app's single rounding rule.

##### Bagt torsk med citronsauce — `site-dk-b` — ✅ kept

- URL: site-dk-b.example/opskrifter/bagt-torsk-med-citronsauce/
- seed_key: `site-dk-b-bagt-torsk-med-citronsauce` · category: `[Hovedretter, Aftensmad]` → Unico · servings: 4 · time: 30 min → veloce · difficulty: — (site gives none)
- extraction: metadata: JSON-LD; ingredients: HTML (RecipeIngredientList data-model with ingredientGroups)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 4 |
|---:|---|---|---|---|---|---:|
| 1 |  | `500 g Renset torskefilet` | alias<br><sub>ignored: renset</sub> | Merluzzo (g) | metric 500 | 500 g |
| 2 |  | `¾ tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 3 |  | `2 tsk Fintrevet citronskal (usprøjtet)` | alias<br><sub>cleaned to "Fintrevet citronskal"; ignored: fintrevet</sub> | Limoni (pz) | "tsk" reads as q.b. → qb_fallback 1 | 1 pz |
| 4 |  | `1 spsk Finthakket rød chilipeber` | alias<br><sub>ignored: finthakket</sub> | Peperoncino fresco (pz, q.b.) | q.b. in catalog | q.b. |
| 5 |  | `25 g Smør` | Danish-name | Burro (g) | metric 25 | 25 g |
| 6 |  | `300 g Strimlet savojkål (ca. 300)` | alias<br><sub>cleaned to "Strimlet savojkål"; ignored: strimlet</sub> | Verza (pz) | 300 ÷ 900 per piece | 0.33 pz |
| 7 |  | `5 (ca. 300 g) Gulerødder i tynde stave` | Danish-name<br><sub>ignored trailing: "i tynde stave"</sub> | Carote (g) | weight hint 300 | 300 g |
| 8 |  | `1 tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 9 |  | `½ liter Mælkesauce` | alias | Besciamella (g) | 500 ml × 1 g/ml | 500 g |
| 10 |  | `2 spsk Friskpresset citronsaft` | alias<br><sub>ignored: friskpresset</sub> | Limoni (pz) | 2 × 12 g ÷ 120 per piece | 0.2 pz |
| 11 |  | `½ tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |

Rows the importer would create (merged per ingredient; base 4 = × 4/4, then rounded):

| Catalog entry | For 4 | Base 4 |
|---|---:|---:|
| Merluzzo | 500 g | 500 g |
| Sale grosso | q.b. | q.b. |
| Limoni | 1.2 pz | 2 pz |
| Peperoncino fresco | q.b. | q.b. |
| Burro | 25 g | 30 g |
| Verza | 0.33 pz | 1 pz |
| Carote | 300 g | 300 g |
| Besciamella | 500 g | 500 g |

##### Boller i Karry — `site-dk-a` — ✅ kept

- URL: site-dk-a.example/boller-i-karry/
- seed_key: `site-dk-a-boller-i-karry` · category: `[Aftensmad]` → Unico · servings: 4 · time: 35 min → medio · difficulty: — (site gives none)
- extraction: metadata: schema.org microdata (no JSON-LD Recipe); ingredients: HTML (<ul class="ingredientlist"> with ingredient-header rows)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 4 |
|---:|---|---|---|---|---|---:|
| 1 | Kødboller | `400 g hakket svinekød` | alias | Carne macinata mista (g) | metric 400 | 400 g |
| 2 | Kødboller | `1 løg, finthakket` | Danish-name<br><sub>cleaned to "løg"</sub> | Cipolle (pz) | counted pieces | 1 pz |
| 3 | Kødboller | `½ dl mælk` | Danish-name | Latte (l) | metric 50 | 0.05 l |
| 4 | Kødboller | `1 æg` | Danish-name | Uova (pz) | counted pieces | 1 pz |
| 5 | Kødboller | `1 dl finvalset havregryn` | Danish-name<br><sub>ignored: finvalset</sub> | Fiocchi di avena (g) | 100 ml × 0.4 g/ml | 40 g |
| 6 | Kødboller | `1 tsk salt og friskkværnet peber` | alias<br><sub>compound part "salt"</sub> | Sale fino (g, q.b.) | q.b. in catalog | q.b. |
| 6 | Kødboller | `1 tsk salt og friskkværnet peber` | alias<br><sub>compound part "friskkværnet peber"; ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |
| 7 | Karrysauce | `2 spsk smør` | Danish-name | Burro (g) | 2 × 12 g | 24 g |
| 8 | Karrysauce | `2 tsk mediumstærk karry` | Danish-name<br><sub>ignored: mediumstærk</sub> | Curry (g, q.b.) | q.b. in catalog | q.b. |
| 9 | Karrysauce | `1 tsk stødt spidskommen` | **proposed new** (Danish-name)<br><sub>ignored: stødt</sub> | Cumino (g, q.b.) | q.b. in catalog | q.b. |
| 10 | Karrysauce | `1 tsk stødt koriander` | Danish-name<br><sub>ignored: stødt</sub> | Coriandolo (pz, q.b.) | q.b. in catalog | q.b. |
| 11 | Karrysauce | `3 spsk hvedemel` | Danish-name | Farina 00 (g) | 3 × 12 g | 36 g |
| 12 | Karrysauce | `3 dl mælk` | Danish-name | Latte (l) | metric 300 | 0.3 l |
| 13 | Karrysauce | `3 dl grøntsagsbouillon` | Danish-name | Brodo vegetale (ml) | metric 300 | 300 ml |
| 14 | Karrysauce | `salt og friskkværnet peber` | alias<br><sub>compound part "salt"</sub> | Sale fino (g, q.b.) | q.b. in catalog | q.b. |
| 14 | Karrysauce | `salt og friskkværnet peber` | alias<br><sub>compound part "friskkværnet peber"; ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |

Rows the importer would create (merged per ingredient; base 4 = × 4/4, then rounded):

| Catalog entry | For 4 | Base 4 |
|---|---:|---:|
| Carne macinata mista | 400 g | 400 g |
| Cipolle | 1 pz | 1 pz |
| Latte | 0.35 l | 0.4 l |
| Uova | 1 pz | 1 pz |
| Fiocchi di avena | 40 g | 40 g |
| Sale fino | q.b. | q.b. |
| Pepe nero | q.b. | q.b. |
| Burro | 24 g | 30 g |
| Curry | q.b. | q.b. |
| Cumino | q.b. | q.b. |
| Coriandolo | q.b. | q.b. |
| Farina 00 | 36 g | 40 g |
| Brodo vegetale | 300 ml | 300 ml |

##### Bøf stroganoff — `site-dk-b` — ✅ kept

- URL: site-dk-b.example/opskrifter/bof-stroganoff/
- seed_key: `site-dk-b-boef-stroganoff` · category: `[Hovedretter, Aftensmad, Middag]` → Unico · servings: 6 · time: 105 min → lento · difficulty: — (site gives none)
- extraction: metadata: JSON-LD; ingredients: HTML (RecipeIngredientList data-model with ingredientGroups)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 6 |
|---:|---|---|---|---|---|---:|
| 1 | Bøf stroganoff | `900 g Okseinderlår` | alias | Carne di manzo (g) | metric 900 | 900 g |
| 2 | Bøf stroganoff | `60 g (ca. 1 dl) Hvedemel` | Danish-name | Farina 00 (g) | metric 60 | 60 g |
| 3 | Bøf stroganoff | `100 g Smør` | Danish-name | Burro (g) | metric 100 | 100 g |
| 4 | Bøf stroganoff | `150 g Bacontern` | alias | Pancetta (g) | metric 150 | 150 g |
| 5 | Bøf stroganoff | `3 (ca. 225 g) Grofthakkede løg` | Danish-name<br><sub>ignored: grofthakkede</sub> | Cipolle (pz) | counted pieces | 3 pz |
| 6 | Bøf stroganoff | `250 g Champignoner i skiver` | Danish-name<br><sub>ignored trailing: "i skiver"</sub> | Funghi champignon (g) | metric 250 | 250 g |
| 7 | Bøf stroganoff | `½ liter Piskefløde eller madlavningsfløde` | Danish-name<br><sub>first alternative of "piskefløde eller madlavningsfløde"</sub> | Panna fresca (ml) | metric 500 | 500 ml |
| 8 | Bøf stroganoff | `1 dl (ca. 120 g) Koncentreret tomatpuré` | Danish-name<br><sub>ignored: koncentreret</sub> | Concentrato di pomodoro (g) | weight hint 120 | 120 g |
| 9 | Bøf stroganoff | `1½ spsk Mild paprika` | Danish-name<br><sub>ignored: mild</sub> | Paprika (g, q.b.) | q.b. in catalog | q.b. |
| 10 | Bøf stroganoff | `1 tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 11 | Bøf stroganoff | `Friskkværnet peber` | alias<br><sub>ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |
| 12 | Grov selleri-kartoffelmos | `1½ liter Vand` | alias | Acqua naturale (l) | metric 1500 | 1.5 l |
| 13 | Grov selleri-kartoffelmos | `1 (ca. 600 g) Knoldselleri i grove stykker` | **proposed new** (Danish-name)<br><sub>ignored trailing: "i grove stykker"</sub> | Sedano rapa (pz) | counted pieces | 1 pz |
| 14 | Grov selleri-kartoffelmos | `600 g Kartofler i grove stykker` | Danish-name<br><sub>ignored trailing: "i grove stykker"</sub> | Patate (g) | metric 600 | 600 g |
| 15 | Grov selleri-kartoffelmos | `50 g Smør` | Danish-name | Burro (g) | metric 50 | 50 g |
| 16 | Grov selleri-kartoffelmos | `1½ tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 17 | Grønkålschips | `300 g Friske grønkålsblade` | **proposed new** (alias)<br><sub>ignored: friske</sub> | Cavolo riccio (g) | metric 300 | 300 g |
| 18 | Grønkålschips | `1 spsk Olivenolie` | alias | Olio extravergine di oliva (ml, q.b.) | q.b. in catalog | q.b. |
| 19 | Grønkålschips | `½ tsk Flagesalt` | alias | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 20 | Grønkålschips | `Friskkværnet peber` | alias<br><sub>ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |

Rows the importer would create (merged per ingredient; base 4 = × 4/6, then rounded):

| Catalog entry | For 6 | Base 4 |
|---|---:|---:|
| Carne di manzo | 900 g | 600 g |
| Farina 00 | 60 g | 40 g |
| Burro | 150 g | 100 g |
| Pancetta | 150 g | 100 g |
| Cipolle | 3 pz | 2 pz |
| Funghi champignon | 250 g | 170 g |
| Panna fresca | 500 ml | 340 ml |
| Concentrato di pomodoro | 120 g | 80 g |
| Paprika | q.b. | q.b. |
| Sale grosso | q.b. | q.b. |
| Pepe nero | q.b. | q.b. |
| Acqua naturale | 1.5 l | 1 l |
| Sedano rapa | 1 pz | 1 pz |
| Patate | 600 g | 400 g |
| Cavolo riccio | 300 g | 200 g |
| Olio extravergine di oliva | q.b. | q.b. |

##### Chili con carne — `site-dk-a` — ✅ kept

- URL: site-dk-a.example/chili-con-carne/
- seed_key: `site-dk-a-chili-con-carne` · category: `[Aftensmad]` → Unico · servings: 4 · time: 50 min → medio · difficulty: — (site gives none)
- extraction: metadata: schema.org microdata (no JSON-LD Recipe); ingredients: HTML (<ul class="ingredientlist"> with ingredient-header rows)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 4 |
|---:|---|---|---|---|---|---:|
| 1 |  | `1 tsk stødt spidskommen` | **proposed new** (Danish-name)<br><sub>ignored: stødt</sub> | Cumino (g, q.b.) | q.b. in catalog | q.b. |
| 2 |  | `1 tsk stødt kanel` | Danish-name<br><sub>ignored: stødt</sub> | Cannella (g, q.b.) | q.b. in catalog | q.b. |
| 3 |  | `1 tsk stødt koriander` | Danish-name<br><sub>ignored: stødt</sub> | Coriandolo (pz, q.b.) | q.b. in catalog | q.b. |
| 4 |  | `½ tsk chiliflager` | alias | Peperoncino in polvere (g, q.b.) | q.b. in catalog | q.b. |
| 5 |  | `2 fed hvidløg, finthakket` | Danish-name<br><sub>cleaned to "hvidløg"</sub> | Aglio (pz) | 2 × 5 g ÷ 60 per piece | 0.17 pz |
| 6 |  | `2 løg, finthakket` | Danish-name<br><sub>cleaned to "løg"</sub> | Cipolle (pz) | counted pieces | 2 pz |
| 7 |  | `350 g hakket oksekød` | Danish-name | Carne macinata di manzo (g) | metric 350 | 350 g |
| 8 |  | `400 g hakkede tomater på dåse` | Danish-name<br><sub>ignored trailing: "på dåse"</sub> | Pomodori a pezzi in barattolo (g) | metric 400 | 400 g |
| 9 |  | `3 spsk soltørrede tomater i olie, finthakket` | Danish-name<br><sub>cleaned to "soltørrede tomater i olie"</sub> | Pomodori secchi sottolio (g) | 3 × 12 g | 36 g |
| 10 |  | `1 dl oksebouillon` | alias | Brodo di carne (ml) | metric 100 | 100 ml |
| 11 |  | `2 dåser kidneybønner, drænede og skyllede` | alias<br><sub>cleaned to "kidneybønner"</sub> | Fagioli in scatola (g) | 2 × 400 g | 800 g |
| 12 |  | `40 g mørk chokolade` | Danish-name | Cioccolato fondente (g) | metric 40 | 40 g |
| 13 |  | `3 spsk olivenolie` | alias | Olio extravergine di oliva (ml, q.b.) | q.b. in catalog | q.b. |
| 14 |  | `salt og friskkværnet peber` | alias<br><sub>compound part "salt"</sub> | Sale fino (g, q.b.) | q.b. in catalog | q.b. |
| 14 |  | `salt og friskkværnet peber` | alias<br><sub>compound part "friskkværnet peber"; ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |

Rows the importer would create (merged per ingredient; base 4 = × 4/4, then rounded):

| Catalog entry | For 4 | Base 4 |
|---|---:|---:|
| Cumino | q.b. | q.b. |
| Cannella | q.b. | q.b. |
| Coriandolo | q.b. | q.b. |
| Peperoncino in polvere | q.b. | q.b. |
| Aglio | 0.17 pz | 1 pz |
| Cipolle | 2 pz | 2 pz |
| Carne macinata di manzo | 350 g | 350 g |
| Pomodori a pezzi in barattolo | 400 g | 400 g |
| Pomodori secchi sottolio | 36 g | 40 g |
| Brodo di carne | 100 ml | 100 ml |
| Fagioli in scatola | 800 g | 800 g |
| Cioccolato fondente | 40 g | 40 g |
| Olio extravergine di oliva | q.b. | q.b. |
| Sale fino | q.b. | q.b. |
| Pepe nero | q.b. | q.b. |

##### Frikadeller — `site-dk-a` — ✅ kept

- URL: site-dk-a.example/frikadeller/
- seed_key: `site-dk-a-frikadeller` · category: `[Aftensmad]` → Unico · servings: 4 · time: 45 min → medio · difficulty: — (site gives none)
- extraction: metadata: schema.org microdata (no JSON-LD Recipe); ingredients: HTML (<ul class="ingredientlist"> with ingredient-header rows)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 4 |
|---:|---|---|---|---|---|---:|
| 1 |  | `500 g hakket svinekød` | alias | Carne macinata mista (g) | metric 500 | 500 g |
| 2 |  | `2 spsk hvedemel` | Danish-name | Farina 00 (g) | 2 × 12 g | 24 g |
| 3 |  | `2 spsk finvalset havregryn` | Danish-name<br><sub>ignored: finvalset</sub> | Fiocchi di avena (g) | 2 × 12 g | 24 g |
| 4 |  | `1 dl mælk` | Danish-name | Latte (l) | metric 100 | 0.1 l |
| 5 |  | `1 æggehvider` | alias | Uova (pz) | counted pieces | 1 pz |
| 6 |  | `1 æg` | Danish-name | Uova (pz) | counted pieces | 1 pz |
| 7 |  | `1 løg, finthakket` | Danish-name<br><sub>cleaned to "løg"</sub> | Cipolle (pz) | counted pieces | 1 pz |
| 8 |  | `1 fed hvidløg, finthakket` | Danish-name<br><sub>cleaned to "hvidløg"</sub> | Aglio (pz) | 1 × 5 g ÷ 60 per piece | 0.08 pz |
| 9 |  | `1 tsk tørret timian` | Danish-name<br><sub>ignored: tørret</sub> | Timo (pz, q.b.) | q.b. in catalog | q.b. |
| 10 |  | `½ tsk stødt spidskommen` | **proposed new** (Danish-name)<br><sub>ignored: stødt</sub> | Cumino (g, q.b.) | q.b. in catalog | q.b. |
| 11 |  | `salt og friskkværnet peber` | alias<br><sub>compound part "salt"</sub> | Sale fino (g, q.b.) | q.b. in catalog | q.b. |
| 11 |  | `salt og friskkværnet peber` | alias<br><sub>compound part "friskkværnet peber"; ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |
| 12 |  | `3 spsk olivenolie, til stegning` | alias<br><sub>cleaned to "olivenolie"</sub> | Olio extravergine di oliva (ml, q.b.) | q.b. in catalog | q.b. |
| 13 |  | `1 spsk smør, til stegning` | Danish-name<br><sub>cleaned to "smør"</sub> | Burro (g) | 1 × 12 g | 12 g |

Rows the importer would create (merged per ingredient; base 4 = × 4/4, then rounded):

| Catalog entry | For 4 | Base 4 |
|---|---:|---:|
| Carne macinata mista | 500 g | 500 g |
| Farina 00 | 24 g | 30 g |
| Fiocchi di avena | 24 g | 30 g |
| Latte | 0.1 l | 0.1 l |
| Uova | 2 pz | 2 pz |
| Cipolle | 1 pz | 1 pz |
| Aglio | 0.08 pz | 1 pz |
| Timo | q.b. | q.b. |
| Cumino | q.b. | q.b. |
| Sale fino | q.b. | q.b. |
| Pepe nero | q.b. | q.b. |
| Olio extravergine di oliva | q.b. | q.b. |
| Burro | 12 g | 20 g |

##### Lasagne — `site-dk-b` — ✅ kept

- URL: site-dk-b.example/opskrifter/lasagne/
- seed_key: `site-dk-b-lasagne` · category: `[Aftensmad]` → Unico · servings: 4 · time: 60 min → medio · difficulty: — (site gives none)
- extraction: metadata: JSON-LD; ingredients: HTML (RecipeIngredientList data-model with ingredientGroups)

| # | Section | Line as published | Outcome | Catalog entry | Conversion | For 4 |
|---:|---|---|---|---|---|---:|
| 1 | Kødsauce | `25 g Smør` | Danish-name | Burro (g) | metric 25 | 25 g |
| 2 | Kødsauce | `500 g Hakket oksekød` | Danish-name | Carne macinata di manzo (g) | metric 500 | 500 g |
| 3 | Kødsauce | `1 (ca. 100 g) Hakket løg` | Danish-name<br><sub>ignored: hakket</sub> | Cipolle (pz) | counted pieces | 1 pz |
| 4 | Kødsauce | `1 tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 5 | Kødsauce | `Friskkværnet peber` | alias<br><sub>ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |
| 6 | Kødsauce | `1 tsk Tørret timian eller basilikum` | Danish-name<br><sub>first alternative of "tørret timian eller basilikum"; ignored: tørret</sub> | Timo (pz, q.b.) | q.b. in catalog | q.b. |
| 7 | Kødsauce | `½ tsk Tørret oregano` | Danish-name<br><sub>ignored: tørret</sub> | Origano (g, q.b.) | q.b. in catalog | q.b. |
| 8 | Kødsauce | `1 dåse (ca. 140 g) Koncentreret tomatpuré` | Danish-name<br><sub>ignored: koncentreret</sub> | Concentrato di pomodoro (g) | weight hint 140 | 140 g |
| 9 | Kødsauce | `1½ dl Oksebouillon` | alias | Brodo di carne (ml) | metric 150 | 150 ml |
| 10 | Mornaysauce | `25 g Smør` | Danish-name | Burro (g) | metric 25 | 25 g |
| 11 | Mornaysauce | `3½ spsk Hvedemel` | Danish-name | Farina 00 (g) | 3.5 × 12 g | 42 g |
| 12 | Mornaysauce | `6 dl Kogende mælk` | Danish-name<br><sub>ignored: kogende</sub> | Latte (l) | metric 600 | 0.6 l |
| 13 | Mornaysauce | `½ tsk Groft salt` | Danish-name | Sale grosso (g, q.b.) | q.b. in catalog | q.b. |
| 14 | Mornaysauce | `Friskkværnet hvid peber` | alias<br><sub>ignored: friskkværnet</sub> | Pepe nero (g, q.b.) | q.b. in catalog | q.b. |
| 15 | Mornaysauce | `½ tsk Revet muskatnød` | Danish-name<br><sub>ignored: revet</sub> | Noce moscata (g, q.b.) | q.b. in catalog | q.b. |
| 16 | Mornaysauce | `150 g Pastaost` | alias | Parmigiano Reggiano (g) | metric 150 | 150 g |
| 17 |  | `15 Lasagneplader` | Danish-name | Lasagne (pz) | counted pieces | 15 pz |
| 18 |  | `2 spsk Rasp` | Danish-name | Pangrattato (g) | 2 × 12 g | 24 g |
| 19 |  | `25 g Smør` | Danish-name | Burro (g) | metric 25 | 25 g |

Rows the importer would create (merged per ingredient; base 4 = × 4/4, then rounded):

| Catalog entry | For 4 | Base 4 |
|---|---:|---:|
| Burro | 75 g | 80 g |
| Carne macinata di manzo | 500 g | 500 g |
| Cipolle | 1 pz | 1 pz |
| Sale grosso | q.b. | q.b. |
| Pepe nero | q.b. | q.b. |
| Timo | q.b. | q.b. |
| Origano | q.b. | q.b. |
| Concentrato di pomodoro | 140 g | 140 g |
| Brodo di carne | 150 ml | 150 ml |
| Farina 00 | 42 g | 50 g |
| Latte | 0.6 l | 0.6 l |
| Noce moscata | q.b. | q.b. |
| Parmigiano Reggiano | 150 g | 150 g |
| Lasagne | 15 pz | 15 pz |
| Pangrattato | 24 g | 30 g |

#### Dropped accompaniment sections (FR-37.5)

- **Bagt torsk med citronsauce** (site-dk-b) — section "Tilbehør": `3 dl Fuldkornsris, fx sorte ris - koges`
- **Boller i Karry** (site-dk-a) — section "Tilbehør": `4 dl basmati ris`, `1 æble, skåret i tern`, `1 mango, skåret i tern`, `1 håndfuld bredbladet persille, finthakket`
- **Chili con carne** (site-dk-a) — section "Til servering": `125 g nachos`, `3 dl ris`, `2 dl cremefraiche 18 %`, `150 g cheddar`, `1 håndfuld frisk koriander`, `1 rød chili, finthakket`
- **Lasagne** (site-dk-b) — section "Tilbehør": `500 g Tomatsalat`

Sections **kept** under their own heading (not an explicit accompaniment heading, so kept as part of the recipe):

- **Boller i Karry** (site-dk-a): "Kødboller", "Karrysauce"
- **Bøf stroganoff** (site-dk-b): "Bøf stroganoff", "Grov selleri-kartoffelmos", "Grønkålschips"
- **Lasagne** (site-dk-b): "Kødsauce", "Mornaysauce"

#### Discarded categories (FR-37.6)

- none in this sample (every sampled recipe carries a dinner main-course category)

#### Proposed new catalog ingredients

Not written to `assets/` in this phase. Each one carries it/en/da names, as the seed-integrity test requires.

| it (catalog name) | en | da | Reparto | Unit | q.b. | seed_key | Declared in | Used by the sample |
|---|---|---|---|---|---|---|---|---|
| Cumino | Cumin | Spidskommen | Dispensa | g | yes | `cumino` | a local Danish mapping | yes |
| Sedano rapa | Celeriac | Knoldselleri | Ortofrutta | pz | no | `sedano-rapa` | a local Danish mapping | yes |
| Cavolo riccio | Kale | Grønkål | Ortofrutta | g | no | `cavolo-riccio` | a local Danish mapping | yes |

#### `qb_fallback` (a `tsk` or other q.b. measure on an item the catalog weighs)

The Danish base inherits the 149 curated entries of `the Italian source's mapping (`tool/mappings/`, local)` (a catalog fact — "how much to buy when a recipe says q.b." — not a property of the source). New entries declared by the Danish mappings: **none needed by this sample**.

Entries this sample used (value in the catalog unit, for the recipe as written):

| Catalog entry | Fallback | Origin | Used by |
|---|---:|---|---|
| Limoni | 1 | inherited (the Italian source's mapping (`tool/mappings/`, local)) | Bagt torsk med citronsauce: `2 tsk Fintrevet citronskal (usprøjtet)` |

Densities (g per ml) declared in the Danish mappings, used for volume → weight (`require_density`: a dl of a solid never silently becomes 100 g):

| Catalog entry | g/ml | Used by |
|---|---:|---|
| Fiocchi di avena | 0.4 | Boller i Karry: `1 dl finvalset havregryn` |
| Besciamella | 1 | Bagt torsk med citronsauce: `½ liter Mælkesauce` |

#### Curated aliases each recipe needed

*Distinct* = different alias keys the recipe used; *new* = those not already needed by a recipe above it in this table — the marginal curation cost, which is what grows (or not) with batch size.

| Recipe | Source | Lines | Distinct aliases | New | Aliases used |
|---|---|---:|---:|---:|---|
| Bagt torsk med citronsauce | site-dk-b | 11 | 6 | 6 | `torskefilet` → Merluzzo; `citronskal` → Limoni; `rød chilipeber` → Peperoncino fresco; `savojkål` → Verza; `mælkesauce` → Besciamella; `citronsaft` → Limoni |
| Boller i Karry | site-dk-a | 14 | 3 | 3 | `hakket svinekød` → Carne macinata mista; `salt` → Sale fino; `peber` → Pepe nero |
| Bøf stroganoff | site-dk-b | 20 | 7 | 6 | `okseinderlår` → Carne di manzo; `bacontern` → Pancetta; `peber` → Pepe nero; `vand` → Acqua naturale; `grønkålsblade` → Cavolo riccio; `olivenolie` → Olio extravergine di oliva; `flagesalt` → Sale grosso |
| Chili con carne | site-dk-a | 14 | 6 | 3 | `chiliflager` → Peperoncino in polvere; `oksebouillon` → Brodo di carne; `kidneybønner` → Fagioli in scatola; `olivenolie` → Olio extravergine di oliva; `salt` → Sale fino; `peber` → Pepe nero |
| Frikadeller | site-dk-a | 13 | 5 | 1 | `hakket svinekød` → Carne macinata mista; `æggehvider` → Uova; `salt` → Sale fino; `peber` → Pepe nero; `olivenolie` → Olio extravergine di oliva |
| Lasagne | site-dk-b | 19 | 4 | 2 | `peber` → Pepe nero; `oksebouillon` → Brodo di carne; `hvid peber` → Pepe nero; `pastaost` → Parmigiano Reggiano |
| **All** | | | **21** | | |

Note on the Danish-name index: the only Danish name shared by two catalog entries is *pærer* (Pere / Lampadine), and the non-food rule settles it. Spelling variants still need aliases: the catalog says *Savoykål*, Site DK-B writes *savojkål*.

---

## 5. Extraction method and scale per site

| | Site DK-A | Site DK-B |
|---|---|---|
| `robots.txt` | Allows recipe pages for `*`. **Blocks `GPTBot` entirely**; we are not GPTBot and never claim to be | Allows recipe pages for `*`; the deep-path rule `Disallow: /opskrifter/*/*/*/` is for `bingbot` only |
| Sitemap | `sitemap_index.xml` → `post-sitemap.xml`, `post-sitemap2.xml`, `post-sitemap3.xml` (1,000 + 1,000 + 933 URLs). Pages, categories, tags and promos are not read | `sitemap.index.xml` → the one `RecipeSitemapUrlWriter` sitemap (3,086 URLs). Events, products, articles and pages are not read |
| JSON-LD `Recipe` | **None.** The Yoast graph has only Article/WebPage/Breadcrumb | **Present**, but written `type="application/ld&#x2B;json"` (entity-encoded "+"): a literal match misses it |
| Metadata taken from | schema.org **microdata** in the HTML (`itemprop` headline / recipeCategory / recipeYield) | JSON-LD (name, recipeCategory, recipeYield, totalTime) |
| Ingredients taken from | HTML `<ul class="ingredientlist">`: `ingredient-header` rows are sections; each line is split into quantity and name by the Danish grammar | HTML `RecipeIngredientList` data-model: groups with titles, and **amount and name already separated**. The JSON-LD list is flat: using it would have put "500 g tomatsalat" (the *tilbehør*) inside the lasagne |
| Pitfall found | The microdata `totalTime` holds the **working** time (Frikadeller: 10 min against a visible "Tid i alt" of 45 min). The visible total wins, and the dump records the discrepancy | Weight hints sit in the ingredient *name* ("Koncentreret tomatpuré (ca. 140 g)"): the crawler moves them into the quantity |

**Politeness, as run.**
- **Honest user agent**: `ForkastRecipeExport/0.1 (personal, non-commercial family meal-planning tool; …)`. It never names a browser or a known crawler (a test pins this).
- **One connection**, with a pause of **at least 5 s** between requests, **across runs too**: the last request time per site is persisted.
- **Stops** at the first 403/429/5xx, or at 3 errors in 10 requests.
- `robots.txt` is **re-read on every run**.
- 24 requests over the whole PoC: 12 `robots.txt` reads (one per run), 6 sitemaps, 6 pages.
- Pages, sitemaps and dumps are cached in `tool/.cache/`, which is **git-ignored**, so nothing is ever downloaded twice.
- Only title, category, ingredient lines, servings, total time and URL are kept: **no procedure text, no images** (tested on both sites' markup).

## 6. Site IT regression comparison (Step 1 gate)

**What ran.**
- The generator at `HEAD` (commit `6c90f05`) and the new one, on the same **2,838 synthetic Site IT dumps**:
  - 2,810 reconstructed from the shipped `assets/import_ricette*.csv`, with Site IT-style names (the catalog name or one of the aliases pointing to it) and Italian quantity formats (`500 g`, `500g`, `(da pulire) 500 g`, bare numbers, `q.b.`/`qb`);
  - 28 hand-written edge cases covering every discard reason and every parser branch (spoons, cloves, `½`, `mezzo`, `1/2 bicchiere`, parentheses, bare numbers ≥ 50, q.b. with and without fallback, unknown measure, duplicate titles, collisions with seeded dishes and ingredient keys…).
- Both ran in scratch copies of the repo, so `--apply` never touched the real `assets/`.

| Check | Old generator | New generator |
|---|---|---|
| Recipes kept | 2,826 | 2,826 |
| Discards by reason (10 reasons, 12 recipes) | identical | identical |
| `--report-only` console report | — | **identical, line for line** |
| `--apply`: `import_ricette.csv` (2,827 lines), `import_ricette_ingredienti.csv` (27,661 lines), `seed_ingredienti.csv`, `seed_translations.json` | — | **byte-identical** |
| Same dumps with an explicit `"source": "site-it"` | — | identical report |

The test suite pins it permanently:
- every shipped Site IT seed key is recomputed and compared;
- a set of Italian conversions keeps the values the old generator produced;
- the Site IT mapping must still load from `the Italian source's mapping (`tool/mappings/`, local)`, with no density rule.

**Not run: the real Site IT dumps.** They are not on this machine. Where they are, this is the check, which is report-only and writes nothing:

```bash
git show 6c90f05:the first generator script > tool/.cache/regress/generator_head.dart
dart run tool/.cache/regress/generator_head.dart --source <site-it-dumps> --report-only > old.txt
dart run the first generator script                     --source <site-it-dumps> --report-only > new.txt
diff old.txt new.txt   # expected: no output
```

## 7. Honest assessment

- **The pipeline holds.** The FR-36 import contract did not change: same CSV columns, `recipe_source` is just another value, keys are namespaced. The Danish work that is done once (units, fractions, weight hints, compound lines, alternatives, sections, two extraction formats) **is done and tested** (96 new tests).
- **Curation per recipe, measured.** New aliases per recipe, in table order: 6, 3, 6, 3, 1, 2, for 21 in total, plus 3 new ingredients and 2 densities.
  - About a quarter of those aliases are a one-time "pantry" cost that every later recipe reuses: *salt, peber, olivenolie, vand, oksebouillon*.
  - The rest is the long tail: cuts (*okseinderlår*), fish (*torskefilet*), spelling variants (*savojkål*), site products (*pastaost*).
  - Without any alias, 61–62% of lines already match through the catalog's own Danish names. That share is the dividend of L2's it/en/da catalog.
- **Projection, with the caveat that six recipes are weak evidence.** Site IT needed ~430 aliases and 98 new ingredients for 2,810 recipes across all courses, curated from a frequency-ranked report. The Danish batch follows the same workflow, since the generator ranks every unresolved name by frequency. My estimate for ~1,000 Danish dinners is **200–400 aliases, 30–80 new ingredients and 20–40 densities**. Densities are the new cost: Danish recipes measure flour, rice, oats and sugar in dl. The effort is front-loaded, and each alias serves every later recipe and both sites.
- **Judgement calls.** Six recipes raised about eight of them (the decisions above). The Site IT precedents settled most. Once decided they become *rules*, not per-recipe work.
- **Known approximations that affect list quantities** (all declared, none silent):
  - `tsk` → q.b. → fallback can over-buy: 2 tsk lemon zest takes a whole lemon, plus 0.2 for the juice, giving **2 lemons** in base 4 where 1 would do.
  - `spsk` = 12 g for every solid is rough: oats are ≈ 6 g per spoon.
  - Named side sections inflate the main dish (decision 2).
- **What the sample cannot tell.**
  - The **share of dinner recipes**: all six were picked as dinners, and the others are discarded by FR-37.6.
  - The **discard rate** of an unfiltered crawl.
  - How often lines use shapes not seen yet ("efter smag", ranges, packs).
  - Hence the recommendation: a 50-per-site random sample through this same report before the full batch.

---

## What changed in the repository (uncommitted, for review)

- **New.**
  - `tool/recipe_import.dart`: generator entry point.
  - `tool/recipe_crawl.dart`: crawler entry point.
  - `tool/recipe_import/`: `generator`, `resolver`, `quantity`, `mapping`, `catalog`, `danish`, `extract`, `sites`, `robots`, `sitemap`, `polite_fetch`, `report`, `report_md`, `rounding_preview`.
  - `a local Danish mapping`, `a local Danish mapping`, `a local Danish mapping`.
  - `test/tool/`: 6 files, 96 tests.
  - This report.
- **Modified.**
  - `the first generator script`: now a thin alias of the generator; same command.
  - `.gitignore`: `tool/.cache/`.
- **Not touched**: `assets/`, `lib/`, migrations, sync rules, `CLAUDE.md`, the requirements.
- **Green**: `flutter analyze` is clean, and the full `flutter test` suite passes (549 tests, including every existing generator, import and seed-integrity test).
- **Deferred to the full-batch phase**, per the dev prompt:
  - curated labels `site-dk-a` / `site-dk-b` in `lib/core/recipe_source.dart` (FR-37.9);
  - writing the proposed ingredients to the assets;
  - `CLAUDE.md` and the requirements;
  - browser-suite cases for the new sources.

**Reproduce**:
```bash
dart run tool/recipe_crawl.dart --site site-dk-a --sitemap
dart run tool/recipe_crawl.dart --site site-dk-a --url site-dk-a.example/frikadeller/ \
  --url site-dk-a.example/boller-i-karry/ --url site-dk-a.example/chili-con-carne/
dart run tool/recipe_crawl.dart --site site-dk-b --sitemap
dart run tool/recipe_crawl.dart --site site-dk-b --url site-dk-b.example/opskrifter/lasagne/ \
  --url site-dk-b.example/opskrifter/bof-stroganoff/ --url site-dk-b.example/opskrifter/bagt-torsk-med-citronsauce/
dart run tool/recipe_import.dart --source tool/.cache/dumps/site-dk-a --source tool/.cache/dumps/site-dk-b \
  --report-only --report-md tool/.cache/poc_generated.md
```
