/**
 * The deployed app under test, from `FORKAST_URL`. Required, never defaulted:
 * every run creates a household on the Supabase project behind that URL, so it
 * must be YOUR instance, named on purpose. No imports on purpose: the
 * Playwright config loads this file too.
 */
export function requiredAppUrl(raw: string | undefined): string {
  const v = (raw ?? '').trim();
  if (!v) {
    throw new Error(
      'FORKAST_URL is not set: point it at your deployed Worker, e.g. ' +
        'FORKAST_URL=https://forkast.<subdomain>.workers.dev/ npm test',
    );
  }
  return v.endsWith('/') ? v : `${v}/`;
}
