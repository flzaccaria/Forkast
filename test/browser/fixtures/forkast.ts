import { Browser, BrowserContext, BrowserContextOptions, Page, Locator, Route, expect } from '@playwright/test';
import {
  BatchRicette,
  ModalitaSeed,
  descriviBatch,
  filtraCsv,
  isRecipeBatchCsv,
  modalitaSeed,
  ricetteSenzaIngredienti,
  scegliRicette,
} from './campione';
import { requiredAppUrl } from './target';

/**
 * Helper di sessione per la browser test suite di Forkast.
 *
 * Perché esiste: `docs/Forkast_Browser_Test_Suite.md` impone "sempre in una
 * finestra INCOGNITO NUOVA", perché lo store locale PowerSync (OPFS
 * `drift_db/forkast.db` quando `crossOriginIsolated` è true) si trascina stati
 * vecchi tra i deploy e maschera i bug del primo sync. Qui quel requisito
 * smette di essere disciplina manuale: ogni `browser.newContext()` è un
 * profilo vergine per costruzione — nessun OPFS, nessun service worker,
 * nessun token Supabase in localStorage. Di conseguenza ogni run fa un
 * bootstrap household nuovo, che è esattamente ciò che BT-01/SM-5/SM-6
 * vogliono osservare.
 */

export const APP_URL = requiredAppUrl(process.env.FORKAST_URL);

/**
 * Volume del batch ricette per questo run: `FORKAST_SEED=campione` (default)
 * o `completo`. Vedi `fixtures/campione.ts` e il README, "Volume dei dati".
 */
export const MODALITA_SEED: ModalitaSeed = modalitaSeed(process.env.FORKAST_SEED);

// I due CSV dell'import FR-36, come li chiede l'app: Flutter web serve un asset
// `assets/x` all'URL `assets/assets/x`.
const RE_CSV_RICETTE = /\/assets\/import_ricette\.csv(\?.*)?$/;
const RE_CSV_INGREDIENTI = /\/assets\/import_ricette_ingredienti\.csv(\?.*)?$/;
const URL_CSV_RICETTE = new URL('assets/assets/import_ricette.csv', APP_URL).href;

interface StatoBatch {
  /** Null when the deploy ships without a recipe batch. */
  batch: Promise<BatchRicette | null>;
  /** Incoerenze del campione viste dalle route: le riporta `waitForRecipeImport`. */
  problemi: string[];
}
const statoPerContext = new WeakMap<BrowserContext, StatoBatch>();

/**
 * Il batch di questo context, calcolato una volta dal CSV **del deploy** (non
 * dalla copia locale: è il file che l'app riceve davvero). `context.request`
 * non passa dalle route, quindi qui si legge il file intero.
 */
function statoBatch(context: BrowserContext): StatoBatch {
  let stato = statoPerContext.get(context);
  if (!stato) {
    const batch = (async () => {
      const r = await context.request.get(URL_CSV_RICETTE);
      const testo = r.ok() ? await r.text() : '';
      // No batch in the build (see isRecipeBatchCsv): the app sees none in
      // its asset manifest and never requests the CSV.
      if (r.status() === 404 || (r.ok() && !isRecipeBatchCsv(testo))) {
        return null;
      }
      if (!r.ok()) {
        throw new Error(`${URL_CSV_RICETTE}: HTTP ${r.status()}`);
      }
      return scegliRicette(testo, MODALITA_SEED);
    })();
    stato = { batch, problemi: [] };
    statoPerContext.set(context, stato);
  }
  return stato;
}

/**
 * Risponde all'app con il CSV vero filtrato sul campione. Gli header di
 * lunghezza e codifica vanno tolti: `route.fetch()` restituisce il corpo già
 * decompresso, e un `content-encoding: gzip` rimasto lì farebbe decomprimere
 * al browser del testo in chiaro.
 */
