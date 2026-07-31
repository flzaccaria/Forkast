# Smoke set automatizzato

Automazione dei casi **SM-1 … SM-14** di `docs/Forkast_Browser_Test_Suite.md`.
La checklist manuale resta la fonte di verità: qui c'è la parte che conviene far
girare da sola a ogni deploy.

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

npm test                    # produzione
FORKAST_URL=https://staging.example.workers.dev/ npm test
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
(Actions → "Browser smoke set" → Run workflow, con URL e pulizia
parametrizzabili). Calibrazione chiusa, prima run in CI verde.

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

## ⚠️ Stato dopo il batch ricette FR-36 (31/07/2026)

Da quando il batch è popolato, **ogni run importa ~2.800 ricette (~33.000 righe)** su un profilo vergine: è il
prezzo di "ogni `newContext()` è un device nuovo". Conseguenze misurate, in locale su build release:

- l'import dura **~134 s**, quindi `waitForRecipeImport()` è un punto di sincronizzazione obbligatorio prima di
  qualunque caso che tocchi il catalogo Piatti, e **SM-7 alza il proprio timeout a 300 s** (il default della
  config è 120 s: senza, il caso muore per timeout del test e il messaggio punta al posto sbagliato — la
  schermata dice "Nessun piatto trovato" e sembra un difetto della ricerca);
- il run completo passa da ~1 min a **~7-8 min**, e **SM-8 va in timeout** perché la coda di upload verso
  Supabase resta satura per tutta la durata. Non è una regressione dell'app: è il volume del batch.

La leva, se lo smoke set deve tornare nei ~5 minuti: rigenerare il batch più piccolo
(`dart run tool/gz_import.dart --max-per-portata N --apply`) oppure puntare la suite a un progetto Supabase di
staging. Finché non si fa una delle due, considera SM-8 e i casi successivi **non coperti**.

## Calibrazione — fatta (29/07/2026)

La suite è stata fatta girare contro il deploy: **16/16 verdi** (SM-13 incluso,
dopo l'applicazione della migration `00024`).

⚠️ **SM-14** (filtro per sorgente ricetta, FR-35) è stato aggiunto insieme alla
feature e **non è ancora passato per la taratura**: 17 casi in totale, 16
calibrati. Se fallisce alla prima run su un deploy che contiene la migration
`00025`, controlla il ruolo semantico dei chip del foglio filtri prima di
chiamarla regressione — il locator prova già `checkbox` e `button` — e aggiorna
questa nota con l'esito.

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
| Righe dei cataloghi | `role="button"`, nome = testo della riga | la finestra della ListView monta poche righe: per vedere quella appena creata **bisogna cercare** |
| Righe del dish picker | `role="checkbox"` | non sono bottoni |
| Piatto dentro una cena, righe della Lista | nome esposto come `aria-label`, non come testo | `getByText`/`hasText` non li vedono → helper `semAny()` |
| Snackbar | live region **fuori** dall'albero `flt-semantics` | si trova con `getByText`, non con un locator su `flt-semantics` |
| Conferma del dish picker | il nome contiene il conteggio: `Aggiungi (1)` | è il vero punto di sincronizzazione: esiste solo quando la selezione è arrivata al framework |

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
dopo, durante il flusso, vengono stampati come nota: oggi ce n'è **uno**
(`pageerror: Error`, stack minificato) ancora da identificare.

## Dati creati dai test

Ogni run:

- crea un **household nuovo** sul progetto Supabase puntato dal build (profilo
  vergine ⇒ nuovo utente anonimo ⇒ nuovo bootstrap);
- ci semina il catalogo standard (~190 ingredienti + piatti seed);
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
