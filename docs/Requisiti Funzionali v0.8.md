# App Menu Settimanale & Lista della Spesa (Forkast) — Requisiti Funzionali

*Versione 0.9.3 (consolidata) • Fonte di verità unica.*

> **Cos'è.** Consolida e sostituisce Requisiti v0.6, Addendum v0.7 (FR-24…FR-31), Revisione v0.7.1 (lista globale + aggiunte dal catalogo), Addendum tab Lista (FR-32…FR-34) e **Addendum import ricette (FR-35, FR-36)**, foldando anche decisioni prima sparse (campo Ricetta URL, ordine dei tab, rimozione dell'opzione di rigenerazione). La **0.8.2** (04/08/2026) ridefinisce **FR-20**: l'inizio settimana sposta la **finestra di calendario** mostrata dal Piano, non riordina più i 7 giorni della settimana ISO (che mostrava date fuori sequenza). La **0.8.3** (28/09/2026) folda **FR-38 — «Cosa posso fare?»** dall'Addendum v0.9 (vedi §14). La **0.9** (28–29/09/2026) folda anche **FR-37 — import da altre fonti** (Valdemarsro, Arla) dopo il via libera del PO al proof of concept (vedi §15): l'Addendum v0.9 è così foldato per intero. La **0.9.1** (09/10/2026) aggiunge **FR-39…FR-43 — il catalogo a scala** (vedi §16), dalla revisione UX col PO sull'app con i batch FR-36/37: con ~4k ricette la UI pensata per ~40 piatti non reggeva più. Rivede di conseguenza FR-24/25 (il «mai» non si mostra sulla riga), FR-35 (la sorgente si mostra nella scheda, non sulla riga) e il punto (6) di FR-38 (il giro si chiude pianificando, FR-43). La **0.9.2** (10/10/2026) aggiunge **FR-44/FR-45 — ergonomia touch** (vedi §17), dalla revisione UX touch col PO sull'app usata a una mano al supermercato: nella Lista il tap sulla riga spunta (con «Annulla» in snackbar) e la modifica è dietro una pressione lunga; lo schermo resta acceso mentre si fa la spesa. La **0.9.3** (17/10/2026) rivede **FR-13/21/31**: una voce aggiunta a mano e **spuntata conta come comprata** ed esce dalla lista, invece di restarci per sempre e sommarsi a ogni piatto futuro con lo stesso ingrediente (segnalato dal PO: 500 g di carote aggiunti a mano e comprati + 200 g di un piatto della settimana dopo davano «Carote 700 g»).
>
> **Puntatore.** ✅ Fatto: `CLAUDE.md` punta a `docs/Requisiti Funzionali v0.8.md` (aggiornato dal riferimento precedente a v0.7). I documenti precedenti — incluso `Requisiti - Addendum Import Ricette.md` — sono superati da questa versione consolidata.
>
> **Stato (verifica su codice/migrazioni fino a `00025`).** Tutti i FR risultano **implementati in prod**. Resta da confermare puntualmente solo l'**ordine dei tab** (FR-23). FR-36 è implementato **e popolato**: 2.810 ricette da GialloZafferano nel batch spedito (vedi §13), a cui FR-37 aggiunge **1.151 cene danesi** (530 Valdemarsro + 621 Arla, vedi §15) — 3.961 ricette in tutto, generate e testate (29/09/2026), da spedire. **FR-38** è implementato nel codice (28/09/2026) e ancora da deployare; non richiede migrazioni né modifiche alle sync rules, perché la selezione è stato di UI effimero. **FR-39…FR-43** sono implementati nel codice (09/10/2026), da deployare; l'unica modifica di schema è la migration **`00029`** (`dish.is_favorite`, FR-41), che va applicata **prima** del client che la scrive. **FR-44/FR-45** sono implementati nel codice (10/10/2026), da deployare: nessuna migrazione, nessuna modifica alle sync rules, una dipendenza nuova (`wakelock_plus`).

## 1. Contesto e obiettivo

Ogni settimana la coppia decide il menu delle cene della settimana successiva e prepara la lista della spesa. L'app collega automaticamente tre momenti — definizione dei piatti, pianificazione sui giorni, generazione della lista — con le quantità proporzionate ai commensali di ogni cena, e aiuta anche a *decidere* il menu.

## 2. Utenti e ambito

Uso privato e familiare, simultaneo da più dispositivi (sync tra telefoni e accesso via web; distribuzione come **PWA installabile**, senza store). Rimandati: privacy/GDPR formale, pricing e store, gestione formale di account/inviti/condivisione. Solo cene.

## 3. Concetti principali

