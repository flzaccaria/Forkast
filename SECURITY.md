# Security

Forkast is a finished personal project with no support (see the
[README](README.md)), but security reports are welcome.

## Reporting a vulnerability

Please **don't open a public issue**. Use GitHub's private reporting instead:
the repository's **Security** tab → **Report a vulnerability**. Include what
you found, how to reproduce it, and what an attacker could reach.

There is no hosted service: every instance belongs to whoever deployed it. A
report about the code helps everyone who runs a copy; a problem with somebody
else's instance is theirs to fix.

## What the security model is

Read this before reporting "the API key is in the bundle":

- The Supabase **publishable** key ships in the web app on purpose, and every
  device signs in anonymously. So anyone can get an `authenticated` token, and
  **row-level security is the access control**. It has its own pgTAP suite
  (`supabase/tests/`), run in CI.
- Privileged writes (household bootstrap, pairing) go through
  `SECURITY DEFINER` functions; the pairing tables are not readable at all.
- New households can be switched off per instance (the bootstrap gate,
  `docs/DEPLOY.md` §8).

Known open points, already documented in `CLAUDE.md` ("Open points"): CAPTCHA
on anonymous sign-in (P1.3) is supported (Cloudflare Turnstile,
`docs/DEPLOY.md` §13) but is an opt-in per instance; without it the per-device
pairing throttle can be sidestepped by minting new identities.

## If you run your own instance

- Never commit `env.json`, `.env*` or `.setup.local.json` (they are
  git-ignored). The Supabase **secret** key, the database password and the
  service tokens belong in GitHub Actions secrets only.
- Close the bootstrap gate once your devices are set up
  (`node scripts/setup.mjs gate close`).
- If a credential is ever pushed, rotate it first: deleting the commit does
  not remove it from forks, clones or caches.
