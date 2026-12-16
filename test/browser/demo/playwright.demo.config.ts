import { defineConfig, devices } from '@playwright/test';

/**
 * Config della sola registrazione della GIF del README (`readme-gif.demo.ts`).
 * Separata da quella dello smoke set: il file non finisce `.spec.ts`, quindi
 * `npm test` non lo vede, e qui non servono report né trace.
 *
 *   FORKAST_URL=<staging> npx playwright test -c demo/playwright.demo.config.ts
 *
 * Poi `demo/make-gif.sh` (ffmpeg) taglia e converte il video. Vedi demo/README.md.
 */
export default defineConfig({
  testDir: '.',
  testMatch: '*.demo.ts',
  workers: 1,
  retries: 0,
  timeout: 600_000,
  expect: { timeout: 30_000 },
  reporter: [['list']],
  use: { ...devices['Desktop Chrome'], trace: 'off', video: 'off' },
});