| Concetto | Descrizione |
| --- | --- |
| **Piatto** | Ricetta riutilizzabile, quantità in **base 4**. Portata facoltativa e, facoltativi, difficoltà, tempo, link alla ricetta e **sorgente** (FR-35). Può essere un **preferito** del nucleo (FR-41). |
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
| **FR-24** | Per ogni piatto si determina l'**ultima data passata** in cui è stato pianificato ("ultima volta"); mai pianificati (o solo futuro) → **"mai"**. Richiede lo storico (FR-30). *(v0.9.1: «mai» resta il valore per ordinamento e filtro, ma non si scrive sulla riga del catalogo, FR-39.)* |
| **FR-25** | Nel catalogo si vede il **"da quanto"** in forma leggibile e locale-aware — **solo per i piatti già pianificati** (FR-39) —, con ordinamento "meno recenti" e filtro "non fatti da più di N settimane" (dove i mai pianificati contano come i più vecchi). |
| **FR-35** | Un piatto può avere una **sorgente** (`recipe_source`, es. "GialloZafferano"), oltre al link (`recipe_url`, FR-14). La sorgente è mostrata nella **scheda del piatto** (FR-40) ed è **filtrabile** nel catalogo *(v0.9.1: non più come badge sulla riga, FR-39)*; il vocabolario è **controllato ma estensibile** — una sorgente nuova non richiede migrazione né modifiche al codice. Insieme al link consente di **saltare alla ricetta originale**. |
| **FR-36** | Esiste un meccanismo di **import curato di ricette da CSV**, **source-agnostic**, che inserisce in blocco ricette (nome, portata, difficoltà, tempo, `recipe_url`, `recipe_source`, dosi di origine, ingredienti mappati al catalogo) in un household **già esistente**. Proprietà: (a) **non** è un'integrazione runtime — nessun accesso a siti esterni, legge solo CSV impacchettati; (b) **idempotente** per chiave per-ricetta (`seed_key`), sicuro su ri-esecuzione e tra dispositivi, **non** governato da `household.seeded_at`; (c) **riscala** le quantità dalle **dosi di origine** a **base 4** con l'arrotondamento centralizzato; (d) **crea gli ingredienti di catalogo mancanti**; (e) i piatti importati sono **voci normali ed editabili** (rinomina, modifica, elimina). Dati incompleti o incoerenti producono un **errore esplicito**, non un'ipotesi. |
| **FR-37** | **Import da altre fonti.** Il generatore del batch di FR-36 è **indipendente dalla sorgente**: un generatore, un **mapping per sorgente**; aggiungere un sito = un mapping e un crawler, mai cambiare il contratto dell'import. (1) Le ricette si ottengono con un **export una tantum** eseguito in locale dallo sviluppatore: URL dalle **sitemap** dichiarate in `robots.txt` (non seguendo link), rispettando `robots.txt`, **lentamente** (una connessione, pausa fissa ≥ 5 s), con uno user agent **onesto**. Si tengono solo titolo, categoria, righe ingrediente, dosi, tempo, URL — **niente procedimento né immagini**; le pagine scaricate non si committano; l'app non contatta mai i siti. (2) Gli ingredienti si riconoscono prima dai **nomi danesi del catalogo** (L2), poi da **alias curati** per sorgente; un ingrediente nuovo solo se niente in catalogo è lo stesso acquisto, sempre con nomi it/en/da. Regola di FR-36 invariata: **scartare, non indovinare**. (3) Le unità danesi si convertono nell'**unità del catalogo** in generazione, mai a runtime (§15). (4) Le sezioni di **contorno** («Tilbehør», «Til servering») si scartano: in Forkast un contorno è un piatto a sé. (5) Portata: le categorie cena / piatto principale → **Unico**; le altre si **scartano e si contano**. (6) I nomi dei piatti **non si traducono**. (7) I `seed_key` delle nuove sorgenti sono **per sorgente** (`<sorgente>-<slug>`); quelli GialloZafferano restano invariati. (8) Ogni ricetta porta `recipe_source` (con etichetta curata) e `recipe_url`. (9) Difficoltà facoltativa, vuota se il sito non la dà; tempo con le soglie esistenti; dosi → `dosi_per`. |
| **FR-38** | **«Cosa posso fare?»**: dal catalogo piatti si apre una modalità in cui si scelgono uno o più **ingredienti del catalogo** che si hanno a disposizione (stessa ricerca del catalogo: insensibile ad accenti e maiuscole, nomi localizzati) e si vedono i piatti che si possono preparare. (1) Il confronto è **binario** (ho / non ho): le **quantità si ignorano**. (2) Gli ingredienti **«quanto basta» sono esclusi** dal confronto: contano sempre come disponibili, scelti o no. (3) Si mostrano i piatti che condividono **almeno uno** degli ingredienti scelti, **ordinati per copertura** = quota degli ingredienti non-q.b. del piatto che si hanno; a pari copertura prima chi ha **meno mancanti**, poi il nome. Ogni risultato dice **quanti** ingredienti mancano e **quali**. Un piatto senza ingredienti non-q.b. non si mostra (copertura indefinita). (4) La modalità **si compone** con i filtri del catalogo (portata, sorgente, difficoltà, tempo, non fatto da): es. «piatti veloci di GialloZafferano con quello che ho». (5) La selezione è **effimera**: vive finché si usa la modalità (uscirne o cambiare tab la azzera), **non è salvata né sincronizzata** — così la funzione resta fuori dalla gestione dispensa (§12). (6) Aprire un risultato porta al normale dettaglio del piatto (la scheda, FR-40). Da un risultato si può **pianificare** il piatto spuntando in lista ciò che si ha (FR-43); aggiungere i mancanti alla lista **come voci manuali** resta **fuori ambito** (§16). |
| **FR-39** | **Righe del catalogo a scala.** La riga di un piatto mostra nome e chip **portata · difficoltà · tempo**, e il «da quanto» **solo se il piatto è stato pianificato**. Il «mai» e la sorgente non compaiono sulla riga: su migliaia di ricette importate ripetevano la stessa informazione su ogni voce. La sorgente resta nel foglio filtri e nella scheda (FR-40). |
| **FR-40** | **Scheda del piatto, in sola lettura.** Toccare un piatto (dal catalogo o da «Cosa posso fare?») apre una scheda di consultazione: nome localizzato, chip compresa la **sorgente**, «da quanto» se pianificato, ingredienti in **base 4** con unità (q.b. come pillola) sotto la riga «Le quantità sono per 4 persone», e — se c'è un link valido (`http`/`https`, P2.3) — **«Apri la ricetta originale»** in evidenza. Azioni: **«Pianifica…»** (sceglie una sera della finestra del Piano, FR-20; i commensali sono il default del nucleo, FR-8) e **«Modifica»** (apre l'editor: modificare è un'azione voluta). Il «+» del catalogo apre ancora direttamente l'editor di un piatto nuovo. |
| **FR-41** | **«Miei · Preferiti · Tutti».** Un controllo in testa al catalogo (non dentro i filtri) sceglie da quale parte del catalogo si attinge: **Miei** (default) = i piatti **creati a mano**, quelli **senza sorgente** (i piatti di famiglia seedati), quelli con sorgente **«famiglia»** e i **preferiti**; **Preferiti** = i piatti con la **stella**; **Tutti** = il ricettario intero, ricette importate comprese. La scelta è una **preferenza del dispositivo**, ricordata e **non sincronizzata**, condivisa fra catalogo e scelta piatti del Piano; si compone in AND con i filtri. La **stella** (`dish.is_favorite`) è un giudizio del nucleo su una ricetta: **si sincronizza**. Si mette dalla riga del catalogo e dalla scheda; una ricetta importata con la stella è «mia». Una ricerca o un filtro che «Miei» o «Preferiti» non soddisfano offrono **«Cerca in tutti»**. |
| **FR-43** | **Chiudere il giro di «Cosa posso fare?» pianificando.** Su un risultato (riga o scheda) **«Pianifica…»** mette il piatto su una sera e **spunta in lista** gli ingredienti **di quel piatto** che l'utente ha indicato di avere. Si spunta solo un ingrediente che **entra in lista per questo piatto**: uno che serve **anche** a un'altra cena già pianificata resta da comprare (le spunte sono per ingrediente: spuntarlo nasconderebbe anche quell'altro fabbisogno), e la conferma lo dice. La selezione si **legge** per calcolare le spunte e non si salva (FR-38, punto 5). |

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
| **FR-42** | **«Sorprendimi» con un ambito.** Prima di proporre, un piccolo foglio chiede da dove attingere: **Miei** (default), **Preferiti** o **Tutti** (stesse definizioni di FR-41); l'ultima scelta è ricordata sul dispositivo. Senza ambito, con «mai pianificato» in cima (FR-27), la proposta pescava fra le ~3.900 ricette importate mai cucinate invece di far ruotare i piatti di casa. Se l'ambito ha meno piatti dei giorni vuoti, riempie il possibile e lo segnala (FR-27). «Annulla» invariato. |
| **FR-30** | Lo **storico dei piani** passati è conservato e consultabile (piatti + commensali). Abilita FR-24. Le liste generate non si archiviano (derivabili, ADR-004). |

## 7. Lista della spesa

| ID | Requisito |
| --- | --- |
| **FR-10** | La lista è **un'unica lista globale per household** (non per settimana), generata aggregando gli ingredienti di **tutte le cene da oggi in avanti** (`data ≥ oggi`). Le cene passate sono **escluse** (escono da sole col passare dei giorni). |
| **FR-11** | Quantità riscalate da base 4 ai commensali di ogni cena, esclusi i "quanto basta". |
| **FR-12** | Ingredienti identici (stessa voce, stessa unità) da cene diverse **aggregati** in un'unica riga. |
| **FR-13** | Le **aggiunte manuali** si scelgono dal **catalogo** (suggerimenti/lookup), non testo libero di default: la voce **referenzia una voce di catalogo**, eredita reparto (si raggruppa con le generate, **mai** in una sottolista separata) e unità, e **si aggrega** con righe dello stesso ingrediente (FR-12). Creare un ingrediente nuovo è **deliberato**, con guardia anti-doppione; il testo libero solo da lì. *(v0.9.3: la voce resta finché non è comprata. Spuntata, conta come **comprata** ed esce dalla lista quando il fabbisogno del suo ingrediente cambia (FR-21) o con il reset spesa (FR-31). Una voce aggiunta **dopo** la spunta è un fabbisogno nuovo e resta.)* |
| **FR-21** | Lista a **due strati** sull'unica lista globale: le righe **generate** si **rigenerano automaticamente e in modo invisibile** al cambio di un piano futuro o all'avanzare della data (nessun avviso, nessuna opzione); lo **strato manuale** globale (override, voci manuali, spunte, esclusioni ricorrenti) **persiste**. Override **reversibile** ("ripristina"). *(Rivisto 08/08/2026: la spunta e la rimozione di un ingrediente il cui fabbisogno cresce, compare o esce dalla lista vengono azzerate, perché descrivevano un'altra spesa. v0.9.3, 17/10/2026: in quel momento le voci manuali che la spunta copriva escono come comprate, invece di tornare in lista sommate al fabbisogno nuovo.)* |
| **FR-29** | Un ricorrente può essere **escluso** dalla lista globale corrente; l'esclusione persiste tra le rigenerazioni e **si azzera con il reset spesa** (FR-31), dopodiché l'ingrediente ritorna. |
| **FR-31** | **"Reset spesa"** azzera le **spunte** della lista globale e **riattiva** i ricorrenti esclusi (nuovo ciclo); non tocca piano, righe generate e override. *(v0.9.3: le voci manuali **già spuntate** risultano comprate ed escono; quelle ancora da comprare restano.)* |
| **FR-32** | Spuntando una voce, **sparisce dalla vista** (la lista si accorcia); la spunta **non cancella** (persiste). Un reparto interamente spuntato perde anche l'intestazione. |
| **FR-33** | Un **imbuto** mostra/nasconde gli spuntati (default: nascosti); con "mostra" riappaiono barrati e de-spuntabili. È una **preferenza di vista per-dispositivo**, ricordata, **non sincronizzata**. |
| **FR-34** | **Audit log** (icona **occhio**): storico timestampato **append-only** delle aggiunte/rimozioni **utente** sulla lista globale, **sincronizzato** a livello household, con **snapshot** nome/quantità/unità e **ritenzione** (30 giorni / 200 eventi). Non registra la churn automatica né i check/uncheck. |
| **FR-44** | **Tap sulla riga = spunta.** Nella Lista, toccare una riga la spunta (o la de-spunta); la casella resta come indicatore di stato e fa lo stesso. **Modificare** (quantità, rimuovi, escludi ricorrente, ripristina) richiede una **pressione lunga**: mai per caso. Poiché gli spuntati sono nascosti di default (FR-32), ogni spunta fatta con l'imbuto su «nascondi» mostra una **snackbar «✓ nome — Annulla»** che la ritira con un tocco (sempre l'ultima spunta): senza, un tocco involontario farebbe **sparire** la riga senza segnale. Una riga **rimossa** non si spunta: il tocco apre il foglio, dove sta «Ripristina». Le righe sono alte **almeno 56 px**. Vale anche per le voci manuali di testo libero. |
| **FR-45** | **Schermo acceso mentre si fa la spesa.** Con la tab Lista a schermo e l'app in primo piano lo schermo non si spegne; il blocco si rilascia cambiando tab, andando in background e chiudendo, e si riprende tornando. Nessuna impostazione, nessuna UI; dove la piattaforma non lo supporta non succede nulla. |

## 8. Impostazioni

Commensali predefiniti (FR-8); inizio settimana (FR-20); promemoria settimanale (opzionale); vocabolario delle portate (FR-14); aspetto e lingua; stato sincronizzazione. *(Non c'è opzione di rigenerazione automatica: è il comportamento unico, FR-21. La gestione ingredienti è un tab, non è in Impostazioni.)*

## 9. Regole di calcolo

- **Riscalo**: `qty finale = qty base 4 × (commensali ÷ 4)`, tranne i "quanto basta".
- **Aggregazione**: raggruppamento per voce di catalogo su **tutte le cene future**; somma delle quantità riscalate.
- **Quanto basta**: compare una volta, senza quantità.
- **Arrotondamento**: regola unica, deterministica, isolata e testata; **interna e invisibile**. Deterministica → i ricalcoli su dispositivi diversi convergono.
- **Riscalo in ingresso (import, FR-36)**: `qty base 4 = qty origine × (4 ÷ dosi_per)`, poi lo **stesso** arrotondamento centralizzato. È l'inverso del riscalo di FR-11: le quantità si archiviano sempre in base 4 (FR-2), il riscalo sui commensali resta a livello di pianificazione.
- **Copertura («Cosa posso fare?», FR-38)**: `copertura = |ingredienti non-q.b. del piatto ∩ scelti| ÷ |ingredienti non-q.b. del piatto|`. Binaria (presenza, mai quantità), calcolata **sul dispositivo e in memoria**; nessun arrotondamento, nessun dato scritto.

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

Colazioni/pranzi; gestione dispensa ("ce l'ho già" — i ricorrenti **non** sono dispensa, e nemmeno «Cosa posso fare?»: la sua selezione è effimera, FR-38); aggiungere alla lista della spesa i mancanti di «Cosa posso fare?» **come voci manuali senza pianificare** (il giro si chiude pianificando, FR-43; motivo in §16); suggerimenti nutrizionali; pricing, store; account/inviti/condivisione formali. **Scraping/integrazione runtime con siti di ricette**: FR-36 è import di dati, non un'integrazione (nessun fetch in-app, nessuna API, nessuno scraping). **Suggerire in quale supermercato fare la spesa** (parcheggiato il 29/09/2026): nessuna catena danese espone via API i prezzi a scaffale dell'assortimento (Salling Group offre negozi e offerte antispreco, Coop i volantini delle offerte; Rema 1000 e Lidl nulla di ufficiale); i prezzi sono dati vivi che richiederebbero un processo di aggiornamento lato server, oggi assente; e l'abbinamento voce di lista → prodotto reale (marca, confezione) è più difficile di quello delle ricette. Versione realistica, se un giorno: «quali voci della lista sono in offerta questa settimana, e dove».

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

## 14. «Cosa posso fare?» (FR-38) — decisioni

**Tema.** Rovesciare il catalogo: invece di scegliere un piatto e scoprire cosa comprare, si parte da ciò che si ha e si scopre cosa si può cucinare. È **uno strumento per decidere**, non un inventario.

**Ingresso e uscita.** Un chip **«Cosa posso fare?»** nella barra del catalogo piatti apre e chiude la modalità. All'apertura si apre subito il selettore ingredienti (all'inizio non c'è niente da mostrare). Mentre la modalità è attiva la ricerca per nome lascia il posto ai **chip degli ingredienti scelti** (rimovibili) e all'azione «Aggiungi ingrediente». Uscire dalla modalità **dimentica la selezione**.

**Selettore.** È lo **stesso selettore condiviso** dell'editor piatto e della lista (FR-13), in **selezione multipla** e **senza «crea nuovo ingrediente»**: si può *avere* solo ciò che il catalogo conosce. Un ingrediente nuovo non è in nessun piatto e non potrebbe mai corrispondere.

**Gli ingredienti q.b. si possono scegliere, ma non contano** (FR-38.3). Compaiono attenuati, come la pillola q.b., con la spiegazione alla pressione lunga. Una selezione fatta **solo** di q.b. continua a chiedere un ingrediente, invece di rispondere «nessun piatto».

**Ordinamento.** È la copertura (FR-38.4), quindi nel foglio filtri la sezione «Ordina per» **non compare** mentre la modalità è attiva. L'ordinamento scelto prima resta valido quando si esce. Il nome, come criterio di parità, si confronta senza accenti e maiuscole, con la stessa chiave dell'ordinamento per nome degli ingredienti (FR-23).

**Effimera, cioè** (FR-38.6): nessuna tabella, nessuna migrazione, nessuna sync rule. La selezione vive nella memoria della schermata e **finisce al cambio tab** (deciso il 28/09/2026): passare a un'altra sezione chiude la modalità e azzera la selezione. Aprire un piatto dai risultati, o le Impostazioni, **non** è un cambio tab: al ritorno la selezione è intatta. Non sopravvive nemmeno all'uscita dalla modalità, al riavvio dell'app né a un cambio di household.

**Costo.** Tutto è calcolato sul dispositivo. L'indice «piatto → ingredienti non-q.b.» si legge con **una sola query** all'apertura della modalità, mai all'avvio. Ogni tocco sulla selezione riordina **in memoria**, mai con una query. Sul batch completo (2.810 ricette, ~27.600 righe) costruire l'indice misura ~2 ms e riordinare 1–2,5 ms (VM Dart). Il dettaglio tecnico è in `CLAUDE.md`.

## 15. Import da altre fonti (FR-37) — decisioni

**Tema.** Portare nel catalogo ricette danesi da **Valdemarsro** e **Arla**, con lo stesso import di FR-36 (stessi CSV, stessa idempotenza, stesso riscalo). È arrivato in due passi: un **proof of concept** su 6 ricette (report in `docs/PoC Report - FR-37 multi-source recipe import.md`), poi — col via libera del PO — un campione casuale di 50 ricette per sito e il batch completo.

**Cosa ha deciso il PO dopo il PoC (28/09/2026).**
- **Sezioni con un nome proprio si tengono.** Si scartano solo le intestazioni esplicite di contorno («Tilbehør», «Til servering», «Server med»…). Un purè che Arla mette sotto «Grov selleri-kartoffelmos» resta nella ricetta, perché il sito lo presenta come parte del piatto.
- **L'acqua non si compra: le righe «vand» si saltano**, anche preparate («kogende vand») o prima di una preposizione («vand til at fylde bradepanden»). Una riga saltata non è un errore e la ricetta resta. Stesso trattamento per gli attrezzi elencati fra gli ingredienti (stuzzicadenti, spago, carta forno).
- **Il cumino è una voce nuova (`Cumino`)**, non `Curry` come nel mapping GialloZafferano. Il mapping GZ **non si corregge**.
- **I bacontern sono `Pancetta a cubetti`**, voce nuova, non `Pancetta`.
- **Il cavolo riccio (grønkål) è una voce nuova**, distinta dal cavolo nero (sortkål).
- **Accettati gli alias «stesso acquisto» approssimati** che seguono i precedenti GZ: formaggio da pasta → Parmigiano, macinato di maiale → Carne macinata mista, salsa bianca → Besciamella, pepe bianco → Pepe nero, coriandolo in polvere → Coriandolo.

**Unità danesi (FR-37.4).** `spsk` = lo stesso cucchiaio di GZ (12 g), ma **15 ml** per una voce a volume; `tsk` = **q.b.** (su una voce pesata vale il `qb_fallback`, altrimenti la ricetta si scarta); `dl`/`l` → ml/l; `fed` = spicchio; `stk` = pezzi; `dåse` 400 g se non è indicato altro. Un **peso indicato** (`1 dåse (ca. 140 g)`, `à 400 g` per unità) vince su contenitori e volumi, ma non su un peso esplicito. Frazioni (`½`, `1½`) sommate, intervalli all'estremo alto. Righe composte («salt og peber») divise: **tutte** le parti devono risolversi, e una quantità vera condivisa da più ingredienti non si divide a occhio (si scarta).

**Da volume a peso solo con una densità dichiarata.** Le ricette danesi misurano a dl anche farina, riso, fiocchi d'avena, zucchero. «1 dl = 100 g» per i fiocchi d'avena è il 250% del vero: lo stesso tipo di errore muto dei «250 pz di peperoni». Le densità (1 dl farina = 60 g, riso 85 g, fiocchi 40 g…) sono approssimazioni **dichiarate** nel mapping; senza densità la ricetta si scarta. Il percorso GialloZafferano mantiene la sua approssimazione storica 1 g ≈ 1 ml.

**I dump GialloZafferano non ci sono più.** Il batch GZ non si può quindi rigenerare. Il generatore riscrive solo le sorgenti dell'esecuzione e **copia le righe già spedite delle altre, byte per byte**: aggiungere le ricette danesi non tocca le 2.810 ricette GZ.

**Batch (29/09/2026)**: **1.151 ricette** — 530 da Valdemarsro, 621 da Arla — con 14.674 righe ingrediente; il batch spedito passa a **3.961 ricette** e **42.293 righe**, il catalogo da 333 a **414 voci** (+81, tutte con nomi it/en/da). Il crawl ha letto tutte le 2.932 URL della sitemap di Valdemarsro (1.764 ricette, 1.166 articoli del blog, 2 pagine rotte) e tutte le 3.086 di Arla (0 errori), ~3.000 richieste in tutto, una ogni 5 s.

| | Valdemarsro | Arla |
|---|---:|---:|
| Ricette lette | 1.764 | 3.086 |
| Fuori ambito (non cena, FR-37.6) | 1.082 | 1.858 |
| Senza dosi in persone (`people: 0`) | 46 | 134 |
| Un ingrediente non riconosciuto | 104 | 462 |
| Quantità non convertibile / altro | 2 | 11 |
| **Tenute** | **530** (78% delle cene) | **621** (51% delle cene) |
| Righe ingrediente riconosciute | 99% | 95% |

Le ricette scartate per un ingrediente sono in gran parte **sotto-ricette** («karrysauce», «tomatsuppe», «rødvinssauce»: una salsa da preparare a parte, che non si compra) o ingredienti che compaiono una volta sola. Scartarle è la regola: la lista della spesa sarebbe incompleta.

**Due difetti trovati dal controllo di plausibilità, e corretti prima di spedire**: una resa come «1 tærte» o «12 stk» veniva letta come «per 1 persona», e **«1 portion» è su entrambi i siti l'etichetta di default per «tutta la ricetta»** (1,5 kg di maiale «per 1 porzione»). Riscalate a 4 persone, le quantità venivano moltiplicate per 4 (una torta salata con 20 uova, 6 kg di maiale). Ora valgono come dosi solo persone e porzioni vere; le altre ricette si scartano (180).

**Curatela**: 352 alias, 81 ingredienti nuovi, 48 densità, 16 `qb_fallback` nuovi (gli altri ereditati da GialloZafferano), in `tool/mappings/da_base.json` e `arla.json`. Primo avvio misurato su un dispositivo nuovo (29/09/2026): **circa 30 s di import**, un minuto e mezzo con l'upload; uno già popolato importa solo le ricette nuove.

**Legale (promemoria).** Valdemarsro blocca esplicitamente `GPTBot` nel proprio `robots.txt`. Il nostro uso è diverso (nessun addestramento, un indice personale con link alla fonte) e il crawler si dichiara onestamente, senza mai spacciarsi per un crawler noto. *Se un giorno l'app si pubblica*: rivedere i termini di ciascuna fonte e il diritto *sui generis* sui database (UE) prima di spedire qualunque batch.

## 16. Catalogo a scala (FR-39…FR-43) — decisioni

**Tema.** Il catalogo è passato da ~40 piatti di famiglia a **3.961 ricette** (FR-36/37), ma quasi tutta la sua UI era pensata per 40: la scelta piatti del Piano era una lista alfabetica di ~4k caselle, toccare una ricetta apriva un **form modificabile**, ogni riga ripeteva «mai» e la sorgente, e «Sorprendimi» pescava fra ~3.900 ricette mai cucinate. Origine: revisione UX col PO del 09/10/2026. Cinque modifiche, una sola di schema (`dish.is_favorite`, migration `00029`). **Le decisioni qui sotto sono state confermate dal PO il 10/10/2026**, comprese quelle che si scostano dal brief (definizione di «Miei», controllo a tre voci, spunta solo di ciò che il piatto porta in lista, stella sincronizzata).

**Cosa vuol dire «Miei» (FR-41).** La definizione di partenza era «nessuna sorgente oppure `famiglia`». È stata allargata ai piatti **creati a mano** (`seed_key` nullo): chi copia a mano una ricetta e ne annota la provenienza («GialloZafferano») ha comunque creato un piatto suo, e con la definizione stretta sarebbe sparito dalla vista di default. Resta fuori esattamente il ricettario importato, che porta sia una `seed_key` sia la sorgente di un sito. La stella rende «mia» qualunque ricetta.

**Un controllo a tre voci, non un interruttore più un chip.** Il brief prevedeva «Miei · Tutti» più un chip «Preferiti» accanto. Ma i preferiti stanno sempre dentro «Miei», quindi due delle quattro combinazioni del chip coincidevano. Un solo controllo **Miei · Preferiti · Tutti** dice la stessa cosa senza stati doppi, ed è lo stesso insieme di scelte che usa «Sorprendimi» (FR-42).

**La stella si sincronizza, la vista no.** La stella è un giudizio del nucleo su una ricetta (dato, sincronizzato, ultima scrittura vince per campo); la vista scelta è una preferenza del dispositivo, come l'imbuto della lista (FR-33).

**Pianificare dalla scheda (FR-40).** Il foglio «Pianifica per…» mostra la finestra del Piano che contiene oggi (stesso inizio settimana, FR-20), con i piatti già presenti per sera e le sere passate non selezionabili, e si sposta in avanti di settimana in settimana. Pianificare lo stesso piatto due volte sulla stessa sera non scrive nulla e lo dice.

**Il giro di «Cosa posso fare?» si chiude pianificando (FR-43), non con voci manuali.** Un ingrediente aggiunto a mano dal catalogo **si somma** alla riga generata (FR-12): aggiungere i mancanti come voci manuali e poi pianificare il piatto avrebbe contato due volte le stesse quantità. Pianificare per **oggi** copre già il caso «improvviso stasera» (l'orizzonte della lista è `data ≥ oggi`). Due regole:
- **L'ordine è la feature.** Pianificare fa comparire o crescere un fabbisogno, cioè esattamente ciò che fa azzerare le spunte alla rigenerazione (FR-21, rivisto l'08/08/2026). Le spunte si scrivono quindi **dopo** una rigenerazione esplicita, in un'unica operazione: scritte prima, la rigenerazione automatica della tab Lista le cancellerebbe.
- **Si spunta solo ciò che entra in lista per questo piatto.** Se l'ingrediente serve anche a un'altra cena già pianificata, spuntarlo nasconderebbe anche quel fabbisogno (le spunte sono per ingrediente, non per cena): resta da comprare, con la quantità sommata, e la conferma lo dice. Si sbaglia verso la visibilità.

**Scelta piatti del Piano (M4).** Stesso controllo «Miei · Preferiti · Tutti» (stessa preferenza del catalogo), stesso foglio filtri, stessa riga (chip e «da quanto»). «Cosa posso fare?» resta solo nel catalogo.

**Rinomina di una ricetta seedata.** Il brief temeva che una modifica accidentale del nome di una ricetta seedata la «scollegasse» per sempre dalla traduzione. Non succede: i nomi dei piatti **non si traducono** (§10) e la modifica di un piatto non tocca `name_modified`. Con l'editor dietro «Modifica», poi, una modifica accidentale è comunque improbabile. Nessun avviso aggiunto.

## 17. Ergonomia touch (FR-44/FR-45) — decisioni

**Tema.** L'app si usa a una mano, al supermercato, su un telefono. La revisione touch col PO (10/10/2026, su `main` dopo FR-39…43) ha trovato tre vuoti verificati nel codice: il gesto **più frequente** della Lista (spuntare) aveva il bersaglio **più piccolo** (la casella), mentre quello raro (modificare) possedeva tutta la riga; lo schermo si spegneva a metà spesa (nessun wake lock); nessun feedback aptico. Più due ritocchi di raggiungibilità. Niente schema, niente migrazioni, niente sync rules; una dipendenza nuova (`wakelock_plus`).

**Gerarchia dei gesti (FR-44).** Tap = spunta, pressione lunga = modifica. La snackbar di annullo **non è rifinitura**: con l'imbuto di default (spuntati nascosti, FR-32) una riga spuntata **sparisce**, e un tocco involontario fra gli scaffali va ritirato con un tocco. Mostra sempre **l'ultima** spunta — i tocchi arrivano a raffica, e una coda mostrerebbe l'annullo della prima voce mentre si è alla quinta. Con «mostra spuntati» la riga resta visibile, barrata e de-spuntabile: niente snackbar. Le voci manuali di testo libero seguono lo stesso gesto; non hanno un foglio di modifica, la ✕ resta.

**Schermo acceso (FR-45) solo sulla Lista in primo piano.** La regola è pura: tab corrente **e** app in primo piano (`resumed` o `inactive` — `inactive` è il centro di controllo o una finestra senza fuoco: la lista è ancora visibile). Il «sono a schermo» non può venire dalla tab: l'`IndexedStack` la tiene viva e non le dice nulla, quindi arriva dalla shell con `isCurrentTab`, lo stesso canale di «Cosa posso fare?» (FR-38). Il sistema può revocare il blocco in background: la transizione di ripresa lo riprende. Sul web è la Screen Wake Lock API (iOS Safari ≥ 16.4, quindi anche la PWA installata); dove manca è un no-op silenzioso.

**Aptica: due voci, e il visivo porta iOS.** Click leggero su spunta, stepper commensali, chip dei filtri, «Sorprendimi», swipe di settimana; impatto medio sulle conferme distruttive (elimina piatto, reset spesa). La vibrazione web **non esiste su iOS Safari/PWA** ed esiste su Android Chrome: è un vantaggio economico su Android, e la risposta visiva (l'onda della riga) è quella che deve reggere su iOS. Nessun colore nuovo.

**Raggiungibilità.** Nell'editor piatto «Salva» sta anche in una **barra fissa in basso** (SafeArea, sopra la tastiera), perché dopo aver scorso una lunga lista di ingredienti il pollice è in basso; l'azione nell'app bar resta. Nel Piano uno **swipe orizzontale sul corpo** della griglia sposta la finestra di una settimana, esattamente come le frecce (nessun percorso dati nuovo): sul corpo e non dal bordo, perché gli swipe dal bordo sono la navigazione indietro di iOS (e di Safari, nella PWA).

**Input numerico.** I campi quantità (righe dell'editor, override in Lista, aggiunta manuale, quantità di default dei ricorrenti) hanno tastiera decimale e **selezionano tutto al fuoco**: «600» si sovrascrive, non si cancella a ritroso. Il parsing resta quello di prima, locale-aware. **Niente densità compatta** né bersagli ridotti, da nessuna parte: i default sono quelli giusti per il mobile (le due occorrenze precedenti — i segmenti Miei/Preferiti/Tutti e «Pianifica…» sulla riga — sono state tolte).

---

*Requisiti Funzionali v0.9.3 (consolidata) — sostituisce v0.6, Addendum v0.7, Revisione v0.7.1, Addendum tab Lista, Addendum import ricette e Addendum v0.9 (FR-37, FR-38); aggiunge FR-39…FR-43 (catalogo a scala, §16) e FR-44/FR-45 (ergonomia touch, §17); rivede FR-13/21/31 (voci manuali comprate, 17/10/2026). Il nome del file resta `v0.8` perché è il riferimento usato da `CLAUDE.md`.*
