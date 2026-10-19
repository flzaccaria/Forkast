#!/usr/bin/env node
/**
 * Trasforma results.json (reporter json di Playwright) nel formato che la
 * checklist manuale già usa: una tabella per caso e la riga da incollare in
 * "Storico esecuzioni" di docs/Forkast_Browser_Test_Suite.md.
 *
 * Uso:  node report.mjs [results.json] [--fail-on-error] > smoke-report.md
 *
 * Senza `--fail-on-error` esce sempre 0: è un reporter, non un gate (in CI il
 * gate è lo step "Esito" del workflow).
 */
import { existsSync, readFileSync } from 'node:fs';

const args = process.argv.slice(2);
const path = args.find((a) => !a.startsWith('--')) ?? 'results.json';

// In CI questo script gira con `if: always()`: se Playwright è morto prima di
// scrivere il report json (browser non installato, crash del runner), un
// ENOENT qui farebbe perdere anche il poco che c'era da dire. Meglio un
// summary esplicito che uno stack trace.
if (!existsSync(path)) {
  console.log(`# Forkast — Smoke set automatizzato\n`);
  console.log(
    `⚠️ \`${path}\` non esiste: Playwright non ha prodotto un report. ` +
      `Guarda i log dello step "Smoke set" — di solito è un fallimento a monte dei test ` +
      `(installazione del browser, dipendenze, URL irraggiungibile).`,
  );
  process.exit(0);
}

const data = JSON.parse(readFileSync(path, 'utf8'));

const rows = [];
const walk = (suite) => {
  for (const spec of suite.specs ?? []) {
    const t = spec.tests?.[0];
    const r = t?.results?.[0];
    rows.push({
      title: spec.title,
      ok: spec.ok === true,
      status: r?.status ?? 'unknown',
      ms: r?.duration ?? 0,
      error: (r?.error?.message ?? '')
        .replace(/\[[0-9;]*m/g, '')
        .split('\n')
        .slice(0, 3)
        .join(' ')
        .trim(),
    });
  }
  for (const child of suite.suites ?? []) walk(child);
};
for (const s of data.suites ?? []) walk(s);

// ⚠️ Lo status va guardato PRIMA di `spec.ok`: per Playwright un caso saltato
// non è un fallimento, quindi arriva con `ok === true`. Guardando prima `ok`,
// una cascata di skip (in `mode: 'serial'` il primo FAIL salta tutto il resto)
// si presentava come una tabella quasi tutta verde — il report mentiva proprio
// nel caso in cui serve di più.
const skipped = rows.filter((r) => r.status === 'skipped');
const icon = (r) =>
  r.status === 'skipped' ? '⏭️ SKIP' : r.ok ? '✅ PASS' : '❌ FAIL';
const passed = rows.filter((r) => r.ok && r.status !== 'skipped').length;
const failed = rows.filter((r) => !r.ok && r.status !== 'skipped').length;

// The run's target; the report only describes it, so a missing value is "n/d"
// (the tests themselves refuse to start without it, see fixtures/target.ts).
const url = (process.env.FORKAST_URL ?? '').trim() || 'n/d';
const build = process.env.FORKAST_BUILD ?? process.env.GITHUB_SHA?.slice(0, 7) ?? 'n/d';
const when = new Date().toISOString().slice(0, 16).replace('T', ' ');
// Stessa lettura di `modalitaSeed()` in fixtures/campione.ts (vuoto = campione).
// Va nel report perché un verde sul campione NON dice come si comporta l'app a
// volume reale, e non deve poterlo sembrare.
const seedRaw = (process.env.FORKAST_SEED ?? '').trim().toLowerCase();
const seed =
  seedRaw === '' || seedRaw === 'campione' || seedRaw === 'completo'
    ? seedRaw || 'campione'
    : `non valido: "${process.env.FORKAST_SEED}"`;

// A deploy built from the repository carries no recipe batch (it is not
// committed): the CSV URL then answers with index.html, and the seed mode above
// describes nothing. Same check as isRecipeBatchCsv in fixtures/campione.ts.
// Unknown (null) when the target can't be reached from here.
let deployHasBatch = null;
try {
  if (url === 'n/d') throw new Error('no target');
  const r = await fetch(new URL('assets/assets/import_ricette.csv', url));
  const text = r.ok ? await r.text() : '';
  deployHasBatch = r.ok && (text.split('\n')[0] ?? '').trim().startsWith('seed_key,');
} catch {
  // offline or target unreachable: leave it unknown
}
const dati = deployHasBatch === false ? 'nessun batch ricette nel deploy' : seed;

const out = [];
out.push(`# Forkast — Smoke set automatizzato`);
out.push('');
out.push(`**${when} UTC** · target \`${url}\` · build \`${build}\` · dati **${dati}**`);
out.push('');
if (seed === 'campione' && deployHasBatch !== false) {
  out.push(
    '> Batch ricette a **campione** (4 ricette per fonte): questo run non misura il comportamento a ' +
      'volume reale. Per quello: variabile `BROWSER_SMOKE_SEED=completo`, oppure input `seed` del lancio manuale.',
  );
  out.push('');
}
out.push(
  `**${passed} PASS · ${failed} FAIL${skipped.length ? ` · ${skipped.length} SKIP` : ''}** su ${rows.length} casi.` +
    (skipped.length
      ? `

⚠️ ${skipped.length} casi **non eseguiti**: in \`mode: 'serial'\` il primo FAIL salta tutti i successivi. `
        + 'Non sono verdi, sono ignoti.'
      : ''),
);
out.push('');
out.push('| Caso | Esito | Durata | Dettaglio |');
out.push('| --- | --- | --- | --- |');
for (const r of rows) {
  const det = r.error ? r.error.replace(/\|/g, '\\|').slice(0, 220) : '';
  out.push(`| ${r.title} | ${icon(r)} | ${(r.ms / 1000).toFixed(1)}s | ${det} |`);
}
out.push('');
out.push('## Riga per "Storico esecuzioni"');
out.push('');
out.push('| Data | Build / Version ID | Smoke | Note / fail |');
out.push('| --- | --- | --- | --- |');
out.push(
  `| ${when.slice(0, 10)} | ${build} | ${failed === 0 ? '✅ verde' : `❌ ${failed} fail`} | dati ${dati} · ${
    rows
      .filter((r) => !r.ok && r.status !== 'skipped')
      .map((r) => r.title.split(' — ')[0])
      .join(', ') || '—'
  } |`,
);

console.log(out.join('\n'));

// Di default questo script è un *reporter*, non un gate: esce 0 anche coi fail.
// In CI il gate è lo step "Esito", che legge l'outcome di `npm test`; se anche
// il report uscisse 1 avresti due step rossi per lo stesso fallimento e il
// summary marcato come errore. Con `--fail-on-error` torna a fare da gate,
// utile quando lo si usa da solo in locale.
if (failed > 0 && args.includes('--fail-on-error')) process.exitCode = 1;
