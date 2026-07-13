# Forkast — Requisiti Funzionali · Revisione modello lista (v0.7.1)

*Lista della spesa globale + aggiunte manuali dal catalogo. Emenda FR-10, FR-12, FR-13, FR-21 e i FR-29/FR-31 dell'Addendum v0.7. Da foldare nei requisiti consolidati.*

> **Motivazione.** La lista della spesa per-settimana non riflette come si fa davvero la spesa: si compra "quello che serve d'ora in avanti", non "la settimana X". Quindi la lista diventa **globale** e guarda al futuro. E le aggiunte manuali smettono di essere testo libero: pescano dal catalogo, per coerenza e per evitare doppioni.

---

## 1. Lista della spesa globale

| ID | Requisito (rev.) |
| --- | --- |
| **FR-10** | La lista della spesa è **un'unica lista globale per household** (non più per settimana). È generata automaticamente aggregando gli ingredienti di **tutte le cene pianificate da oggi in avanti** (giorni di piano con `data ≥ oggi`). Le cene già passate sono **escluse**: man mano che i giorni passano, i loro ingredienti escono dalla lista da soli. |
| **FR-12** | L'aggregazione (somma per voce di catalogo, stessa unità) opera su **tutte le cene future**, non su una singola settimana. Invariata nel principio. |
| **FR-21** | Il modello a **due strati** e la **rigenerazione automatica e invisibile** si applicano all'**unica lista globale**. Lo strato manuale (override, voci manuali, spunte) è **globale** e persiste attraverso le rigenerazioni e attraverso l'avanzare dell'orizzonte (quando un giorno passa, la lista si aggiorna escludendolo). |

## 2. Aggiunte manuali dal catalogo

| ID | Requisito (rev.) |
| --- | --- |
| **FR-13** | Le aggiunte manuali alla lista si scelgono dal **catalogo ingredienti** tramite **suggerimenti/lookup** mentre si digita (non testo libero di default). Una voce aggiunta a mano **referenzia una voce di catalogo**: eredita reparto (quindi si raggruppa correttamente, FR-22) e unità, e **si aggrega** (FR-12) con eventuali righe generate o ricorrenti dello stesso ingrediente. Creare un ingrediente **nuovo** è un'azione **deliberata** con guardia anti-doppione (riusa la primitiva di autocomplete dell'editor piatto, P8). Il testo libero resta possibile **solo** tramite il percorso esplicito di creazione. |

## 3. Impatto sull'Addendum v0.7

| ID | Requisito (rev.) |
| --- | --- |
| **FR-29** | Un ingrediente ricorrente può essere **escluso dalla lista globale corrente**; l'esclusione **persiste** attraverso le rigenerazioni e **si azzera con il "reset spesa"** (nuovo ciclo di spesa), dopodiché l'ingrediente ritorna. *(Sostituisce l'esclusione "per-settimana", che non ha più senso su una lista globale — e risulta più semplice da implementare.)* |
| **FR-31** | **"Reset spesa"** azzera le **spunte di acquisto** della **lista globale** e **riattiva** i ricorrenti esclusi, per iniziare un nuovo ciclo di spesa. Non tocca piano, righe generate, override o voci manuali (solo spunte ed esclusioni ricorrenti). |
| **FR-30** | *(Invariato, ma vale la pena esplicitarlo.)* Lo storico dei piani passati resta conservato: la lista **non** li mostra (guarda avanti), ma le cene passate restano consultabili nello storico e alimentano il "da quanto" (FR-24). |

## Punti aperti

- **Confine dell'orizzonte.** Proposta: `data ≥ oggi` (una cena esce dalla lista il giorno dopo averla cucinata). Alternativa: escludere solo le **settimane** intere già passate, tenendo l'intera settimana corrente (anche i giorni già trascorsi). Confermare quale.
- **Voci manuali una tantum** (es. "pile"): restano nella lista globale anche dopo il reset (il reset toglie solo la spunta). Se una voce è occasionale, si elimina a mano. Eventuale "rimuovi le voci manuali spuntate al reset" è una raffinatezza futura.

## Note per il dev

- `shopping_list` perde lo scoping per settimana: **una sola lista globale per household** (o singleton). Il fingerprint copre tutti i `plan_day` con `data ≥ oggi`.
- La lista va rigenerata anche al **cambio di data** (un giorno che scivola nel passato), non solo al cambio del piano.
- `list_manual_item` referenzia un `ingredient_id` (non più solo testo libero).
- `list_override`, `list_check`, `list_manual_item` diventano **globali** (attaccati all'unica lista).

---

*Revisione v0.7.1 — da integrare nei requisiti consolidati.*
