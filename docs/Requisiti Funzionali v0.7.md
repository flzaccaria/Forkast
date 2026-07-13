# App Menu Settimanale & Lista della Spesa — Requisiti Funzionali

*Versione 0.7 • 4 luglio 2026 • Bozza per validazione*

> **Nota di riconciliazione.** Questa versione unisce i miglioramenti decisi nel brainstorming (fase "miglioramenti") sulla baseline del repo v0.5. Dove la v0.5 aveva già introdotto una funzionalità (reparto e ordinamento della lista per corsie, FR-22; "copia settimana" su settimana non vuota, FR-19), si è adottata la versione del repo. Dove una scelta è presa di proposito ma resta reversibile, è marcata **[Decisione]**.
>
> **Nota v0.7.** Questa versione riporta nel corpo del documento un insieme di funzionalità (FR-24…FR-31) già progettate e implementate nel repo ma finora mai consolidate in una revisione delle specifiche — non esisteva un documento "Addendum v0.7" separato: il codice e `CLAUDE.md` erano l'unica fonte. I numeri FR-24…FR-31 erano già riservati (il documento passava da FR-23 a FR-32) e vengono ora riempiti senza rinumerare nulla. Vedi il changelog in fondo al documento per il dettaglio.

## Novità in v0.7.1

- **Lista della spesa globale** (FR-10/12/21): un'unica lista per household che aggrega **tutte le cene future** (data ≥ oggi); le cene passate escono da sole al passare dei giorni. Niente più navigazione per settimana nella Lista (il vecchio FR-32 è ritirato in FR-10 rev.).
- **Aggiunte manuali dal catalogo** (FR-13): le voci a mano si scelgono dal catalogo con lookup/anti-doppione, ereditano reparto e unità e si **aggregano** con le righe esistenti (raggruppate per reparto, mai in una sottolista separata); il testo libero passa solo dalla creazione esplicita di un ingrediente.
- **Esclusione ricorrenti e Reset spesa** (FR-29/31): l'esclusione di un ricorrente **persiste** sulla lista globale fino al "Reset spesa", che azzera le spunte **e** riattiva i ricorrenti esclusi per iniziare un nuovo ciclo di spesa.
- **Spuntati nascosti + imbuto** (FR-32/33, *Addendum tab Lista*): durante la spesa gli spuntati sono nascosti di default e la lista si accorcia; un imbuto mostra/nasconde gli spuntati (preferenza di vista per-dispositivo, non sincronizzata).
- **Audit log della lista** (FR-34, *Addendum tab Lista*): storico condiviso e append-only (icona a occhio) di cosa è stato aggiunto/tolto, con snapshot di nome/quantità e data/ora locale-aware; ambito limitato alle azioni utente, con cap di ritenzione.

## Novità in questa versione (v0.7)

- **"Da quanto tempo" sul catalogo piatti** (FR-24/25): ogni piatto mostra da quante settimane non è stato pianificato; il catalogo si può ordinare per "meno recenti" e filtrare per soglia di settimane.
- **"Sorprendimi"** (FR-26/27): riempimento automatico dei soli giorni vuoti della settimana corrente, con priorità ai piatti meno recenti; azione reversibile con "Annulla" finché non viene modificata a mano.
- **Ingredienti ricorrenti "sempre in lista"** (FR-28/29): un ingrediente può comparire in ogni lista a prescindere dal piano, con quantità predefinita facoltativa; esclusione possibile per la sola settimana corrente.
- **Storico piani** (FR-30): le settimane passate restano consultabili a tempo indefinito, in sola lettura.
- **Reset delle spunte della lista** (FR-31): azzeramento delle spunte di acquisto senza toccare righe generate, override e voci manuali.
- **Distribuzione**: chiarito che in questa fase l'app si distribuisce come **PWA installabile** ("Aggiungi a Home"), senza pubblicazione sugli store (§2).

## Novità in v0.6

