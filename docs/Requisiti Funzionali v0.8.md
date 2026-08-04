# App Menu Settimanale & Lista della Spesa (Forkast) — Requisiti Funzionali

*Versione 0.8.2 (consolidata) • Fonte di verità unica.*

> **Cos'è.** Consolida e sostituisce Requisiti v0.6, Addendum v0.7 (FR-24…FR-31), Revisione v0.7.1 (lista globale + aggiunte dal catalogo), Addendum tab Lista (FR-32…FR-34) e **Addendum import ricette (FR-35, FR-36)**, foldando anche decisioni prima sparse (campo Ricetta URL, ordine dei tab, rimozione dell'opzione di rigenerazione). La **0.8.2** (04/08/2026) ridefinisce **FR-20**: l'inizio settimana sposta la **finestra di calendario** mostrata dal Piano, non riordina più i 7 giorni della settimana ISO (che mostrava date fuori sequenza).
>
> **Puntatore.** ✅ Fatto: `CLAUDE.md` punta a `docs/Requisiti Funzionali v0.8.md` (aggiornato dal riferimento precedente a v0.7). I documenti precedenti — incluso `Requisiti - Addendum Import Ricette.md` — sono superati da questa versione consolidata.
>
> **Stato (verifica su codice/migrazioni fino a `00025`).** Tutti i FR risultano **implementati in prod**. Resta da confermare puntualmente solo l'**ordine dei tab** (FR-23). FR-36 è implementato **e popolato**: 2.810 ricette da GialloZafferano nel batch spedito (vedi §13).

## 1. Contesto e obiettivo

Ogni settimana la coppia decide il menu delle cene della settimana successiva e prepara la lista della spesa. L'app collega automaticamente tre momenti — definizione dei piatti, pianificazione sui giorni, generazione della lista — con le quantità proporzionate ai commensali di ogni cena, e aiuta anche a *decidere* il menu.

## 2. Utenti e ambito

Uso privato e familiare, simultaneo da più dispositivi (sync tra telefoni e accesso via web; distribuzione come **PWA installabile**, senza store). Rimandati: privacy/GDPR formale, pricing e store, gestione formale di account/inviti/condivisione. Solo cene.

## 3. Concetti principali

| Concetto | Descrizione |
| --- | --- |
| **Piatto** | Ricetta riutilizzabile, quantità in **base 4**. Portata facoltativa e, facoltativi, difficoltà, tempo, link alla ricetta e **sorgente** (FR-35). |
| **Ingrediente** | Voce del catalogo condiviso. Una sola **unità** (enum) e un **reparto** facoltativo. Può essere "quanto basta" e/o "sempre in lista". |
| **Portata** | Etichetta di classificazione del piatto: una sola, facoltativa, vocabolario curato. |
| **Piano settimanale** | Piatti assegnati ai giorni (solo cene), con i **commensali** della serata. Lo storico dei piani è conservato. |
| **Lista della spesa** | Elenco **unico e globale** per household, derivato e aggregato dalle cene **future**, su due strati (generato + manuale), raggruppato per reparto. |

## 4. Gestione dei piatti

| ID | Requisito |
| --- | --- |
| **FR-1** | Creare, modificare ed eliminare piatti in un catalogo riutilizzabile. |
| **FR-2** | Quantità degli ingredienti in **base 4 persone**. |
| **FR-3** | Un piatto contiene più ingredienti, dal catalogo condiviso. |
| **FR-14** | A un piatto si assegnano: una **portata** (singola, facoltativa, vocabolario curato); una **difficoltà** (*facile·medio·difficile*) e un **tempo** (*veloce·medio·lento*), facoltativi, scale ordinate; un **link alla ricetta** (`recipe_url`) facoltativo, tappabile. Gli attributi liberi della v0.5 sono rimossi (archiviati). |
| **FR-15** | Catalogo ricercabile per nome, filtrabile per portata/difficoltà/tempo; ordinabile anche per "meno recenti" (FR-25). |
| **FR-24** | Per ogni piatto si determina l'**ultima data passata** in cui è stato pianificato ("ultima volta"); mai pianificati (o solo futuro) → **"mai"**. Richiede lo storico (FR-30). |
| **FR-25** | Nel catalogo si vede il **"da quanto"** in forma leggibile e locale-aware, con ordinamento "meno recenti" e filtro "non fatti da più di N settimane". |
| **FR-35** | Un piatto può avere una **sorgente** (`recipe_source`, es. "GialloZafferano"), oltre al link (`recipe_url`, FR-14). La sorgente è mostrata nel catalogo (badge) e **filtrabile**; il vocabolario è **controllato ma estensibile** — una sorgente nuova non richiede migrazione né modifiche al codice. Insieme al link consente di **saltare alla ricetta originale**. |
| **FR-36** | Esiste un meccanismo di **import curato di ricette da CSV**, **source-agnostic**, che inserisce in blocco ricette (nome, portata, difficoltà, tempo, `recipe_url`, `recipe_source`, dosi di origine, ingredienti mappati al catalogo) in un household **già esistente**. Proprietà: (a) **non** è un'integrazione runtime — nessun accesso a siti esterni, legge solo CSV impacchettati; (b) **idempotente** per chiave per-ricetta (`seed_key`), sicuro su ri-esecuzione e tra dispositivi, **non** governato da `household.seeded_at`; (c) **riscala** le quantità dalle **dosi di origine** a **base 4** con l'arrotondamento centralizzato; (d) **crea gli ingredienti di catalogo mancanti**; (e) i piatti importati sono **voci normali ed editabili** (rinomina, modifica, elimina). Dati incompleti o incoerenti producono un **errore esplicito**, non un'ipotesi. |