async function serviFiltrato(
  route: Route,
  stato: StatoBatch,
  verifica?: (testo: string, batch: BatchRicette) => void,
): Promise<void> {
  try {
    const batch = await stato.batch;
    if (batch === null) {
      await route.continue();
      return;
    }
    const resp = await route.fetch();
    if (!resp.ok()) {
      await route.fulfill({ response: resp });
      return;
    }
    const testo = await resp.text();
    verifica?.(testo, batch);
    const headers = { ...resp.headers() };
    delete headers['content-length'];
    delete headers['content-encoding'];
    delete headers['transfer-encoding'];
    await route.fulfill({
      status: resp.status(),
      headers,
      body: filtraCsv(testo, batch.seedKeys),
    });
  } catch (e) {
    // Mai `route.continue()` qui: l'app importerebbe il batch completo, cioè
    // proprio il costo che il campione evita, e il run sembrerebbe normale.
    // Meglio un import fallito che `waitForRecipeImport` racconta.
    stato.problemi.push(`route ${route.request().url()}: ${String(e)}`);
    await route.abort();
  }
}

/**
 * In modalità campione, l'app riceve solo le ricette del campione. Le route
 * stanno sul context, quindi coprono ogni pagina e ogni richiesta dell'app;
 * il service worker della build (Flutter 3.44) si disinstalla da solo e non
 * ha un handler `fetch`, quindi non le scavalca.
 */
async function installaCampione(context: BrowserContext): Promise<void> {
  const stato = statoBatch(context);
  if (MODALITA_SEED !== 'campione') return;
  await context.route(RE_CSV_RICETTE, (route) => serviFiltrato(route, stato));
  await context.route(RE_CSV_INGREDIENTI, (route) =>
    serviFiltrato(route, stato, (testo, batch: BatchRicette) => {
      const orfane = ricetteSenzaIngredienti(testo, batch.seedKeys);
      if (orfane.length > 0) {
        stato.problemi.push(
          `ricette del campione senza righe ingrediente: ${orfane.join(', ')}`,
        );
      }
    }),
  );
}

/** Traccia di una response, raccolta a livello di context (include i worker). */
export interface Rec {
  url: string;
  status: number;
  method: string;
  headers: Record<string, string>;
}

export interface Session {
  context: BrowserContext;
  page: Page;
  /** Tutte le response viste dal context, in ordine cronologico. */
  responses: Rec[];
  /** Messaggi di console + eccezioni non catturate. */
  logs: string[];
  /** Response del documento HTML principale (per SM-1 / BT-06). */
  doc: Rec | undefined;
  /** Chiamate a `rpc/bootstrap_household` respinte da `gateChiuso` (SM-17). */
  bootstrapRespinti: number;
}

const RE_TURNSTILE_API = /^https:\/\/challenges\.cloudflare\.com\/turnstile\/v0\/api\.js/;

/** Turnstile finto: stessa API usata da web/captcha.js (render esplicito + onload). */
const TURNSTILE_FINTO = `
window.turnstile = {
  render: function (_el, opts) {
    setTimeout(function () { opts.callback('XXXX.DUMMY.TOKEN.XXXX'); }, 0);
    return 'finto';
  },
  reset: function () {},
};
setTimeout(function () {
  if (typeof window.forkastTurnstileReady === 'function') window.forkastTurnstileReady();
}, 0);
`;

export interface OpenAppOptions {
  /**
   * Simula il gate di bootstrap CHIUSO (migrazione 00034) solo per questo
   * context: `rpc/bootstrap_household` riceve la stessa risposta che PostgREST
   * dà con il gate chiuso (verificata sullo stack locale il 05/11/2026), senza
   * che la richiesta arrivi al server.
   *
   * Perché lato client e non chiudendo il gate vero: il gate è un flag
   * dell'istanza, e chiuderlo durante il run bloccherebbe ogni altro profilo
   * vergine della suite (SM-5, A di SM-15). La parte server — chiuso respinge,
   * il redeem passa comunque — è pinnata da pgTAP (Group 15); qui si prova la
   * parte che pgTAP non vede: l'app mostra la schermata di unione e, dopo il
   * redeem, prosegue l'avvio fino ai dati. Il redeem resta VERO.
   */
  gateChiuso?: boolean;
  /**
   * Opzioni extra del context (viewport, lingua, `recordVideo`…), sopra quelle
   * di default. Le usa la registrazione della GIF del README (`demo/`).
   */
  contextOptions?: BrowserContextOptions;
  /** Chiamato sul context nuovo prima che si apra la pagina (init script, hook). */
  beforeLoad?: (context: BrowserContext) => Promise<void>;
}

/**
 * Apre l'app in un context pulito e registra network + console PRIMA del
 * primo byte (equivalente di "apri DevTools → Network con Preserve log
 * attivo PRIMA di caricare" del protocollo).
 */
