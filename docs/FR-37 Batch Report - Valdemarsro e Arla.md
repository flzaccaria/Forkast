# Forkast — FR-37 · Batch di ricette danesi (Valdemarsro + Arla)

*29/09/2026 · Seguito del proof of concept (`docs/PoC Report - FR-37 multi-source recipe import.md`) dopo il via libera del PO. **Stato: batch generato in `assets/`, test verdi, niente committato.***

---

## In sintesi

| | Valdemarsro | Arla | Totale |
|---|---:|---:|---:|
| URL nella sitemap (tutte lette) | 2.932 | 3.086 | 6.018 |
| Pagine di ricetta | 1.764 | 3.086 | 4.850 |
| Articoli del blog (non ricette) | 1.166 | — | 1.166 |
| Pagine rotte | 2 | 0 | 2 |
| Fuori ambito (non cena, FR-37.6) | 1.082 | 1.858 | 2.940 |
| Senza dosi in persone (`people: 0`) | 46 | 134 | 180 |
| Un ingrediente non riconosciuto | 104 | 462 | 566 |
| Quantità non convertibile / altro | 2 | 11 | 13 |
| **Ricette tenute** | **530** | **621** | **1.151** |
| …sul totale delle cene | 78% | 51% | 60% |
| Righe ingrediente riconosciute | 99% | 95% | — |
| Righe ingrediente importate | 7.367 | 7.307 | 14.674 |

- **Batch spedito**: da 2.810 a **3.961 ricette** (le 2.810 GialloZafferano restano identiche byte per byte), **42.293 righe ingrediente**.
- **Catalogo**: da 333 a **414 voci** (+81), tutte con nomi it/en/da.
- **Crawl**: circa 3.000 richieste, **una ogni 5 s**, `robots.txt` riletto a ogni avvio, user agent onesto, niente procedimenti né immagini. Durata circa 5 ore.
- **Test**: `flutter test` **584/584 verdi**, incluso l'import reale del batch completo in un database; `flutter analyze` pulito.
- **Costo di primo avvio**: circa 48 ms per ricetta, quindi **~190 s** su un dispositivo nuovo (prima ~134 s). Un dispositivo già popolato importa solo le 1.151 nuove, **~55 s, una volta sola**. In entrambi i casi la coda di upload drena dopo. Sono **tetti massimi**: il 29/09 l'import è stato corretto per scrivere le righe tabella per tabella (circa 60 richieste al worker SQLite invece di ~12.000), e i tempi vanno rimisurati (BT-302).

## Le tue decisioni, come applicate

- **Campione più grande prima del batch**: fatto, 50 ricette casuali per sito. Il pipeline ha retto: circa metà di ogni sito non è cena; metà della sitemap di Valdemarsro sono articoli del blog, riconosciuti.
- **Sezioni con un nome proprio**: tenute. Si scartano solo i contorni dichiarati («Tilbehør», «Til servering»).
- **Acqua**: le righe «vand» si saltano. Stesso trattamento per gli attrezzi elencati come ingredienti: stuzzicadenti, spago, carta forno, spiedini, carbonella.
- **Cumino**: voce nuova `Cumino`; il mapping GialloZafferano non è stato toccato.
- **Cavolo riccio**: voce nuova `Cavolo riccio`.
- **Bacontern**: voce nuova `Pancetta a cubetti`.
- **Alias approssimati**: applicati come deciso; l'elenco completo è più sotto.
- **Dump GialloZafferano mancanti**: non servono. Il generatore **copia le righe GZ già spedite così come sono**. Il confronto su 2.838 dump GZ sintetici resta byte-identico; quello sui dump reali non si può più fare.

## Cosa è cambiato dopo il PoC

Dieci giri di curatela, ognuno guidato dalla classifica per frequenza degli ingredienti non riconosciuti.

**Grammatica** (una volta sola, vale per tutti i siti danesi):
- plurali regolari (`citron` → `Citroner`);
- parti di parole composte (`basilikum|blade`, `fuldkorns|pasta`);
- misure scritte nel nome (`2` · «små hakkede **fed** hvidløg»);
- aggettivi in testa tolti uno alla volta, così «dampede grønne bønner» trova *Grønne bønner* e non *bønner*;
- coppie col trattino («skind- og benfri»);
- alternative in cui il nome sta nell'ultima («friske eller optøede ærter»);
- «saften fra ½ citron», «ca. 300 g», «1 lille dåse»;
- intestazioni di sezione scritte come riga («Til servering»).

