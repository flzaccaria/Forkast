# Forkast — FR-37 · Danish recipe batch (Site DK-A + Site DK-B)

*29/09/2026 · Follow-up to the proof of concept (`docs/archive/PoC Report - FR-37 multi-source recipe import.md`) after the go-ahead from the product owner (PO). **Status: batch generated in `assets/`, tests green, nothing committed.***

---

## In short

| | Site DK-A | Site DK-B | Total |
|---|---:|---:|---:|
| URLs in the sitemap (all read) | 2,932 | 3,086 | 6,018 |
| Recipe pages | 1,764 | 3,086 | 4,850 |
| Blog posts (not recipes) | 1,166 | — | 1,166 |
| Broken pages | 2 | 0 | 2 |
| Out of scope (not dinner, FR-37.6) | 1,082 | 1,858 | 2,940 |
| No servings in persons (`people: 0`) | 46 | 134 | 180 |
| One unrecognized ingredient | 104 | 462 | 566 |
| Quantity not convertible / other | 2 | 11 | 13 |
| **Recipes kept** | **530** | **621** | **1,151** |
| …of all dinners | 78% | 51% | 60% |
| Ingredient rows recognized | 99% | 95% | — |
| Ingredient rows imported | 7,367 | 7,307 | 14,674 |

- **Batch shipped**: from 2,810 to **3,961 recipes** (the 2,810 Site IT ones stay identical byte for byte), **42,293 ingredient rows**.
- **Catalog**: from 333 to **414 items** (+81), all with it/en/da names.
- **Crawl**: about 3,000 requests, **one every 5 s**, `robots.txt` re-read at every start, honest user agent, no procedures or images. It took about 5 hours.
- **Tests**: `flutter test` **584/584 green**, including the real import of the full batch into a database; `flutter analyze` clean.
- **First-launch cost**: **about 30 s of import and a minute and a half in all**, upload included, on a new device (29.6 s for 3,961 recipes, 29/09, profile build, locally). Before the fix of 29/09 it was about 5 minutes: 93% of the time went into a query of the Ingredienti (Ingredients) catalog, not into the import (see CLAUDE.md). An already-populated device imports only the 1,151 new ones.

## Your decisions, as applied

- **Larger sample before the batch**: done, 50 random recipes per site. The pipeline held up: about half of each site is not dinner; half of Site DK-A's sitemap is blog posts, recognized as such.
- **Sections with their own name**: kept. Only the declared accompaniments are discarded («Tilbehør», «Til servering»).
- **Water**: «vand» lines are skipped. Same treatment for tools listed as ingredients: toothpicks, string, baking paper, skewers, charcoal.
- **Cumin**: new item `Cumino`; the Site IT mapping was not touched.
- **Kale**: new item `Cavolo riccio`.
- **Bacontern**: new item `Pancetta a cubetti`.
- **Approximate aliases**: applied as decided; the full list is further below.
- **Missing Site IT dumps**: not needed. The generator **copies the already-shipped Site IT rows as they are**. The comparison on 2,838 synthetic Site IT dumps stays byte-identical; the one on the real dumps can no longer be done.

## What changed after the PoC

Ten curation rounds, each one guided by the frequency ranking of the unrecognized ingredients.

**Grammar** (once only, it applies to every Danish site):
- regular plurals (`citron` → `Citroner`);
- parts of compound words (`basilikum|blade`, `fuldkorns|pasta`);
- measures written in the name (`2` · «små hakkede **fed** hvidløg»);
- leading adjectives removed one at a time, so «dampede grønne bønner» finds *Grønne bønner* and not *bønner*;
- hyphenated pairs («skind- og benfri»);
- alternatives where the name is in the last one («friske eller optøede ærter»);
- «saften fra ½ citron», «ca. 300 g», «1 lille dåse»;
- section headings written as a line («Til servering»).