export async function openApp(
  browser: Browser,
  options: OpenAppOptions = {},
): Promise<Session> {
  const context = await browser.newContext({
    // Viewport tipo telefono: l'app è una PWA mobile-first.
    viewport: { width: 900, height: 1400 },
    locale: 'it-IT',
    timezoneId: 'Europe/Copenhagen',
    ...options.contextOptions,
  });

  const responses: Rec[] = [];
  const logs: string[] = [];
  const contatori = { bootstrapRespinti: 0 };

  if (options.gateChiuso) {
    await context.route('**/rest/v1/rpc/bootstrap_household*', async (route) => {
      // Il CORS lo aggiunge il server vero: una risposta finta senza gli
      // header sarebbe bloccata dal browser e arriverebbe all'app come errore
      // di RETE, cioè proprio il ramo sbagliato (BootstrapException, schermata
      // di errore). La chiamata è cross-origin con `Authorization`, quindi può
      // passare di qui anche il preflight.
      const cors = {
        'access-control-allow-origin': route.request().headers()['origin'] ?? '*',
        'access-control-allow-methods': 'POST, OPTIONS',
        'access-control-allow-headers': '*',
      };
      if (route.request().method() === 'OPTIONS') {
        await route.fulfill({ status: 204, headers: cors });
        return;
      }
      contatori.bootstrapRespinti++;
      logs.push('[gate] rpc/bootstrap_household → 400 bootstrap_closed (simulato)');
      await route.fulfill({
        status: 400,
        contentType: 'application/json; charset=utf-8',
        headers: cors,
        body: JSON.stringify({
          code: 'P0001',
          details: null,
          hint: 'Join an existing household with a pairing code (redeem_pairing_code).',
          message: 'bootstrap_closed',
        }),
      });
    });
  }

  // Verifica anti-robot (P1.3, 14/12/2026). Un profilo vergine con una build
  // che ha TURNSTILE_SITE_KEY va prima su /captcha.html: il Turnstile vero non
  // passa in un Chromium automatizzato. Lo sostituiamo con uno finto che
  // consegna subito il token fittizio di Cloudflare (XXXX.DUMMY.TOKEN.XXXX).
  // Lo accettano solo: Supabase con il CAPTCHA SPENTO (ignora il token) e un
  // progetto di staging con la chiave segreta DI TEST di Turnstile. Con il
  // CAPTCHA acceso su prod il bootstrap fallisce, in modo esplicito: è voluto
  // (vedi "CAPTCHA on anonymous sign-in" in CLAUDE.md, la scelta sullo staging).
  await context.route(RE_TURNSTILE_API, (route) =>
    route.fulfill({
      status: 200,
      contentType: 'text/javascript; charset=utf-8',
      body: TURNSTILE_FINTO,
    }),
  );

  // Prima del primo byte, come i listener qui sotto: l'import parte pochi
  // secondi dopo il boot e la prima richiesta del CSV non deve sfuggire.
  await installaCampione(context);
  statoBatch(context).batch.then(
    (b) => console.log(`[seed] ${descriviBatch(b)}`),
    (e) => logs.push(`seed: ${String(e)}`),
  );

  context.on('response', (r) => {
    responses.push({
      url: r.url(),
      status: r.status(),
      method: r.request().method(),
      headers: r.headers(),
    });
  });

  await options.beforeLoad?.(context);
  const page = await context.newPage();
  page.on('console', (m) => logs.push(`${m.type()}: ${m.text()}`));
  // Lo stack serve: un'eccezione Dart non catturata arriva qui come `Error`
  // senza messaggio, e `String(e)` la riduce alla stringa "Error" — inutile per
  // capire da dove venga. `main.dart.js` è minificato, ma i nomi dei frame sono
  // comunque il punto di partenza per cercarla.
  page.on('pageerror', (e) =>
    logs.push(`pageerror: ${(e as Error)?.stack ?? String(e)}`),
  );

  // Un profilo vergine fa il primo sign-in anonimo, e con una build che ha
  // TURNSTILE_SITE_KEY ci arriva passando da /captcha.html: l'app carica,
  // naviga alla pagina del captcha e ricarica. Tutto ciò che si fa sulla prima
  // pagina (attivare la semantica, per esempio) sparisce con la navigazione:
  // primo smoke su staging, 14/12/2026, SM-12 non trovava il tab Piano. Quindi
  // si ritorna solo dopo il sign-in, che avviene sull'ultima pagina.
  const signIn = new Promise<void>((resolve) => {
    const onResponse = (r: { url(): string }) => {
      if (/\/auth\/v1\/signup/.test(r.url())) {
        context.off('response', onResponse);
        resolve();
      }
    };
    context.on('response', onResponse);
  });

  const res = await page.goto(APP_URL, { waitUntil: 'load', timeout: 90_000 });
  const firmato = await Promise.race([
    signIn.then(() => true),
    new Promise<boolean>((r) => setTimeout(() => r(false), 90_000)),
  ]);
  if (!firmato) logs.push('[openApp] nessun /auth/v1/signup entro 90 s dal caricamento');

  const doc: Rec | undefined = res
    ? {
        url: res.url(),
        status: res.status(),
        method: 'GET',
        headers: res.headers(),
      }
    : undefined;

  return {
    context,
    page,
    responses,
    logs,
    doc,
    get bootstrapRespinti() {
      return contatori.bootstrapRespinti;
    },
  };
}

