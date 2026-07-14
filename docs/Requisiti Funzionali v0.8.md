# App Menu Settimanale & Lista della Spesa (Forkast) — Requisiti Funzionali

*Versione 0.8 (consolidata) • Fonte di verità unica.*

> **Cos'è.** Consolida e sostituisce Requisiti v0.6, Addendum v0.7 (FR-24…FR-31), Revisione v0.7.1 (lista globale + aggiunte dal catalogo) e Addendum tab Lista (FR-32…FR-34), foldando anche decisioni prima sparse (campo Ricetta URL, ordine dei tab, rimozione dell'opzione di rigenerazione). Non introduce requisiti nuovi.
>
> **Puntatore.** ✅ Fatto: `CLAUDE.md` punta a `docs/Requisiti Funzionali v0.8.md` (aggiornato dal riferimento precedente a v0.7). I documenti precedenti sono superati da questa versione consolidata.
>
> **Stato (verifica su codice/migrazioni fino a `00022`).** Tutti i FR risultano **implementati in prod**. Restano da confermare puntualmente solo l'**ordine dei tab** (FR-23) e la completezza dei **contenuti di traduzione en/da** (il meccanismo c'è).

## 1. Contesto e obiettivo

Ogni settimana la coppia decide il menu delle cene della settimana successiva e prepara la lista della spesa. L'app collega automaticamente tre momenti — definizione dei piatti, pianificazione sui giorni, generazione della lista — con le quantità proporzionate ai commensali di ogni cena, e aiuta anche a *decidere* il menu.

## 2. Utenti e ambito

Uso privato e familiare, simultaneo da più dispositivi (sync tra telefoni e accesso via web; distribuzione come **PWA installabile**, senza store). Rimandati: privacy/GDPR formale, pricing e store, gestione formale di account/inviti/condivisione. Solo cene.

## 3. Concetti principali

| Concetto | Descrizione |
| --- | --- |
| **Piatto** | Ricetta riutilizzabile, quantità in **base 4**. Portata facoltativa e, facoltativi, difficoltà, tempo e link alla ricetta. |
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
| **FR-20** | Inizio settimana (lunedì/domenica) configurabile. |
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

## 10. Localizzazione

App in **italiano, inglese, danese**, sempre **metrico**. UI via ARB (`lib/l10n/app_it.arb`, `app_en.arb`, `app_da.arb`, gen-l10n); etichette enum localizzate; numeri e date/ore **locale-aware**. La **lingua è preferenza per-dispositivo**, non sincronizzata. I **contenuti seedati** portano una `seed_key` e si traducono a display-time; alla **modifica del nome** una voce seedata si "scollega" (non si traduce più). Aggregazione e riferimenti si basano sull'**id/UUID**, mai sul nome. *(Da completare: verifica della copertura effettiva delle stringhe en/da.)*

## 11. Punti aperti

- Rimozione di una **portata** in uso: proteggerla o "scollega dai piatti".
- Crescita del **vocabolario portate**: curato vs aggiunte libere.
- Reintroduzione di una dimensione di **etichettatura libera** (es. dietetica), oggi rimossa.
- Set iniziale ed estensibilità di **unità** e **reparti**.
- Completamento delle traduzioni **en/da** (meccanismo presente, contenuti da verificare/completare).
- Sicurezza: restano aperti la migrazione **JWT JWKS** e il **CAPTCHA** sul sign-in anonimo (il resto — RLS, hardening pairing, header, suite pgTAP — è chiuso).

*Risolto: confine dell'orizzonte lista (FR-10) = `data ≥ oggi`, implementato (`isPlanDayInHorizon`).*

## 12. Fuori ambito (per ora)

Colazioni/pranzi; gestione dispensa ("ce l'ho già" — i ricorrenti **non** sono dispensa); suggerimenti nutrizionali; pricing, store; account/inviti/condivisione formali.

---

*Requisiti Funzionali v0.8 (consolidata) — sostituisce v0.6, Addendum v0.7, Revisione v0.7.1 e Addendum tab Lista.*
