import { test, expect, Browser, Page } from '@playwright/test';
import {
  APP_URL,
  RUN_STAMP,
  Session,
  openApp,
  enableSemantics,
  waitForFirstSync,
  goToTab,
  qaName,
  reEscape,
  restCalls,
  sem,
  semAny,
  semText,
  typeInto,
  fab,
  textField,
  scriviNomeESalva,
  waitForRecipeImport,
} from './fixtures/forkast';

/**
 * SMOKE SET — docs/Forkast_Browser_Test_Suite.md
 *
 * Da rieseguire a OGNI deploy. I casi qui sotto sono gli stessi SM-1…SM-13
 * della checklist manuale, con gli ID nei titoli dei test così che il report
 * si legga come la tabella del documento.
 *
 * Modalità seriale su un unico context: la checklist manuale è una sessione
 * sola in una finestra incognito, e i casi successivi dipendono dallo stato
 * costruito dai precedenti (l'ingrediente creato in SM-5 è quello che SM-8/9
 * verificano protetto). Un context per test rifarebbe il bootstrap + seed a
 * ogni caso: lento e, soprattutto, lascerebbe 13 household orfani per run.
 *
 * Note di calibrazione sull'albero semantico Flutter (verificate sul deploy —
 * se cambiano, i test falliscono con un messaggio, non in timeout muto):
 *   · la bottom nav è `tablist`/`tab`, NON bottoni (vedi `goToTab`);
 *   · i FAB non hanno tooltip → bottoni senza nome accessibile (vedi `fab`);
 *   · i campi di testo non ereditano `labelText` come nome accessibile: si
 *     puntano per posizione e si scrivono con `typeInto`, non con `fill`;
 *   · le righe del dish picker sono `checkbox`, quelle dei cataloghi `button`;
 *   · piatti in cena e righe della Lista espongono il nome come `aria-label`
 *     e non come testo → si usa `semAny`, non `getByText`.
 */
test.describe.configure({ mode: 'serial' });