/**
 * Forkast è Flutter web con CanvasKit: il DOM visibile è un `<canvas>`, quindi
 * senza questo passo Playwright non ha nulla su cui puntare. Flutter espone un
 * albero semantico DOM (`<flt-semantics aria-label="…">`) solo quando rileva
 * una tecnologia assistiva; il trigger è un click sul bottone nascosto
 * `<flt-semantics-placeholder>`, che può stare dentro uno shadow root.
 *
 * Dopo questa chiamata i normali `getByRole` / `getByLabel` / `getByText` di
 * Playwright funzionano come su una pagina HTML qualsiasi.
 */
export async function enableSemantics(page: Page): Promise<void> {
  await expect
    .poll(
      // Un profilo vergine passa da /captcha.html e torna (P1.3): se la
      // navigazione cade durante l'evaluate, il contesto JS sparisce e
      // Playwright lancia invece di riprovare. Lo trattiamo come "non ancora".
      async () =>
        page.evaluate(() => {
          const SEL =
            'flt-semantics-placeholder,[aria-label="Enable accessibility"]';

          const search = (root: Document | ShadowRoot): Element | null => {
            const hit = root.querySelector(SEL);
            if (hit) return hit;
            for (const el of Array.from(root.querySelectorAll('*'))) {
              const sr = (el as HTMLElement).shadowRoot;
              if (sr) {
                const deep = search(sr);
                if (deep) return deep;
              }
            }
            return null;
          };

          const placeholder = search(document) as HTMLElement | null;
          if (placeholder) placeholder.click();

          // L'albero semantico è considerato attivo quando compaiono nodi
          // <flt-semantics> con contenuto, non solo il placeholder.
          const countSemantics = (root: Document | ShadowRoot): number => {
            let n = root.querySelectorAll('flt-semantics').length;
            for (const el of Array.from(root.querySelectorAll('*'))) {
              const sr = (el as HTMLElement).shadowRoot;
              if (sr) n += countSemantics(sr);
            }
            return n;
          };

          return countSemantics(document);
        }).catch((e: unknown) => {
          if (/Execution context was destroyed|navigation/i.test(String(e))) return 0;
          throw e;
        }),
      {
        message:
          'Albero semantico Flutter non attivato: <flt-semantics-placeholder> non trovato o click senza effetto. ' +
          'Se la versione di Flutter cambia il markup, aggiorna il selettore in fixtures/forkast.ts.',
        timeout: 30_000,
        intervals: [500, 1000, 2000],
      },
    )
    .toBeGreaterThan(0);
}

/**
 * Attende il completamento del primo sync PowerSync. Non esiste un segnale DOM
 * esplicito, quindi usiamo l'oracolo che la suite già usa a mano (SM-4): il
 * catalogo ingredienti seedato si popola. È anche la precondizione di BT-187
 * (idratazione al cold start senza interazione).
 */
export async function waitForFirstSync(page: Page, timeout = 90_000) {
  await goToTab(page, 'Ingredienti');
  await expect(page.locator('flt-semantics').filter({ hasText: 'Aglio' }).first())
    .toBeVisible({ timeout });
}

