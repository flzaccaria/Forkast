# Smoke set automatizzato

Automazione dei casi **SM-1 … SM-16** di `docs/Forkast_Browser_Test_Suite.md`.
La checklist manuale resta la fonte di verità: qui c'è la parte che conviene far
girare da sola a ogni deploy.

Due file di test, in ordine di esecuzione (`workers: 1`, niente parallelismo):

- **`smoke.spec.ts`** — SM-1…SM-14 + BT-06/07/08, una sessione singola.
- **`pairing.spec.ts`** — SM-15/SM-16 (04/08/2026): **due browser context**
  nella stessa run = due device veri. A fa bootstrap e genera il codice, B lo
  redime via deep-link `?code=`, poi si verifica la propagazione dei dati nei
  due sensi **senza mai ricaricare la pagina** (il reload maschererebbe il
  bridge PowerSync→drift muto — il "devo refreshare per vederlo"). Automatizza
  BT-53/53b/53c/53d/53e/54, cioè l'intera classe dell'incidente del 04/08:
  pairing rotto dal v0.7.1, coda avvelenata post-pairing, livelock del
  ri-seed, reattività cross-device. L'household appaiato che lascia ha 2
  membership + marker `[QA]`: `scripts/cleanup_qa_households.sql` lo accetta
  (predicato "≤ 2 membership", alzato apposta).

