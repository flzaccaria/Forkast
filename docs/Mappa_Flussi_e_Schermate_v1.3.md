# Mappa dei flussi e delle schermate — App Menu Settimanale & Lista della Spesa (Forkast)

*v1.3 • 9 ottobre 2026 • Complementare ai Requisiti Funzionali v0.8 (0.9.1)*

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
| Piatti | Catalogo piatti | Vista **Miei · Preferiti · Tutti** in testa; elenco con chip portata/difficoltà/tempo e «da quanto» (solo se pianificato), stella sulla riga; ricerca per nome, filtri portata/difficoltà/tempo/sorgente | FR-1, 15, 24, 25, 35, 39, 41 |
| Piatti | «Cosa posso fare?» (modalità del catalogo) | Ingredienti che si hanno (chip rimovibili) al posto della ricerca; piatti ordinati per copertura con «Manca N» espandibile; filtri del catalogo e vista in AND; «Pianifica…» su ogni risultato; selezione effimera | FR-38, 43 |
| Piatti | **Scheda piatto** (sola lettura) | Nome, chip con la sorgente, «da quanto», ingredienti in base 4 («Le quantità sono per 4 persone»), «Apri la ricetta originale»; stella; azioni «Pianifica…» e «Modifica» | FR-40, 41, 43 |
| Piatti | Foglio «Pianifica per…» | Le 7 sere della finestra del Piano con i piatti già presenti; sere passate non selezionabili; avanti di settimana in settimana | FR-20, 40 |
| Piatti | Editor piatto | Nome, portata, difficoltà, tempo, Ricetta URL, ingredienti in base 4, q.b. Si raggiunge da «Modifica» nella scheda, o dal «+» per un piatto nuovo. «Salva» nell'app bar **e** in una barra fissa in basso | FR-1, 2, 3, 6, 14 |
| Piatti | Selettore ingrediente | Ricerca nel catalogo condiviso (typeahead); creazione nuova voce con controllo anti-duplicati; in «Cosa posso fare?» selezione multipla, senza creazione | FR-3, 4, 13, 38 |
| Piano | Piano settimanale | Settimana di cene (frecce ‹ › e **swipe orizzontale** sul corpo); copia settimana precedente; «Sorprendimi» (con foglio dell'ambito Miei/Preferiti/Tutti) / «Annulla»; storico | FR-7, 9, 19, 20, 26, 27, 30, 42 |
| Piano | Cena del giorno | Commensali per serata (default sovrascrivibile) e piatti | FR-8, 9 |
| Piano | Selezione piatto | Selezione multipla con gli strumenti del catalogo: stessa vista Miei/Preferiti/Tutti, stesso foglio filtri, stesse righe (chip, «da quanto») | FR-7, 15, 41 |
| Piano | Storico settimane | Settimane passate, sola lettura (giorni, piatti, commensali) | FR-30 |
| Lista | Lista della spesa (globale) | Voci aggregate per reparto (percorso negozio), riscalo, q.b., spunte (**tap sulla riga**, con «Annulla» in snackbar; **pressione lunga** per modificare), nascondi spuntati; schermo acceso mentre è a schermo | FR-10, 11, 12, 21, 22, 23, 32, 33, 44, 45 |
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

- Catalogo piatti → **Scheda piatto** (tocca un piatto) → **«Modifica»** → Editor piatto. Il «+» del catalogo apre direttamente l'Editor di un piatto nuovo (FR-40).
- In testa al catalogo, sotto la ricerca: **Miei · Preferiti · Tutti** (FR-41). Default «Miei»: piatti di famiglia, creati a mano, con sorgente «famiglia» e preferiti; le ricette importate stanno in «Tutti». La scelta resta sul dispositivo ed è la stessa della Selezione piatto del Piano. Se la vista scelta non trova niente ma «Tutti» sì, compare **«Cerca in tutti»**.
- Sulla riga: nome, chip portata/difficoltà/tempo, «da quanto» **solo** se il piatto è stato pianificato (FR-39), e la **stella** al posto del chevron (FR-41). La sorgente non è sulla riga: sta nel foglio filtri e nella scheda.
- **Scheda piatto** (sola lettura): stella e «Modifica» in alto; «Apri la ricetta originale» in evidenza se c'è un link valido; ingredienti in base 4. Il pulsante **«Pianifica…»** apre il foglio «Pianifica per…» → si tocca una sera → snackbar «Pianificato per …»; il piatto compare nel Piano con i commensali predefiniti.
- Editor piatto → Selettore ingrediente («+ aggiungi ingrediente»), che consente di creare una nuova voce di catalogo con avviso anti-duplicati.
- Filtri del catalogo: portata, difficoltà, tempo, sorgente (FR-15/35). Ordinamento «Meno recenti» (FR-24/25).
- Nell'editor: portata (singola, facoltativa), difficoltà e tempo (scale facoltative), campo **Ricetta URL** (apertura in browser esterno solo per http/https validi). «Salva» sta nell'app bar **e** in una barra fissa in basso, nella zona del pollice; i campi quantità selezionano tutto al fuoco.
- Ritorni: il Selettore conferma e torna all'Editor; l'Editor salva e torna alla Scheda (o al Catalogo, per un piatto nuovo); se il piatto è stato eliminato dall'Editor, anche la Scheda si chiude.
- **«Cosa posso fare?»** (FR-38): un chip nella barra del Catalogo attiva la modalità, e toccarlo di nuovo la chiude. È una modalità del Catalogo, non una schermata a parte.
  - All'ingresso si apre subito il **Selettore ingrediente** in selezione multipla, senza «crea nuovo»: si conferma con «Aggiungi (N)».
  - Al posto della ricerca per nome compaiono i **chip degli ingredienti scelti** (✕ per toglierli) e «Aggiungi ingrediente». I chip degli ingredienti q.b. sono attenuati: non contano.
  - La lista mostra i piatti che usano almeno uno degli ingredienti, **ordinati per copertura**. Ogni riga mostra «Hai tutto», oppure «N di M ingredienti · Manca/Mancano K», che si espande nei nomi dei mancanti.
  - I **filtri** del Catalogo e la vista Miei/Preferiti/Tutti valgono anche qui. «Ordina per» sparisce dal foglio filtri, perché l'ordine è la copertura.
  - Tap su un piatto → **Scheda piatto**, con gli ingredienti che hai marcati da una spunta. Al rientro la selezione è intatta.
  - **«Pianifica…»** (sulla riga di ogni risultato e nella scheda, FR-43) → foglio «Pianifica per…» → una sera. Il piatto va nel Piano e, nella Lista, gli ingredienti **di quel piatto** che hai sono già **spuntati**: con l'imbuto di default restano visibili solo quelli da comprare. Un ingrediente che hai ma che serve **anche** a un'altra cena già pianificata resta da comprare, e la snackbar lo dice.
  - Uscendo dalla modalità la selezione si **azzera**: non è salvata né sincronizzata. Anche **cambiare tab** chiude la modalità: tornando su Piatti si ritrova il catalogo normale.

### Piano

- La griglia mostra la **finestra di calendario** di 7 date consecutive che parte dal giorno di «Inizio settimana» (FR-20 v0.8.2): con inizio ≠ lunedì è a cavallo di due settimane ISO, le date sono sempre crescenti. Intestazione = intervallo della finestra + numero della settimana ISO del suo lunedì.
- Piano settimanale → Cena del giorno (tocca un giorno; la cena appartiene alla SUA settimana ISO, anche quando la finestra ne attraversa due).
- Cena del giorno → Selezione piatto («+ aggiungi piatto»): righe a scelta multipla con gli strumenti del Catalogo (vista Miei/Preferiti/Tutti, foglio filtri, chip e «da quanto»); niente «Cosa posso fare?».
- «Copia la settimana precedente» dal Piano — in evidenza quando la finestra mostrata è vuota; a finestra non vuota l'utente sceglie **sostituisci** o **aggiungi** (FR-19). Copia la finestra precedente (7 giorni indietro) su quella mostrata, giorno per giorno.
- «Sorprendimi» apre un piccolo foglio: **Miei** (default), **Preferiti** o **Tutti** (FR-42; l'ultima scelta resta marcata). Toccando una voce riempie i giorni vuoti della **finestra mostrata** con un piatto ciascuno, da quell'ambito (FR-26/27); «Annulla» rimuove i piatti auto-assegnati dai soli giorni mostrati.
- Icona storico nell'intestazione settimana → Storico settimane (sola lettura, FR-30; per settimane ISO lun→dom, indipendente dall'inizio settimana).
- **Swipe orizzontale sul corpo** della griglia: settimana successiva (a sinistra) o precedente (a destra), esattamente come le frecce ‹ ›. Sul corpo e non dal bordo: lì vive l'«indietro» di iOS.

### Lista

- La **Lista è globale** e unica per household: aggrega **tutte le cene future** (giorni pianificati con data ≥ oggi) e si aggiorna da sola con il passare dei giorni. Non c'è navigazione per settimana.
- **Gesti sulle righe (FR-44)**: **tap = spunta** (la casella fa lo stesso). Con l'imbuto su «nascondi» (default) la riga sparisce e una snackbar «✓ nome — **Annulla**» la ritira con un tocco. **Pressione lunga** = foglio di modifica (quantità, rimuovi, escludi ricorrente, ripristina). Una riga rimossa non si spunta: il tocco apre il foglio, dove sta «Ripristina».
- **Schermo acceso (FR-45)** finché la Lista è la tab a schermo e l'app è in primo piano; si rilascia cambiando tab o in background.
- **Rigenerazione automatica e invisibile** (FR-21): quando il piano (o l'orizzonte «oggi») diverge dallo snapshot salvato, le righe generate si rigenerano in silenzio — nessun avviso «Aggiorna», nessuna azione utente. Lo strato manuale (spunte, override, voci manuali, esclusioni ricorrenti) persiste.
- Toolbar in alto: **imbuto** (mostra/nascondi spuntati, FR-32/33), **occhio** (storico lista / audit log, FR-34), menu overflow → «Reset spesa» (azzera spunte ed esclusioni ricorrenti, FR-31).
- «+ aggiungi voce» apre il selettore ingrediente **dal catalogo** (FR-13): una voce riferita al catalogo confluisce nell'aggregazione generata (raggruppata per reparto, somma con eventuali righe di piano/ricorrenti); solo le voci di testo libero legacy compaiono in una sezione «manuali» separata.
- Le voci sono raggruppate per **reparto** nell'ordine del percorso in negozio (FR-23); gli ingredienti «sempre in lista» compaiono sempre, con azione «Escludi dalla lista» (FR-28/29).

### Impostazioni

- Raggiungibile dall'icona ingranaggio nella app bar; **non** fa parte della barra a quattro voci.
- Sezioni: **Pianificazione** (default commensali, inizio settimana) · **Cataloghi** (Vocabolario portate) · **Dispositivi** (Pairing, Sincronizzazione) · **Lingua** (IT/EN/DA).

## 5. Connessioni trasversali

- Il **Catalogo piatti** e la **Selezione piatto** del Piano condividono la vista Miei/Preferiti/Tutti (una sola preferenza del dispositivo), il foglio filtri e la riga piatto (FR-15/41).
- Il foglio **«Pianifica per…»** porta dal Catalogo al Piano senza passare dal tab Piano (FR-40), e — da «Cosa posso fare?» — fino alla Lista, con le spunte di ciò che si ha (FR-43).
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

- **Ergonomia touch** (FR-44/45): nella Lista il gesto frequente (spuntare) ha tutta la riga, quello raro (modificare) una pressione lunga; la snackbar «Annulla» è parte del gesto, perché gli spuntati sono nascosti di default e un tocco involontario farebbe sparire la voce. Lo schermo resta acceso solo con la Lista in primo piano. Niente densità compatta: i bersagli restano quelli di default.
- **Catalogo a scala** (FR-39…43, con ~4k ricette): toccare un piatto **consulta**, modificarlo è un'azione voluta («Modifica»). La vista di default è **«Miei»**, non il ricettario intero. La **stella** è un dato del nucleo (sincronizzata), la vista una preferenza del dispositivo. «Miei · Preferiti · Tutti» è un controllo unico a tre voci, non un interruttore più un chip: i preferiti stanno sempre dentro «Miei». «Cosa posso fare?» si chiude **pianificando**, non aggiungendo voci manuali, che si sommerebbero alle righe generate (motivo completo nei Requisiti §16).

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
| **v1.3** | 9 ottobre 2026 | **Catalogo a scala** (FR-39…43, Requisiti 0.9.1). Nuove schermate in §3: **Scheda piatto** in sola lettura e foglio **«Pianifica per…»**. **Piatti**: tap su un piatto → Scheda → «Modifica» → Editor (il «+» resta diretto all'Editor); vista **Miei · Preferiti · Tutti**; stella sulla riga; riga senza «mai» né sorgente. **«Cosa posso fare?»**: tap → Scheda, «Pianifica…» sui risultati con spunta in Lista di ciò che si ha. **Piano**: Selezione piatto alla pari del Catalogo; foglio dell'ambito per «Sorprendimi». §5 e §7 aggiornati. File rinominato `v1.2 → v1.3`. |
| **v1.3.1** | 10 ottobre 2026 | **Ergonomia touch** (FR-44/45, Requisiti 0.9.2). **Lista**: tap sulla riga = spunta con «Annulla» in snackbar, pressione lunga = modifica, righe più alte, schermo acceso mentre è a schermo. **Piatti**: «Salva» anche in una barra in basso nell'Editor; campi quantità con selezione al fuoco. **Piano**: swipe orizzontale fra le settimane. §3, §4, §7 aggiornati. Nome file invariato. |