/**
 * Attende la fine dell'import ricette (FR-36).
 *
 * ⚠️ Serve perché un profilo vergine — cioè OGNI run, per costruzione — fa
 * bootstrap, seed e poi importa il batch di ricette (un campione di default,
 * tutto con `FORKAST_SEED=completo`). Finché quell'import è
 * in corso il catalogo Piatti cresce sotto i piedi dei test: SM-7 cercava il
 * piatto appena creato mentre la lista mostrava ancora uno snapshot parziale, e
 * falliva. Non era un bug dell'app né del test preso singolarmente, era la
 * mancanza di un punto di sincronizzazione su un'attività di fondo che prima
 * non esisteva.
 *
 * Il segnale è l'ultima ricetta del batch di QUESTO run, in ordine di file
 * (campione o completo, vedi `fixtures/campione.ts`): l'import scrive a blocchi
 * ordinati, quindi quella riga esiste solo quando l'ultimo blocco è committato.
 * Si ricava dal CSV del deploy, non da una costante: rigenerare il batch cambia
 * quale sia l'ultima ricetta, e una costante copiata resterebbe a puntare a una
 * ricetta non più spedita. Un conteggio di righe non funzionerebbe: la ListView
 * è virtualizzata e mostra sempre ~15 nodi.
 */
export async function waitForRecipeImport(page: Page, timeout = 420_000) {
  const stato = statoBatch(page.context());
  const batch = await stato.batch;
  // A deploy without a batch imports nothing, so there is nothing to wait for.
  if (batch === null) return;
  const ultima = batch.ultima;
  await goToTab(page, 'Piatti');
  // Le ricette importate stanno in "Tutti": "Miei", il default (FR-41), le
  // nasconde per costruzione, e l'attesa scadrebbe accusando l'import.
  await scegliVistaPiatti(page, 'Tutti');
  const box = page.getByRole('searchbox', { name: 'Cerca un piatto' });
  // Si cerca per una porzione del nome: la ricerca è una sottostringa
  // sul nome completo.
  await typeInto(box, ultima.slice(-20));
  try {
    await expect(
      semAny(page, ultima).first(),
      `l'import ricette non è arrivato all'ultimo blocco: catalogo instabile (${descriviBatch(batch)})`,
    ).toBeVisible({ timeout });
  } catch (e) {
    // Un campione incoerente fa fallire l'import IN SILENZIO lato app
    // (`importRecipesSafely` ingoia l'eccezione): qui è l'unico posto dove
    // la causa vera può ancora venire a galla.
    if (stato.problemi.length > 0) {
      throw new Error(
        `import ricette mai arrivato, e il campione ha avuto problemi: ${stato.problemi.join(' · ')}`,
      );
    }
    throw e;
  }
  // La ricerca resta condivisa con i test successivi: va svuotata.
  await box.click();
  await box.press('ControlOrMeta+a');
  await box.press('Backspace');
  // E la vista torna al default: è una preferenza del dispositivo, condivisa
  // col picker del Piano, e i casi successivi girano sul default dell'utente.
  await scegliVistaPiatti(page, 'Miei');
}

export type VistaPiatti = 'Miei' | 'Preferiti' | 'Tutti';

/**
 * Seleziona la vista del catalogo Piatti — o del picker del Piano — (FR-41):
 * un `SegmentedButton` a tre segmenti sopra la toolbar.
 *
 * Calibrato sul deploy il 10/10/2026 (snapshot di accessibilità della run
 * 38080382233): ogni segmento è un `button` col nome della vista — "Miei",
 * "Preferiti" (l'icona stella non entra nel nome), "Tutti". Il nome è esatto:
 * "Tutti" non deve prendere "Cerca in tutti".
 */
export async function scegliVistaPiatti(page: Page, vista: VistaPiatti) {
  const segmento = page.getByRole('button', { name: vista, exact: true }).first();
  await segmento.click({ timeout: 30_000 });
}

