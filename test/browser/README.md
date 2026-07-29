# Smoke set automatizzato

Automazione dei casi **SM-1 … SM-13** di `docs/Forkast_Browser_Test_Suite.md`.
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

**Per ora gira solo su `workflow_dispatch`** (Actions → "Browser smoke set" →
Run workflow). La calibrazione è chiusa, ma finché la migration `00024` non è
applicata SM-13 resta rosso: agganciarlo ora vorrebbe dire un rosso fisso a ogni
deploy. L'aggancio via `workflow_run` al workflow `Deploy web to Cloudflare
Workers` è già scritto e commentato nel file: quando un run manuale è verde,
decommenta il blocco `workflow_run`, il gate `if:` sul job e la riga
`FORKAST_BUILD` (sono tre punti, tutti marcati con un commento).

Anche una volta agganciato non blocca il deploy — a quel punto è già avvenuto.
Serve a dirti di guardare.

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

## Calibrazione — fatta (29/07/2026)

La suite è stata fatta girare contro il deploy: **15/16 verdi**. L'unico rosso è
**SM-13**, ed è un bug vero dell'app (vedi sotto), non un selettore da ritoccare.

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

### SM-13 è rosso di proposito

`plan_day.day_of_week` nasceva con `CHECK (day_of_week BETWEEN 0 AND 6)` mentre
il client usa `DateTime.weekday` (1 = lunedì … **7 = domenica**). La cena di
domenica veniva rifiutata da Postgres, saltata come errore permanente dal
connettore e revocata dal sync-down: spariva da sola dopo pochi secondi.
Il fix è la migration `00024`; SM-13 torna verde quando è applicata all'istanza
Supabase puntata dal build.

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

Quindi **girare questa suite contro produzione accumula household orfani**. Due
opzioni, in ordine di preferenza:

1. puntare `FORKAST_URL` a un deploy di staging con il proprio progetto Supabase;
2. tenere produzione e prevedere una pulizia periodica degli household senza
   attività (una query su `household` senza `membership` recente).

Il prefisso `[QA]` sui nomi serve proprio a rendere i residui riconoscibili.

## Cosa resta manuale

Non tutto è automatizzabile in modo sensato, e questi restano nella checklist:

- **Pairing multi-dispositivo** (BT-50…54): serve un secondo device reale; due
  context Playwright sono in realtà due device distinti, quindi è fattibile ma è
  un lavoro a parte.
- **BT-51** (inquadrare il QR col telefono) e **BT-72** ("Aggiungi a Home").
- **BT-202** (cambio di giorno a mezzanotte): richiede manipolazione dell'orologio.
- **BT-55…60b**: già coperti a livello Postgres da `supabase/tests/` (pgTAP);
  lo strato HTTP/PostgREST resta un check a mano con `curl`.