**Three defects found and fixed before shipping**:
1. **Yields that are not people.** «1 tærte», «12 stk», a bare number from Site DK-B (pieces), and above all **«1 portion»**: on both sites it is the default label for «the whole recipe», and it is on 535 recipes. Rescaled to 4 people they quadrupled every quantity: a savory tart with 20 eggs, 6 kg of pork. Now only real persons and portions count as servings; the other recipes are discarded (180).
2. **`--apply` would have removed the 2,810 Site IT recipes** from the shipped CSV: it rewrote the file with only the sources of the run. Now it copies the rows of the other sources as they are, and a test checks it.
3. **The crawler stopped at the first HTTP 500.** A single broken Site DK-A page («duftpinde-hjemmelavet») stopped the crawl. Now an isolated 500 skips the page; 403/429/503 still stop immediately, and so do 3 errors in 10 requests.

## Quality checks

- **Plausibility**: I looked for every base-4 quantity above a threshold (more than 12 pieces, more than 1.5 kg/l). After the fixes 20 remain, all checked and correct. Examples: 15 lasagne sheets, 16 sheets of rice paper for the rolls, 2 kg of mussels for four (500 g each), 4 jars of tomatoes for a soup, 2¼ l of stock for a pasta cooked in the stock.
- **Line-by-line reading** of random kept recipes: conversions, stated weights, densities, skipped water and rescaling are correct.
- **Read literally, not guessed**: on Site DK-A «4 brød» (probably 4 slices) becomes 4 loaves.

## Approximate aliases (declared, in the mappings)

Besides those already decided after the PoC, they follow the Site IT precedents where these exist:
- **Fish and meat**:
  - «hvid fisk», «fiskefileter», kuller, lyssej → Merluzzo;
  - skinkeschnitzler → Carne di maiale;
  - flæskesteg, grisekam, ribbensteg → Arrosto di maiale;
  - hakket kalvekød → Carne macinata mista;
  - røget skinke → Speck.
- **Dairy**:
  - mornaysauce and ostesauce → Besciamella (like mælkesauce);
  - revet ost → Mozzarella a strisce, revet hård ost → Parmigiano;
  - skyr → Yogurt greco.
- **Pantry**:
  - grødris → Riso arborio;
  - bearnaiseessens → Aceto;
  - filodej → Pasta sfoglia (Site IT precedent «Pasta fillo»);
  - naanbrød → Pane pita, fladbrød → Piadina.
- **Mushrooms**: kantareller, bøgehatte, østershatte → Funghi champignon (Site IT precedent «finferli»/«pleurotus»).
- **Declared densities**: 48 (1 dl flour = 60 g, rice 85 g, oat flakes 40 g, grated cheese 40 g…). For spinach and rocket «in dl/litres» it is 0.05 g/ml, because loose leaves weigh almost nothing.

## Curation, in numbers

352 aliases · **81 new ingredients** · 48 densities · 16 new `qb_fallback` (149 inherited from Site IT) · 207 preparation words · 24 skipped items (water, tools). All in `a local Danish mapping` (common base) and `a local Danish mapping` (Site DK-B vocabulary).

The 81 new ingredients, with how many kept recipes use them:

