import { test, expect, Page, Locator } from '@playwright/test';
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
  waitForRecipeImport,
  scriviNomeESalva,
  semAny,
  semText,
  sem,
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
 * SM-17 (05/11/2026) aggiunge un TERZO profilo, C, col gate di bootstrap
 * chiuso (migrazione 00034) simulato lato client: senza codice deve vedere la
 * schermata di unione, col codice di A deve entrare e ricevere i dati.
 *
 * Cleanup: l'household appaiato di questa run ha TRE membership (A, B, C) e il
 * marker '[QA]' — è il caso per cui `scripts/cleanup_qa_households.sql`
 * accetta fino a 3 membership (vedi commento lì).
 */

test.describe.configure({ mode: 'serial' });

test.describe('PAIRING due dispositivi', () => {
  let a: Session;
  let b: Session;
  let c: Session;

  const ing1 = qaName('Zenzero');
  const ing2 = qaName('Curcuma');
  const ing3 = qaName('Cardamomo');

  test.afterAll(async () => {
    await a?.context.close();
    await b?.context.close();
    await c?.context.close();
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
    // Apri il form e NON procedere finché il campo nome non è DAVVERO visibile.
    // ⚠️ Oracolo POSITIVO, non più il solo `searchbox count 0`: quest'ultimo è
    // transitorio (la SearchBar del catalogo lascia la semantica solo a
    // animazione finita, e il suo ruolo può passare per `textbox` lungo il
    // tragitto), quindi `getByRole('textbox').first()` può risolvere sulla
    // searchbox del catalogo rimasta DIETRO il foglio — non visibile. Era il
    // guasto del run #50: il foglio non è montato al primo tap sul FAB (carico
    // di primo avvio, import FR-36 + drenaggio coda), e `click()` ha ritentato
    // sull'elemento nascosto per 1124 giri → i 600 s del timeout del test. Un
    // solo re-open basta: o il foglio sale, o si fallisce in ~30 s con un
    // messaggio che dice qual è il problema, invece di appendere.
    let campoNome!: Locator;
    for (let tentativo = 1; tentativo <= 2; tentativo++) {
      await fab(page).click();
      // Il form ingrediente è un foglio senza searchbox: quando la ricerca del
      // catalogo sparisce dalla semantica, il foglio sta salendo.
      await expect(page.getByRole('searchbox')).toHaveCount(0, { timeout: 15_000 });
      // Campo per RUOLO, non per posizione (`textField(page, 0)` prenderebbe il
      // primo `flt-semantics > input`, che qui può essere un residuo o la
      // searchbox dietro il foglio). La searchbox ha ruolo `searchbox`, quindi
      // il `textbox` è il campo nome — ma lo accettiamo solo quando è VISIBILE:
      // se `.first()` è la searchbox nascosta, `waitFor visible` scade e si
      // riapre il foglio invece di cliccare per sempre un elemento invisibile.
      campoNome = page.getByRole('textbox').first();
      const pronto = await campoNome
        .waitFor({ state: 'visible', timeout: 15_000 })
        .then(() => true, () => false);
      if (pronto) break;
      if (tentativo === 1) {
        console.log(
          '⚠️  creaIngrediente: il foglio ingrediente non è salito al primo tap ' +
            'sul FAB (campo nome mai visibile: il primo `textbox` era la searchbox ' +
            'del catalogo, nascosta dietro il foglio). Richiudo e riprovo una volta.',
        );
        await page.keyboard.press('Escape').catch(() => {});
      } else {
        throw new Error(
          'il form ingrediente non ha mostrato il campo nome dopo due tap sul FAB: ' +
            'il foglio non è montato (NON è un problema di sync né di scrittura). Il ' +
            'primo `textbox` risolveva sulla searchbox del catalogo, dietro il foglio.',
        );
      }
    }
    // Digitazione + salvataggio con un solo retry, e con la CHIUSURA DEL
    // FOGLIO come oracolo (l'unico che parli dello stato del framework: il
    // `toHaveValue` che stava qui leggeva il DOM e passava anche quando il
    // controller di Flutter era vuoto — vedi scriviNomeESalva).
    // 45 s e non 30: il salvataggio passa dal worker SQLite, che su questo
    // device può ancora avere del lavoro di fondo.
    await scriviNomeESalva(page, campoNome, nome);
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
      // Il pannello è montato quando la riga Upload è nell'albero: senza
      // quest'attesa `allTextContents` legge la transizione di route e torna
      // vuoto — è lo "STATO SYNC AL FALLIMENTO: []" dei run del 04-05/08.
      await expect(
        page.locator('flt-semantics').filter({ hasText: /Upload/ }).first(),
      ).toBeVisible({ timeout: 15_000 });
      // Gli spazi vanno normalizzati: la ListTile fonde titolo e valore in un
      // nodo unico separandoli con un a capo ("Upload\nInattivo"), e il
      // messaggio d'errore finisce spezzato su più righe proprio dove serve
      // leggerlo d'un fiato.
      const righe = (await page.locator('flt-semantics').allTextContents()).map(
        (t) => t.replace(/\s+/g, ' ').trim(),
      );
      await tornaAllaShell(page);
      // Niente ancore ^valore$: le ListTile FONDONO titolo e valore in un nodo
      // unico ("Upload Inattivo", "Ultima sincronizzazione 05/08 10:23"),
      // quindi nessuna foglia è mai esattamente "Inattivo" e il filtro
      // ancorato tornava [] su ogni run. Si tengono i nodi CORTI che
      // contengono un token di stato: i contenitori concatenano l'intera
      // schermata e superano il tetto di lunghezza.
      const valori = righe.filter(
        (t) =>
          t.length > 0 &&
          t.length <= 60 &&
          /(Connesso|Offline|Connessione|Inattivo|In corso|Mai|\d{2}\/\d{2} \d{2}:\d{2})/.test(t),
      );
      const errore = righe.find((t) => /Exception|Errore|error/i.test(t));
      // La riga di diagnostica reattività si prende A PARTE: è più lunga del
      // tetto di 60 caratteri qui sopra e non contiene nessun token di stato,
      // quindi il filtro la scarterebbe proprio nel run in cui serve. Si
      // sceglie il nodo PIÙ CORTO che la contiene, per la stessa ragione degli
      // altri: i contenitori concatenano l'intera schermata.
      const diagnostica = righe
        .filter((t) => /Bridge \d+/.test(t))
        .sort((a, b) => a.length - b.length)[0];
      return [
        ...new Set(valori),
        diagnostica ? `DIAGNOSTICA: ${diagnostica.slice(0, 220)}` : '',
        errore ? `ERRORE: ${errore.slice(0, 120)}` : '',
      ]
        .filter(Boolean)
        .join(' | ');
    } catch (e) {
      return `(stato sync illeggibile: ${e})`;
    }
  }

  async function diagnosticaRiga(
    page: Page,
    nome: string,
    dove: string,
    mittente?: Page,
  ) {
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
    // Per gli assert cross-device si legge anche lo stato del MITTENTE: un
    // verdetto "SCRITTURA/SYNC" senza sapere se chi ha scritto stava ancora
    // caricando è quello che il 04/08 ha fatto cercare il bug dal lato
    // sbagliato (la riga era solo in coda dietro l'upload dell'import FR-36).
    // Il testo della ricerca si legge PRIMA di tutto: il pannello e il reload
    // lo cancellano, e nell'unico screenshot del fallimento è già quello giusto.
    const ricerca = await page
      .getByRole('searchbox')
      .first()
      .inputValue({ timeout: 2_000 })
      .catch(() => '(illeggibile)');
    const sync = await statoSync(page);
    const syncMittente = mittente ? await statoSync(mittente) : null;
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
        `TESTO NELLA RICERCA DI CHI LEGGE: "${ricerca}". ` +
        `STATO SYNC DI CHI LEGGE: [${sync}]. ` +
        (syncMittente !== null
          ? `STATO SYNC DI CHI HA SCRITTO: [${syncMittente}]. `
          : '') +
        verdetto(sync, dopoReload, syncMittente),
    );
  }

  /**
   * Verdetto sul guasto, dedotto dalla diagnostica invece che dal reload.
   *
   * ⚠️ **"dopo il reload c'è" NON prova che la UI fosse stantia**, ed è
   * l'errore che questo verdetto faceva fino al 10/08/2026. Il percorso di
   * reload consuma da solo fino a ~150 s (fino a 90 s di `page.reload` + 60 s
   * di nuova attesa): in quella finestra una riga che semplicemente non era
   * ancora arrivata fa in tempo ad arrivare, e il caso concludeva "bug di
   * REATTIVITÀ" per un problema di sync. È successo nel run #27, dove la
   * diagnostica allegata allo stesso messaggio diceva il contrario: il
   * catalogo di chi leggeva aveva ri-emesso 56 volte, l'ultima 1 s prima, e
   * restituiva 334 righe contro le 335 di chi aveva scritto — stream vivo,
   * riga assente dal database.
   *
   * La regola giusta è quella: se lo stream ha ri-emesso di recente e la riga
   * non c'era, la UI era viva e il dato mancava. Vedi `SyncDiagnostics`.
   *
   * ⚠️ Il confronto con chi ha scritto viene prima, perché "ferma" non significa
   * rotta: la diagnosi si legge DOPO 60 s di attesa, quindi una riga arrivata
   * subito mostra "ult 60s fa". Il 09/11/2026 lettore e scrittore avevano le
   * stesse 417 righe e il verdetto diceva REATTIVITÀ; la ricerca conteneva il
   * testo sbagliato.
   */
  function verdetto(
    sync: string,
    dopoReload: boolean,
    syncMittente: string | null = null,
  ): string {
    const reCatalogo = /Catalogo (\d+) emissioni \(ult (\d+)s fa, (-?\d+) righe\)/;
    const m = reCatalogo.exec(sync);
    if (m) {
      const [, emissioni, secondiFa, righe] = m;
      if (syncMittente !== null && reCatalogo.exec(syncMittente)?.[3] === righe) {
        return (
          `VERDETTO: quasi certamente né sync né reattività. Il catalogo di chi legge ha ` +
          `emesso ${righe} righe (l'ultima volta ${secondiFa}s fa), tante quante chi ha ` +
          'scritto: il dato è arrivato e lo stream l\'ha consegnato. Il guasto è tra lo ' +
          'stream e lo schermo: guarda il testo nella ricerca qui sopra e lo screenshot del trace.'
        );
      }
      if (Number(emissioni) > 0 && Number(secondiFa) <= 30) {
        return (
          `VERDETTO: bug di SYNC, non di reattività. Lo stream del catalogo di chi legge ` +
          `ha ri-emesso ${emissioni} volte (l'ultima ${secondiFa}s fa) restituendo ${righe} righe: ` +
          'la UI era viva e ri-queryava, la riga NON era nel suo database. ' +
          (dopoReload
            ? 'È comparsa dopo il reload solo perché quel percorso costa fino a ~150 s, ' +
              'durante i quali il download è proseguito — non perché la UI fosse stantia.'
            : 'Non è comparsa nemmeno dopo il reload.') +
          ' Guarda il campo Download di chi legge e il contatore `ing` del bridge.'
        );
      }
      return (
        `VERDETTO: bug di REATTIVITÀ. Lo stream del catalogo di chi legge è FERMO ` +
        `(${emissioni} emissioni, ultima ${secondiFa}s fa): la notifica non fa ripartire la query. ` +
        'Confronta il contatore Bridge `ing`: se è cresciuto, la notifica arrivava e si è persa ' +
        'nell\'invalidazione di drift.'
      );
    }
    // Nessuna diagnostica leggibile: si dichiara l'incertezza invece di
    // dedurre dal reload, che è proprio la deduzione sbagliata.
    return (
      'VERDETTO NON CONCLUDIBILE: la riga "Diagnostica reattività" non è stata letta dal pannello ' +
      `(dopo il reload la riga ${dopoReload ? "C'È" : 'NON c\'è'}). ` +
      'Senza quei contatori il reload NON distingue "UI stantia" da "arrivata nel frattempo": ' +
      'apri Impostazioni → Sincronizzazione a mano e leggi Bridge/Fallback/Catalogo.'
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
   * Attende che il device abbia FINITO di spingere righe verso Supabase,
   * misurandolo sulla RETE: nessuna scrittura REST (POST/PATCH/DELETE su
   * `/rest/v1/`) per `quiete` ms consecutivi.
   *
   * ⚠️ Serve perché un profilo vergine — cioè A, per costruzione — importa il
   * batch FR-36 (~30.000 righe) e poi le carica per minuti. PowerSync non
   * applica un checkpoint finché la coda locale non è vuota (deve prima
   * ritrovarci dentro le proprie scritture), quindi fino ad allora nessuna
   * modifica di questo device può comparire sull'altro. Senza questo punto di
   * sincronizzazione SM-16 accusa la reattività per un problema di volume che
   * nell'uso reale non esiste (coda vuota → pochi secondi).
   *
   * ⚠️ Da solo NON basta, e va usato SEMPRE dopo `waitForRecipeImport`: il
   * silenzio di rete è ambiguo — significa "ho finito di caricare" *oppure*
   * "non ho ancora cominciato". Durante la prima fase dell'import FR-36 (~134 s
   * di sole scritture locali, worker SQLite saturo) le scritture REST sono
   * poche o nulle, quindi questo gate passa in 30 s e consegna al test
   * un'app impallata: il run del 05/08 è morto proprio lì, con il form
   * ingrediente aperto e il nome già digitato che non riusciva a salvare in
   * 15 s. Prima si prova che l'import ha finito di SCRIVERE, poi che la coda
   * ha finito di CARICARE.
   *
   * ⚠️⚠️ NON leggere questo stato dal pannello Impostazioni → Sincronizzazione:
   * due run consecutivi (04 e 05/08/2026) ci hanno lasciato un FALSO VERDE.
   * Prima perché `filter({ hasText: /Upload/ })` aggancia anche i contenitori,
   * che concatenano l'intera schermata, e `.toContain('Inattivo')` matchava
   * l'"Inattivo" della riga DOWNLOAD con l'upload ancora in corso. Poi perché,
   * letta correttamente, la riga Upload lampeggia comunque su "Inattivo" tra
   * un batch HTTP e l'altro: il gate passava nella pausa e una riconferma a
   * 4 s non bastava a vederlo (prova dai tempi: SM-16 fallito in 3,6 min, di
   * cui ~140 s di sola diagnosi — i due gate erano durati una manciata di
   * secondi mentre l'import di A, che da solo scrive per ~134 s, era in pieno
   * svolgimento). Il flag `uploading` dell'SDK descrive il singolo batch, non
   * la coda: come oracolo di "ho finito" non è affidabile. La rete sì.
   */
  // 480 s per device: due gate in sequenza devono stare DENTRO il timeout del
  // caso (1500 s) lasciando spazio a creazione + diagnosi, altrimenti scade
  // prima Playwright e il messaggio esplicito qui sotto non viene mai stampato
  // — si perde esattamente l'informazione per cui il gate esiste.
  async function attendiCodaVuota(
    s: Session,
    quiete = 30_000,
    timeout = 480_000,
  ) {
    const scritture = () =>
      s.responses.filter(
        (r) =>
          r.url.includes('/rest/v1/') &&
          !r.url.includes('/rpc/') &&
          r.method !== 'GET',
      ).length;

    const scadenza = Date.now() + timeout;
    let ultimo = scritture();
    let fermoDa = Date.now();
    while (Date.now() < scadenza) {
      await s.page.waitForTimeout(2000);
      const ora = scritture();
      if (ora !== ultimo) {
        ultimo = ora;
        fermoDa = Date.now();
        continue;
      }
      if (Date.now() - fermoDa >= quiete) return;
    }
    throw new Error(
      `la coda di upload non si è fermata entro ${timeout / 1000}s ` +
        `(${ultimo} scritture REST osservate, ultima ${Math.round(
          (Date.now() - fermoDa) / 1000,
        )}s fa)`,
    );
  }

  /**
   * Attende che il device abbia finito di SCARICARE.
   *
   * Il terzo gate, e mancava: `attendiCodaVuota` guarda le scritture REST,
   * cioè l'UPLOAD, e non dice niente sul download. Nel run #27 B è arrivato
   * all'assert cross-device mentre stava ancora scaricando il bucket bulk
   * (`dish_ingredient`, ~27.6k righe): in tutta la sessione aveva ricevuto UN
   * solo evento di bridge su `ingredient`, dieci minuti prima, e la riga nuova
   * non era ancora nel suo database. Senza questo gate il caso misura il
   * volume del bucket, non la reattività — lo stesso errore che i commenti
   * qui sopra descrivono per le altre due fasi.
   *
   * Si apre il pannello UNA volta e si osserva la riga Download in loco: farlo
   * con `statoSync` significherebbe navigare avanti e indietro a ogni giro.
   */
  async function attendiDownloadFermo(
    page: Page,
    quiete = 15_000,
    timeout = 900_000,
  ) {
    await page.getByRole('button', { name: 'Impostazioni' }).first().click();
    await page
      .getByRole('button', { name: /^Sincronizzazione/ })
      .first()
      .click({ timeout: 20_000 });
    // ⚠️ NON `hasText: /^Download /`: da quando il pannello ha la riga
    // "Diagnostica reattività" (10/08/2026) Flutter fonde le righe in UN solo
    // nodo `group` ("Connesso … Download In corso… Upload Inattivo …"), che
    // non comincia per "Download". Il selettore ancorato non trovava niente, e
    // SM-16 falliva qui con "il pannello non si è aperto" a pannello aperto —
    // da agosto, mascherando se il caso passasse davvero (29/09/2026).
    const riga = semAny(page, 'Download ').last();
    await expect(riga, 'il pannello Sincronizzazione non si è aperto').toBeVisible({
      timeout: 15_000,
    });

    const scadenza = Date.now() + timeout;
    let fermoDa: number | null = null;
    while (Date.now() < scadenza) {
      const testo = (await semText(riga)).replace(/\s+/g, ' ');
      // Lo stato che SEGUE "Download": nel nodo fuso c'è anche "Upload
      // Inattivo", e un /Inattivo/ sull'intero testo lo scambierebbe per il
      // download fermo.
      if (/Download Inattivo/.test(testo)) {
        fermoDa ??= Date.now();
        if (Date.now() - fermoDa >= quiete) {
          await tornaAllaShell(page);
          return;
        }
      } else {
        fermoDa = null;
      }
      await page.waitForTimeout(2000);
    }
    await tornaAllaShell(page);
    throw new Error(
      `il download non si è fermato entro ${timeout / 1000}s: il device sta ancora ` +
        'ricevendo il bucket bulk, quindi qualunque assert cross-device qui misura ' +
        'il volume del batch FR-36, non la reattività.',
    );
  }

  /** Cerca nel catalogo ingredienti (la riga può essere fuori viewport). */
  async function cercaIngrediente(page: Page, testo: string) {
    await goToTab(page, 'Ingredienti');
    const box = page.getByRole('searchbox').first();
    await typeInto(box, testo);
  }

  /**
   * Genera un codice di pairing sul device `page` (che deve stare sulla shell)
   * e lo restituisce. Usato da SM-15 e SM-17.
   */
  async function generaCodice(page: Page): Promise<string> {
    await page.getByRole('button', { name: 'Impostazioni' }).first().click();
    // Per RUOLO, non con semAny: le ListTile sono `button` e il loro nome
    // accessibile include il sottotitolo. Agganciare il nodo semantico
    // contenitore (semAny) fa cliccare il suo centro geometrico, che cade su
    // un'ALTRA riga — nel primo giro apriva il dialog "Aggiorna l'app", e
    // l'ordine delle voci in Impostazioni è cambiato il 04/08/2026.
    await page
      .getByRole('button', { name: /^Abbina un dispositivo/ })
      .first()
      .click({ timeout: 20_000 });
    // Il codice si legge dalla RISPOSTA della RPC, non dallo schermo: Flutter
    // rende il `SelectableText` come `textbox [disabled]` SENZA testo
    // nell'albero semantico (verificato 04/08/2026), quindi non è agganciabile
    // né per testo né per aria-label. Che il pannello sia renderizzato lo
    // prova l'assert sul countdown qui sotto; il rendering delle 6 cifre
    // resta verificato a occhio da BT-50.
    const rpc = page.waitForResponse(
      (r) => r.url().includes('/rpc/create_pairing_code') && r.status() === 200,
      { timeout: 30_000 },
    );
    await page.getByRole('button', { name: 'Genera codice' }).click({ timeout: 20_000 });
    const payload = (await (await rpc).json()) as { code?: string };
    const code = payload.code ?? '';
    expect(code, 'la RPC non ha restituito un codice a 6 cifre').toMatch(/^\d{6}$/);
    await expect(
      page.locator('flt-semantics').filter({ hasText: /Scade tra/ }).first(),
      'il pannello del codice non è stato renderizzato',
    ).toBeVisible({ timeout: 20_000 });
    return code;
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
    const code = await generaCodice(a.page);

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
    // 1800 s: ora che i gate misurano DAVVERO le due fasi, l'import (~134 s a
    // device, con due app sulla stessa macchina) e il drenaggio di ~30k righe
    // via HTTP occupano da soli diversi minuti. I 900 s originali bastavano
    // solo finché il gate falso-passava in pochi secondi.
    test.setTimeout(1_800_000);
    await tornaAllaShell(a.page);
    // DUE gate in sequenza, per le due fasi distinte del carico di primo
    // avvio — servono entrambi, ed è la lezione dei run del 04-05/08:
    //  1. `waitForRecipeImport` prova che l'import ha finito di SCRIVERE in
    //     locale. Era stato tolto il 04/08 ("fragile, senza aggiungere
    //     garanzie") lasciando solo il gate sulla coda: sbagliato, perché
    //     durante quella fase le scritture REST sono poche e il gate sulla
    //     coda passa nel silenzio di rete, consegnando al test un'app col
    //     worker SQLite saturo (il 05/08 il form ingrediente non è riuscito a
    //     salvare in 15 s, col nome già digitato a schermo).
    //  2. `attendiCodaVuota` prova che la coda ha finito di CARICARE — finché
    //     è piena PowerSync non applica checkpoint, quindi nessun ping
    //     cross-device può arrivare.
    // ⚠️ L'import si aspetta SOLO su A, e non è un'ottimizzazione: su B non
    // avviene proprio. Dopo il redeem la membership di B punta all'household
    // di A, quindi `stillCurrent()` in main.dart è falso e l'INTERA catena
    // seed/import viene saltata ("l'import per il NUOVO household parte al
    // prossimo avvio"). Le ricette arrivano a B solo in sync-down, cioè dopo
    // che A ha importato *e* caricato ~30k righe: metterci un gate sopra
    // significa aspettare la catena più lenta del sistema, ed è CIRCOLARE col
    // gate sulla coda che viene subito dopo. È così che questo passo è morto a
    // 600 s (05/08) — e a 420 s il 04/08, che è il motivo per cui era stato
    // tolto del tutto invece che ristretto ad A.
    await waitForRecipeImport(a.page, 600_000);
    // Ordine obbligato: prima si svuota la coda di A (finché è piena PowerSync
    // non applica checkpoint e B non può ricevere nulla), poi quella di B.
    await attendiCodaVuota(a);
    await attendiCodaVuota(b);
    // Terzo gate: B deve aver finito di SCARICARE. I due sopra guardano
    // l'upload e non dicono nulla sul download — è il buco che ha fatto
    // fallire il run #27 (B in mezzo al bucket bulk, riga nuova non ancora nel
    // suo database, verdetto "reattività" per un problema di volume).
    await attendiDownloadFermo(b.page);
    // B resta sul catalogo con la ricerca attiva sul RUN_STAMP condiviso dai
    // nomi QA: la riga nuova deve COMPARIRE da sola.
    await cercaIngrediente(b.page, RUN_STAMP);

    // A → B (BT-54 andata; il caso "devo refreshare la pagina" del 04/08
    // fallirebbe QUI, non in SM-15).
    await creaIngrediente(a.page, ing2);
    await diagnosticaRiga(b.page, ing2, "sull'altro device (A→B)", a.page);

    // B → A (ritorno): l'upload di B e la reattività di A.
    await creaIngrediente(b.page, ing3);
    await cercaIngrediente(a.page, RUN_STAMP);
    await diagnosticaRiga(a.page, ing3, "sull'altro device (B→A)", b.page);
  });

  /**
   * SM-17 (BT-347/348) — gate di bootstrap chiuso (migrazione 00034).
   *
   * Il gate VERO resta aperto: è un flag dell'istanza, chiuderlo durante il run
   * bloccherebbe ogni altro profilo vergine (vedi `gateChiuso` in
   * fixtures/forkast.ts). C riceve la risposta "gate chiuso" solo sulla sua
   * `rpc/bootstrap_household`; il redeem è vero. Quello che si verifica è la
   * parte che pgTAP non vede: la sequenza di avvio in `main.dart`. Senza codice
   * la schermata di unione — non la schermata di errore, non uno spinner
   * infinito, non un'app vuota — e dopo il redeem l'avvio prosegue fino ai dati
   * della famiglia, senza riaprire il pairing sopra l'app.
   */
  test('SM-17 — gate chiuso: senza codice la schermata di unione, col codice si entra', async ({ browser }) => {
    test.setTimeout(600_000);
    // Un codice nuovo: quello di SM-15 l'ha già usato B.
    await tornaAllaShell(a.page);
    const code = await generaCodice(a.page);

    // ── C, profilo vergine, nessun codice ──────────────────────────────────
    c = await openApp(browser, { gateChiuso: true });
    await enableSemantics(c.page);
    const unione = sem(c.page, /già configurata per una famiglia/).first();
    await expect(
      unione,
      'gate chiuso e nessun codice: C doveva vedere la schermata di unione',
    ).toBeVisible({ timeout: 90_000 });
    expect(c.bootstrapRespinti, 'C non ha mai chiamato bootstrap_household').toBeGreaterThan(0);
    await expect(
      sem(c.page, 'Errore di avvio'),
      'il gate chiuso è finito sulla schermata di ERRORE (BootstrapException) invece che su quella di unione',
    ).toHaveCount(0);
    await expect(
      c.page.getByRole('tab', { name: 'Piano', exact: true }),
      "l'app è partita senza un household",
    ).toHaveCount(0);

    // ── Col codice (deep-link, come il QR) C entra ─────────────────────────
    await c.page.goto(`${APP_URL}?code=${code}`, { waitUntil: 'load', timeout: 90_000 });
    await enableSemantics(c.page);
    await expect(unione, 'col ?code= la schermata di unione doveva ricomparire').toBeVisible({
      timeout: 90_000,
    });
    await c.page.getByRole('button', { name: 'Unisciti' }).click({ timeout: 60_000 });

    // La shell, e NON di nuovo il pairing: il ?code= l'ha già speso il gate.
    await expect(
      c.page.getByRole('tab', { name: 'Piano', exact: true }),
      "dopo il redeem l'avvio non è arrivato alla shell (sequenza in main.dart)",
    ).toHaveCount(1, { timeout: 120_000 });
    await expect(
      sem(c.page, 'Abbina un dispositivo'),
      'il deep-link ha riaperto il pairing sopra l’app dopo il gate',
    ).toHaveCount(0);
    expect(new URL(c.page.url()).searchParams.get('code'), 'il ?code= è rimasto nella URL').toBeNull();

    // I dati della famiglia arrivano.
    await cercaIngrediente(c.page, ing1.slice(-10));
    await expect(
      semAny(c.page, ing1).first(),
      "i dati di A non sono arrivati su C dopo l'unione dal gate",
    ).toBeVisible({ timeout: 180_000 });
  });
});
