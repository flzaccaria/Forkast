# Mappa dei flussi e delle schermate — App Menu Settimanale & Lista della Spesa (Forkast)

*v1.2.1 • 28 settembre 2026 • Complementare ai Requisiti Funzionali v0.8 (0.8.3)*

## 1. Scopo

Questo documento è l'indice navigabile delle schermate dell'app e delle loro connessioni. Accompagna i Requisiti Funzionali v0.8: i requisiti dicono cosa l'app deve fare, questa mappa dice dove e come ci si muove tra le schermate. In questa fase si gestiscono solo le **cene**.

## 2. Aree e navigazione principale

L'app si articola in **quattro sezioni** in ordine di flusso dati (FR-23), raggiungibili da una barra di navigazione in basso a quattro voci: **Ingredienti · Piatti · Piano · Lista**. La sezione di **atterraggio predefinita è Piano** (l'ordine è narrativo, il default segue l'uso quotidiano).

Le **Impostazioni** non sono una voce della barra: sono raggiungibili dall'icona ingranaggio nella app bar e contengono la configurazione (default commensali, inizio settimana, lingua) e la gestione dei dispositivi (pairing, sync) e del vocabolario portate.

> **Cambiamento rispetto a v1.1.** La barra è passata da tre a quattro voci: la gestione **Ingredienti** — prima annidata sotto Impostazioni → «Gestione ingredienti» — è ora una sezione di primo livello. La lista della spesa è diventata **globale** (una sola per household, non più per settimana).

## 3. Inventario delle schermate