- **Unità di misura come insieme chiuso definito nel codice** (enum), non più "unità predefinita" generica: mette in sicurezza l'aggregazione (FR-5).
- **Gestione ingredienti** promossa a tab di navigazione (fuori da Impostazioni), con raggruppamento per reparto e ordinamento per individuare i doppioni; sfrutta il campo reparto introdotto in v0.5 (nuovo **FR-23**).
- **Difficoltà e tempo** come campi strutturati a scelta singola, in sostituzione degli attributi a vocabolario libero. La portata resta invariata (FR-14, FR-15). **[Decisione]**
- **Rigenerazione della lista automatica e invisibile** di default: cadono l'avviso di aggiornamento e l'opzione nelle impostazioni. Lo strato manuale (spunte, voci a mano, override) continua a sopravvivere (FR-21).
- **Piano settimanale** mostra i nomi reali dei piatti per ciascun giorno, non un conteggio (FR-7).
- L'**arrotondamento** è esplicitato come interno, invisibile e deterministico (§6).

## Novità in v0.5

- Ordinamento della lista della spesa per reparto del supermercato: requisito **FR-22**, regola di ordinamento in §6, punto aperto §8 risolto.

## Novità in v0.4

- "Copia settimana precedente" su una settimana non vuota: l'utente sceglie tra **sostituisci** e **aggiungi** (FR-19 aggiornato, punto aperto §8 risolto).

## Novità in v0.3

- Introduzione dei tag dei piatti — portata e attributi — e dei filtri del catalogo.
- Scorciatoia "Copia la settimana precedente" e giorno di inizio settimana configurabile.
- Definizione del comportamento di override e rigenerazione della lista.
- Nuova sezione "Impostazioni".
- Regole di gestione del catalogo ingredienti: unità bloccata dopo l'uso, eliminazione protetta, unione dei doppioni.
- La portata di un piatto è facoltativa.

## 1. Contesto e obiettivo

Ogni settimana la coppia deve decidere il menu delle cene della settimana successiva e, di conseguenza, preparare la lista della spesa. Oggi questo avviene senza strumenti dedicati, con il rischio di acquisti doppi, dimenticanze e sprechi.

L'obiettivo dell'app è collegare in modo automatico tre momenti: la definizione dei piatti, la loro pianificazione sui giorni della settimana e la generazione della lista della spesa, con le quantità degli ingredienti proporzionate al numero di commensali di ogni cena.

## 2. Utenti e ambito

Questa prima versione è a uso privato e familiare, pensata per l'utilizzo simultaneo da più dispositivi (sincronizzazione tra telefoni e accesso via web).

**Distribuzione [Decisione, v0.7].** In questa fase l'app si distribuisce esclusivamente come **PWA installabile**: l'utente la aggiunge alla schermata Home dal browser ("Aggiungi a Home"), senza passare da App Store o Play Store. Non è prevista pubblicazione sugli store in questa fase; resta una possibilità futura, non preclusa dall'architettura.

> Sono volutamente rimandati a fasi successive: pen-test e hardening di sicurezza, documentazione privacy/GDPR, scelte di pricing e pubblicazione sugli store, oltre alla gestione formale di account, inviti e condivisione tra utenti. Le decisioni architetturali odierne verranno prese in modo da non precludere queste evoluzioni.

## 3. Concetti principali

Il sistema ruota attorno a cinque concetti collegati:

| Concetto | Descrizione |
| --- | --- |
| **Piatto** | Ricetta riutilizzabile nel tempo. Definisce un insieme di ingredienti con quantità in base 4 persone. Può avere una portata (facoltativa) e, facoltativi, una difficoltà e un tempo. |
| **Ingrediente** | Voce di un catalogo condiviso, a livello di prodotto (es. "pomodori freschi" e "pomodori a pezzi in barattolo" sono voci distinte). Ogni voce ha una sola unità di misura (da insieme chiuso) e un reparto facoltativo. Può essere marcata come **ricorrente** ("sempre in lista"), nel qual caso compare in ogni lista a prescindere dal piano (FR-28). |
| **Portata** | Etichetta di classificazione del piatto: una sola, facoltativa, da vocabolario curato gestito nelle impostazioni. |
| **Piano settimanale** | Associazione di uno o più piatti a un giorno (solo cene), con il numero di commensali per quella serata. Le settimane passate restano consultabili in uno storico di sola lettura (FR-30). |
| **Lista della spesa** | Elenco derivato e aggregato, generato automaticamente dal piano settimanale, su due strati (generato + manuale), raggruppato per reparto. |

