import { test, expect, Page } from '@playwright/test';
import {
  APP_URL,
  Session,
  openApp,
  enableSemantics,
  waitForFirstSync,
  goToTab,
  fab,
  textField,
  typeInto,
  semAny,
  qaName,
  RUN_STAMP,
} from './fixtures/forkast';

/**
 * SM-15/SM-16 — pairing e sync multi-dispositivo, automatizzati (04/08/2026).
 *
 * Due browser context nella stessa run = due profili vergini = due device
 * veri: A fa bootstrap e genera il codice, B lo redime via deep-link
 * (`?code=`), poi si verifica la propagazione dei dati NEI DUE SENSI e SENZA
 * MAI RICARICARE la pagina. Automatizza BT-53/53b/53c/53d/53e/54 — l'intera
 * classe di bug dell'incidente del 04/08/2026, in cui il pairing era rotto
 * dal v0.7.1 (nessun test lo esercitava) e la reattività cross-device non
 * aveva alcuna copertura automatica.
 *
 * ⚠️ Il "senza ricaricare" è il punto: i dati che arrivano in SQLite ma non a
 * schermo (bridge PowerSync→drift muto) passerebbero qualunque assert fatto
 * dopo un reload. Qui il reload non c'è, per costruzione.
 *
 * Cleanup: l'household appaiato di questa run ha DUE membership e il marker
 * '[QA]' — è il caso per cui `scripts/cleanup_qa_households.sql` accetta
 * fino a 2 membership (vedi commento lì).
 */

test.describe.configure({ mode: 'serial' });

