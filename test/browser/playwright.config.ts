import { defineConfig, devices } from '@playwright/test';
import { requiredAppUrl } from './fixtures/target';

const APP_URL = requiredAppUrl(process.env.FORKAST_URL);

/**
 * Config della browser test suite di Forkast.
 *
 * Nota sui tempi: l'app è Flutter/CanvasKit con bootstrap household + seed di
 * ~330 ingredienti al primo avvio, e ogni run parte da un profilo vergine.
 * I timeout sono tarati su quel cold start, non su una SPA che idrata da
 * localStorage.
 *
 * Da FR-36 c'è un secondo costo, molto più grosso: un profilo vergine importa
 * l'INTERO batch ricette — 2.810 piatti e ~27.600 righe ingrediente — che poi
 * finisce nella coda di upload verso Supabase e la tiene occupata per gran
 * parte del run. Misurato: ~134 s di solo import, più la coda che drena dopo.
 *
 * ⚠️ Questi timeout NON sono un cerotto su test instabili, ed è una distinzione
 * che è costata cara: nel luglio 2026 la lentezza del batch aveva fatto passare
 * per "problema di volume" quattro bug veri dell'app (household letto prima del
 * sync-down, stream ricreati dentro `build()`), e la reazione istintiva —
 * tagliare il batch — li aveva solo nascosti meglio. Un timeout che scade qui
 * va indagato come un bug finché non si dimostra il contrario; ma la lentezza
 * del primo avvio con 2.810 ricette è attesa e documentata, non un difetto.
 *
 * Dal 10/10/2026 quel carico c'è solo in modalità `FORKAST_SEED=completo`: di
 * default l'app riceve un campione di 12 ricette (fixtures/campione.ts), perché
 * il batch completo a ogni run esauriva la quota PowerSync. I timeout restano
 * tarati sul caso completo: col campione non rallentano nulla, e il run a
 * volume reale deve poter girare senza ritoccarli.
 */
export default defineConfig({
  testDir: '.',
  // I casi dello smoke set condividono lo stato di una sessione: niente
  // parallelismo tra file, niente retry (un retry ripartirebbe da un
  // household diverso e renderebbe il report ambiguo).
  fullyParallel: false,
  workers: 1,
  retries: 0,

  timeout: 600_000,
  expect: { timeout: 20_000 },

  reporter: [
    ['list'],
    ['html', { outputFolder: 'playwright-report', open: 'never' }],
    ['json', { outputFile: 'results.json' }],
  ],

  use: {
    baseURL: APP_URL,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'retain-on-failure',
  },

  projects: [
    {
      name: 'chromium',
      use: {
        ...devices['Desktop Chrome'],
        // CanvasKit + PowerSync WASM richiedono isolamento cross-origin; il
        // Worker lo fornisce via COOP/COEP. Nessun flag speciale serve qui —
        // se SM-2 fallisce è un problema di header, non di configurazione.
      },
    },
  ],
});