## 4. Requisiti funzionali

### 4.1 Gestione dei piatti

| ID | Requisito |
| --- | --- |
| **FR-1** | L'utente può creare, modificare ed eliminare piatti in un catalogo riutilizzabile settimana dopo settimana. |
| **FR-2** | Le quantità degli ingredienti di un piatto sono espresse in base 4 persone. |
| **FR-3** | Ogni piatto può contenere più ingredienti, ciascuno scelto dal catalogo condiviso degli ingredienti. |
| **FR-14** | A ogni piatto si possono assegnare: una **portata** (scelta singola, facoltativa, da vocabolario curato nelle impostazioni); una **difficoltà** (facoltativa, scelta singola tra *facile · medio · difficile*); un **tempo** (facoltativo, scelta singola tra *veloce · medio · lento*); un **link alla ricetta** (URL facoltativo, tappabile per aprirlo nel browser). Difficoltà e tempo sono scale ordinate. **[Decisione]** Sostituiscono gli attributi a vocabolario libero della v0.5; una dimensione di etichettatura libera (es. dietetica) potrà essere reintrodotta in futuro come campo separato. |
| **FR-15** | Il catalogo dei piatti è ricercabile per nome e filtrabile per portata, difficoltà e tempo. Con cataloghi ampi (50+ piatti) la ricerca è il mezzo primario di accesso. |
| **FR-24** | Per ogni piatto il catalogo mostra da quanto tempo non è stato pianificato ("da quanto non lo facciamo"), calcolato dall'ultima settimana (passata o corrente) in cui è stato assegnato a una cena. Se non risulta mai pianificato, o lo è solo in una settimana futura rispetto a oggi, viene mostrato come "mai". Il valore è calcolato al volo dal piano esistente (`plan_day_dish` → `plan_day` → `week_plan`), non è un campo salvato a parte. |
| **FR-25** | Il catalogo dei piatti può essere ordinato per **"meno recenti"** (i piatti non pianificati da più tempo per primi, quelli mai pianificati in testa) e filtrato per **"non pianificato da almeno N settimane"**, con soglie predefinite (2, 4, 8 settimane). Il filtro si combina con la ricerca per nome e con i filtri di FR-15. |

### 4.2 Catalogo degli ingredienti