| Area | Schermata | Scopo | Requisiti |
| --- | --- | --- | --- |
| Ingredienti | Catalogo ingredienti | Elenco, ricerca insensibile a maiuscole/accenti, filtri (reparto, ricorrenti) | FR-4, 5, 22, 28 |
| Ingredienti | Editor ingrediente | Nome, unità (enum chiuso, bloccata dopo l'uso), reparto, q.b., «sempre in lista» + quantità di default | FR-4, 5, 16, 22, 28 |
| Ingredienti | Unione / eliminazione | Unione doppioni a parità di unità; eliminazione protetta (mostra dove è usato) | FR-17, 18 |
| Piatti | Catalogo piatti | Elenco, ricerca per nome, filtri portata/difficoltà/tempo/sorgente, «da quanto non lo facciamo» | FR-1, 15, 24, 25, 35 |
| Piatti | «Cosa posso fare?» (modalità del catalogo) | Ingredienti che si hanno (chip rimovibili) al posto della ricerca; piatti ordinati per copertura con «Manca N» espandibile; filtri del catalogo in AND; selezione effimera | FR-38 |
| Piatti | Editor piatto | Nome, portata, difficoltà, tempo, Ricetta URL, ingredienti in base 4, q.b. | FR-1, 2, 3, 6, 14 |
| Piatti | Selettore ingrediente | Ricerca nel catalogo condiviso (typeahead); creazione nuova voce con controllo anti-duplicati; in «Cosa posso fare?» selezione multipla, senza creazione | FR-3, 4, 13, 38 |
| Piano | Piano settimanale | Settimana di cene; copia settimana precedente; «Sorprendimi» / «Annulla»; storico | FR-7, 9, 19, 20, 26, 27, 30 |
| Piano | Cena del giorno | Commensali per serata (default sovrascrivibile) e piatti | FR-8, 9 |
| Piano | Selezione piatto | Catalogo piatti in selezione multipla | FR-7 |
| Piano | Storico settimane | Settimane passate, sola lettura (giorni, piatti, commensali) | FR-30 |
| Lista | Lista della spesa (globale) | Voci aggregate per reparto (percorso negozio), riscalo, q.b., spunte, nascondi spuntati | FR-10, 11, 12, 21, 22, 23, 32, 33 |
| Lista | Aggiungi voce | Aggiunta manuale **dal catalogo** (typeahead) + quantità; override con ripristino | FR-13, 21 |
| Lista | Storico lista | Registro append-only degli eventi (aggiunte/rimozioni manuali) | FR-34 |
| Impostazioni | Impostazioni | Default commensali, inizio settimana, tema, lingua | FR-8, 20 |
| Impostazioni | Vocabolario portate | Portate: uso, riordino, eliminazione protetta | FR-14 |
| Impostazioni | Pairing dispositivo | Mostra codice + QR / inserisci codice | — |
| Impostazioni | Stato sincronizzazione | Stato PowerSync (connessione, ultimo sync) | — |

## 4. Mappa di navigazione

### Ingredienti

- Catalogo ingredienti → Editor ingrediente (tocca una voce o «+ nuovo»).
- Filtri: reparto, «Ricorrenti» (voci con «sempre in lista»).
- L'unità è **bloccata** dopo che l'ingrediente è usato in ≥1 piatto; l'eliminazione è **protetta** se in uso.

### Piatti

- Catalogo piatti → Editor piatto (tocca un piatto o «+ nuovo»).
- Editor piatto → Selettore ingrediente («+ aggiungi ingrediente»), che consente di creare una nuova voce di catalogo con avviso anti-duplicati.
- Filtri del catalogo: portata, difficoltà, tempo (FR-15). Sottotitolo «da quanto non lo facciamo» e ordinamento «Meno recenti» (FR-24/25).
- Nell'editor: portata (singola, facoltativa), difficoltà e tempo (scale facoltative), campo **Ricetta URL** (apertura in browser esterno solo per http/https validi).
- Ritorni: il Selettore conferma e torna all'Editor; l'Editor salva e torna al Catalogo.
- **«Cosa posso fare?»** (FR-38): un chip nella barra del Catalogo attiva la modalità, e toccarlo di nuovo la chiude. È una modalità del Catalogo, non una schermata a parte.
  - All'ingresso si apre subito il **Selettore ingrediente** in selezione multipla, senza «crea nuovo»: si conferma con «Aggiungi (N)».
  - Al posto della ricerca per nome compaiono i **chip degli ingredienti scelti** (✕ per toglierli) e «Aggiungi ingrediente». I chip degli ingredienti q.b. sono attenuati: non contano.
  - La lista mostra i piatti che usano almeno uno degli ingredienti, **ordinati per copertura**. Ogni riga mostra «Hai tutto», oppure «N di M ingredienti · Manca/Mancano K», che si espande nei nomi dei mancanti.
  - I **filtri** del Catalogo valgono anche qui. «Ordina per» sparisce dal foglio filtri, perché l'ordine è la copertura.
  - Tap su un piatto → **Editor piatto**, come sempre. Al rientro la selezione è intatta.
  - Uscendo dalla modalità la selezione si **azzera**: non è salvata né sincronizzata. Anche **cambiare tab** chiude la modalità: tornando su Piatti si ritrova il catalogo normale.

### Piano

- La griglia mostra la **finestra di calendario** di 7 date consecutive che parte dal giorno di «Inizio settimana» (FR-20 v0.8.2): con inizio ≠ lunedì è a cavallo di due settimane ISO, le date sono sempre crescenti. Intestazione = intervallo della finestra + numero della settimana ISO del suo lunedì.
- Piano settimanale → Cena del giorno (tocca un giorno; la cena appartiene alla SUA settimana ISO, anche quando la finestra ne attraversa due).
- Cena del giorno → Selezione piatto («+ aggiungi piatto»), che riusa il Catalogo piatti in modalità a scelta multipla.
- «Copia la settimana precedente» dal Piano — in evidenza quando la finestra mostrata è vuota; a finestra non vuota l'utente sceglie **sostituisci** o **aggiungi** (FR-19). Copia la finestra precedente (7 giorni indietro) su quella mostrata, giorno per giorno.
- «Sorprendimi» riempie i giorni vuoti della **finestra mostrata** con un piatto ciascuno (FR-26/27); «Annulla» rimuove i piatti auto-assegnati dai soli giorni mostrati.
- Icona storico nell'intestazione settimana → Storico settimane (sola lettura, FR-30; per settimane ISO lun→dom, indipendente dall'inizio settimana).

### Lista

