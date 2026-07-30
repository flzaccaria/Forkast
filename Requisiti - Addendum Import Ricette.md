# Forkast — Requisiti Funzionali · Addendum: import ricette da CSV (multi-sorgente)

*Nuovi requisiti FR-35, FR-36. Da foldare nei requisiti consolidati.*

> **Tema.** Popolare il catalogo con ricette curate da fonti esterne (GialloZafferano e, in futuro, altri siti) **una tantum**, come dati, mantenendo il **link** alla ricetta originale. **Non** è un'integrazione: nessun fetch a runtime, nessuna API, nessuno scraping in-app. Le ricette diventano piatti normali, con la loro provenienza, e da lì si fa la spesa e si salta al sito.

---

## Requisiti

| ID | Requisito |
| --- | --- |
| **FR-35** | Un piatto può avere una **sorgente** (`recipe_source`, es. "GialloZafferano"), oltre al link (`recipe_url`, FR-14). La sorgente è mostrata nel catalogo e **filtrabile** (es. "mostra solo ricette da GZ"); il campo è **estensibile** a più siti senza migrazione. Insieme al link, consente di **saltare alla ricetta originale** dall'app. |
| **FR-36** | Esiste un meccanismo di **import curato di ricette da CSV**, **source-agnostic**, che inserisce in blocco ricette (nome, portata, difficoltà, tempo, `recipe_url`, `recipe_source`, dosi di origine, ingredienti mappati al catalogo) in un household **già esistente**. Proprietà: (a) **non** è un'integrazione runtime — nessun accesso a siti esterni; (b) **idempotente** per chiave per-ricetta (`seed_key`), sicuro su ri-esecuzione e tra dispositivi, **non** governato da `household.seeded_at`; (c) **riscala** le quantità dalle **dosi di origine** a **base 4**; (d) **crea gli ingredienti di catalogo mancanti** se una ricetta ne usa di non presenti; (e) i piatti importati sono **voci normali ed editabili** (rinomina, modifica, elimina), come qualsiasi altro piatto. |

## Note per il dev (data model)

- `dish.recipe_source` (TEXT nullable): identificatore breve della sorgente (es. `giallozafferano`), con label di visualizzazione. Vocabolario **controllato ma estensibile** (nuove sorgenti senza migrazione). Filtro nel catalogo piatti.
- **Idempotenza dell'import**: chiave per-ricetta = `seed_key`; upsert per `(household_id, seed_key)`; usa un **id deterministico** derivato da `(household_id, seed_key)` oppure un controllo di esistenza, così ri-esecuzioni e import concorrenti da due dispositivi **convergono a una sola riga** (nessun duplicato). Vale sia per i **piatti** sia per gli **ingredienti** nuovi.
- **Slegato da `seeded_at`**: il seed originale run-once resta com'è; questo import è un percorso **separato e ripetibile**, idempotente per riga. (Es. bundle dei CSV come asset + import idempotente all'avvio: aggiungere un batch = spedire nuove righe, importate senza duplicati.)
- **Riscalo**: il CSV porta le **dosi di origine** (`dosi_per`); base-4 = quantità origine × (4 ÷ `dosi_per`), poi **arrotondamento centralizzato** (modulo esistente). Le quantità sono archiviate in base 4 come ogni piatto (FR-2); lo scaling sui commensali della serata resta a livello di pianificazione (FR-11), invariato.
- **Ingredienti nuovi**: l'import li aggiunge al catalogo (idempotente per `seed_key`) con reparto/unità/qb dai dati preparati; unità dall'enum (FR-5).

## Formato dei CSV (pipeline di preparazione)

Source-agnostic: la stessa pipeline vale per ogni sito; la sorgente è un campo.

- `import_ricette.csv`: `seed_key, nome, portata, difficolta, tempo, recipe_url, recipe_source, dosi_per`
- `import_ricette_ingredienti.csv`: `ricetta_seed_key, ingrediente, quantita_origine` (quantità nelle dosi di origine; vuota = q.b.)
- Gli **ingredienti nuovi** si aggiungono al catalogo estendendo `seed_ingredienti.csv` (formato esistente + `seed_key`).

## Preparazione dati (workstream separato dal codice)

È il vero grosso del lavoro, ed è **dati, non codice**. Per ~100 ricette: per ognuna servono nome, portata, difficoltà/tempo, URL, sorgente, dosi di origine, e gli **ingredienti mappati al catalogo** (con l'aggiunta al catalogo di quelli nuovi). Siccome GZ blocca l'accesso automatico, la **sorgente la fornisce l'utente** (URL + lista ingredienti incollata); la mappatura sul seed model produce i CSV, con **script di validazione** (come per il seed originale: ogni ingrediente esiste o viene aggiunto, q.b. coerenti, difficoltà/tempo validi).

## Punti aperti

- Trigger dell'import: **bundle CSV come asset + import idempotente all'avvio** (proposta) vs azione manuale/dev.
- `recipe_source`: set iniziale delle sorgenti note (per il filtro) — es. `giallozafferano`; estensibile.
- Mapping al prep: categoria GZ → **portata**; difficoltà GZ (Facile/Media/Elaborata) → enum; tempo (minuti) → *veloce/medio/lento* (soglie da definire).

## Legale (promemoria, non bloccante per uso privato)

Salvare **nome + ingredienti + link** e rimandare alla fonte è uso personale pulito (non si ripubblicano procedimento né foto). *Se un giorno si pubblica*: verificare i **ToS** delle fonti e il **diritto sui generis sui database** (UE) sull'estrazione sistematica. Da rivedere al momento della pubblicazione.

---

*Addendum import ricette — da integrare nei requisiti consolidati.*