| ID | Requisito |
| --- | --- |
| **FR-4** | Gli ingredienti vivono in un catalogo condiviso, così che lo stesso ingrediente usato in piatti diversi sia la medesima voce e possa essere aggregato. |
| **FR-5** | Ogni ingrediente ha una sola unità di misura, scelta da un **insieme chiuso definito nel codice** (enum); non è testo libero. Prodotti con unità diverse sono voci di catalogo diverse. Nessuna conversione tra unità. |
| **FR-6** | Un ingrediente può essere marcato come "quanto basta": comparirà nella lista senza quantità e non verrà riscalato (es. sale, olio, spezie). |
| **FR-16** | L'unità di misura di un ingrediente non è modificabile dopo che la voce è stata usata in almeno un piatto: cambiarla renderebbe incoerenti le somme della lista. |
| **FR-17** | Un ingrediente usato in uno o più piatti non è eliminabile finché non viene rimosso da quei piatti. La schermata mostra dove è usato. |
| **FR-18** | Due voci doppione del catalogo possono essere unite, a condizione che abbiano la stessa unità di misura. |
| **FR-22** | La lista della spesa è raggruppata e ordinata per **reparto** del supermercato, seguendo l'ordine del percorso tipico nel negozio. Ogni ingrediente ha un campo reparto facoltativo, scelto da un elenco fisso predefinito (Ortofrutta, Macelleria, Pescheria, Salumi e formaggi, Latticini e uova, Pane e forno, Dispensa, Surgelati, Bevande, Cura della casa, Cura della persona, Altro). Gli ingredienti il cui reparto non è stato assegnato (`null`) compaiono in coda sotto l'intestazione "Senza reparto". "Altro" è un reparto selezionabile dall'utente per ingredienti che non rientrano nelle altre categorie; "Senza reparto" indica invece che l'utente non ha ancora assegnato alcun reparto. All'interno di ogni reparto gli ingredienti sono ordinati per nome. |
| **FR-23** | La **gestione ingredienti** è una sezione principale dell'app (tab di navigazione, non più sotto Impostazioni). L'ordine dei tab segue il flusso dati: **Ingredienti · Piatti · Piano · Lista**. Il tab predefinito all'apertura è **Piano** (uso quotidiano). Il tab ingredienti elenca gli ingredienti **raggruppati per reparto** (FR-22, inclusa l'intestazione "Senza reparto") e permette di **filtrarli** (per reparto, unità, q.b., utilizzo), **ordinarli** (per nome, reparto, utilizzo) e **alternare** vista raggruppata ↔ piatta per individuare e unire i doppioni. Ricerca diacritics-insensitive. Nell'editor piatto, l'aggiunta ingrediente offre **autocomplete** dal catalogo (sottostringa + fuzzy diacritics-insensitive) con avviso anti-doppioni. Restano valide FR-16, FR-17, FR-18. |
| **FR-28** | Un ingrediente può essere marcato **"sempre in lista"** (ricorrente): se marcato, compare in ogni lista della spesa generata a prescindere dal fatto che sia usato in un piatto pianificato per quella settimana. Può avere una **quantità predefinita** facoltativa, che compare in lista così com'è (gli ingredienti ricorrenti non sono legati a un numero di commensali, quindi non sono riscalati — FR-11). Se lo stesso ingrediente arriva anche dal piano dei pasti, le quantità si sommano come per ogni altra riga (FR-12). Il catalogo ingredienti offre un filtro **"Ricorrenti"**. |

### 4.3 Pianificazione settimanale

| ID | Requisito |
| --- | --- |
| **FR-7** | L'utente assegna uno o più piatti a ciascun giorno della settimana (solo cene). Il piano **mostra i nomi dei piatti** assegnati a ciascun giorno, non un conteggio. |
| **FR-8** | Il numero di commensali ha un valore predefinito globale, configurabile nelle impostazioni dell'app. Quando si pianifica una cena, questo valore viene proposto automaticamente e può essere sovrascritto per la singola serata. Il valore è a livello di serata e vale per tutti i piatti di quella cena. |
| **FR-9** | Lo stesso piatto può essere assegnato a giorni diversi con numeri di commensali diversi. |
| **FR-19** | L'utente può copiare i piatti e i commensali della settimana precedente nella settimana corrente. Se la settimana corrente non è vuota, l'app chiede se **sostituire** (cancella il piano esistente e lo rimpiazza con la copia) o **aggiungere** (accoda i piatti copiati a quelli già presenti, giorno per giorno). La lista della spesa non viene copiata: si rigenera dal piano. |
| **FR-20** | Il giorno di inizio settimana (lunedì o domenica) è configurabile nelle impostazioni. |
| **FR-26** | L'utente può richiedere il riempimento automatico dei **soli giorni senza cena pianificata** nella settimana corrente ("Sorprendimi"): l'app assegna un piatto (mai due) a ciascun giorno vuoto, scegliendo tra i piatti del catalogo non ancora assegnati in quella settimana, con priorità a quelli non pianificati da più tempo (criterio "meno recenti", FR-25). Non tocca i giorni che hanno già almeno un piatto assegnato. Se i piatti disponibili non bastano a riempire tutti i giorni vuoti, l'app segnala il riempimento parziale. |
| **FR-27** | L'assegnazione automatica di FR-26 è **annullabile** con un'azione dedicata ("Annulla"), che rimuove solo i piatti inseriti da "Sorprendimi" (marcati internamente come auto-assegnati) lasciando intatte le altre assegnazioni della settimana. Il comando "Annulla" è visibile solo quando la settimana corrente contiene assegnazioni automatiche non ancora rimosse. |
| **FR-30** | Il piano di ogni settimana pianificata resta consultabile a tempo indefinito in uno **storico** delle settimane passate, in ordine cronologico inverso: ogni riga mostra l'intervallo di date e, a richiesta, il dettaglio giorno per giorno (piatti e commensali), in sola lettura. Non esiste una funzione di eliminazione o pulizia automatica dei piani passati. |