- La **Lista è globale** e unica per household: aggrega **tutte le cene future** (giorni pianificati con data ≥ oggi) e si aggiorna da sola con il passare dei giorni. Non c'è navigazione per settimana.
- **Rigenerazione automatica e invisibile** (FR-21): quando il piano (o l'orizzonte «oggi») diverge dallo snapshot salvato, le righe generate si rigenerano in silenzio — nessun avviso «Aggiorna», nessuna azione utente. Lo strato manuale (spunte, override, voci manuali, esclusioni ricorrenti) persiste.
- Toolbar in alto: **imbuto** (mostra/nascondi spuntati, FR-32/33), **occhio** (storico lista / audit log, FR-34), menu overflow → «Reset spesa» (azzera spunte ed esclusioni ricorrenti, FR-31).
- «+ aggiungi voce» apre il selettore ingrediente **dal catalogo** (FR-13): una voce riferita al catalogo confluisce nell'aggregazione generata (raggruppata per reparto, somma con eventuali righe di piano/ricorrenti); solo le voci di testo libero legacy compaiono in una sezione «manuali» separata.
- Le voci sono raggruppate per **reparto** nell'ordine del percorso in negozio (FR-23); gli ingredienti «sempre in lista» compaiono sempre, con azione «Escludi dalla lista» (FR-28/29).

### Impostazioni

- Raggiungibile dall'icona ingranaggio nella app bar; **non** fa parte della barra a quattro voci.
- Sezioni: **Pianificazione** (default commensali, inizio settimana) · **Cataloghi** (Vocabolario portate) · **Dispositivi** (Pairing, Sincronizzazione) · **Lingua** (IT/EN/DA).

## 5. Connessioni trasversali

- Il **Catalogo piatti** è riusato dalla Selezione piatto del Piano: stessa lista, in modalità a scelta multipla.
- Il **Selettore ingrediente** (typeahead con anti-duplicati) è riusato ovunque si compongano i piatti, per l'aggiunta manuale dal catalogo nella Lista (FR-13) **e**, in selezione multipla e senza creazione, per scegliere gli ingredienti in «Cosa posso fare?» (FR-38).
- Il **Piano** alimenta la **Lista**: la lista si deriva dal piano tramite riscalo (base 4 → commensali) e aggregazione per ingrediente di catalogo.
- Gli ingredienti **«sempre in lista»** (Ingredienti) confluiscono nella Lista indipendentemente dal menu (FR-28).
- Le **Impostazioni** forniscono i valori predefiniti usati altrove (commensali, inizio settimana) e la lingua dell'interfaccia.

## 6. Localizzazione (lingua IT/EN/DA)

- **Interfaccia (L1)**: tutte le stringhe UI sono tradotte in italiano, inglese e danese. Il selettore lingua è in Impostazioni; il cambio è a caldo (nessun riavvio). La lingua è una preferenza **per-dispositivo, non sincronizzata**: due telefoni dello stesso household possono usare lingue diverse.
- **Contenuti seed (L2)**: i nomi di ingredienti e piatti pre-caricati (seed) sono risolti alla **lingua corrente al momento della visualizzazione** (non memorizzati per-lingua). Cambiando lingua, i nomi seed si ritraducono in tempo reale. Rinominare una voce seed la «scollega» dalla traduzione automatica; le voci create dall'utente restano nella lingua digitata. L'identità per l'aggregazione della lista è l'UUID, mai il nome: cambiare lingua non può fondere o spezzare righe della lista.
- **Numeri e date** sono locale-aware (virgola/punto decimale, nomi di giorni e mesi tramite `intl`).

## 7. Registro delle decisioni di design

- Nell'Editor le quantità sono sempre in base 4; i commensali reali si impostano nel Piano (separazione dei due momenti).
- La **portata** è singola e facoltativa; **difficoltà** e **tempo** sono scale ordinate facoltative (FR-14). I vecchi tag «attributo» sono archiviati in DB ma non più mostrati nella UI.
- Il campo **Ricetta URL** è facoltativo; l'apertura è consentita solo a URL http/https validi (nessun `javascript:`/`data:`/`file:`).
- L'unità appartiene all'ingrediente ed è bloccata dopo l'uso: si modifica la quantità, non l'unità.
- Ingrediente «quanto basta»: nessuna quantità, non riscalato.
- **Lista globale a due strati**: righe generate (ricalcolabili) e strato manuale (persistente, globale); override reversibile; **rigenerazione sempre automatica e invisibile** (l'opzione utente di rigenerazione è stata rimossa in v0.7).
- **Nascondi spuntati** è un filtro di vista per-dispositivo (imbuto), non cancella le spunte; **Reset spesa** azzera spunte ed esclusioni ricorrenti per iniziare un nuovo ciclo.
- Lo **storico lista** (occhio) è un registro append-only delle aggiunte/rimozioni manuali, con snapshot di nome/quantità e cap di retention.
- «Copia settimana precedente» copia piatti e commensali, non la lista.
- La lista è raggruppata per reparto del supermercato nell'ordine del percorso in negozio; il reparto è un campo facoltativo dell'ingrediente (elenco fisso). Gli ingredienti senza reparto compaiono in coda sotto «Senza reparto»; «Altro» è un reparto selezionabile.
- Eliminazioni protette quando una voce è in uso; unione doppioni solo a parità di unità.
- **«Cosa posso fare?»** è una modalità del Catalogo piatti, non una sezione: si decide cosa cucinare con gli stessi filtri di sempre. Il confronto è **binario** (niente quantità) e **ignora i q.b.**, che contano sempre come disponibili. La selezione è **effimera**: né salvata né sincronizzata, perché una lista salvata di «cosa ho in casa» sarebbe una dispensa, e la gestione dispensa è fuori ambito.

## 8. Punti aperti residui

- Rimozione di una portata in uso: **protetta** (bloccata se in uso, mostra il conteggio), coerente con FR-17.
- Obbligatorietà della portata: **facoltativa** (decisione di prodotto).
- ~~Ordinamento della lista per reparto.~~ → Risolto: campo `category` nullable, elenco fisso di reparti, raggruppamento nella lista (FR-22/23).
- ~~«Copia settimana» su una settimana non vuota.~~ → Risolto: l'utente sceglie tra sostituisci e aggiungi (FR-19).
- ~~Ordine dei tab e collocazione della gestione ingredienti.~~ → Risolto: barra a quattro voci Ingredienti·Piatti·Piano·Lista (FR-23).

---

## Changelog

| Versione | Data | Modifiche |
| --- | --- | --- |
| **v1.0** | 17 giugno 2026 | Versione iniziale. |
| **v1.1** | 20 giugno 2026 | Schermata Lista: raggruppamento per reparto (FR-22). Gestione ingredienti: reparto. §6/§7 aggiornati. Riferimenti a Requisiti v0.5. |
| **v1.2** | 14 luglio 2026 | Allineamento allo stato attuale dell'app e ai **Requisiti Funzionali v0.8**. **Navigazione**: barra a **quattro voci** (Ingredienti·Piatti·Piano·Lista, FR-23), Impostazioni fuori dalla barra; Ingredienti promosso a sezione di primo livello. **Piatti**: difficoltà/tempo e Ricetta URL nell'editor, filtri e «da quanto non lo facciamo» (FR-14/15/24/25). **Piano**: «Sorprendimi» e Storico settimane (FR-26/27/30). **Lista**: diventa **globale** su tutte le cene future, rigenerazione automatica e invisibile (rimosso l'avviso «Aggiorna» e l'impostazione relativa), aggiunta manuale dal catalogo (FR-13), nascondi spuntati (FR-32/33), storico/audit log (FR-34), reset spesa (FR-31), ricorrenti «sempre in lista» (FR-28/29). Nuova **§6 Localizzazione** (IT/EN/DA, nomi seed a display-time). File rinominato `v1.1 → v1.2`. |
| **v1.2.1** | 28 settembre 2026 | **Piatti**: nuova modalità **«Cosa posso fare?»** del Catalogo (FR-38, Requisiti 0.8.3). Nuova riga in §3, flusso in §4, riuso del Selettore ingrediente in selezione multipla senza creazione (§3, §5), decisione di design in §7. Filtro per sorgente (FR-35) aggiunto alla riga del Catalogo in §3. Nome file invariato. |