test.describe('SMOKE SET', () => {
  let s: Session;
  const ingrediente = qaName('Farina');
  const piatto = qaName('Piatto');
  const reIngrediente = new RegExp(reEscape(ingrediente));
  const rePiatto = new RegExp(reEscape(piatto));

  /** Cerca nel catalogo attivo: la riga nuova altrimenti resta fuori finestra. */
  const cerca = async (page: Page, q: string) => {
    await typeInto(page.getByRole('searchbox').first(), q);
  };

  /**
   * Il giorno del mese fra `giorni` giorni, nel fuso del browser. L'aritmetica
   * è di calendario (setDate), non +N×24h, così un cambio d'ora non sposta il
   * giorno.
   */
  const giornoFra = (page: Page, giorni: number) =>
    page.evaluate((n) => {
      const d = new Date();
      d.setDate(d.getDate() + n);
      return d.getDate();
    }, giorni);

  /**
   * La riga della GRIGLIA del Piano per il giorno `giorno` del mese, quando
   * contiene il piatto `testo`. Non va usato `semAny(piatto)` sul Piano: la card
   * «Stasera» (FR-46) mostra la cena di oggi qualunque settimana sia visibile,
   * con un bottone per piatto che porta al DETTAGLIO del piatto, non alla cena.
   *
   * Questo locator è univoco perché solo la riga della griglia ha nel nome sia
   * il numero del giorno sia i piatti: l'intestazione della card ha la data ma
   * non i piatti, e i suoi bottoni-piatto hanno solo il nome del piatto.
   *
   * Aspetta anche i DATI giusti. Appena la finestra cambia («Oggi», ‹ ›),
   * lo StreamBuilder tiene la mappa della finestra precedente, con le chiavi
   * dell'altra settimana, e la griglia nuova legge vuota finché lo stream non
   * emette. La card, invece, ha già il piatto. `semAny(piatto).last()` trovava
   * quindi solo la card e ci cliccava sopra. Così è fallito SM-11 il 30/10/2026,
   * dopo 10 minuti fermo sul dettaglio ad aspettare «Commensali».
   */
  const rigaPiano = (page: Page, giorno: number, testo: string) =>
    page.getByRole('button', { name: new RegExp(`\\b${giorno}\\b[\\s\\S]*${reEscape(testo)}`) });

  /**
   * Punto di sincronizzazione per i campi puntati **per posizione**.
   *
   * `textField(page, n)` e `locator('flt-semantics > input').last()` agganciano
   * un elemento che **esiste già**: se il foglio/route non è ancora montato,
   * Playwright non aspetta nulla e scrive nel campo della schermata sottostante
   * (la ricerca del catalogo, o l'URL ricetta dell'editor). In locale il foglio
   * arriva prima del click e non si vede; su un runner CI, più lento e senza
   * GPU, è esattamente lì che SM-7 si è schiantato il 29/07/2026.
   *
   * L'invariante usata: le schermate con una SearchBar (i cataloghi, il picker)
   * e quelle senza si alternano, e quando un modal è aperto Flutter **rimuove**
   * dall'albero semantico la schermata sotto. Quindi "zero searchbox" significa
   * che il foglio senza ricerca — form ingrediente, editor piatto — è quello
   * effettivamente montato, e gli indici degli input sono i suoi.
   */
  const attendiFoglio = async (page: Page) => {
    await expect(
      page.getByRole('searchbox'),
      'la schermata sotto è ancora montata: gli input per posizione punterebbero a lei',
    ).toHaveCount(0, { timeout: 15_000 });
  };

  /** Log del solo avvio: BT-07 giudica il caricamento, non tutta la sessione. */
  let logAvvio: string[] = [];

  test.beforeAll(async ({ browser }: { browser: Browser }) => {
    s = await openApp(browser);
    await enableSemantics(s.page);
    logAvvio = [...s.logs];
  });

  test.afterAll(async () => {
    await s?.context.close();
  });

  // ───────────────────────────────────────────────────────────── infrastruttura

  test('SM-1 — header COOP/COEP nella response del documento', async () => {
    expect(s.doc, 'nessuna response per il documento HTML').toBeTruthy();
    expect(s.doc!.status).toBe(200);
    expect(s.doc!.headers['cross-origin-opener-policy']).toBe('same-origin');
    expect(s.doc!.headers['cross-origin-embedder-policy']).toBe('credentialless');
  });

  test('SM-2 — crossOriginIsolated è true', async () => {
    // Previene: service worker / build vecchio servito. In un context Playwright
    // fresco non può esserci un SW stantio, quindi qui un false significa
    // davvero header mancanti lato Worker, non cache locale.
    await expect
      .poll(() => s.page.evaluate(() => crossOriginIsolated), { timeout: 15_000 })
      .toBe(true);
  });

  test('SM-3 — il worker PowerSync viene servito (200, non pending)', async () => {
    await expect
      .poll(
        () =>
          s.responses.filter((r) => /powersync.*worker.*\.js(\?|$)/i.test(r.url)),
        {
          message:
            'nessuna richiesta al worker PowerSync: il DB non parte (vedi dart run powersync:setup_web nel build)',
          timeout: 60_000,
        },
      )
      .not.toHaveLength(0);

    const workers = s.responses.filter((r) =>
      /powersync.*worker.*\.js(\?|$)/i.test(r.url),
    );
    for (const w of workers) expect(w.status, w.url).toBe(200);
  });

  test('SM-12 — l\'app atterra sul tab Piano', async () => {
    // Va verificato PRIMA di qualsiasi navigazione: dopo un click su un altro
    // tab il segnale è perso.
    await expect(s.page.getByRole('tab', { name: 'Piano', exact: true })).toHaveAttribute(
      'aria-selected',
      'true',
      { timeout: 60_000 },
    );
    await expect(sem(s.page, /^Settimana \d+ · \d{4}$/).first()).toBeVisible();
  });

  // ────────────────────────────────────────────────────────── primo sync e seed

  test('SM-4 — il catalogo Ingredienti si popola (niente spinner eterno)', async () => {
    await waitForFirstSync(s.page);

    const righe = s.page.locator('flt-semantics');
    await expect(sem(s.page, 'Carote').first()).toBeVisible();
    expect(await righe.count()).toBeGreaterThan(20);
  });

  test('SM-6 — il primo sync non produce nessun 4xx su /rest/v1/ingredient', async () => {
    // Previene: 23502 rounding_kind, RLS 403, 42P17 recursion.
    //
    // L'upload del seed NON è contemporaneo al popolamento della UI: il
    // catalogo è locale e compare in pochi secondi, mentre la prima POST verso
    // PostgREST parte dopo il bootstrap dell'household e il primo giro di sync
    // (misurato: ~19s dal load). Asserire subito darebbe un FAIL fantasma
    // "nessuna chiamata" — quindi si aspetta la prima, poi si giudica.
    await expect
      .poll(() => restCalls(s.responses, 'ingredient').length, {
        message:
          'nessuna chiamata a /rest/v1/ingredient: la coda di upload non è mai partita',
        timeout: 90_000,
        intervals: [1000, 2000, 5000],
      })
      .toBeGreaterThan(0);

    const errori = restCalls(s.responses, 'ingredient').filter((r) => r.status >= 400);
    expect(
      errori.map((r) => `${r.method} ${r.url} → ${r.status}`),
      'chiamate in errore durante il primo sync',
    ).toEqual([]);

    // BT-02: l'household lo crea l'RPC, non una insert locale.
    const householdPost = restCalls(s.responses, 'household').filter(
      (r) => r.method === 'POST',
    );
    expect(
      householdPost.map((r) => r.url),
      'POST /rest/v1/household non deve esistere (household nasce da rpc/bootstrap_household)',
    ).toEqual([]);
  });

  // ─────────────────────────────────────────────────────── scrittura e upload

  test('SM-5 — un ingrediente creato arriva su Supabase (coda non bloccata)', async () => {
    // Il tetto vale per TUTTO il caso, non solo per la poll in fondo: al primo
    // avvio ogni passo qui paga il carico dell'import FR-36.
    test.setTimeout(420_000);
    await goToTab(s.page, 'Ingredienti');

    const primaDelle = s.responses.length;

    await fab(s.page).click();
    await attendiFoglio(s.page);
    // Stesso helper di pairing.spec.ts: i due file avevano preso strade
    // diverse (là indurito, qui no) e il difetto che colpisce l'uno non era
    // coperto nell'altro.
    await scriviNomeESalva(s.page, textField(s.page), ingrediente);

    await cerca(s.page, RUN_STAMP);
    // ⚠️ 90 s, e sono un TETTO, non una previsione — stessa logica della poll
    // qui sotto. I 15 s di prima erano tarati SOTTO la latenza che il progetto
    // stesso ha misurato e scritto in CLAUDE.md ("a newly created dish takes
    // ~15 s to surface in the catalog while that queue runs"): su un runner CI
    // freddo il caso falliva per costruzione, e lo ha fatto l'08/08/2026 —
    // dove il trace mostra il salvataggio andato a buon fine 24 s prima, quindi
    // il FAIL non riguardava né la scrittura né la coda, cioè l'invariante che
    // questo caso esiste per proteggere.
    await expect(
      s.page.getByRole('button', { name: reIngrediente }).first(),
      'la riga non è comparsa nel catalogo locale: reattività dello stream, non sync',
    ).toBeVisible({ timeout: 90_000 });

    // La checklist manuale dice "guarda la tabella Supabase". Qui l'oracolo
    // equivalente e osservabile senza credenziali service-role è la POST di
    // upload andata a buon fine: se la coda fosse bloccata da un'operazione
    // fatale, questa non partirebbe mai.
    //
    // ⚠️ L'attesa è di 5 minuti, non di 30 secondi, ed è un TETTO, non una
    // previsione. Serve perché al primo avvio l'import FR-36 mette in coda
    // ~27.600 righe e PowerSync le carica IN ORDINE, quindi l'ingrediente
    // creato qui finisce in fondo: con 30s si misurava la lunghezza della coda,
    // non l'invariante — che è "la coda avanza e prima o poi ci arriva", cioè
    // che nessuna operazione fatale l'ha inchiodata. Se questa attesa scade
    // davvero, il sospetto giusto resta quello originale: una scrittura
    // respinta in modo permanente che blocca tutte le successive.
    // (Il `test.setTimeout(420_000)` corrispondente è in cima al caso: serve
    // anche ai passi precedenti, che al primo avvio pagano lo stesso carico.)
    await expect
      .poll(
        () =>
          s.responses
            .slice(primaDelle)
            .filter(
              (r) =>
                r.url.includes('/rest/v1/ingredient') &&
                ['POST', 'PATCH', 'PUT'].includes(r.method) &&
                r.status >= 200 &&
                r.status < 300,
            ).length,
        {
          message:
            'coda di upload bloccata: nessuna scrittura riuscita in 5 minuti',
          timeout: 300_000,
          intervals: [1000, 2000, 5000],
        },
      )
      .toBeGreaterThan(0);
  });

  test('SM-7 — un piatto creato compare nel catalogo senza refresh', async () => {
    // Prima di toccare il catalogo, aspetta che l'import di fondo abbia finito:
    // altrimenti la lista cresce durante il caso e l'assert sulla riga nuova
    // corre contro uno snapshot vecchio. Vedi `waitForRecipeImport`.
    //
    // Il timeout va alzato oltre il default della config: l'import del batch
    // completo misura ~134s su web (2.810 ricette, ~27.600 righe ingrediente),
    // e dopo l'import la coda di upload tiene occupato il worker SQLite. Senza,
    // il caso muore per timeout DEL TEST prima ancora che l'attesa scada — ed
    // è un fallimento che punta al posto sbagliato, perché la schermata mostra
    // "Nessun piatto trovato" come se fosse la ricerca a non funzionare.
    test.setTimeout(540_000);
    await waitForRecipeImport(s.page);

    await goToTab(s.page, 'Piatti');
    await fab(s.page).click();
    await attendiFoglio(s.page);

    await typeInto(textField(s.page), piatto);

    // Sorgente ricetta (FR-35). Scritta come la scriverebbe una persona, in
    // minuscolo e con gli spazi: l'app la canonicalizza nella chiave
    // `famiglia` al salvataggio, ed è quello che SM-14 filtra (dal 16/12/2026
    // l'unica sorgente con una label curata: i siti non sono più nel codice). Indice 2 = terzo campo dell'editor
    // (nome, URL ricetta, sorgente) — vedi il conteggio più sotto.
    await typeInto(textField(s.page, 2), 'ricetta di famiglia');

    // Aggancia l'ingrediente creato in SM-5: serve a SM-8, SM-9 e alla Lista.
    await s.page.getByRole('button', { name: 'Aggiungi' }).first().click();
    // Il picker ha una sua SearchBar: puntarla per ruolo invece che per
    // posizione elimina la corsa (l'`input` in fondo all'editor esiste già:
    // è il campo URL ricetta, e su una macchina lenta è lì che finiva il testo).
    const ricerca = s.page.getByRole('searchbox', { name: 'Cerca un ingrediente' });
    await expect(ricerca, 'il picker ingredienti non si è aperto').toBeVisible({
      timeout: 15_000,
    });
    await typeInto(ricerca, RUN_STAMP);
    await s.page.getByRole('button', { name: reIngrediente }).first().click();

    // La riga ingrediente aggiunge un campo quantità in fondo: senza un valore
    // valido il salvataggio viene rifiutato (dishEditorInvalidQty).
    //
    // Il punto di sincronizzazione è il CONTEGGIO degli input, non il nome
    // dell'ingrediente: l'editor non espone quel nome nell'albero semantico
    // (verificato — la riga è un nodo senza label). Da 3 campi (nome piatto,
    // URL ricetta, sorgente) si passa a 4: aspettare il quarto prova che la riga
    // è stata aggiunta davvero e garantisce che `last()` sia la quantità.
    //
    // ⚠️ Questo numero è accoppiato al numero di campi dell'editor: era 3 finché
    // esistevano solo nome + URL, ed è passato a 4 con il campo "Sorgente"
    // (FR-35). Chi aggiunge un campo all'editor piatto deve aggiornarlo qui —
    // altrimenti il caso non fallisce dicendo "manca un campo": scrive la
    // quantità nel campo sbagliato e muore dopo, sul salvataggio.
    await attendiFoglio(s.page);
    await expect(
      s.page.locator('flt-semantics > input'),
      'la riga ingrediente non è stata aggiunta al piatto',
    ).toHaveCount(4, { timeout: 10_000 });
    await typeInto(s.page.locator('flt-semantics > input').last(), '100');

    await s.page.getByRole('button', { name: 'Salva' }).first().click();

    // Reattività: nessun reload, il catalogo deve riemettere da solo.
    //
    // ⚠️ 10s non bastano col batch completo, e la differenza fra "lento" e
    // "rotto" qui è tutta: il catalogo si ricrea rientrando dall'editor
    // (`_reloadAfter`), cioè tre query su 2.810 piatti, mentre la coda di
    // upload sta ancora scaricando ~27.600 righe sul worker SQLite. Il limite
    // è alzato a 2 minuti e il tempo REALE viene stampato: se un giorno si
    // avvicina al limite, il numero lo dice prima che il caso diventi rosso.
    await cerca(s.page, RUN_STAMP);
    const riga = s.page.getByRole('button', { name: rePiatto }).first();
    const t0 = Date.now();
    await expect(riga).toBeVisible({ timeout: 120_000 });
    console.log(`SM-7 — il piatto nuovo è comparso in ${Date.now() - t0} ms`);

    // Qui si verificava anche il badge sorgente sulla riga. Dal FR-39
    // (09/10/2026) la riga del catalogo non mostra più la sorgente: la label
    // curata si verifica in SM-14, sul chip del foglio filtri.
  });

  test('SM-14 — il filtro per sorgente isola le ricette di quella fonte', async () => {
    // FR-35. ⚠️ Caso NON ancora calibrato su un deploy reale (la feature non era
    // deployata quando è stato scritto): se fallisce alla prima run, verificare
    // il ruolo semantico dei chip del foglio filtri prima di dare per scontata
    // una regressione. Il `.or()` sotto copre già button↔checkbox.
    await goToTab(s.page, 'Piatti');

    // Il foglio filtri si apre dalla toolbar: quello è l'unico IconButton con
    // tooltip "Filtri" della schermata.
    await s.page.getByRole('button', { name: 'Filtri' }).first().click();

    // Il chip si cerca per la label CURATA ("Ricetta di famiglia"), mentre SM-7
    // ha digitato "ricetta di famiglia": se la canonicalizzazione si rompe, il
    // chip mostra lo slug umanizzato "Ricetta Di Famiglia", e la regex (che,
    // a differenza di una stringa, distingue le maiuscole) non lo trova. È
    // l'oracolo della label curata da quando la riga del catalogo non mostra
    // più la sorgente (FR-39; prima stava in SM-7).
    const chip = s.page
      .getByRole('checkbox', { name: /Ricetta di famiglia/ })
      .or(s.page.getByRole('button', { name: /Ricetta di famiglia/ }))
      .first();
    await expect(
      chip,
      'sezione "Sorgente" assente nel foglio filtri (watchDistinctSources non emette?)',
    ).toBeVisible({ timeout: 15_000 });
    await chip.click();
    await s.page.getByRole('button', { name: 'Conferma' }).first().click();

    // L'oracolo è il conteggio dei risultati: i piatti seedati non hanno
    // sorgente, quindi con il filtro attivo resta SOLO il piatto di SM-7. Un
    // filtro rotto (ignorato) lascerebbe visibile tutto il catalogo.
    await expect(
      sem(s.page, /^1 piatto$/).first(),
      'il filtro per sorgente non ha ridotto il catalogo a una sola ricetta',
    ).toBeVisible({ timeout: 10_000 });
    await expect(s.page.getByRole('button', { name: rePiatto }).first()).toBeVisible();

    // Ripulisce lo stato per i casi successivi (i filtri sono per-sessione).
    await s.page.getByRole('button', { name: 'Azzera filtri' }).first().click();
  });

  // ───────────────────────────────────────────────── protezioni FR-16 / FR-17

  test('SM-8 — un ingrediente in uso non è eliminabile', async () => {
    await goToTab(s.page, 'Ingredienti');
    await cerca(s.page, RUN_STAMP);
    await s.page.getByRole('button', { name: reIngrediente }).first().click();
    await s.page.getByRole('button', { name: 'Elimina' }).first().click();

    // Lo snackbar vive nella live region fuori dall'albero semantico: si trova
    // con getByText, non con un locator su flt-semantics.
    await expect(s.page.getByText(/è usato in \d+ piatt/).first()).toBeVisible({
      timeout: 10_000,
    });
    // …e l'invariante vera: la riga è ancora lì, ancora marcata come in uso.
    const riga = s.page.getByRole('button', { name: reIngrediente }).first();
    await expect(riga).toBeVisible();
    expect(await semText(riga)).toMatch(/1 piatto/);
  });

  test('SM-9 — l\'unità di un ingrediente in uso è bloccata', async () => {
    await goToTab(s.page, 'Ingredienti');
    await s.page.getByRole('button', { name: reIngrediente }).first().click();
    await s.page.getByRole('button', { name: 'Modifica' }).first().click();

    // Il dropdown disabilitato non espone `aria-disabled` (Flutter lo rende un
    // bottone semplice), quindi l'oracolo osservabile è l'helper text del campo.
    await expect(
      s.page.getByText("Bloccata: l'ingrediente è già usato in un piatto").first(),
    ).toBeVisible({ timeout: 10_000 });

    // Il form è un modal bottom sheet: non ha "Annulla", si chiude con Esc.
    await s.page.keyboard.press('Escape');
  });

  // ──────────────────────────────────────────── piano: copia settimana, ospiti

  test('SM-10 — copia settimana precedente su settimana vuota rigenera la Lista', async () => {
    await goToTab(s.page, 'Piano');

    // La cena di OGGI: è l'unico giorno garantito dentro l'orizzonte della
    // Lista (FR-10: date ≥ today) qualunque sia il giorno in cui gira la suite.
    // Sopra la griglia c'è la card «Stasera» (FR-46), che mostra la stessa
    // cena: `.first()` resta sulla riga perché la card non dice mai «Nessun
    // piatto» (né «Oggi», che SM-11/13 cliccano in strict mode, né ha bottoni
    // senza nome — le frecce qui sotto). Sul Piano il piatto si cerca con
    // `rigaPiano`, mai con `semAny(piatto)`: la card lo mostra sempre, quindi
    // quell'asserzione passerebbe anche se la griglia fosse vuota.
    const oggi = await giornoFra(s.page, 0);
    await s.page
      .getByRole('button', { name: new RegExp(`\\b${oggi}\\b.*Nessun piatto`) })
      .first()
      .click();

    await s.page.getByRole('button', { name: 'Aggiungi piatto' }).first().click();
    await cerca(s.page, RUN_STAMP);
    await s.page.getByRole('checkbox', { name: rePiatto }).first().click();
    // Il conteggio nel bottone è il vero punto di sincronizzazione: esiste solo
    // quando la selezione è arrivata al framework.
    await s.page.getByRole('button', { name: 'Aggiungi (1)' }).click({ timeout: 15_000 });
    await expect(semAny(s.page, piatto).last()).toBeVisible({ timeout: 10_000 });

    await s.page.getByRole('button', { name: 'Indietro' }).first().click();
    await expect(rigaPiano(s.page, oggi, piatto)).toBeVisible({ timeout: 10_000 });

    // Settimana successiva (vuota) → copia. Le frecce del selettore settimana
    // sono IconButton senza tooltip: due soli bottoni senza nome, [prev, next].
    const frecce = s.page.locator('flt-semantics[role="button"]').filter({ hasNotText: /\S/ });
    await expect(frecce, 'le frecce settimana non sono più 2 bottoni anonimi').toHaveCount(2);
    await frecce.nth(1).click();
    await s.page.getByRole('button', { name: 'Copia settimana precedente' }).click();

    // FR-19: i piatti devono comparire SUBITO nella vista corrente, senza
    // navigare via e tornare (copyWeek non atomico era il bug storico). La cena
    // copiata è lo stesso giorno della settimana dopo, cioè fra 7 giorni (le
    // finestre sono 7 date consecutive, qualunque sia il primo giorno).
    // ⚠️ Non `semAny(piatto)`: la card «Stasera» mostra la cena di oggi anche su
    // questa settimana, e l'asserzione passerebbe pure con una copia fallita.
    await expect(
      rigaPiano(s.page, await giornoFra(s.page, 7), piatto),
      'la cena copiata non compare nella settimana corrente (FR-19)',
    ).toBeVisible({ timeout: 5_000 });

    await goToTab(s.page, 'Lista');
    await expect(semAny(s.page, ingrediente).last()).toBeVisible({ timeout: 20_000 });
  });

  test('SM-11 — cambiare i commensali riscala le quantità senza refresh', async () => {
    await goToTab(s.page, 'Lista');
    const prima = await semText(semAny(s.page, ingrediente).last());

    await goToTab(s.page, 'Piano');
    await s.page.getByRole('button', { name: 'Oggi' }).click();
    // La riga della griglia, non il piatto nella card «Stasera»: quello apre il
    // dettaglio del piatto, dove «Commensali» non c'è (vedi `rigaPiano`).
    await rigaPiano(s.page, await giornoFra(s.page, 0), piatto).click({ timeout: 15_000 });

    // Timeout esplicito: se si è aperta la schermata sbagliata, fallisce in
    // secondi e non dopo i 10 minuti del test.
    await s.page.getByRole('button', { name: /Commensali/ }).first().click({ timeout: 15_000 });
    // Il dialog ha due IconButton senza nome: [−, +]. Lo stepper va cercato
    // DENTRO il dialog: sulla schermata cena c'è un altro bottone senza nome —
    // la ✕ che rimuove il piatto dalla cena — ed è l'ultimo del sottoalbero.
    // Cercandolo a livello di pagina, se il dialog non fosse ancora montato i
    // quattro click cancellerebbero il piatto invece di alzare i commensali:
    // un test che distrugge lo stato che sta verificando.
    const dialog = s.page.locator('flt-semantics[role="alertdialog"]');
    await expect(dialog, 'il dialog commensali non si è aperto').toBeVisible({
      timeout: 10_000,
    });
    const passi = dialog.locator('flt-semantics[role="button"]').filter({ hasNotText: /\S/ });
    await expect(passi, 'lo stepper commensali non è più [−, +]').toHaveCount(2);
    for (let i = 0; i < 4; i++) await passi.last().click();
    await dialog.getByRole('button', { name: 'Conferma' }).click();
    await s.page.getByRole('button', { name: 'Indietro' }).first().click();

    await goToTab(s.page, 'Lista');
    await expect
      .poll(() => semText(semAny(s.page, ingrediente).last()), {
        message: 'la quantità non si è riscalata: stream Lista non reattivo agli ospiti',
        timeout: 15_000,
      })
      .not.toBe(prima);
  });

  // ──────────────────────────────────────────────── origini esterne e console

  test('BT-08 — nessuno script di terze parti da host non previsti', async () => {
    // Previene la regressione trovata il 29/07/2026: web/index.html caricava in
    // <head>, bloccante, il bundle di flutter-passkeys da un asset di release
    // GitHub. Oltre al rischio di disponibilità e supply chain, avrebbe rotto
    // il boot al passaggio della CSP da Report-Only a enforce, perché la
    // policy è tarata solo su CanvasKit + Supabase + PowerSync.
    const consentiti = [
      new URL(APP_URL).host, // self
      /\.supabase\.co$/, // Supabase (auth + PostgREST)
      /\.journeyapps\.com$/, // PowerSync
      /\.gstatic\.com$/, // CanvasKit + font Roboto
      /\.googleapis\.com$/, // font
      // Turnstile (P1.3): caricato SOLO da /captcha.html, che il Worker serve
      // con una CSP propria che lo ammette. Compare quando il build ha
      // TURNSTILE_SITE_KEY (dal 14/12/2026): l'app vera non lo carica mai.
      'challenges.cloudflare.com',
    ];

    const estranei = [...new Set(
      s.responses
        .filter((r) => r.url.startsWith('http'))
        .map((r) => new URL(r.url).host)
        .filter(
          (host) =>
            !consentiti.some((c) =>
              typeof c === 'string' ? c === host : c.test(host),
            ),
        ),
    )];

    expect(
      estranei,
      'host esterni non previsti: aggiungili all\'allowlist solo se sono davvero necessari — e allora devono stare anche nella CSP',
    ).toEqual([]);
  });

  test('BT-07 — nessun errore bloccante in console al primo caricamento', async () => {
    // La CSP è in Report-Only o applicata a seconda dell'istanza (variabile
    // CSP_ENFORCE, CLAUDE.md P2.2). In Report-Only Chrome logga le violazioni
    // come console.error con il prefisso sotto: non bloccano nulla, quindi
    // non fanno fallire il caso. Con la CSP applicata una violazione è una
    // risorsa BLOCCATA, loggata senza quel prefisso: il caso fallisce (BT-363).
    //
    // ⚠️ Il prefisso di Chrome è `[Report Only]` — con lo SPAZIO, non il
    // trattino dell'header `Content-Security-Policy-Report-Only`. Un filtro sul
    // solo trattino non aggancia nulla: matchiamo entrambe le forme.
    const reportOnly = /\[report[\s-]only\]|content-security-policy-report-only/i;

    const grave = (l: string) => /^(error|pageerror)/i.test(l) && !reportOnly.test(l);

    // Il caso è "al primo caricamento": si giudica lo snapshot dei log preso a
    // fine boot, non tutta la sessione. Gli errori che nascono DOPO, durante il
    // flusso, sono comunque riportati sotto — non vengono nascosti, ma non
    // fanno fallire un caso che parla d'altro.
    expect(logAvvio.filter(grave), 'errori in console al primo caricamento').toEqual([]);

    const dopoAvvio = s.logs.slice(logAvvio.length).filter(grave);
    if (dopoAvvio.length > 0) {
      console.log(
        `BT-07 — ${dopoAvvio.length} errori NON al boot, durante il flusso smoke ` +
          '(osservazione aperta, vedi docs/Forkast_Browser_Test_Suite.md):\n' +
          dopoAvvio
            .map((l) => `  · ${l.split('\n').slice(0, 3).join(' / ')}`)
            .join('\n'),
      );
    }

    // Le violazioni report-only non fanno fallire il caso, ma vanno viste:
    // sono la lista di cose da chiudere prima di passare la CSP a enforce.
    const daChiudere = s.logs.filter((l) => reportOnly.test(l));
    if (daChiudere.length > 0) {
      console.log(
        `BT-07 — ${daChiudere.length} violazioni CSP in Report-Only (non bloccanti, da chiudere prima di enforce):\n` +
          daChiudere.map((l) => `  · ${l.slice(0, 200)}`).join('\n'),
      );
    }
  });

  test('SM-13 — la cena di DOMENICA sopravvive al sync', async () => {
    // Previene la regressione trovata il 29/07/2026: `plan_day.day_of_week`
    // nasceva (00001) con CHECK (day_of_week BETWEEN 0 AND 6) mentre il client
    // usa la convenzione DateTime.weekday, 1 = lunedì … 7 = DOMENICA. La riga
    // di domenica veniva rifiutata da Postgres come violazione di classe 23;
    // `isFatalUploadError` la classifica (correttamente) come permanente e la
    // SALTA per non bloccare la coda, quindi il server non la riceve mai e il
    // sync-down successivo la revoca in locale: la cena di domenica spariva da
    // sola dopo pochi secondi, senza nessun errore a schermo. Lunedì→sabato
    // funzionavano, il che rendeva il bug invisibile a un test "in un giorno
    // qualsiasi". Fix: migration 00024 (CHECK … BETWEEN 1 AND 7).
    //
    // L'attesa è volutamente lunga: il sintomo NON è "non si scrive", è "si
    // scrive e poi torna indietro" al giro di sync successivo.
    //
    // La domenica è quella di DUE settimane avanti, non la corrente (11/10/2026,
    // run rosso di domenica): SM-10 pianifica il piatto sulla cena di OGGI e la
    // copia sulla settimana dopo. Di domenica, quindi, la domenica corrente e la
    // successiva hanno già il piatto: il picker lo mostra spuntato e
    // disabilitato ("Già in questa cena") e il click aspettava fino al timeout
    // del test, 10 minuti. Il "Nessun piatto" nel nome è la precondizione
    // esplicita, e i timeout sui click fanno fallire in secondi, non in minuti.
    await goToTab(s.page, 'Piano');
    await s.page.getByRole('button', { name: 'Oggi' }).click();
    const frecce = s.page.locator('flt-semantics[role="button"]').filter({ hasNotText: /\S/ });
    await expect(frecce, 'le frecce settimana non sono più 2 bottoni anonimi').toHaveCount(2);
    await frecce.nth(1).click();
    await frecce.nth(1).click();
    await s.page
      .getByRole('button', { name: /^dom\b[\s\S]*Nessun piatto/ })
      .first()
      .click({ timeout: 15_000 });

    await s.page.getByRole('button', { name: 'Aggiungi piatto' }).first().click();
    await cerca(s.page, RUN_STAMP);
    await s.page.getByRole('checkbox', { name: rePiatto }).first().click({ timeout: 15_000 });
    await s.page.getByRole('button', { name: 'Aggiungi (1)' }).click({ timeout: 15_000 });

    await expect(semAny(s.page, piatto).last()).toBeVisible({ timeout: 10_000 });
    await s.page.waitForTimeout(15_000);
    await expect(
      semAny(s.page, piatto).last(),
      'la cena di domenica è stata revocata dal sync (CHECK day_of_week 0..6 vs 1..7)',
    ).toBeVisible();
  });
});