### 4.4 Lista della spesa

| ID | Requisito |
| --- | --- |
| **FR-10** *(rev. v0.7.1)* | La lista della spesa è **un'unica lista globale per household** (non più per settimana). È generata automaticamente aggregando gli ingredienti di **tutte le cene pianificate da oggi in avanti** (giorni di piano con **data ≥ oggi**). Le cene già passate sono **escluse**: man mano che i giorni passano, i loro ingredienti escono dalla lista da soli. |
| **FR-11** | Le quantità sono riscalate dalla base 4 al numero di commensali effettivo di ogni cena (es. 6 commensali → × 1,5), esclusi gli ingredienti "quanto basta". |
| **FR-12** *(rev. v0.7.1)* | Gli ingredienti identici provenienti da piatti diversi sono aggregati sommando le quantità in un'unica riga. L'aggregazione opera su **tutte le cene future**, non su una singola settimana. La somma è sempre coerente perché una stessa voce di catalogo ha un'unica unità. |
| **FR-13** *(rev. v0.7.1)* | Le aggiunte manuali alla lista si scelgono dal **catalogo ingredienti** tramite **suggerimenti/lookup** mentre si digita (non testo libero di default, riusa la primitiva di autocomplete dell'editor piatto). Una voce aggiunta a mano **referenzia una voce di catalogo**: eredita reparto (quindi si raggruppa correttamente, FR-22) e unità, e **si aggrega** (FR-12) con eventuali righe generate o ricorrenti dello stesso ingrediente. Creare un ingrediente **nuovo** è un'azione **deliberata** con guardia anti-doppione; il testo libero resta possibile **solo** tramite questo percorso esplicito. L'utente può inoltre modificare o rimuovere righe generate tramite override (FR-21). |
| **FR-21** *(rev. v0.7.1)* | La lista è organizzata su **due strati** e vale per l'**unica lista globale**. Le righe generate dal piano si **rigenerano automaticamente** quando il piano cambia **e quando avanza la data** (un giorno che passa esce dalla lista), **senza intervento né avviso**. Lo strato manuale (aggiunte manuali, spunte di acquisto e override) è **globale** e **persiste** alla rigenerazione e all'avanzare dell'orizzonte. Un override resta **reversibile**: un comando "ripristina" riporta la riga al valore calcolato. *(Rispetto alla v0.5 cadono l'avviso di aggiornamento e l'opzione di rigenerazione manuale.)* |
| **FR-29** *(rev. v0.7.1)* | L'utente può **escludere un ingrediente ricorrente** (FR-28) dalla **lista globale** ("Escludi dalla lista"), senza disattivare la marcatura "sempre in lista". L'esclusione **persiste** attraverso le rigenerazioni e **si azzera con il "Reset spesa"** (FR-31), dopodiché l'ingrediente torna a comparire. *(Sostituisce l'esclusione per-settimana della v0.7, che non ha più senso su una lista globale.)* |
| **FR-31** *(rev. v0.7.1)* | L'utente può iniziare un nuovo ciclo di spesa con **"Reset spesa"**, in un'unica azione: azzera le **spunte** di acquisto della lista globale **e riattiva i ricorrenti esclusi** (FR-29), senza alterare piano, righe generate, override e voci aggiunte a mano. |
| **FR-32** *(riassegnata — Addendum tab Lista)* | Quando una voce viene **spuntata** (acquistata), **sparisce dalla vista**: la lista si **accorcia** e mostra solo ciò che resta da prendere. La spunta **non cancella** la voce (persiste in `list_check`): è nascosta, non rimossa. *(Il vecchio FR-32 "consultare settimana corrente e successiva" è **ritirato**: con la lista globale FR-10 rev. non esiste più navigazione per settimana; lo storico piani resta a parte, FR-30.)* |
| **FR-33** *(Addendum tab Lista)* | Un **imbuto** (filtro) nel tab Lista permette di scegliere se **nascondere o mostrare gli spuntati**. Con "mostra", gli spuntati riappaiono in forma distinta (barrati) e si possono **de-spuntare**; se in un reparto tutte le voci sono spuntate, con "nascondi" **sparisce anche l'intestazione** del reparto. La preferenza è una **impostazione di vista per-dispositivo** (ricordata tra sessioni, **non** sincronizzata). Default: spuntati **nascosti**. |
| **FR-34** *(Addendum tab Lista)* | Il tab Lista espone un **audit log** (icona a **occhio stilizzato**) con lo **storico timestampato** delle modifiche alla lista globale: cosa è stato **aggiunto** e **tolto**, con data/ora locale-aware, in ordine cronologico inverso raggruppabile per giorno. Il log è **condiviso a livello household** (entrambi i dispositivi vedono lo stesso storico) e **append-only** (le voci non si modificano; un annullamento genera un **nuovo** evento). Ogni voce conserva uno **snapshot di nome/quantità**, così resta leggibile anche se l'ingrediente viene poi eliminato. **Ambito**: si registrano le **azioni utente** di aggiunta/rimozione (voci manuali, rimozione di righe generate, ripristino); **non** si registrano la churn di rigenerazione automatica, le modifiche di quantità né check/uncheck. **Ritenzione**: cap client-side (ultimi ~30 giorni **e** ~200 eventi per lista, il più stretto) per non gonfiare il bucket di sync. |

