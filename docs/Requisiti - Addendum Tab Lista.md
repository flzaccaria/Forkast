# Forkast — Requisiti Funzionali · Addendum: miglioramenti tab Lista

*Nuovi requisiti FR-32…FR-34 + chiarimento a FR-13. Da foldare nei requisiti consolidati.*

> **Tema.** Rendere il tab Lista migliore *durante la spesa*: la lista si accorcia man mano che spunti, puoi rivedere gli spuntati, e c'è uno storico condiviso di cosa è entrato/uscito.

---

## 1. Spuntati nascosti + imbuto

| ID | Requisito |
| --- | --- |
| **FR-32** | Quando una voce viene **spuntata** (acquistata), sparisce dalla vista: la lista si **accorcia** visivamente e mostra solo ciò che resta da prendere. La spunta **non cancella** la voce (persiste, `list_check`): è nascosta, non rimossa. |
| **FR-33** | Un **imbuto** (filtro) nel tab Lista permette di scegliere se **nascondere o mostrare gli spuntati**. Con "mostra", gli spuntati riappaiono in forma distinta (es. barrati) e si possono **de-spuntare**. La preferenza è una **impostazione di vista per-dispositivo** (ricordata, non sincronizzata). Default: spuntati **nascosti**. |

## 2. Audit log

| ID | Requisito |
| --- | --- |
| **FR-34** | Il tab Lista espone un **audit log** (icona di un **occhio stilizzato**) con lo **storico timestampato** delle modifiche alla lista globale: cosa è stato **aggiunto** e **tolto**, con data/ora. Il log è **condiviso a livello household** (entrambi i dispositivi vedono lo stesso storico) e **append-only** (le voci non si modificano; un'annullamento genera un nuovo evento). Ogni voce conserva uno **snapshot del nome/quantità**, così resta leggibile anche se l'ingrediente viene poi eliminato. |

## 3. Chiarimento a FR-13 (voci manuali nel reparto)

| ID | Requisito (chiarimento) |
| --- | --- |
| **FR-13** | Le voci aggiunte a mano, referenziando il catalogo, sono **raggruppate per reparto insieme alle righe generate** (FR-22): **mai** in una sottolista "manuale" separata. Una manuale e una generata dello stesso ingrediente si **aggregano** in un'unica riga (FR-12). |

---

## Punti aperti (da confermare)

- **Ambito dell'audit log.** Proposta: registra le **azioni utente** di aggiunta/rimozione (voci manuali, eliminazioni, override che rimuovono una riga). Da decidere se includere anche **check/uncheck** e se registrare le **variazioni automatiche** (rigenerazione del piano, cene che scadono dall'orizzonte) — proposta: **escluderle** per non intasare il log.
- **Ritenzione dell'audit log.** Essendo sincronizzato, conviene un **cap** (proposta: ultimi ~30 giorni o ~200 eventi) per non gonfiare il bucket di sync. Confermare.
- **Reparto tutto spuntato.** Se in un reparto tutte le voci sono spuntate, **nascondere anche l'intestazione** del reparto (proposta: sì).

## Note per il dev (data model)

- **Filtro "nascondi spuntati" (FR-32/33)**: è solo **vista** — usa `shared_preferences` (per-dispositivo), non tocca `list_check` né lo schema.
- **Audit log (FR-34)**: nuova tabella append-only `list_event` (o `list_audit`) con `household_id`, UUID client-generated, `timestamp`, `action` (enum: added/removed, opz. checked/unchecked), `ingredient_id` (nullable), **snapshot** di nome e quantità, `device`/actor opzionale. Sincronizzata (household bucket). Hook di logging in `ListRepository`.

## Localizzazione

Etichette delle azioni e formattazione di data/ora **locale-aware** (it/en/da) via `intl`; nuove stringhe UI in ARB.

## Fuori ambito (confermato)

Nessuna nuova apertura: restano fuori nutrizione e gestione dispensa. L'audit log **non** è un inventario: è solo lo storico delle modifiche alla lista.

---

*Addendum tab Lista — da integrare nei requisiti consolidati.*