**Tre difetti trovati e corretti prima di spedire**:
1. **Rese che non sono persone.** «1 tærte», «12 stk», un numero nudo di Arla (pezzi), e soprattutto **«1 portion»**: su entrambi i siti è l'etichetta di default per «tutta la ricetta», ed è su 535 ricette. Riscalate a 4 persone quadruplicavano ogni quantità: una torta salata con 20 uova, 6 kg di maiale. Ora contano come dosi solo persone e porzioni vere; le altre ricette si scartano (180).
2. **`--apply` avrebbe tolto le 2.810 ricette GZ** dal CSV spedito: riscriveva il file con le sole sorgenti dell'esecuzione. Ora copia le righe delle altre sorgenti così come sono, e un test lo verifica.
3. **Il crawler si fermava al primo HTTP 500.** Una sola pagina rotta di Valdemarsro («duftpinde-hjemmelavet») ha fermato il crawl. Ora un 500 isolato salta la pagina; 403/429/503 fermano ancora subito, e anche 3 errori su 10 richieste.

## Controlli di qualità

- **Plausibilità**: ho cercato ogni quantità base 4 oltre soglia (più di 12 pezzi, più di 1,5 kg/l). Dopo le correzioni ne restano 20, tutte verificate e corrette. Esempi: 15 fogli di lasagne, 16 fogli di carta di riso per gli involtini, 2 kg di cozze per quattro (500 g a testa), 4 barattoli di pomodoro per una zuppa, 2¼ l di brodo per una pasta cotta nel brodo.
- **Lettura riga per riga** di ricette tenute a caso: conversioni, pesi indicati, densità, acqua saltata e riscalo corretti.
- **Letto alla lettera, non indovinato**: su Valdemarsro «4 brød» (probabilmente 4 fette) diventa 4 pani.

## Alias approssimati (dichiarati, nei mapping)

Oltre a quelli già decisi dopo il PoC, seguono i precedenti GialloZafferano dove esistono:
- **Pesce e carne**:
  - «hvid fisk», «fiskefileter», kuller, lyssej → Merluzzo;
  - skinkeschnitzler → Carne di maiale;
  - flæskesteg, grisekam, ribbensteg → Arrosto di maiale;
  - hakket kalvekød → Carne macinata mista;
  - røget skinke → Speck.
- **Latticini**:
  - mornaysauce e ostesauce → Besciamella (come mælkesauce);
  - revet ost → Mozzarella a strisce, revet hård ost → Parmigiano;
  - skyr → Yogurt greco.
- **Dispensa**:
  - grødris → Riso arborio;
  - bearnaiseessens → Aceto;
  - filodej → Pasta sfoglia (precedente GZ «Pasta fillo»);
  - naanbrød → Pane pita, fladbrød → Piadina.
- **Funghi**: kantareller, bøgehatte, østershatte → Funghi champignon (precedente GZ «finferli»/«pleurotus»).
- **Densità dichiarate**: 48 (1 dl farina = 60 g, riso 85 g, fiocchi d'avena 40 g, formaggio grattugiato 40 g…). Per spinaci e rucola «in dl/litri» vale 0,05 g/ml, perché le foglie sfuse non pesano quasi nulla.

## Curatela, in numeri

352 alias · **81 ingredienti nuovi** · 48 densità · 16 `qb_fallback` nuovi (149 ereditati da GZ) · 207 parole di preparazione · 24 voci saltate (acqua, attrezzi). Tutto in `tool/mappings/da_base.json` (base comune) e `arla.json` (lessico Arla).

Gli 81 ingredienti nuovi, con quante ricette tenute li usano:

| it (catalog name) | en | da | Reparto | Unit | q.b. | seed_key | Kept recipes using it |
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

## Decisioni per te

1. **Commit e push.** Spingere su `main` fa partire il deploy. Al primo avvio ogni dispositivo importa le ricette nuove (~55 s una volta sui telefoni di famiglia) e carica circa 16.000 righe in coda. Vuoi che faccia il commit (e il push) ora?
2. **Categorie tematiche di Valdemarsro.** 76 ricette stanno solo in «Børnenes livretter» (18), «Festmad» (18), «Asiatisk» (16), «Bålmad» (14) e «Fisk & Skaldyr» (10), e molte sono probabilmente cene. Oggi si scartano (FR-37.6). Mapparle a *Unico* ne aggiungerebbe una parte. Le mappo?
3. **Dopo il deploy**: eseguire i casi BT-297…302 nella browser suite (filtro sorgente, nomi non tradotti, lasagne Arla, niente acqua in lista, ricette GZ intatte, tempo di primo avvio).

## Coda residua (ingredienti non riconosciuti più frequenti)

Per il prossimo giro, se servirà. In testa ci sono sotto-ricette («karrysauce», «tomatsuppe», «rødvinssauce»), che vanno scartate e non mappate.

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
