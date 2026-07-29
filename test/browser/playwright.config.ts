import { defineConfig, devices } from '@playwright/test';

/**
 * Config della browser test suite di Forkast.
 *
 * Nota sui tempi: l'app è Flutter/CanvasKit con bootstrap household + seed di
 * ~190 ingredienti al primo avvio, e ogni run parte da un profilo vergine.
 * I timeout sono tarati su quel cold start, non su una SPA che idrata da
 * localStorage.
 */
export default defineConfig({
  testDir: '.',
  // I casi dello smoke set condividono lo stato di una sessione: niente
  // parallelismo tra file, niente retry (un retry ripartirebbe da un
  // household diverso e renderebbe il report ambiguo).
  fullyParallel: false,
  workers: 1,
  retries: 0,

  timeout: 120_000,
  expect: { timeout: 20_000 },

  reporter: [
    ['list'],
    ['html', { outputFolder: 'playwright-report', open: 'never' }],
    ['json', { outputFile: 'results.json' }],
  ],

  use: {
    baseURL: process.env.FORKAST_URL ?? 'https://forkast.your-subdomain.workers.dev/',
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