## 5. Impostazioni

L'app espone alcune impostazioni globali:

- **Commensali predefiniti**: valore globale proposto a ogni nuova cena (FR-8).
- **Inizio settimana**: lunedì o domenica (FR-20).
- **Promemoria settimanale di pianificazione**: opzionale.
- **Vocabolario delle portate**: gestione del vocabolario curato delle portate (FR-14).
- **Aspetto e lingua**: tema (sistema/chiaro/scuro) e lingua dell'app.
- **Sincronizzazione**: stato della sincronizzazione tra dispositivi. La gestione di account, inviti e condivisione è rimandata (vedi §2).

*(Rispetto alla v0.5: rimossa l'opzione "rigenerazione automatica" — ora è il comportamento di default e invisibile, FR-21. La gestione degli ingredienti esce da qui e diventa un tab, FR-23.)*

## 6. Regole di calcolo

- **Orizzonte della lista** (FR-10, v0.7.1): l'aggregazione considera **tutte le cene con data ≥ oggi** (giorni di piano futuri, in qualunque settimana), non una singola settimana. La data di una cena si ricava dalla settimana ISO del piano + giorno della settimana. La lista si rigenera anche al **cambio di data** (un giorno che scivola nel passato esce dalla lista): controllo del fingerprint all'apertura e alla mezzanotte locale.
- **Riscalo**: quantità finale = quantità base 4 × (commensali ÷ 4). Si applica a tutti gli ingredienti tranne quelli "quanto basta".
- **Aggregazione**: gli ingredienti vengono raggruppati per voce di catalogo; le quantità riscalate vengono sommate. L'unità da enum (FR-5) garantisce che voci "uguali" coincidano davvero.
- **Ingredienti ricorrenti** (FR-28): partecipano all'aggregazione come una riga aggiuntiva a 4 commensali (riscalo a fattore 1, quindi la quantità predefinita compare invariata); se lo stesso ingrediente proviene anche dal piano, le due quantità si sommano nella stessa riga, secondo la regola di aggregazione generale.
- **Voci manuali dal catalogo** (FR-13, v0.7.1): una voce aggiunta a mano che referenzia il catalogo partecipa all'aggregazione come riga aggiuntiva a 4 commensali (riscalo a fattore 1); si somma quindi con eventuali righe generate o ricorrenti dello stesso ingrediente ed eredita reparto/unità. Le voci a testo libero (senza riferimento al catalogo) restano additive e separate.
- **Quanto basta**: l'ingrediente compare nella lista una sola volta, senza quantità, indipendentemente dal numero di piatti o commensali.
- **Ordinamento per reparto**: le voci della lista sono raggruppate per reparto del supermercato nell'ordine del percorso in negozio. Gli ingredienti senza reparto assegnato (`category = null`) compaiono in coda, dopo tutti i reparti e dopo "Altro". All'interno di ogni gruppo l'ordinamento è alfabetico per nome.
- **Arrotondamento**: regola unica, deterministica, isolata in un modulo testato. È **interno e invisibile**: l'utente non vede né configura arrotondamenti, e i risultati sono sempre "da supermercato" (interi sui pezzi, tagli sensati sui pesi). Essendo deterministico, un ricalcolo su dispositivi diversi converge allo stesso risultato (presupposto della rigenerazione automatica, FR-21).

## 7. Esempio concreto

Piatto "Hamburger", base 4 persone: 4 panini, 600 g di carne macinata, 1 insalata, 4 pomodori freschi, sale q.b.

Lunedì → Hamburger per 6 persone. Mercoledì → Insalata mista per 2 persone (2 pomodori freschi in base 4, quindi 1 per 2 persone).

Lista risultante per i pomodori freschi: 6 (da hamburger) + 1 (da insalata) = 7 pomodori freschi in un'unica riga. Il sale comparirà come "q.b." senza quantità. Le righe compaiono sotto il reparto di appartenenza.

## 8. Punti aperti (da definire in fase di design)

- Rimozione di una **portata** in uso: proteggerla (come per gli ingredienti) oppure offrire uno "scollega dai piatti".
- Obbligatorietà della portata: la proposta attuale è di lasciarla facoltativa.
- Crescita del **vocabolario delle portate**: mantenerlo curato oppure consentire aggiunte libere.
- Eventuale reintroduzione di una dimensione di **etichettatura libera** (es. dietetica), oggi rimossa con gli attributi (FR-14).
- Insieme iniziale delle **unità** (enum): definire il set di partenza nel codice e se/come renderlo estensibile in futuro.
- **Sorprendimi e preferenze feriali** (FR-26): la logica di selezione (`selectSurpriseDishes`) supporta già un filtro opzionale di difficoltà/tempo applicato solo ai giorni feriali (lun–ven), ma nessuna impostazione utente lo valorizza oggi — `PlanRepository.surpriseMe()` lo chiama sempre senza preferenze. Da decidere se esporlo come impostazione oppure rimuoverlo come logica morta.

*Risolti nelle versioni precedenti:* comportamento override/rigenerazione (FR-21); ordinamento per reparto (FR-22, v0.5); "copia settimana" su settimana non vuota (FR-19, v0.4).

*Risolti in v0.7, in fase di implementazione (non erano ancora scritti come decisioni in un documento di specifica):*
- **"Da quanto non lo facciamo" e date future** (FR-24): solo le pianificazioni passate o della settimana corrente producono un "N settimane fa"; un piatto pianificato solo in una settimana futura risulta "mai" finché quella settimana non diventa corrente.
- **"Sorprendimi": riempi-vuoti, non rigenera** (FR-26): l'azione riempie esclusivamente i giorni senza alcuna cena pianificata e non tocca né sovrascrive i giorni già assegnati (manualmente o da un'esecuzione precedente).
- **Esclusione ricorrenti** (FR-29, aggiornato v0.7.1): l'esclusione è sulla **lista globale** e **persiste** attraverso le rigenerazioni; si azzera solo con "Reset spesa" (FR-31). Non è una disattivazione permanente della marcatura "sempre in lista" sull'ingrediente. *(In v0.7 era per-settimana; con la lista globale — v0.7.1 — non ha più senso.)*
- **Lista globale e orizzonte data ≥ oggi** (FR-10, v0.7.1): confermato `data ≥ oggi` come confine (una cena esce dalla lista il giorno dopo averla cucinata), in luogo dell'alternativa "escludi solo le settimane intere passate". La rigenerazione al cambio giorno avviene all'apertura e a un timer di mezzanotte locale.