> **Stato al 29/09/2026: SM-15 e SM-16 verdi** (4,8 min in tutto, run
> locale contro l'app pubblicata). Da agosto SM-16 cadeva su due cose che
> non erano la reattività: un **selettore** (`attendiDownloadFermo` cercava un
> nodo che *cominciasse* per "Download", ma dal 10/08 Flutter fonde le righe
> del pannello Sincronizzazione in un unico `group`) e il **primo avvio da ~5
> minuti**, che era quasi tutto una query del catalogo Ingredienti (LEFT JOIN
> che non poteva usare l'indice di PowerSync — vedi CLAUDE.md). La nota qui
> sotto resta come storia del caso.
>
> **Stato al 04/08/2026**: **SM-15 verde** e stabile (~50 s, otto run
> consecutivi). **SM-16 ancora rosso**: è la riproduzione di un problema
> aperto — una modifica fatta su un device non compare sull'altro senza
> ricaricare la pagina. Una causa è stata trovata e corretta (il throttle del
> fallback in `database.dart` *scartava* le notifiche invece di rimandarle) e
> una causa auto-inflitta è stata rimossa (`DELETE FROM ps_crud` al pairing,
> che lascia il client PowerSync a non applicare più checkpoint), ma il caso
> non è ancora verde: va rieseguito sulla build senza purge e, soprattutto,
> **verificato su due telefoni veri** — dove non ci sono due import da 30k
> righe che si contendono la macchina. Non silenziare il caso: è l'unica
> copertura automatica di quel comportamento.
>
> **Aggiornamento 05/08/2026**: il rosso della sera del 04/08 ("Curcuma mai
> arrivata, dopo il reload non c'è → bug di SCRITTURA/SYNC") era un **verdetto
> falso del test, non un bug dell'app**: il gate `attendiCodaVuota`
> false-passava e l'ingrediente era semplicemente in coda dietro ~30k righe
> dell'import FR-36. Ci sono voluti **due giri** per toglierlo di mezzo, e
> valgono entrambi come lezione:
>
> 1. Il gate filtrava i nodi con `hasText: /Upload/` e faceva
>    `.toContain('Inattivo')` sul join. I contenitori `flt-semantics`
>    concatenano l'intera schermata, quindi il match scattava sull'"Inattivo"
>    della riga **Download** con l'upload ancora "In corso…". Nello stesso run
>    `statoSync` tornava sempre `[]`, perché cercava foglie `^Inattivo$` che
>    non esistono: le ListTile fondono titolo e valore in un nodo unico
>    ("Upload\nInattivo"). Corretti entrambi — ma il caso è restato rosso.
> 2. Letta **correttamente**, la riga Upload lampeggia comunque su "Inattivo"
>    tra un batch HTTP e l'altro: il gate passava nella pausa, e una riconferma
>    a 4 s non bastava a vederlo. La diagnosi arricchita (stato sync del
>    **mittente**, non solo di chi legge) l'ha fotografato: al fallimento A
>    aveva Upload **In corso…** e B Upload Inattivo — cioè chi legge stava
>    benissimo e chi scrive non aveva ancora spedito.
>
> **Il flag `uploading` dell'SDK descrive il singolo batch, non la coda**: come
> oracolo di "ho finito di caricare" non è affidabile, e il pannello
> Sincronizzazione non va usato come gate. Oggi `attendiCodaVuota` misura la
> **rete** — nessuna scrittura REST (`POST`/`PATCH`/`DELETE` su `/rest/v1/`)
> per 30 s consecutivi, letta dalle response che il fixture già registra per
> context. Il pannello resta solo come diagnostica nel messaggio d'errore.
>
> 3. E anche così **non basta da solo**: il silenzio di rete è ambiguo — vuol
>    dire "ho finito di caricare" *oppure* "non ho ancora cominciato". Il primo
>    avvio ha **due fasi** e il gate sulla coda copre solo la seconda: durante
>    i ~134 s in cui l'import FR-36 scrive in locale le scritture REST sono
>    poche, il gate passa in 30 s e consegna al test un'app col worker SQLite
>    saturo. Sintomo nel run successivo: il form ingrediente aperto, il nome
>    già digitato **e visibile nello snapshot**, e il salvataggio che non
>    completa in 15 s. Per questo `waitForRecipeImport` — tolto il 04/08 come
>    "fragile e senza garanzie aggiunte" — **è stato rimesso, prima** del gate
>    sulla coda: prova che l'import ha finito di SCRIVERE, mentre
>    `attendiCodaVuota` prova che la coda ha finito di CARICARE. Servono
>    entrambi, in quest'ordine.
> 4. Ma il gate sull'import va messo **solo su A**. Su B l'import non avviene
>    proprio: dopo il redeem la membership di B punta all'household di A,
>    quindi `stillCurrent()` in `main.dart` è falso e l'intera catena
>    seed/import viene saltata (riparte al prossimo avvio). Le ricette
>    arrivano a B **solo in sync-down**, cioè dopo che A ha importato *e*
>    caricato ~30k righe: aspettarle su B significa aspettare la catena più
>    lenta del sistema, ed è **circolare** col gate sulla coda che segue. È
>    così che il passo è morto a 600 s (05/08) e a 420 s il 04/08 — ed è il
>    motivo per cui allora era stato tolto del tutto invece che ristretto ad A.
>
> Ordine finale: `waitForRecipeImport(A)` → coda di A vuota (finché è piena
> PowerSync non applica checkpoint e B non può ricevere nulla) → coda di B
> vuota.

## Perché esiste

Il protocollo della suite manuale dice "sempre in una finestra **incognito
nuova**", perché lo store locale PowerSync (OPFS `drift_db/forkast.db` quando
`crossOriginIsolated` è `true`) si trascina stato tra i deploy e maschera i bug
del primo sync. In pratica quel requisito è fragile: dipende dal ricordarsene, e
azzerare lo store a mano non è nemmeno sempre possibile — se l'app è aperta,
OPFS è lockato e `removeEntry()` fallisce con `NoModificationAllowedError`.

Con Playwright il problema sparisce per costruzione: `browser.newContext()` è un
profilo vuoto — niente OPFS, niente service worker, niente token Supabase in
`localStorage`. Ogni run fa un bootstrap household vero, che è esattamente ciò
che BT-01 / SM-5 / SM-6 vogliono osservare.

In più diventano assert invece che valutazioni a occhio:

| Prima (manuale) | Ora |
| --- | --- |
| SM-1: lancia un `Invoke-WebRequest` e guarda gli header | `expect(h['cross-origin-opener-policy']).toBe('same-origin')` |
| SM-2: apri la console e digita `crossOriginIsolated` | `expect.poll(...).toBe(true)` |
| SM-3: cerca il worker nella tab Network e valuta se resta pending | assert sullo status delle response raccolte |
| SM-6: "zero 400" leggendo la Network a occhio | assert su tutte le `/rest/v1/ingredient` |

## Uso

```bash
cd test/browser
npm install
npx playwright install chromium

# FORKAST_URL è obbligatorio: il deploy da testare (la TUA istanza — ogni run
# crea un household sul progetto Supabase dietro quell'URL). Senza, la suite
# non parte e lo dice.
export FORKAST_URL=https://forkast.<subdomain>.workers.dev/
npm test                    # batch ricette a campione (se il deploy ne ha uno)
FORKAST_SEED=completo npm test   # batch ricette completo: volume reale
npm run test:headed         # per vedere cosa succede
npm run report              # report HTML
node report.mjs > smoke.md  # markdown da incollare nella checklist
```

`report.mjs` produce anche la riga già formattata per la tabella **"Storico
esecuzioni"** in fondo a `docs/Forkast_Browser_Test_Suite.md`.

## In CI

`.github/workflows/browser-smoke.yml`. Il riassunto finisce nello step summary
della run; trace, video e screenshot dei fail restano come artefatto per 14
giorni.

Trigger: `workflow_run` sul workflow `Deploy web to Cloudflare Workers` — gira
dopo ogni deploy **riuscito** — più `workflow_dispatch` per i lanci a mano
(Actions → "Browser smoke set" → Run workflow, con URL, pulizia e volume dei
dati parametrizzabili). Calibrazione chiusa, prima run in CI verde.

Non blocca il deploy — a quel punto è già avvenuto. Serve a dirti di guardare.

Note sulla meccanica del workflow, per non "semplificarle" via:

- Lo step del test ha `continue-on-error: true` e il gate è lo step finale
  **"Esito"**. Per questo `report.mjs` esce 0 anche coi fail: altrimenti
  avresti due step rossi per lo stesso fallimento e il summary marcato come
  errore. Con `--fail-on-error` torna a fare da gate (utile in locale).
- `npm ci` **senza** fallback su `npm install`: `package-lock.json` è
  committato apposta. Un fallback silenzioso rimetterebbe in gioco una versione
  di `@playwright/test` diversa da quella per cui `playwright install` ha
  scaricato i browser, e quel mismatch si manifesta come test rossi, non come
  errore di installazione.

## Il punto delicato: Flutter CanvasKit

Forkast è Flutter web con CanvasKit: il DOM visibile è un `<canvas>`, quindi di
default **non c'è niente da selezionare**. Flutter espone un albero semantico
(`<flt-semantics aria-label="…">`) solo quando rileva una tecnologia assistiva,
e il trigger è un click sul bottone nascosto `<flt-semantics-placeholder>`.

`fixtures/forkast.ts` → `enableSemantics()` lo cerca ricorsivamente anche negli
shadow root, lo clicca e aspetta che compaiano nodi `flt-semantics`. Da lì in poi
`getByRole` / `getByLabel` / `getByText` funzionano normalmente.

**Se una versione di Flutter cambia quel markup, è l'unico punto da aggiornare.**
Il fallimento è esplicito e con un messaggio che lo dice, non un timeout muto.

## Volume dei dati: campione o completo (10/10/2026)

> **Deploy senza batch (17/10/2026).** Il batch generato non è più nel repository, quindi una build fatta dal
> repository (CI compresa) non ne ha: l'app non lo trova nell'`AssetManifest` e non importa nulla. La suite se
> ne accorge da sola (`isRecipeBatchCsv`: l'URL del CSV restituisce `index.html` con 200, perché il Worker serve
> la SPA per ogni path mancante), non installa le route, `waitForRecipeImport` ritorna subito e il summary dice
> **«nessun batch ricette nel deploy»**. `FORKAST_SEED` conta solo per un deploy che **include** un batch.
> Il resto di questa sezione descrive quel caso.

Un profilo vergine importa il batch ricette FR-36: **3.961 ricette e ~42.000 righe ingrediente**. Quelle righe
passano da PowerSync più volte — upload e replica, sync-down su ogni dispositivo (due in `pairing.spec.ts`),
e di nuovo quando la pulizia cancella l'household — e pochi run bastavano a esaurire la quota del piano Free.

Per questo **di default l'app riceve un campione**: 4 ricette per fonte (`RICETTE_PER_FONTE`), 12 in tutto,
~155 righe ingrediente. Come funziona (`fixtures/campione.ts`, collegato in `openApp`):

- `context.route()` intercetta i due CSV dell'import (`assets/assets/import_ricette*.csv`), scarica quelli
  **veri del deploy** e risponde con il sottoinsieme. L'app non cambia, nessun interruttore è raggiungibile in
  produzione, e l'household resta vero: bootstrap, catalogo e piatti di famiglia sono quelli di sempre.
- Le ricette si scelgono **per hash del `seed_key`**, per sorgente: sempre le stesse finché il batch spedito non
  cambia, così un rosso si riproduce rilanciando. Non a caso, per lo stesso motivo.
- ⚠️ **I due CSV vanno filtrati insieme.** Il validatore dell'import rifiuta le righe ingrediente di una ricetta
  assente dal batch ("ricetta sconosciuta") e `importRecipesSafely` ingoia l'eccezione: un filtro sul solo
  primo file importerebbe zero ricette senza un messaggio. Se il campione si rompe, `waitForRecipeImport`
  fallisce citando la causa invece del generico "catalogo instabile".
- `waitForRecipeImport` aspetta l'ultima ricetta **del batch di questo run**, letta dal CSV del deploy (non
  più dalla copia locale): vale per entrambe le modalità.
- Il service worker della build (Flutter 3.44) si disinstalla da solo e non ha un handler `fetch`, quindi non
  scavalca le route. Se una release di Flutter tornasse a un worker che serve gli asset dalla cache, le route
  non vedrebbero le richieste e l'app importerebbe il batch completo: il log `[seed]` e i tempi lo
  mostrerebbero subito (servirebbe `serviceWorkers: 'block'` nel context).

**Il volume reale si riaccende senza toccare codice**, ed è il punto del flag:

| dove | come | quando |
| --- | --- | --- |
| variabile di repository `BROWSER_SMOKE_SEED` | Settings → Secrets and variables → Actions → Variables: `completo` o `campione` | decide il run automatico dopo ogni deploy (senza variabile: campione) |
| input `seed` del lancio manuale | Run workflow → `completo` | un singolo run a volume reale, senza cambiare il default |
| `FORKAST_SEED` | `FORKAST_SEED=completo npm test` | riprodurre in locale un problema di volume |

Un valore diverso da `campione`/`completo` è un errore, non un default: un refuso non deve produrre un run
economico spacciato per un run a volume reale. Il summary del run dichiara la modalità, e la riga per
"Storico esecuzioni" la riporta.

⚠️ **Il campione non è un tetto e non va usato per far tornare verde la suite.** È il volume che a luglio ha
fatto emergere quattro bug veri (sezione sotto). Si lancia un run completo prima dei rilasci che toccano
query, stream, import o sync, e ogni volta che l'app "sembra lenta"; finché il flag è su `completo`, ogni run
consuma la quota come prima — si accende per qualche run, poi si rispegne. Offline e a costo zero,
`import_recipes_test` importa un batch vero se è presente in locale in `assets/` (altrimenti lo salta,
dicendolo) e `powersync_query_plan_test` gira sul batch sintetico: i piani di SQLite non dipendono dal volume,
perché nessuno esegue `ANALYZE`.

## Stato dopo il batch ricette FR-36 (31/07/2026) — **16/16 verdi sul batch COMPLETO**

> Dal 10/10/2026 questo è il comportamento della modalità **completo** (sezione sopra): di default la suite gira
> su un campione e i tempi qui sotto non si applicano.

Ogni run parte da un profilo vergine — è il punto della suite — quindi **importa l'intero batch di ricette**:
2.810 piatti e ~27.600 righe ingrediente, che poi finiscono nella coda di upload verso Supabase.

Per qualche giorno il batch è stato **tagliato** a 1.537 ricette (`--max-per-portata 300`) perché la suite era
inutilizzabile. Il taglio è stato poi **annullato**: la lentezza non era il volume, erano quattro difetti veri
dell'app che il volume rendeva solo visibili.

| batch | run | casi verdi |
| --- | --- | --- |
| 2.810 ricette, prima dei fix | 7,5 min | 7/16 |
| 1.537 ricette (tetto), prima dei fix | ~3,4 min | 11/16 |
| 1.537 ricette + fix | 1,7 min | 16/16 |
| **2.810 ricette (spedito) + fix** | **~3,4 min** | **16/16** |

**La lezione, non il numero:** tagliare i dati aveva spostato tre casi da rosso a verde senza correggere niente.
Se la suite torna rossa qui, si cerca il bug — non si rimette il tetto.

I quattro difetti, tutti trovati partendo da SM-10 (vedi BT-260/261/262/204 nella suite manuale):

1. **`PlanRepository` leggeva l'household con `getSingle()`.** `ensureHousehold` (bootstrap.dart) non scrive
   household e membership in locale: le crea `bootstrap_household()` lato server e arrivano via sync-down.
   Fra la RPC e il primo checkpoint la riga **non c'è**, e la finestra al primo avvio è lunga perché nella
   coda di upload c'è anche tutto il batch ricette. Effetti: la schermata cena restava sullo spinner per
   sempre (`ensurePlanDay` → `defaultGuests` → `Bad state: No element`) — cioè il fallimento di SM-10 — e il
   Piano perdeva il giorno di inizio settimana con un'eccezione asincrona non catturata, **che era il
   `pageerror: Error` "ancora da identificare" annotato per giorni**. Ora entrambe degradano sui default di
   schema. Regressione: `plan_repository_test`, gruppo "household non ancora sincronizzato".
2. **`DishPickerScreen` passava la query allo stream creandolo dentro `build()`**: ogni tasto creava uno
   stream nuovo e `StreamBuilder` tornava a `hasData == false`, quindi il picker restava sullo spinner per
   tutta la digitazione. Stesso difetto già corretto in `DishesScreen`.
3. **`DayScreen` e `ListScreen` ricreavano i loro stream a ogni `setState`**: i piatti della cena
   lampeggiavano al cambio commensali, e la spesa spariva a ogni rigenerazione.
4. **`_ensureDay()` senza try/catch**: qualunque throw lasciava `_loading` a true per sempre. Ora l'errore è
   a schermo con un bottone Riprova — ed è così che la causa (1) è saltata fuori in un minuto invece che in
   un'altra sessione di tentativi.

Cosa serve sapere per non interpretare male un rosso:

- **`waitForRecipeImport()` è obbligatoria** prima di ogni caso che tocchi il catalogo Piatti (default 420 s), e
  **SM-7 alza il proprio timeout a 540 s**. Senza, il caso muore per timeout DEL TEST e il messaggio punta al
  posto sbagliato: la schermata mostra "Nessun piatto trovato" e sembra un difetto della ricerca.
- **I timeout sono TETTI, non previsioni**, e i numeri misurati sul batch completo sono questi:

  | cosa | misurato | limite |
  | --- | --- | --- |
  | import ricette (2.810) | ~134 s | 420 s (`waitForRecipeImport`) |
  | SM-5, upload dell'ingrediente nuovo | ~5 s | 300 s |
  | SM-7, piatto nuovo visibile nel catalogo | **~15 s** | 120 s |
  | run completa | ~3,4 min | 600 s per caso (config) |

  I 15 s di SM-7 sono il motivo per cui i 10 s originali non bastavano più: rientrando dall'editor il catalogo
  si ricrea (tre query su 2.810 piatti) mentre la coda di upload occupa ancora il worker SQLite. Il tempo reale
  viene **stampato a ogni run**, così un peggioramento si vede prima che il caso diventi rosso.
- ⚠️ **La variabile d'ambiente è `FORKAST_URL`, non `APP_URL`.** `APP_URL` è il `--dart-define` del build;
  passarlo a Playwright non dà errore, viene semplicemente ignorato e la suite gira **contro il deploy** —
  con l'aria di girare in locale. Sintomo tipico: i log parlano di un batch di ricette diverso da quello che
  hai appena costruito.

## Calibrazione — fatta (29/07/2026, riconfermata il 31/07/2026)

29/07: la suite è stata fatta girare contro il deploy — **16/16 verdi** (SM-13
incluso, dopo l'applicazione della migration `00024`).

31/07: rigirata su build locale con il batch FR-36 e i tre fix elencati sopra —
**16/16 verdi in 1,7 min, SM-14 compreso**. SM-14 (filtro per sorgente ricetta,
FR-35) era l'unico caso mai passato per la taratura: ora lo è, e passa senza
ritocchi ai locator (i chip del foglio filtri rispondono al `.or()`
`checkbox`/`button` già previsto).

⚠️ `freshness.spec.ts` **fallisce di proposito in locale**: verifica HSTS,
`Referrer-Policy` e `Permissions-Policy`, che li mette il Worker Cloudflare e non
un server statico di comodo. In locale si gira `smoke.spec.ts`; il freshness gate
si giudica solo contro il deploy.

Quello che la taratura ha insegnato sull'albero semantico di Flutter — è la
mappa da rileggere se una release di Flutter cambia il markup e mezza suite
diventa rossa:

| Cosa | Come appare davvero | Trappola |
| --- | --- | --- |
| Bottom nav | `tablist` con figli `tab` | **non** sono `button`: cercarli come tali finisce in timeout muto |
| FAB (`+`) | `role="button"` **senza nome accessibile** (i FAB non hanno `tooltip`) | l'helper `fab()` prende l'ultimo bottone senza testo |
| Frecce settimana, stepper commensali | idem, `IconButton` senza tooltip | si puntano per posizione: `[prev, next]`, `[−, +]` |
| Campi di testo | `<input>` figlio di un nodo semantico, **senza** nome accessibile: `labelText` non diventa `aria-label` | si puntano per indice |
| Scrivere in un campo | `typeInto()`: click reale + `pressSequentially` | `fill()` funziona **solo** sui campi con `autofocus`. Altrove il testo resta nel DOM, Flutter non lo vede e sparisce al primo rebuild: il sintomo è un salvataggio che dice "campo vuoto" su un campo pieno |
| Verificare che il testo sia ARRIVATO | la **conseguenza** dell'azione (il foglio che si chiude, il conteggio `Aggiungi (1)`, la riga che compare) | ⚠️ **`toHaveValue` non vale come prova**: legge l'`<input>` del DOM, non il `TextEditingController`. Quando l'input connection non è agganciata i due divergono, e l'assert passa mentre il framework ha il campo vuoto — è così che SM-16 è fallito l'08/08/2026, con lo snapshot che mostrava `textbox "Nome": "[QA] Curcuma 115455"` e il validatore che rifiutava il salvataggio. Per il form ingrediente usa `scriviNomeESalva()` (oracolo = chiusura del foglio, un solo retry, rumoroso nel log) |
| Righe dei cataloghi | `role="button"`, nome = testo della riga | la finestra della ListView monta poche righe: per vedere quella appena creata **bisogna cercare** |
| Righe del dish picker | `role="checkbox"` | non sono bottoni |
| Piatto dentro una cena, righe della Lista | nome esposto come `aria-label`, non come testo | `getByText`/`hasText` non li vedono → helper `semAny()` |
| Righe della Lista — gesti (FR-44, 10/10/2026) | il **tap** spunta la riga (con hide-checked di default la riga **sparisce** e compare la snackbar «✓ nome — Annulla»); il foglio di modifica è dietro una **pressione lunga** | un caso che vuole il foglio (quantità, rimuovi, escludi) **non** può fare `click()`: `locator.click({ delay })` non è una pressione lunga — serve `tap` con `touchscreen` tenuto premuto, oppure si passa dalla casella/dalla snackbar. Nessun caso dello smoke set apre il foglio oggi (SM-10/11 leggono soltanto) |
| «Salva» nell'editor piatto | **due** bottoni con quel nome: app bar e barra fissa in basso (T4, 10/10/2026) | `getByRole('button', { name: 'Salva' }).first()` resta quello dell'app bar (ordine geometrico, dall'alto); entrambi salvano. Il conteggio degli input di SM-7 (3 → 4) non cambia: la barra è un bottone |
| Snackbar | live region **fuori** dall'albero `flt-semantics` | si trova con `getByText`, non con un locator su `flt-semantics` |
| Riga di una ListTile con valore (es. Impostazioni → Sincronizzazione) | titolo e valore **fusi in un nodo unico** ("Upload Inattivo"), oppure foglie separate | i contenitori concatenano l'**intera schermata**: `filter({ hasText })` aggancia anche gli antenati, quindi un `.toContain(valore)` può passare grazie al valore di **un'altra riga** (il falso-verde di `attendiCodaVuota`, 04/08) e un match ancorato `^valore$` non aggancia mai niente (lo `statoSync` sempre `[]`). Leggere il nodo **più corto** che contiene il titolo |
| Conferma del dish picker | il nome contiene il conteggio: `Aggiungi (1)` | è il vero punto di sincronizzazione: esiste solo quando la selezione è arrivata al framework |
| Vista Piatti "Miei · Preferiti · Tutti" (FR-41, calibrata il 10/10/2026) | `SegmentedButton`: ogni segmento è un **`button`** col nome della vista ("Preferiti" senza l'icona stella) | helper `scegliVistaPiatti()`, nome **esatto** (sennò "Tutti" prende anche "Cerca in tutti"). È una preferenza del dispositivo, **condivisa** fra catalogo e picker del Piano, e il default è "Miei": le ricette importate stanno solo in "Tutti". `waitForRecipeImport` passa a "Tutti" e poi rimette "Miei" |
| Stella sulle righe del catalogo (FR-41) | `IconButton` con tooltip → bottone **con nome** ("Aggiungi ai preferiti" / "Togli dai preferiti") **accanto** al bottone-riga, non dentro | ha preso il posto del chevron: un "bottone senza nome" nella riga non esiste più. ⚠️ Deve restare un nodo **fratello**: un nodo toccabile con figli Flutter web lo espone come `group`, non come `button`. La prima versione aveva la stella dentro l'`InkWell` della riga, e SM-7 (run del 10/10/2026) non trovava la riga pur avendola a schermo: lo snapshot diceva `group "[QA] Piatto …"` con dentro `button "Aggiungi ai preferiti"`. Regressione: `dish_catalog_row_test`, "the row is one tappable leaf node". Il tap sulla riga apre la **scheda** del piatto (FR-40), non più l'editor: l'editor è dietro "Modifica" |

Per ispezionare l'albero a mano, con l'app ferma sulla schermata giusta:

```js
// nella console del browser, dopo enableSemantics
[...document.querySelectorAll('flt-semantics')]
  .map(e => `${e.getAttribute('role')} | ${e.getAttribute('aria-label')} | ${e.textContent?.slice(0,40)}`)
```

### La lezione della prima run in CI

I selettori posizionali (`textField(page, n)`, `locator('flt-semantics > input').last()`)
agganciano un elemento che **esiste già**: Playwright non ha niente da aspettare
e scrive nella schermata *sottostante* se il foglio non è ancora montato. In
locale il foglio arriva prima del click e non si vede mai; sul runner GitHub —
più lento, senza GPU — SM-7 è andato in timeout perché lo stamp era finito nel
campo "URL ricetta" dell'editor invece che nella ricerca del picker.

Regola, per ogni campo puntato per posizione: **prima un punto di
sincronizzazione sulla superficie nuova**.

- `attendiFoglio()` — aspetta che i `searchbox` siano **zero**. Quando un modal è
  aperto Flutter rimuove dall'albero la schermata sotto, quindi "nessuna
  ricerca" significa che il foglio senza SearchBar (form ingrediente, editor
  piatto) è quello montato davvero.
- Dove la superficie nuova *ha* una ricerca (il picker ingredienti), si punta per
  ruolo — `getByRole('searchbox', { name: 'Cerca un ingrediente' })` — e la
  corsa sparisce del tutto.
- Il conteggio degli input è un ottimo oracolo: nell'editor piatto si passa da 3
  campi a 4 quando la riga ingrediente è aggiunta (l'editor **non** espone il
  nome dell'ingrediente nell'albero semantico, quindi cercarlo per nome non
  funziona). Il numero è **accoppiato ai campi dell'editor**: era 2→3 finché
  c'erano solo nome e URL ricetta, ed è diventato 3→4 col campo "Sorgente"
  (FR-35). Chi aggiunge un campo lo aggiorna in `smoke.spec.ts`, altrimenti SM-7
  scrive la quantità nel campo sbagliato e muore più tardi, sul salvataggio.
- Gli helper "bottone senza nome" vanno **scoperti dentro il contenitore giusto**:
  sulla schermata cena l'ultimo bottone anonimo è la ✕ che rimuove il piatto, non
  il `+` dei commensali. Lo stepper si cerca dentro `role="alertdialog"`,
  altrimenti su una macchina lenta il test cancella lo stato che sta verificando.

### BT-07 e gli errori di console

BT-07 giudica **solo** i log del primo caricamento. Gli errori che compaiono
dopo, durante il flusso, vengono stampati come nota.

L'unico che c'era (`pageerror: Error`, stack minificato, "ancora da
identificare") **è stato chiuso il 31/07/2026**: era `PlanRepository.weekStartDay()`
che sollevava `Bad state: No element` perché la riga household non era ancora
arrivata in sync-down, chiamata da `plan_screen.dart` con un `.then()` senza
`catchError`. Vedi il punto 1 in cima a questo file. Oggi la nota non stampa
nulla — se torna a stampare qualcosa, quel qualcosa è nuovo.

## Dati creati dai test

Ogni run:

- crea un **household nuovo** sul progetto Supabase puntato dal build (profilo
  vergine ⇒ nuovo utente anonimo ⇒ nuovo bootstrap);
- ci semina il catalogo standard (~410 ingredienti + piatti seed) e importa il batch ricette — un campione di
  12 ricette di default, le 3.961 in modalità completo (vedi "Volume dei dati");
- aggiunge un ingrediente e un piatto con prefisso `[QA]` e un suffisso per run.

Il prefisso `[QA]` sui nomi serve a rendere i residui riconoscibili — ed è
esattamente il segnale su cui si basa la pulizia.

### Pulizia automatica

`scripts/cleanup_qa_households.sql` rimuove gli household orfani. Gira da solo
come ultimo step del workflow (`if: always()`, quindi anche quando i test
falliscono — un run fallito lascia comunque l'household).

```bash
psql "$SUPABASE_DB_URL" -f scripts/cleanup_qa_households.sql                  # dry-run
psql "$SUPABASE_DB_URL" -v apply=true -f scripts/cleanup_qa_households.sql    # cancella
```

Cancella un household solo se valgono **tutte e tre**: contiene un ingrediente o
un piatto `[QA]%`; ha **al massimo una** membership (un household di famiglia
appaiato ne ha ≥2, quindi è escluso per costruzione); ed è più vecchio di 2 ore
(`-v min_age_hours=N`). Quest'ultima condizione significa che **un run non
pulisce sé stesso**, ma il residuo dei run precedenti: è voluto, ed è ciò che
rende impossibile che due run concorrenti si cancellino l'household a vicenda.

C'è un cap di sicurezza (`-v max_delete=N`, default 50): se il predicato dovesse
allargarsi per un errore futuro, lo script si ferma invece di svuotare il
database di famiglia. E un tripwire: se compare una tabella con `household_id`
non presente nell'ordine di cancellazione, aborta nominandola invece di lasciare
righe orfane.

⚠️ **Limite noto**: un run che muore **prima di SM-5** non crea nessun marcatore
`[QA]`, quindi il suo household resta e va rimosso a mano. È deliberato — il
marcatore è l'unico segnale sicuro; un'euristica più larga rischierebbe di
cancellare il dispositivo appena bootstrappato di un utente vero.

Resta comunque preferibile puntare `FORKAST_URL` a un deploy di staging con il
proprio progetto Supabase, quando ne avrai uno.

## Cosa resta manuale

Non tutto è automatizzabile in modo sensato, e questi restano nella checklist:

- **Pairing multi-dispositivo** (BT-50…54): serve un secondo device reale; due
  context Playwright sono in realtà due device distinti, quindi è fattibile ma è
  un lavoro a parte.
- **BT-51** (inquadrare il QR col telefono) e **BT-72** ("Aggiungi a Home").
- **BT-202** (cambio di giorno a mezzanotte): richiede manipolazione dell'orologio.
- **BT-55…60b**: già coperti a livello Postgres da `supabase/tests/` (pgTAP);
  lo strato HTTP/PostgREST resta un check a mano con `curl`.
