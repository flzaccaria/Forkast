import { Browser, BrowserContext, Page, Locator, expect } from '@playwright/test';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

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

export const APP_URL =
  process.env.FORKAST_URL ?? 'https://forkast.your-subdomain.workers.dev/';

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
}

/**
 * Apre l'app in un context pulito e registra network + console PRIMA del
 * primo byte (equivalente di "apri DevTools → Network con Preserve log
 * attivo PRIMA di caricare" del protocollo).
 */
export async function openApp(browser: Browser): Promise<Session> {
  const context = await browser.newContext({
    // Viewport tipo telefono: l'app è una PWA mobile-first.
    viewport: { width: 900, height: 1400 },
    locale: 'it-IT',
    timezoneId: 'Europe/Copenhagen',
  });

  const responses: Rec[] = [];
  const logs: string[] = [];

  context.on('response', (r) => {
    responses.push({
      url: r.url(),
      status: r.status(),
      method: r.request().method(),
      headers: r.headers(),
    });
  });

  const page = await context.newPage();
  page.on('console', (m) => logs.push(`${m.type()}: ${m.text()}`));
  // Lo stack serve: un'eccezione Dart non catturata arriva qui come `Error`
  // senza messaggio, e `String(e)` la riduce alla stringa "Error" — inutile per
  // capire da dove venga. `main.dart.js` è minificato, ma i nomi dei frame sono
  // comunque il punto di partenza per cercarla.
  page.on('pageerror', (e) =>
    logs.push(`pageerror: ${(e as Error)?.stack ?? String(e)}`),
  );

  const res = await page.goto(APP_URL, { waitUntil: 'load', timeout: 90_000 });

  const doc: Rec | undefined = res
    ? {
        url: res.url(),
        status: res.status(),
        method: 'GET',
        headers: res.headers(),
      }
    : undefined;

  return { context, page, responses, logs, doc };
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
 * Ultima ricetta del batch FR-36, **letta dall'asset** invece che copiata qui.
 *
 * È l'ultima riga di `assets/import_ricette.csv`, e quindi l'ultima che
 * l'import scrive: `tool/gz_import.dart` ordina per titolo e inserisce a
 * blocchi, quindi vederla comparire significa che l'import è FINITO, non che è
 * a metà. Derivarla dal file invece di scriverla a mano toglie una trappola:
 * rigenerare il batch con un `--max-per-portata` diverso cambia quale sia
 * l'ultima ricetta, e una costante copiata sarebbe rimasta a puntare a una
 * ricetta non più spedita — con l'attesa che scade e un messaggio che incolpa
 * la ricerca.
 */
export const ULTIMA_RICETTA_IMPORTATA: string = (() => {
  const csv = join(
    dirname(fileURLToPath(import.meta.url)),
    '..', '..', '..', 'assets', 'import_ricette.csv',
  );
  const righe = readFileSync(csv, 'utf8').trim().split(String.fromCharCode(10));
  const ultima = righe[righe.length - 1].trim();
  // Colonne: seed_key,nome,... — il nome non contiene virgole (il generatore
  // cita solo l'URL), quindi lo split posizionale basta.
  const nome = ultima.split(',')[1];
  if (!nome) throw new Error(`assets/import_ricette.csv illeggibile: "${ultima}"`);
  return nome;
})();

/**
 * Attende la fine dell'import ricette (FR-36).
 *
 * ⚠️ Serve perché un profilo vergine — cioè OGNI run, per costruzione — fa
 * bootstrap, seed e poi importa l'intero batch di ricette. Finché quell'import è
 * in corso il catalogo Piatti cresce sotto i piedi dei test: SM-7 cercava il
 * piatto appena creato mentre la lista mostrava ancora uno snapshot parziale, e
 * falliva. Non era un bug dell'app né del test preso singolarmente, era la
 * mancanza di un punto di sincronizzazione su un'attività di fondo che prima
 * non esisteva.
 *
 * Il segnale è l'ultima ricetta in ordine alfabetico: l'import scrive a blocchi
 * ordinati, quindi quella riga esiste solo quando l'ultimo blocco è committato.
 * Un conteggio di righe non funzionerebbe: la ListView è virtualizzata e mostra
 * sempre ~15 nodi.
 */
export async function waitForRecipeImport(page: Page, timeout = 420_000) {
  await goToTab(page, 'Piatti');
  const box = page.getByRole('searchbox', { name: 'Cerca un piatto' });
  // Si cerca per una porzione del nome: la ricerca è una sottostringa
  // sul nome completo.
  await typeInto(box, ULTIMA_RICETTA_IMPORTATA.slice(-20));
  await expect(
    semAny(page, ULTIMA_RICETTA_IMPORTATA).first(),
    "l'import ricette non è arrivato all'ultimo blocco: catalogo instabile",
  ).toBeVisible({ timeout });
  // La ricerca resta condivisa con i test successivi: va svuotata.
  await box.click();
  await box.press('ControlOrMeta+a');
  await box.press('Backspace');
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
 */
export async function typeInto(target: Locator, text: string) {
  await target.click();
  await target.press('ControlOrMeta+a').catch(() => {});
  await target.pressSequentially(text, { delay: 20 });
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