| it (catalog name) | en | da | Department | Unit | q.b. | seed_key | Kept recipes using it |
| --- | --- | --- | --- | --- | --- | --- | ---: |
| Cumino | Cumin | Spidskommen | Dispensa | g | yes | `cumino` | 150 |
| Sedano rapa | Celeriac | Knoldselleri | Ortofrutta | pz | no | `sedano-rapa` | 19 |
| Pancetta a cubetti | Diced bacon | Bacontern | Salumi e formaggi | g | no | `pancetta-a-cubetti` | 13 |
| Cavolo riccio | Kale | Grønkål | Ortofrutta | g | no | `cavolo-riccio` | 21 |
| Petto d'anatra | Duck breast | Andebryst | Macelleria | g | no | `petto-d-anatra` | 10 |
| Cosce d'anatra | Duck legs | Andelår | Macelleria | pz | no | `cosce-d-anatra` | 5 |
| Anatra intera | Whole duck | Hel and | Macelleria | pz | no | `anatra-intera` | 4 |
| Carne macinata di pollo | Minced chicken | Hakket kyllingekød | Macelleria | g | no | `carne-macinata-di-pollo` | 26 |
| Cavolo a punta | Pointed cabbage | Spidskål | Ortofrutta | pz | no | `cavolo-a-punta` | 82 |
| Cavolo rosso | Red cabbage | Rødkål | Ortofrutta | pz | no | `cavolo-rosso` | 16 |
| Topinambur | Jerusalem artichokes | Jordskokker | Ortofrutta | g | no | `topinambur` | 12 |
| Erbe aromatiche miste | Mixed fresh herbs | Krydderurter | Ortofrutta | pz | yes | `erbe-aromatiche-miste` | 29 |
| Quark | Quark | Kvark | Latticini e uova | g | no | `quark` | 21 |
| Fiocchi di latte | Cottage cheese | Hytteost | Latticini e uova | g | no | `fiocchi-di-latte` | 64 |
| Colorante per salse | Gravy browning | Kulør | Dispensa | ml | yes | `colorante-per-salse` | 13 |
| Garam masala | Garam masala | Garam masala | Dispensa | g | yes | `garam-masala` | 20 |
| Pane di segale | Rye bread | Rugbrød | Pane e forno | g | no | `pane-di-segale` | 14 |
| Olio di sesamo | Sesame oil | Sesamolie | Dispensa | ml | yes | `olio-di-sesamo` | 66 |
| Salsa di pesce | Fish sauce | Fiskesauce | Dispensa | ml | yes | `salsa-di-pesce` | 47 |
| Noodles | Noodles | Nudler | Dispensa | g | no | `noodles` | 40 |
| Arachidi | Peanuts | Peanuts | Dispensa | g | no | `arachidi` | 22 |
| Tahina | Tahini | Tahin | Dispensa | g | no | `tahina` | 8 |
| Succo di mela | Apple juice | Æblejuice | Bevande | l | no | `succo-di-mela` | 5 |
| Cheddar | Cheddar | Cheddar | Salumi e formaggi | g | no | `cheddar` | 44 |
| Salsa chili dolce | Sweet chilli sauce | Sød chilisauce | Dispensa | ml | yes | `salsa-chili-dolce` | 25 |
| Salsa sriracha | Sriracha | Sriracha | Dispensa | ml | yes | `salsa-sriracha` | 21 |
| Salsa hoisin | Hoisin sauce | Hoisinsauce | Dispensa | ml | yes | `salsa-hoisin` | 12 |
| Salsa teriyaki | Teriyaki sauce | Teriyakisauce | Dispensa | ml | yes | `salsa-teriyaki` | 15 |
| Pasta di curry rosso | Red curry paste | Rød karrypasta | Dispensa | g | yes | `pasta-di-curry-rosso` | 18 |
| Cardamomo | Cardamom | Kardemomme | Dispensa | g | yes | `cardamomo` | 24 |
| Semi di finocchio | Fennel seeds | Fennikelfrø | Dispensa | g | yes | `semi-di-finocchio` | 13 |
| Edamame | Edamame | Edamame | Surgelati | g | no | `edamame` | 35 |
| Germogli di soia | Bean sprouts | Bønnespirer | Ortofrutta | g | no | `germogli-di-soia` | 8 |
| Cetriolini sottaceto | Pickled gherkins | Syltede agurker | Dispensa | g | no | `cetriolini-sottaceto` | 22 |
| Pane pita | Pita bread | Pitabrød | Pane e forno | pz | no | `pane-pita` | 7 |
| Halloumi | Halloumi | Halloumi | Salumi e formaggi | g | no | `halloumi` | 16 |
| Havarti | Havarti | Havarti | Salumi e formaggi | g | no | `havarti` | 8 |
| Chorizo | Chorizo | Chorizo | Salumi e formaggi | g | no | `chorizo` | 20 |
| Dragoncello | Tarragon | Estragon | Ortofrutta | pz | yes | `dragoncello` | 15 |
| Bulgur | Bulgur | Bulgur | Dispensa | g | no | `bulgur` | 7 |
| Pastinaca | Parsnips | Pastinakker | Ortofrutta | g | no | `pastinaca` | 5 |
| Sciroppo d'acero | Maple syrup | Ahornsirup | Dispensa | ml | no | `sciroppo-d-acero` | 3 |
| Radice di prezzemolo | Parsley root | Persillerødder | Ortofrutta | g | no | `radice-di-prezzemolo` | 8 |
| Carta di riso | Rice paper | Rispapir | Dispensa | pz | no | `carta-di-riso` | 4 |
| Citronella | Lemongrass | Citrongræs | Ortofrutta | pz | yes | `citronella` | 9 |
| Pak choi | Pak choi | Pak choi | Ortofrutta | pz | no | `pak-choi` | 9 |
| Quinoa | Quinoa | Quinoa | Dispensa | g | no | `quinoa` | 12 |
| Pannocchie | Corn on the cob | Majskolber | Ortofrutta | pz | no | `pannocchie` | 8 |
| Burro di arachidi | Peanut butter | Peanutbutter | Dispensa | g | no | `burro-di-arachidi` | 10 |
| Semi di girasole | Sunflower seeds | Solsikkekerner | Dispensa | g | no | `semi-di-girasole` | 4 |
| Mirtilli rossi | Cranberries | Tranebær | Dispensa | g | no | `mirtilli-rossi` | 13 |
| Prugne secche | Prunes | Svesker | Dispensa | g | no | `prugne-secche` | 4 |
| Salsa di ostriche | Oyster sauce | Østerssauce | Dispensa | ml | yes | `salsa-di-ostriche` | 5 |
| Aglio in polvere | Garlic powder | Hvidløgspulver | Dispensa | g | yes | `aglio-in-polvere` | 10 |
| Pasta di curry verde | Green curry paste | Grøn karrypasta | Dispensa | g | yes | `pasta-di-curry-verde` | 4 |
| Olio al peperoncino | Chilli oil | Chiliolie | Dispensa | ml | yes | `olio-al-peperoncino` | 2 |
| Sambal oelek | Sambal oelek | Sambal oelek | Dispensa | g | yes | `sambal-oelek` | 11 |
| Cinque spezie | Five spice | Five spice | Dispensa | g | yes | `cinque-spezie` | 5 |
| Crescione | Watercress | Brøndkarse | Ortofrutta | g | yes | `crescione` | 9 |
| Latticello | Buttermilk | Kærnemælk | Latticini e uova | l | no | `latticello` | 5 |
| Germogli di piselli | Pea shoots | Ærteskud | Ortofrutta | g | yes | `germogli-di-piselli` | 6 |
| Rygeost | Danish smoked curd cheese | Rygeost | Latticini e uova | g | no | `rygeost` | 5 |
| Farina di segale | Rye flour | Rugmel | Dispensa | g | no | `farina-di-segale` | 2 |
| Salsa barbecue | Barbecue sauce | Barbecuesauce | Dispensa | ml | yes | `salsa-barbecue` | 4 |
| Taccole | Sugar snap peas | Sukkerærter | Ortofrutta | g | no | `taccole` | 17 |
| Tortilla chips | Tortilla chips | Tortillachips | Dispensa | g | no | `tortilla-chips` | 7 |
| Pimento | Allspice | Allehånde | Dispensa | g | yes | `pimento` | 4 |
| Miso | Miso | Miso | Dispensa | g | no | `miso` | 5 |
| Rafano | Horseradish | Peberrod | Ortofrutta | g | no | `rafano` | 6 |
| Tortellini | Tortellini | Tortellini | Dispensa | g | no | `tortellini` | 5 |
| Würstel | Frankfurters | Wienerpølser | Salumi e formaggi | pz | no | `wurstel` | 8 |
| Alga nori | Nori sheets | Noritang | Dispensa | pz | no | `alga-nori` | 1 |
| Semi di senape | Mustard seeds | Sennepsfrø | Dispensa | g | yes | `semi-di-senape` | 4 |
| Cipolla in polvere | Onion powder | Løgpulver | Dispensa | g | yes | `cipolla-in-polvere` | 5 |
| Erbe di Provenza | Herbes de Provence | Herbes de Provence | Dispensa | g | yes | `erbe-di-provenza` | 3 |
| Salsa messicana | Tomato salsa | Tomatsalsa | Dispensa | g | no | `salsa-messicana` | 5 |
| Wasabi | Wasabi | Wasabi | Dispensa | g | yes | `wasabi` | 2 |
| Succo di ananas | Pineapple juice | Ananasjuice | Bevande | l | no | `succo-di-ananas` | 4 |
| Anice stellato | Star anise | Stjerneanis | Dispensa | pz | yes | `anice-stellato` | 2 |
| Datteri | Dates | Dadler | Dispensa | g | no | `datteri` | 1 |
| Cavoletti di Bruxelles | Brussels sprouts | Rosenkål | Ortofrutta | g | no | `cavoletti-di-bruxelles` | 3 |