/**
 * Scrive in un campo di testo Flutter.
 *
 * ⚠️ `fill()` NON basta e fallisce in modo subdolo: imposta `value` sull'input
 * DOM e sparge un evento `input`, ma Flutter accetta quel valore solo se ha già
 * aperto la "text connection" su quel campo — cioè se il campo è a fuoco. Sui
 * campi con `autofocus: true` (form ingrediente, ricerca del picker) funziona;
 * su tutti gli altri il testo resta nel DOM, il framework non lo vede mai e al
 * primo rebuild sparisce. Sintomo tipico: il salvataggio si lamenta di un campo
 * "vuoto" che nello screenshot è pieno.
 *
 * Il click reale apre la connessione, poi si digita con eventi tastiera veri.
 *
 * ⚠️ Il Ctrl+A può andare perso, e allora la digitazione si ACCODA al testo che
 * c'era. Il 09/11/2026 la ricerca di SM-16 è diventata `935590935590`: zero
 * risultati, e dopo 60 s il caso ha accusato la reattività con la riga già nel
 * database. Perciò alla fine si controlla il valore, con un retry solo e
 * rumoroso, come in `scriviNomeESalva`. Il controllo vale in un verso solo: un
 * valore diverso è sicuramente sbagliato, uno uguale non prova che il framework
 * l'abbia ricevuto (vedi `scriviNomeESalva`).
 */
export async function typeInto(target: Locator, text: string) {
  for (let tentativo = 1; ; tentativo++) {
    await target.click();
    await target.press('ControlOrMeta+a').catch(() => {});
    await target.pressSequentially(text, { delay: 20 });
    try {
      await expect(
        target,
        'typeInto: il campo non contiene il testo digitato (Ctrl+A perso?)',
      ).toHaveValue(text, { timeout: 3_000 });
      return;
    } catch (e) {
      if (tentativo === 2) throw e;
      const trovato = await target.inputValue().catch(() => '(illeggibile)');
      console.log(
        `⚠️  typeInto: il campo contiene "${trovato}" invece di "${text}". ` +
          'Ridigito una volta sola.',
      );
    }
  }
}

/**
 * Il FloatingActionButton delle schermate catalogo. Non ha `tooltip`, quindi
 * nell'albero semantico è un `role="button"` **senza nome accessibile**: è
 * l'unico bottone senza testo della schermata, ed è l'ultimo del sottoalbero.
 * (Se un giorno il FAB prendesse un tooltip, questo helper va sostituito con un
 * `getByRole('button', { name: … })`: sarebbe un miglioramento, non una rottura.)
 */
export function fab(page: Page): Locator {
  return page
    .locator('flt-semantics[role="button"]')
    .filter({ hasNotText: /\S/ })
    .last();
}

/** I campi di testo di Flutter sono `<input>` figli di un nodo semantico. */
export function textField(page: Page, index = 0): Locator {
  return page.locator('flt-semantics > input').nth(index);
}

/**
 * Scrive il nome nel form ingrediente e salva, con **un solo** nuovo tentativo.
 *
 * ⚠️ **`toHaveValue` non è un oracolo valido qui, e per mesi è stato usato come
 * tale.** Legge il valore dell'`<input>` nel DOM, non il `TextEditingController`
 * di Flutter: quando l'input connection non è agganciata, i tasti finiscono nel
 * DOM e il framework non li vede mai — DOM pieno, controller vuoto. È il caso
 * che ha fatto fallire SM-16 l'08/08/2026: lo snapshot mostrava
 * `textbox "Nome": "[QA] Curcuma 115455"` e nello stesso istante il validatore
 * del form (`v.trim().isEmpty → required`) rifiutava il salvataggio. La guardia
 * `toHaveValue` era passata, perché non poteva fare altro.
 *
 * L'unico oracolo che parla dello stato del FRAMEWORK è la chiusura del foglio:
 * si chiude **solo** se il validatore ha letto un nome non vuoto. Quindi è
 * quello che si aspetta, ed è quello che decide se ritentare.
 *
 * ⚠️ Il retry è deliberatamente **uno**, e rumoroso. Un aggancio mancato
 * dell'input è un difetto plausibile dell'app sotto il carico di primo avvio
 * (import FR-36 + drenaggio coda), non solo del test: se lo si nasconde in
 * silenzio, si perde il segnale. Perciò il retry viene stampato nel log del run
 * — e un secondo fallimento resta un FAIL, con un messaggio che dice quale dei
 * due mondi ha il testo, invece di tirare a indovinare "nome vuoto?".
 *
 * [salvaLabel] e [ricercaTornata]: il foglio si chiude quando la schermata
 * sotto — un catalogo, che ha la sua SearchBar — rientra nell'albero semantico.
 */
