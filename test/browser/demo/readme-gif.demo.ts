import { test, expect, Page, BrowserContext } from '@playwright/test';
import { writeFileSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { openApp, enableSemantics, semAny } from '../fixtures/forkast';

/**
 * Registra il video da cui nasce la GIF del README: piano della settimana →
 * lista della spesa generata → spunte mentre si fa la spesa.
 *
 * ⚠️ Solo contro STAGING (o un'istanza tua): come ogni run della suite, un
 * profilo vergine crea un household nuovo sull'istanza puntata da FORKAST_URL.
 * Lo schermo registrato è il solo canvas dell'app: l'URL non compare.
 *
 * Esce in demo/out/: `video.webm` e `marks.json` (secondi dall'inizio del
 * video in cui comincia e finisce la parte da tenere), letti da make-gif.sh.
 */

const OUT = join(fileURLToPath(new URL('.', import.meta.url)), 'out');
// Telefono: la GIF va accanto agli screenshot del README (larghi ~250 px).
const VIEWPORT = { width: 390, height: 844 };

/** Un cerchio dove si tocca: nel video headless il puntatore non si vede. */
const TOCCO = `
window.addEventListener('pointerdown', (e) => {
  const d = document.createElement('div');
  d.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;' +
    'width:44px;height:44px;margin:-22px 0 0 -22px;border-radius:50%;' +
    'background:rgba(214,92,46,.35);border:2px solid rgba(214,92,46,.8);' +
    'left:' + e.clientX + 'px;top:' + e.clientY + 'px;transition:all .5s ease-out;';
  document.documentElement.appendChild(d);
  requestAnimationFrame(() => { d.style.transform = 'scale(1.6)'; d.style.opacity = '0'; });
  setTimeout(() => d.remove(), 600);
}, true);
`;

const tab = (page: Page, name: 'Ingredients' | 'Dishes' | 'Plan' | 'List') =>
  page.getByRole('tab', { name: new RegExp(name) }).click();

test('GIF del README: piano → lista → spesa', async ({ browser }) => {
  mkdirSync(OUT, { recursive: true });
  let t0 = 0;
  const s = await openApp(browser, {
    contextOptions: {
      viewport: VIEWPORT,
      deviceScaleFactor: 1,
      isMobile: true,
      hasTouch: false,
      locale: 'en-GB',
      recordVideo: { dir: OUT, size: VIEWPORT },
    },
    beforeLoad: async (context: BrowserContext) => {
      // La lingua dell'app è una preferenza del dispositivo (shared_preferences,
      // su web localStorage con prefisso `flutter.` e valore JSON).
      await context.addInitScript(() =>
        localStorage.setItem('flutter.app_locale', JSON.stringify('en')),
      );
      await context.addInitScript(TOCCO);
      context.on('page', () => { if (!t0) t0 = Date.now(); });
    },
  });
  const page = s.page;
  const ora = () => (Date.now() - t0) / 1000;
  const pausa = (ms: number) => page.waitForTimeout(ms);

  await enableSemantics(page);
  // Le liste sono virtualizzate: in un viewport da telefono contano solo le voci
  // in cima. Catalogo sincronizzato, poi i piatti di famiglia seminati (la catena di
  // seed parte qualche secondo dopo l'avvio).
  await tab(page, 'Ingredients');
  await expect(page.locator('flt-semantics').filter({ hasText: 'Apples' }).first())
    .toBeVisible({ timeout: 120_000 });
  await tab(page, 'Dishes');
  await expect(semAny(page, 'Barbeque').first()).toBeVisible({ timeout: 120_000 });
  await tab(page, 'Plan');
  await pausa(2_500);

  // ── da qui la parte che finisce nella GIF
  const inizio = ora();
  await pausa(1_500);
  await page.getByRole('button', { name: 'Surprise me', exact: true }).click();
  await pausa(1_200);
  await page.getByRole('button', { name: /^Mine/ }).first().click();
  // La settimana si riempie: le cene vuote calano (i giorni già passati
  // possono restare vuoti, quindi non si pretende zero).
  const vuote = page.getByRole('button', { name: /No dishes/ });
  await expect.poll(() => vuote.count(), { timeout: 20_000 }).toBeLessThan(3);
  await pausa(4_000);

  await tab(page, 'List');
  const righe = page.locator('flt-semantics[role="checkbox"]');
  await expect(righe.first()).toBeVisible({ timeout: 30_000 });
  await pausa(4_000);

  // Spunte: con «nascondi spuntati» (default) la riga sparisce e resta l'Annulla.
  for (let i = 0; i < 5; i++) {
    await righe.first().click();
    await pausa(1_600);
  }
  await pausa(2_500);
  const fine = ora();

  await page.close();
  await s.context.close();
  const video = await page.video()?.path();
  writeFileSync(join(OUT, 'marks.json'), JSON.stringify({ video, inizio, fine }, null, 2));
  console.log(`[demo] video ${video}, tenere ${inizio.toFixed(1)}s → ${fine.toFixed(1)}s`);
});