## Decisions for you

1. **Commit and push.** ✅ Done on 29/09 (`da25f22`). At first launch every device already in use imports the new recipes, once only, and queues about 16,000 rows for upload.
2. **Site DK-A's thematic categories.** 76 recipes are only in «Børnenes livretter» (18), «Festmad» (18), «Asiatisk» (16), «Bålmad» (14) and «Fisk & Skaldyr» (10), and many are probably dinners. Today they are discarded (FR-37.6). Mapping them to *Unico* would add some of them. Shall I map them?
3. **After the deploy**: run cases BT-297…302 in the browser suite (source filter, untranslated names, Site DK-B lasagne, no water in the list, Site IT recipes intact, first-launch time).

## Residual queue (most frequent unrecognized ingredients)

For the next round, if one is needed. At the top are sub-recipes («karrysauce», «tomatsuppe», «rødvinssauce»), which should be discarded, not mapped.

| Name (cleaned) | Lines | Recipes | Alone | Example as published |
|---|---:|---:|---:|---|
| karrysauce | 13 | 13 | 8 | `Karrysauce` |
| tomatsuppe | 9 | 9 | 6 | `Tomatsuppe` |
| rødvinssauce | 7 | 7 | 5 | `Rødvinssauce` |
| hvidløgssmør | 9 | 6 | 4 | `Hvidløgssmør` |
| syltede rødløg | 6 | 6 | 2 | `Syltede rødløg` |
| ravigottesauce | 5 | 5 | 2 | `Ravigottesauce` |
| thaisuppe | 5 | 5 | 2 | `Thaisuppe` |
| hampefrø | 4 | 4 | 3 | `hampefrø` |
| blandede grøntsager | 4 | 4 | 2 | `Blandede grøntsager, fx kartofler, porrer, gulerod, løg, tomat, pastinak, kål osv.` |
| perleløg | 4 | 4 | 2 | `perleløg` |
| karrysuppe | 4 | 4 | 4 | `Karrysuppe` |
| wokstrimler | 3 | 3 | 2 | `Skinke- eller wokstrimler` |
| vodka | 3 | 3 | 3 | `Vodka` |
| kokosolie | 3 | 3 | 2 | `kokosolie` |
| fiskeben | 3 | 3 | 2 | `fiskeben, og gerne skaller fra de skaldyr du bruger til suppen` |
| perlerug | 3 | 3 | 1 | `Perlerug - polerede rugkerner` |
| smørspray | 3 | 3 | 3 | `Smørspray` |
| frosne | 3 | 3 | 1 | `Frosne, optøede edamamebønner` |
| ost | 3 | 3 | 2 | `ost, groftrevet, fx Gruyère eller cheddar` |
| hyldeblomstsaft | 3 | 3 | 2 | `hyldeblomstsaft` |
| top af fennikler | 3 | 3 | 1 | `Top af fennikler` |
| dildfrø | 3 | 3 | 0 | `Dildfrø` |
| frossen wok-blanding | 3 | 3 | 1 | `Frossen wok-blanding` |
| grisehjerter | 3 | 3 | 3 | `Grisehjerter` |
| lage fra sød syltet ingefær | 3 | 3 | 0 | `Lage fra sød syltet ingefær` |
| tacokrydderi | 3 | 3 | 3 | `Tacokrydderi` |
| stenbiderrogn | 3 | 3 | 3 | `stenbiderrogn, eller ørredrogn` |
| kaffirblade | 3 | 3 | 1 | `kaffirblade` |
| skovsyre | 3 | 3 | 1 | `Skovsyre` |
| tamarind paste | 3 | 3 | 3 | `tamarind paste` |