export async function scriviNomeESalva(
  page: Page,
  campo: Locator,
  nome: string,
  { attesaChiusura = 45_000 }: { attesaChiusura?: number } = {},
): Promise<void> {
  for (let tentativo = 1; tentativo <= 2; tentativo++) {
    await campo.click();
    await campo.press('ControlOrMeta+a').catch(() => {});
    await campo.pressSequentially(nome, { delay: 20 });
    await page.getByRole('button', { name: 'Salva' }).first().click();

    const chiuso = await page
      .getByRole('searchbox')
      .first()
      .waitFor({ state: 'attached', timeout: attesaChiusura })
      .then(() => true, () => false);
    if (chiuso) {
      if (tentativo > 1) {
        console.log(
          `⚠️  scriviNomeESalva: "${nome}" salvato solo al tentativo ${tentativo}. ` +
            'Il primo giro di tasti non è arrivato al framework (input connection ' +
            'non agganciata): è il sintomo da tenere d\'occhio, non normalità.',
        );
      }
      return;
    }

    if (tentativo === 1) {
      console.log(
        `⚠️  scriviNomeESalva: il foglio non si è chiuso in ${attesaChiusura} ms. ` +
          'Ridigito il nome e riprovo una volta sola.',
      );
    }
  }

  const nelDom = await campo.inputValue().catch(() => '(campo non leggibile)');
  throw new Error(
    `il form ingrediente non si è chiuso dopo due tentativi: il validatore ` +
      `considera il nome vuoto, mentre nel DOM il campo contiene "${nelDom}". ` +
      'Testo nel DOM ma non nel framework = input connection Flutter non ' +
      'agganciata (NON è un problema di sync né di scrittura).',
  );
}

/** Escape di un nome QA (contiene `[` e `]`) per usarlo in una RegExp. */
export function reEscape(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/**
 * Nodo semantico che espone `text` **come testo o come `aria-label`**.
 *
 * Serve perché Flutter non è coerente: una riga di catalogo espone il nome come
 * testo, mentre un piatto dentro una cena o una riga della Lista lo espone solo
 * come `aria-label` — e `getByText`/`hasText` non guardano gli aria-label. Un
 * assert basato solo sul testo darebbe un falso FAIL su metà delle schermate.
 */
export function semAny(page: Page, text: string): Locator {
  const css = `flt-semantics[aria-label*=${JSON.stringify(text)}]`;
  return page.locator('flt-semantics').filter({ hasText: text }).or(page.locator(css));
}

/** Etichetta di una riga: `aria-label` se c'è, altrimenti il testo. */
export async function semText(target: Locator): Promise<string> {
  return (await target.getAttribute('aria-label')) ?? (await target.textContent()) ?? '';
}

export type TabName = 'Ingredienti' | 'Piatti' | 'Piano' | 'Lista';

/**
 * Barra di navigazione (FR-23): Ingredienti · Piatti · Piano · Lista.
 *
 * ⚠️ Il `NavigationBar` di Material non è esposto come `button`: la semantica
 * Flutter lo rende come `tablist` con figli `tab` (verificato sul deploy:
 * `- tablist: - tab "Ingredienti" … - tab "Piano" [selected]`). Cercarlo come
 * `button` non aggancia nulla e il caso muore in timeout, non con un errore
 * parlante. Il fallback su `button` copre l'eventualità che una futura
 * release di Flutter torni al ruolo precedente.
 */
export async function goToTab(page: Page, tab: TabName) {
  const target = page
    .getByRole('tab', { name: tab, exact: true })
    .or(page.getByRole('button', { name: tab, exact: true }))
    .first();
  await target.click({ timeout: 30_000 });
}

/**
 * Suffisso univoco del run. È anche la chiave di ricerca usata dai test: i
 * catalogi hanno ~190 righe e la ListView ne monta solo una finestra, quindi
 * cercare è l'unico modo di rendere visibile la riga appena creata.
 */
export const RUN_STAMP = (process.env.FORKAST_RUN_ID ?? String(Date.now())).slice(-6);

/** Nome unico per i dati creati dal test, così un residuo è riconoscibile. */
export function qaName(prefix: string): string {
  return `[QA] ${prefix} ${RUN_STAMP}`;
}

/** Response che riguardano una tabella/endpoint PostgREST. */
export function restCalls(responses: Rec[], table: string): Rec[] {
  return responses.filter((r) => r.url.includes(`/rest/v1/${table}`));
}

/** Locator per un nodo semantico Flutter che contiene un testo. */
export function sem(page: Page, text: string | RegExp): Locator {
  return page.locator('flt-semantics').filter({ hasText: text });
}