## 5. Catalogo degli ingredienti

| ID | Requisito |
| --- | --- |
| **FR-4** | Catalogo condiviso: stesso ingrediente in piatti diversi = medesima voce. |
| **FR-5** | Una sola **unità** per ingrediente, da **enum chiuso nel codice**. Unità diverse = voci diverse. Nessuna conversione. |
| **FR-6** | Un ingrediente può essere **"quanto basta"**: in lista senza quantità, non riscalato. |
| **FR-16** | Unità non modificabile dopo il primo uso in un piatto. |
| **FR-17** | Ingrediente in uso non eliminabile finché usato; la UI mostra dove. |
| **FR-18** | Voci doppione unibili solo a parità di unità. |
| **FR-22** | Ogni ingrediente ha un **reparto** facoltativo (elenco fisso). Lista raggruppata/ordinata per reparto (percorso corsie); i `null` in coda ("Senza reparto"); dentro il reparto, ordine per nome. |
| **FR-23** | La **gestione ingredienti** è una sezione di navigazione, **prima voce a sinistra** (ordine barra: **Ingredienti · Piatti · Piano · Lista**; l'apertura atterra su **Piano**). Raggruppamento per reparto; **ricerca** (diacritics/case-insensitive), **filtri** (reparto, unità, q.b., utilizzo, ricorrenti), **ordinamenti** (nome locale-aware, reparto, utilizzo), **toggle** vista raggruppata ↔ piatta. Valgono FR-16/17/18. |
| **FR-28** | Un ingrediente può essere **"sempre in lista"** (ricorrente), con **quantità predefinita facoltativa**. Compare in ogni lista generata, **aggregandosi** (FR-12) con eventuali quantità dai piatti; un ricorrente q.b. è un promemoria senza quantità. Flag e filtro nel tab Ingredienti. |

## 6. Pianificazione settimanale

| ID | Requisito |
| --- | --- |
| **FR-7** | Si assegnano uno o più piatti a ciascun giorno (solo cene). Il piano **mostra i nomi** dei piatti per giorno, non un conteggio. |
| **FR-8** | I **commensali** hanno un default globale configurabile, proposto a ogni cena e sovrascrivibile per la serata. |
| **FR-9** | Lo stesso piatto su giorni diversi con commensali diversi. |
| **FR-19** | Copia di piatti e commensali della settimana precedente; su settimana non vuota, **sostituisci** o **aggiungi**. La lista non si copia (si rigenera). |
| **FR-20** | **Inizio settimana configurabile** (convenzione `DateTime.weekday`, 1=lunedì…7=domenica). Il Piano mostra la **finestra di calendario** di 7 date consecutive che parte dal giorno scelto (es. inizio domenica: dom 2 → sab 8), con **date sempre crescenti**. L'unità dati resta la **settimana ISO** (lun→dom): con inizio ≠ lunedì la finestra ne attraversa due, e ogni giorno mantiene le proprie coordinate ISO. L'intestazione mostra l'intervallo della finestra e il numero della settimana ISO del suo lunedì. Le azioni del Piano (FR-19, FR-26/27) operano sulla **finestra mostrata**: la "settimana precedente" di FR-19 è la finestra spostata indietro di 7 giorni, i "giorni vuoti" di FR-26 sono i 7 giorni visibili. Lo storico (FR-30) resta per settimane ISO. *(v0.8.2: sostituisce il riordino della vista dei 7 giorni ISO, che metteva la domenica di chiusura in testa e le date fuori sequenza.)* |
| **FR-26** | **"Sorprendimi"** propone piatti per i **giorni di cena vuoti** della settimana corrente, senza sovrascrivere i decisi; risultato editabile (rigenera/annulla). |
| **FR-27** | La proposta rispetta i **filtri** difficoltà/tempo, evita ripetizioni, **preferisce i "meno recenti"** (FR-24), usa i commensali predefiniti; se non bastano, riempie il possibile e lo segnala. |
| **FR-30** | Lo **storico dei piani** passati è conservato e consultabile (piatti + commensali). Abilita FR-24. Le liste generate non si archiviano (derivabili, ADR-004). |

## 7. Lista della spesa

| ID | Requisito |
| --- | --- |
| **FR-10** | La lista è **un'unica lista globale per household** (non per settimana), generata aggregando gli ingredienti di **tutte le cene da oggi in avanti** (`data ≥ oggi`). Le cene passate sono **escluse** (escono da sole col passare dei giorni). |
| **FR-11** | Quantità riscalate da base 4 ai commensali di ogni cena, esclusi i "quanto basta". |
| **FR-12** | Ingredienti identici (stessa voce, stessa unità) da cene diverse **aggregati** in un'unica riga. |
| **FR-13** | Le **aggiunte manuali** si scelgono dal **catalogo** (suggerimenti/lookup), non testo libero di default: la voce **referenzia una voce di catalogo**, eredita reparto (si raggruppa con le generate, **mai** in una sottolista separata) e unità, e **si aggrega** con righe dello stesso ingrediente (FR-12). Creare un ingrediente nuovo è **deliberato**, con guardia anti-doppione; il testo libero solo da lì. |
| **FR-21** | Lista a **due strati** sull'unica lista globale: le righe **generate** si **rigenerano automaticamente e in modo invisibile** al cambio di un piano futuro o all'avanzare della data (nessun avviso, nessuna opzione); lo **strato manuale** globale (override, voci manuali, spunte, esclusioni ricorrenti) **persiste**. Override **reversibile** ("ripristina"). |
| **FR-29** | Un ricorrente può essere **escluso** dalla lista globale corrente; l'esclusione persiste tra le rigenerazioni e **si azzera con il reset spesa** (FR-31), dopodiché l'ingrediente ritorna. |
| **FR-31** | **"Reset spesa"** azzera le **spunte** della lista globale e **riattiva** i ricorrenti esclusi (nuovo ciclo); non tocca piano, righe generate, override o voci manuali. |
| **FR-32** | Spuntando una voce, **sparisce dalla vista** (la lista si accorcia); la spunta **non cancella** (persiste). Un reparto interamente spuntato perde anche l'intestazione. |
| **FR-33** | Un **imbuto** mostra/nasconde gli spuntati (default: nascosti); con "mostra" riappaiono barrati e de-spuntabili. È una **preferenza di vista per-dispositivo**, ricordata, **non sincronizzata**. |
| **FR-34** | **Audit log** (icona **occhio**): storico timestampato **append-only** delle aggiunte/rimozioni **utente** sulla lista globale, **sincronizzato** a livello household, con **snapshot** nome/quantità/unità e **ritenzione** (30 giorni / 200 eventi). Non registra la churn automatica né i check/uncheck. |

## 8. Impostazioni

Commensali predefiniti (FR-8); inizio settimana (FR-20); promemoria settimanale (opzionale); vocabolario delle portate (FR-14); aspetto e lingua; stato sincronizzazione. *(Non c'è opzione di rigenerazione automatica: è il comportamento unico, FR-21. La gestione ingredienti è un tab, non è in Impostazioni.)*

## 9. Regole di calcolo

- **Riscalo**: `qty finale = qty base 4 × (commensali ÷ 4)`, tranne i "quanto basta".
- **Aggregazione**: raggruppamento per voce di catalogo su **tutte le cene future**; somma delle quantità riscalate.
- **Quanto basta**: compare una volta, senza quantità.
- **Arrotondamento**: regola unica, deterministica, isolata e testata; **interna e invisibile**. Deterministica → i ricalcoli su dispositivi diversi convergono.
- **Riscalo in ingresso (import, FR-36)**: `qty base 4 = qty origine × (4 ÷ dosi_per)`, poi lo **stesso** arrotondamento centralizzato. È l'inverso del riscalo di FR-11: le quantità si archiviano sempre in base 4 (FR-2), il riscalo sui commensali resta a livello di pianificazione.

## 10. Localizzazione

App in **italiano, inglese, danese**, sempre **metrico**. UI via ARB (`lib/l10n/app_it.arb`, `app_en.arb`, `app_da.arb`, gen-l10n); etichette enum localizzate; numeri e date/ore **locale-aware**. La **lingua è preferenza per-dispositivo**, non sincronizzata. I **contenuti seedati** portano una `seed_key` e si traducono a display-time; alla **modifica del nome** una voce seedata si "scollega" (non si traduce più). Aggregazione e riferimenti si basano sull'**id/UUID**, mai sul nome.

**Cosa si traduce, e cosa no (deciso).** Si traducono gli **ingredienti**: sono voci della lista della spesa, e al supermercato serve la parola locale — copertura **completa, 333/333**, verificata da `seed_integrity_test`. **Non** si traducono i **nomi dei piatti**, né seedati né importati: il catalogo è cucina italiana, "Pasta alla Norma" si chiama così in ogni lingua e una resa inglese o danese sarebbe un peggioramento. Non è una lacuna da colmare. ⚠️ Conseguenza tecnica: `seed_key` è un namespace **condiviso** fra ingredienti e piatti, quindi una ricetta che collide con un ingrediente verrebbe rinominata in en/da — impedito da un test e dal generatore (vedi `CLAUDE.md`).

## 11. Punti aperti

- Rimozione di una **portata** in uso: proteggerla o "scollega dai piatti".
- Crescita del **vocabolario portate**: curato vs aggiunte libere.
- Reintroduzione di una dimensione di **etichettatura libera** (es. dietetica), oggi rimossa.
- Set iniziale ed estensibilità di **unità** e **reparti**.
- Sicurezza: restano aperti la migrazione **JWT JWKS** e il **CAPTCHA** sul sign-in anonimo (il resto — RLS, hardening pairing, header, suite pgTAP — è chiuso).

*Risolto: confine dell'orizzonte lista (FR-10) = `data ≥ oggi`, implementato (`isPlanDayInHorizon`).*
*Risolto: traduzioni it/en/da — **ingredienti sì** (copertura completa), **nomi dei piatti no**, per scelta (§10).*
*Risolto: trigger dell'import ricette (FR-36) = **CSV come asset + import idempotente all'avvio**, non un'azione manuale (vedi §13).*

## 12. Fuori ambito (per ora)

Colazioni/pranzi; gestione dispensa ("ce l'ho già" — i ricorrenti **non** sono dispensa); suggerimenti nutrizionali; pricing, store; account/inviti/condivisione formali. **Scraping/integrazione runtime con siti di ricette**: FR-36 è import di dati, non un'integrazione (nessun fetch in-app, nessuna API, nessuno scraping).

## 13. Import ricette da CSV (FR-35/36) — decisioni

**Tema.** Popolare il catalogo con ricette curate da fonti esterne (GialloZafferano e, in futuro, altri siti) **come dati**, mantenendo il **link** alla ricetta originale. Le ricette diventano piatti normali: da lì si pianifica, si fa la spesa e si salta al sito.

**Trigger (deciso).** **CSV impacchettati come asset + import idempotente all'avvio**, non un'azione manuale: aggiungere un batch = spedire nuove righe, importate senza duplicati al primo avvio successivo. Gira in coda ai seed run-once (`seedCatalogIfNeeded` → `seedDishesIfNeeded` → import), perché le ricette risolvono gli ingredienti **per nome** sul catalogo locale.

**Due percorsi distinti.** I seed originali sono **run-once per household** (guardia `household.seeded_at`); questo import è **ripetibile e idempotente per riga** (chiave `seed_key`) e non è governato da `seeded_at`.

**Idempotenza.** Chiave per-ricetta = `(household_id, seed_key)`, con **id deterministico** (UUID v5 su namespace fisso) derivato dalla stessa coppia: una ri-esecuzione ricalcola lo stesso id e trova la riga già presente; due dispositivi che importano lo stesso batch offline inseriscono lo **stesso** id, quindi il secondo upload collide sulla chiave primaria e la sync-down lascia **una** riga. Vale per piatti, ingredienti nuovi, tag portata e righe `dish_ingredient`.

**Ricetta già presente → si salta, non si sovrascrive.** FR-36(e) vuole piatti importati **editabili**: rinfrescare i campi ad ogni avvio annullerebbe silenziosamente le modifiche dell'utente. Correggere una ricetta già spedita significa spedirla con un **nuovo `seed_key`**.

**Formato CSV (asset).**
- `assets/import_ricette.csv`: `seed_key, nome, portata, difficolta, tempo, recipe_url, recipe_source, dosi_per`
- `assets/import_ricette_ingredienti.csv`: `ricetta_seed_key, ingrediente, quantita_origine` (quantità nelle dosi di origine; **vuota = q.b.**)
- Gli **ingredienti nuovi** si aggiungono estendendo `assets/seed_ingredienti.csv` (formato esistente, con `seed_key`): l'import li crea in catalogo prendendo reparto/unità/qb da lì.

**Fallire invece di indovinare.** Unità fuori enum, reparto assente, `dosi_per ≤ 0`, difficoltà/tempo fuori enum, `recipe_url` non http(s), ingrediente non risolvibile, quantità su una voce q.b., `seed_key` duplicato o non-slug → **errore esplicito** con l'elenco completo dei problemi, e **nessuna scrittura** (la validazione precede la transazione).

**Preparazione dati — fatta.** Era il grosso del lavoro, ed era **dati, non codice**. Siccome GZ blocca l'accesso automatico, la sorgente l'ha fornita l'utente (dump JSON di 8.255 ricette). La conversione è uno **script ripetibile** in repo, `tool/gz_import.dart`, con i dati curati in `tool/gz_mapping.json`; la validazione è automatica (`seed_integrity_test` fa girare il validatore dell'import sui CSV committati, con catalogo locale **vuoto** — ogni ingrediente citato dev'essere risolvibile dal solo seed).

**Batch spedito**: **2.810 ricette** (senza tetto), ~27.600 righe ingrediente, catalogo cresciuto di **98 voci** (da 235 a 333), tutte con traduzione it/en/da. Un tetto (`--max-per-portata 300`, 1.537 ricette) è stato provato e poi **rimosso**: era stato introdotto attribuendo al volume una lentezza che veniva invece da quattro difetti reali dell'app (household letto prima del sync-down, stream ricreati dentro `build()` in tre schermate). Corretti quelli, il batch completo passa la smoke suite 16/16. Resta a carico del volume solo il **primo avvio**: ~134 s di import più la coda di upload che drena dopo. Scarti: 2.330 ricette con un ingrediente non mappabile, 1.596 senza dosi (`people: 0`, non riscalabili), 1.435 fuori ambito (Lievitati, Salse, Bevande, Conserve, senza categoria), 77 con quantità non convertibile, 7 in collisione di `seed_key` (3 con un piatto del seed run-once, 4 con un ingrediente — vedi la nota sul namespace condiviso in `CLAUDE.md`).

**I nomi dei PIATTI restano in italiano** anche con UI in inglese o danese — scelta di prodotto, vedi §10.

**Il costo, misurato**: il primo avvio inserisce ~30.000 righe (2.810 piatti + ~27.600 `dish_ingredient`), che passano poi dalla coda di upload PowerSync e in sync-down su ogni dispositivo abbinato; gli asset crescono di ~1,7 MB. L'import misura **~134 s** su web, e finché la coda drena il worker SQLite resta occupato (un piatto appena creato compare in catalogo in ~15 s invece che subito). È tutto costo di **primo avvio**: non tocca l'uso quotidiano. Per spedire un batch più piccolo: `dart run tool/gz_import.dart --max-per-portata N --apply`.

**Mapping al prep.** Categoria della fonte → **portata**; difficoltà della fonte (Facile/Media/Elaborata) → enum `facile·medio·difficile`; tempo in minuti → `veloce·medio·lento` (soglie da definire nel prep, non nel codice).

**Legale (promemoria, non bloccante per uso privato).** Salvare **nome + ingredienti + link** e rimandare alla fonte è uso personale pulito (non si ripubblicano procedimento né foto). *Se un giorno si pubblica*: verificare i **ToS** delle fonti e il **diritto sui generis sui database** (UE) sull'estrazione sistematica.

---

*Requisiti Funzionali v0.8.1 (consolidata) — sostituisce v0.6, Addendum v0.7, Revisione v0.7.1, Addendum tab Lista e Addendum import ricette.*