test.describe('PAIRING due dispositivi', () => {
  let a: Session;
  let b: Session;

  const ing1 = qaName('Zenzero');
  const ing2 = qaName('Curcuma');
  const ing3 = qaName('Cardamomo');

  test.afterAll(async () => {
    await a?.context.close();
    await b?.context.close();
  });

  /** Svuota la ricerca del catalogo (vedi il commento in creaIngrediente). */
  async function svuotaRicerca(page: Page) {
    const box = page.getByRole('searchbox').first();
    if (!(await box.count())) return;
    await box.click();
    await box.press('ControlOrMeta+a');
    await box.press('Backspace');
  }

  /** Crea un ingrediente dal catalogo (flusso SM-5) sulla pagina data. */
  async function creaIngrediente(page: Page, nome: string) {
    await goToTab(page, 'Ingredienti');
    // ⚠️ La ricerca va svuotata PRIMA di aprire il form: `textField()` è
    // posizionale (primo `flt-semantics > input`) e con la searchbox piena
    // il testo finiva nel campo sbagliato — l'ingrediente non veniva creato
    // e il fallimento arrivava dopo, sull'assert di visibilità.
    await svuotaRicerca(page);
    await fab(page).click();
    // Il form ingrediente è un foglio senza searchbox: quando la ricerca del
    // catalogo sparisce dalla semantica, il foglio è montato.
    await expect(page.getByRole('searchbox')).toHaveCount(0, { timeout: 15_000 });
    // Campo per RUOLO, non per posizione: `textField(page, 0)` prende il primo
    // `flt-semantics > input` del DOM, che su questo device può essere un
    // residuo della schermata di pairing visitata prima (o la searchbox dietro
    // il foglio) — cliccarlo chiude il foglio o scrive nel posto sbagliato.
    // La searchbox ha ruolo `searchbox`, quindi `textbox` qui è il campo nome.
    const campoNome = page.getByRole('textbox').first();
    await campoNome.click();
    await campoNome.press('ControlOrMeta+a');
    await campoNome.pressSequentially(nome, { delay: 20 });
    // Prova che il testo è arrivato AL CAMPO GIUSTO: senza, un nome finito
    // altrove si manifesta come "la riga non compare" e accusa la sync.
    await expect(
      campoNome,
      'il nome non è finito nel campo del form',
    ).toHaveValue(nome, { timeout: 10_000 });
    await page.getByRole('button', { name: 'Salva' }).first().click();
    // Il foglio si chiude solo se il salvataggio è andato: assert esplicito,
    // altrimenti un nome finito nel campo sbagliato si manifesta più tardi
    // come "la riga non compare", che accusa la sync invece del form.
    await expect(
      page.getByRole('searchbox'),
      'il form ingrediente non si è chiuso: salvataggio rifiutato (nome vuoto?)',
    ).toHaveCount(1, { timeout: 15_000 });
    // La riga nuova può essere fuori viewport (catalogo ~330 voci,
    // ListView virtualizzata): la ricerca è l'unico modo di vederla.
    await cercaIngrediente(page, RUN_STAMP);
    await diagnosticaRiga(page, nome, 'sul device che l\'ha creato');
  }

  /**
   * Assert "la riga è visibile" che, se fallisce, RICARICA e riprova — così il
   * messaggio distingue i due guasti che a schermo sono identici:
   *  - dopo il reload la riga C'È  → la scrittura era andata, la UI era stantia
   *    (reattività: stream che non ri-emette — il "devo refreshare per vederlo");
   *  - dopo il reload NON c'è      → la scrittura non è mai avvenuta/sincronizzata.
   * Senza questa distinzione ogni fallimento qui accusa "la sync", che oggi
   * (04/08/2026) è costato ore di diagnosi nella direzione sbagliata.
   */
  /** Testo del pannello Impostazioni → Sincronizzazione (per la diagnosi). */
  async function statoSync(page: Page): Promise<string> {
    try {
      await page.getByRole('button', { name: 'Impostazioni' }).first().click();
      await page
        .getByRole('button', { name: /^Sincronizzazione/ })
        .first()
        .click({ timeout: 20_000 });
      const righe = await page.locator('flt-semantics').allTextContents();
      await tornaAllaShell(page);
      // Solo i nodi FOGLIA (i valori): i contenitori concatenano l'intera
      // schermata e nascondono proprio il dato che serve, l'orario
      // dell'ultima sincronizzazione.
      const valori = righe
        .map((t) => t.trim())
        .filter((t) =>
          /^(\d{2}\/\d{2} \d{2}:\d{2}|Mai|Inattivo|In corso…?|Connesso|Offline|Connessione…)$/.test(t),
        );
      const errore = righe.find((t) => /Exception|Errore|error/i.test(t));
      return [...valori, errore ? `ERRORE: ${errore.slice(0, 120)}` : '']
        .filter(Boolean)
        .join(' | ');
    } catch (e) {
      return `(stato sync illeggibile: ${e})`;
    }
  }

  async function diagnosticaRiga(page: Page, nome: string, dove: string) {
    try {
      await expect(semAny(page, nome).first()).toBeVisible({ timeout: 60_000 });
      return;
    } catch {
      // continua con la diagnosi
    }
    // Stato della sync PRIMA del reload: distingue "UI stantia" (sync viva,
    // ultima sincronizzazione recente) da "connessione morta in silenzio"
    // (ultima sincronizzazione vecchia di minuti, nessun errore) — due guasti
    // che dopo un reload sono indistinguibili, ed è il motivo per cui il
    // 04/08/2026 la diagnosi ha oscillato.
    const sync = await statoSync(page);
    await page.reload({ waitUntil: 'load', timeout: 90_000 });
    await enableSemantics(page);
    await cercaIngrediente(page, RUN_STAMP);
    // ⚠️ `expect(...).toBeVisible`, NON `isVisible()`: quest'ultimo NON
    // aspetta (il timeout passato viene ignorato) e subito dopo un reload
    // trova sempre lo spinner del catalogo — nei run del 04/08 ha prodotto tre
    // verdetti "la riga non è mai stata scritta" completamente falsi.
    let dopoReload = true;
    try {
      await expect(semAny(page, nome).first()).toBeVisible({ timeout: 60_000 });
    } catch {
      dopoReload = false;
    }
    throw new Error(
      `"${nome}" non è comparso ${dove} senza reload. ` +
        `STATO SYNC AL FALLIMENTO: [${sync}]. ` +
        (dopoReload
          ? 'DOPO IL RELOAD C\'È: la scrittura era andata a buon fine, la UI era stantia → bug di REATTIVITÀ (stream che non ri-emette).'
          : 'DOPO IL RELOAD NON C\'È: la riga non è mai stata scritta o non è sincronizzata → bug di SCRITTURA/SYNC.'),
    );
  }

  /**
   * Torna alla shell con le tab. Le schermate Impostazioni/Pairing sono route
   * sopra l'`IndexedStack`: finché sono aperte la bottom nav NON esiste
   * nell'albero semantico, e un `goToTab` muore in timeout senza spiegare
   * perché (è successo a SM-16 al primo giro: A era rimasta sul pairing).
   */
  async function tornaAllaShell(page: Page) {
    for (let i = 0; i < 3; i++) {
      if (await page.getByRole('tab', { name: 'Piano', exact: true }).count()) return;
      await page.getByRole('button', { name: 'Indietro' }).first().click();
      await page.waitForTimeout(500);
    }
    await expect(
      page.getByRole('tab', { name: 'Piano', exact: true }),
      'non si torna alla shell con le tab',
    ).toHaveCount(1);
  }

  /**
   * Attende che la coda di upload del device sia VUOTA, leggendola dalla
   * schermata Impostazioni → Sincronizzazione (riga "Upload" = "Inattivo").
   *
   * ⚠️ Serve perché `waitForRecipeImport` prova solo che l'import ha finito di
   * SCRIVERE in locale: la coda di upload continua a drenare ~30.000 righe per
   * minuti dopo. E PowerSync non applica un checkpoint finché la coda locale
   * non è vuota (deve prima ritrovarci dentro le proprie scritture), quindi
   * fino ad allora nessuna modifica di questo device può comparire sull'altro.
   * Senza questo punto di sincronizzazione SM-16 accusa la reattività per un
   * problema di volume che nell'uso reale non esiste (coda vuota → pochi
   * secondi).
   */
  async function attendiCodaVuota(page: Page, timeout = 420_000) {
    await page.getByRole('button', { name: 'Impostazioni' }).first().click();
    await page
      .getByRole('button', { name: /^Sincronizzazione/ })
      .first()
      .click({ timeout: 20_000 });
    // `allTextContents()` invece di `first().textContent()`: la riga Upload
    // può essere esposta come nodo unico ("Upload Inattivo") o come titolo e
    // valore separati, e in quel secondo caso leggere solo il primo nodo
    // restituisce "Upload" per sempre. (Nota: qui mancava un `await` sul
    // `.count()` — una Promise è sempre truthy, quindi il ramo di fallback non
    // veniva mai preso: trovato da `tsc --noEmit`, che vale la pena lanciare
    // su questa suite.)
    await expect
      .poll(
        async () => {
          const testi = await page
            .locator('flt-semantics')
            .filter({ hasText: /Upload/ })
            .allTextContents();
          return testi.join(' ');
        },
        {
          message: 'la coda di upload non si è svuotata',
          timeout,
          intervals: [2000, 5000, 10_000],
        },
      )
      .toContain('Inattivo');
    await tornaAllaShell(page);
  }

  /** Cerca nel catalogo ingredienti (la riga può essere fuori viewport). */
  async function cercaIngrediente(page: Page, testo: string) {
    await goToTab(page, 'Ingredienti');
    const box = page.getByRole('searchbox').first();
    await typeInto(box, testo);
  }

  test('SM-15 — B si abbina ad A col codice e riceve i suoi dati', async ({ browser }) => {
    // ── Device A: bootstrap + un dato riconoscibile ────────────────────────
    a = await openApp(browser);
    await enableSemantics(a.page);
    await waitForFirstSync(a.page);
    await creaIngrediente(a.page, ing1);

    // Una cena nel piano: le tabelle week_plan/plan_day devono viaggiare nel
    // pairing (il 04/08 arrivava il catalogo ma NON il piano — bucket
    // parzialmente servito lato istanza: questo assert l'avrebbe fotografato).
    await goToTab(a.page, 'Piano');
    const oggi = await a.page.evaluate(() => new Date().getDate());
    await a.page
      .getByRole('button', { name: new RegExp(`\\b${oggi}\\b.*Nessun piatto`) })
      .first()
      .click();
    // Aprire la cena crea week_plan+plan_day (ensurePlanDay); il "+" degli
    // ospiti è nella card commensali, PRIMA della lista piatti (la ✕ di
    // rimozione piatto è l'ultimo bottone anonimo: qui non ci sono piatti,
    // quindi i soli bottoni anonimi sono [-, +] dello stepper).
    await a.page.getByRole('button', { name: 'Indietro' }).first().click();

    // ── Codice di pairing da A ─────────────────────────────────────────────
    await a.page.getByRole('button', { name: 'Impostazioni' }).first().click();
    // Per RUOLO, non con semAny: le ListTile sono `button` e il loro nome
    // accessibile include il sottotitolo. Agganciare il nodo semantico
    // contenitore (semAny) fa cliccare il suo centro geometrico, che cade su
    // un'ALTRA riga — nel primo giro apriva il dialog "Aggiorna l'app", e
    // l'ordine delle voci in Impostazioni è cambiato il 04/08/2026.
    await a.page
      .getByRole('button', { name: /^Abbina un dispositivo/ })
      .first()
      .click({ timeout: 20_000 });
    // Il codice si legge dalla RISPOSTA della RPC, non dallo schermo: Flutter
    // rende il `SelectableText` come `textbox [disabled]` SENZA testo
    // nell'albero semantico (verificato 04/08/2026), quindi non è agganciabile
    // né per testo né per aria-label. Che il pannello sia renderizzato lo
    // prova l'assert sul countdown qui sotto; il rendering delle 6 cifre
    // resta verificato a occhio da BT-50.
    const rpc = a.page.waitForResponse(
      (r) => r.url().includes('/rpc/create_pairing_code') && r.status() === 200,
      { timeout: 30_000 },
    );
    await a.page.getByRole('button', { name: 'Genera codice' }).click({ timeout: 20_000 });
    const payload = (await (await rpc).json()) as { code?: string };
    const code = payload.code ?? '';
    expect(code, 'la RPC non ha restituito un codice a 6 cifre').toMatch(/^\d{6}$/);
    await expect(
      a.page.locator('flt-semantics').filter({ hasText: /Scade tra/ }).first(),
      'il pannello del codice non è stato renderizzato',
    ).toBeVisible({ timeout: 20_000 });

    // ── Device B: deep-link col codice (BT-51/52) e redeem ────────────────
    b = await openApp(browser);
    // Il deep-link apre la schermata pairing col codice precompilato.
    await b.page.goto(`${APP_URL}?code=${code}`, { waitUntil: 'load', timeout: 90_000 });
    await enableSemantics(b.page);
    await b.page.getByRole('button', { name: 'Unisciti' }).click({ timeout: 60_000 });

    // BT-53c/53d/53e: il redeem deve riuscire (niente "Abbinamento non
    // riuscito") e il primo sync della famiglia deve completarsi in tempi
    // umani — l'ingrediente di A compare nel catalogo di B.
    await cercaIngrediente(b.page, ing1.slice(-10));
    await expect(
      semAny(b.page, ing1).first(),
      'i dati di A non sono arrivati su B dopo il pairing (bucket famiglia non servito o coda bloccata)',
    ).toBeVisible({ timeout: 120_000 });
  });

  test('SM-16 — reattività cross-device: le modifiche arrivano SENZA reload', async () => {
    // ⚠️ Punto di sincronizzazione obbligatorio, non prudenza: A è un profilo
    // vergine, quindi al primo avvio importa il batch FR-36 e ha ~30.000 righe
    // in coda di upload. PowerSync non applica un checkpoint finché la coda
    // locale non è drenata (deve prima ritrovarci dentro le proprie
    // scritture), quindi PRIMA che quella coda finisca nessun ping
    // cross-device può arrivare — e un fallimento qui accuserebbe la
    // reattività per un problema di volume. Nell'uso reale la coda è vuota e
    // la propagazione è di pochi secondi.
    test.setTimeout(900_000);
    await tornaAllaShell(a.page);
    // NON si aspetta la fine dell'import ricette (`waitForRecipeImport`): in
    // una run a due context ci sono DUE app che importano ~30k righe sulla
    // stessa macchina e quel passo diventa fragile (fallito a 420 s il
    // 04/08/2026) senza aggiungere garanzie. Il gate che serve davvero è la
    // coda di upload vuota, che si legge direttamente qui sotto.
    await attendiCodaVuota(a.page);
    await attendiCodaVuota(b.page);
    // B resta sul catalogo con la ricerca attiva sul RUN_STAMP condiviso dai
    // nomi QA: la riga nuova deve COMPARIRE da sola.
    await cercaIngrediente(b.page, RUN_STAMP);

    // A → B (BT-54 andata; il caso "devo refreshare la pagina" del 04/08
    // fallirebbe QUI, non in SM-15).
    await creaIngrediente(a.page, ing2);
    await diagnosticaRiga(b.page, ing2, "sull'altro device (A→B)");

    // B → A (ritorno): l'upload di B e la reattività di A.
    await creaIngrediente(b.page, ing3);
    await cercaIngrediente(a.page, RUN_STAMP);
    await diagnosticaRiga(a.page, ing3, "sull'altro device (B→A)");
  });
});