## 9. Fuori ambito (per ora)

- Colazioni e pranzi (solo cene in questa versione).
- Gestione della dispensa / "ce l'ho già in casa" (gestibile temporaneamente via override manuale).
- Suggerimenti nutrizionali o bilanciamento dei pasti.
- Sicurezza formale, privacy/GDPR, pricing e pubblicazione sugli store.
- Gestione formale di account, inviti e condivisione tra utenti.
- Pubblicazione su App Store / Play Store: distribuzione attuale via PWA installabile (§2).

## Changelog

| Versione | Data | Modifiche |
| --- | --- | --- |
| **v0.6** | 23 giugno 2026 | Unità di misura come enum (FR-5); gestione ingredienti promossa a tab (FR-23); difficoltà/tempo strutturati al posto degli attributi liberi (FR-14); rigenerazione della lista automatica e invisibile (FR-21); piano settimanale con nomi dei piatti (FR-7). |
| **v0.7.1** | 12 luglio 2026 | **Lista della spesa globale** e **aggiunte manuali dal catalogo**. Emenda FR-10 (lista unica per household che aggrega tutte le cene future, data ≥ oggi; le cene passate escono da sole), FR-12 (aggregazione su tutte le cene future), FR-13 (aggiunte manuali dal catalogo con lookup/anti-doppione, ereditano reparto/unità e si aggregano; testo libero solo via creazione esplicita), FR-21 (due strati + rigenerazione sull'unica lista globale, anche al cambio di data; strato manuale globale), FR-29 (esclusione ricorrenti sulla lista globale, persiste fino al reset) e FR-31 ("Reset spesa" = azzera spunte + riattiva ricorrenti esclusi). **FR-32 superata** (niente più navigazione per settimana nella Lista). §6 aggiornato (orizzonte data ≥ oggi, voci manuali dal catalogo). Migrazione `00021` (lista globale singleton, `list_manual_item.ingredient_id`). |
| **v0.7** | 4 luglio 2026 | Fold nel corpo del documento delle funzionalità FR-24…FR-31, già implementate nel repo ma finora documentate solo in `CLAUDE.md` (nessun "Addendum v0.7" separato è mai esistito come file): "da quanto non lo facciamo" e ordinamento/filtro per recency del catalogo piatti (FR-24, FR-25, §4.1); "Sorprendimi" con riempimento dei soli giorni vuoti e annullamento (FR-26, FR-27, §4.3); ingredienti ricorrenti "sempre in lista" con quantità predefinita ed esclusione per-settimana (FR-28 in §4.2, FR-29 in §4.4); storico piani a tempo indefinito (FR-30, §4.3) e reset delle spunte della lista (FR-31, §4.4). Nessuna rinumerazione: gli ID FR-24…FR-31 erano già riservati nel documento v0.6 (si passava da FR-23 a FR-32). Chiarita esplicitamente in §2 la distribuzione come PWA installabile, senza store. Aggiornati §6 (aggregazione ricorrenti), §8 (punti aperti/risolti) e §3 (concetti). Nessuna modifica di terminologia: il modello tag (portata singola facoltativa + difficoltà + tempo) era già allineato al codice dalla v0.6. |

*Mappa nomenclatura → nessuna rinumerazione necessaria: FR-24…FR-31 erano ID già riservati e inutilizzati in v0.6, ora assegnati alle funzionalità sopra descritte.*

---

*Requisiti Funzionali v0.7.1*
