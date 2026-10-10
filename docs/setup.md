# Forkast — Setup Guide

How to go from zero to running the app on your phone.

## Prerequisites

- Flutter SDK (stable channel, 3.x)
- A physical device or emulator (iOS Simulator / Android Emulator)
- For iOS: Xcode + CocoaPods; for Android: Android Studio + SDK

---

## 1. Supabase (backend)

1. Create a new project at [supabase.com](https://supabase.com).
   **Choose the EU region** (required by ADR-008).

2. **Run the migrations** in order. Go to **SQL Editor** and paste each file in
   `supabase/migrations/` in numeric order — currently **`00001` through `00023`**
   (`00001_initial_schema.sql` … `00023_dish_seed_key_unique.sql`). New migrations are added
   over time, so always apply the full range present in the repo, not a fixed list.

   Alternatively, if you have the Supabase CLI linked to the project:
   ```bash
   supabase db push
   ```

   > Migration-ordering gotchas (duplicate version numbers, the `powersync`
   > publication bootstrap) are documented in
   > [`docs/db_migrations_ci.md`](db_migrations_ci.md). The RLS pattern the
   > migrations establish — `auth_household_ids()`, the `42P17` recursion fix,
   > `SECURITY DEFINER` bootstrap/pairing RPCs — is ADR-010/ADR-009 in
   > [`docs/ADR_Architettura_v1.2.md`](ADR_Architettura_v1.2.md).

3. **Enable anonymous sign-in**:
   Dashboard → Authentication → Providers → Anonymous Sign-Ins → **Enable**.

4. **Note down** two values from Settings → API:
   - **Project URL**: `https://<project-ref>.supabase.co`
   - **anon / publishable key**: `eyJ...`

5. **Optional but recommended**: reduce WAL size for a small project.
   SQL Editor:
   ```sql
   ALTER SYSTEM SET max_wal_size = '512MB';
   SELECT pg_reload_conf();
   ```

---

## 2. PowerSync (sync layer)

1. Create an account at [powersync.com](https://powersync.com) and create a
   new instance.

2. **Connect to Supabase Postgres**:
   - Go to your Supabase project → Settings → Database → Connection string
     (URI format).
   - Paste it in the PowerSync instance connection settings.

3. **Upload sync rules**: copy the content of `powersync/sync-rules.yaml`
   into the PowerSync instance's Sync Rules editor and deploy.

4. **Configure authentication** (JWT):
   - In PowerSync → instance → Client Auth, select **Supabase** as the auth
     provider.
   - Use JWKS mode and point it to:
     ```
     https://<project-ref>.supabase.co/auth/v1/jwks
     ```
   - See `docs/auth_jwt_migration.md` for full details on asymmetric JWT setup.

5. **Note down** the PowerSync URL:
   `https://<instance-id>.powersync.journeyapps.com`

---

## 3. Run the app

### Install dependencies

```bash
cd Forkast
flutter pub get
```

### Run on a connected device or emulator

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=eyJ... \
  --dart-define=POWERSYNC_URL=https://<instance-id>.powersync.journeyapps.com
```

### Web build (Cloudflare Workers)

**Prerequisite — run this before *every* `flutter build web`:**

```bash
dart run powersync:setup_web
```

It downloads PowerSync's SQLite WASM + web-worker JS into `web/`. Skipping it
**fails at runtime** (the app loads, then DB/sync init crashes), not at build
time — so it's easy to miss locally. CI runs it in `deploy.yml`.

For the web target, add `APP_URL` so that QR codes encode the full PWA link
(`https://your-app.workers.dev?code=123456`) instead of the raw 6-digit code:

```bash
flutter build web \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_ANON_KEY=... \
  --dart-define=POWERSYNC_URL=... \
  --dart-define=APP_URL=https://your-app.workers.dev
```

`APP_URL` is optional for mobile builds (QR codes fall back to raw digits).

### Deploy to Cloudflare (Workers, not Pages)

The web build is served by a **Cloudflare Worker** (`worker/index.js`,
`wrangler.toml`) at a `*.workers.dev` URL (current: `https://forkast.your-subdomain.workers.dev`)
— **not** Cloudflare Pages / plain static hosting. The Worker is load-bearing: it
injects the **cross-origin isolation** headers `Cross-Origin-Opener-Policy: same-origin`
and `Cross-Origin-Embedder-Policy: credentialless` (plus CORP and the P2.2 security
headers) on every response. PowerSync's WASM needs `SharedArrayBuffer`, which only
works on a cross-origin-isolated page — so these headers cannot live in a static
`_headers` file. `credentialless` (not `require-corp`) keeps gstatic/CanvasKit loading.

```bash
npx wrangler@4 deploy      # serves ./build/web via the Worker
```

Key `wrangler.toml` detail: `run_worker_first = true` under `[assets]` makes the
Worker run before the static asset server (Wrangler 4.x). The older `serve_directly`
key is **silently ignored** by Wrangler 4.x — don't rely on it. Pushing to `main`
also deploys automatically via `.github/workflows/deploy.yml`.

**Verify a deploy** (freshness gate): in the browser console `crossOriginIsolated`
must be `true`, and the server response must carry the COOP/COEP headers — see the
protocol in [`docs/Forkast_Browser_Test_Suite.md`](Forkast_Browser_Test_Suite.md).
This is formalized as ADR-011 in [`docs/ADR_Architettura_v1.2.md`](ADR_Architettura_v1.2.md).

### Tip: use a launch configuration

To avoid typing `--dart-define` every time:

**VS Code** (`.vscode/launch.json`):
```json
{
  "version": "0.2.0",
  "configurations": [
    {
      "name": "Forkast",
      "request": "launch",
      "type": "dart",
      "args": [
        "--dart-define=SUPABASE_URL=https://<project-ref>.supabase.co",
        "--dart-define=SUPABASE_ANON_KEY=eyJ...",
        "--dart-define=POWERSYNC_URL=https://<instance-id>.powersync.journeyapps.com",
        "--dart-define=APP_URL=https://your-app.workers.dev"
      ]
    }
  ]
}
```

**Android Studio**: Run → Edit Configurations → Additional run args → paste
the `--dart-define` flags.

---

## 4. Pair a second device

Once the app is running on the first phone:

1. Open **Settings → Pair device** on the first phone. A 6-digit code and a QR code appear.
2. On the second phone, run the app with the same `--dart-define` values.
3. The second phone can either **scan the QR** with the system camera (opens the PWA with the code pre-filled) or **type the 6-digit code** manually in the pairing screen.
4. The second device joins the first's household. Data syncs automatically.

> The QR encodes the PWA URL with `?code=<6 digits>` (e.g. `https://your-app.workers.dev?code=123456`). This requires `APP_URL` to be set via `--dart-define`. Without it, the QR contains only the raw code.

On the web target, after the `?code=` parameter is consumed the app clears it
from the URL bar via `history.replaceState` (web-only; no-op on native).

---

## 5. Build a release (when ready)

### Android (APK / App Bundle)

```bash
flutter build appbundle \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_ANON_KEY=... \
  --dart-define=POWERSYNC_URL=...
```

The `.aab` is at `build/app/outputs/bundle/release/`.

### iOS

```bash
flutter build ipa \
  --dart-define=SUPABASE_URL=... \
  --dart-define=SUPABASE_ANON_KEY=... \
  --dart-define=POWERSYNC_URL=...
```

Requires an Apple Developer account and provisioning profile.

---

## 6. PowerSync keep-alive (Free plan) — one-off

On the PowerSync Free plan an instance with no deploy and no client connection for more than 7 days is
deprovisioned. Restoring it reprocesses everything and re-syncs every device. `.github/workflows/powersync-keepalive.yml`
prevents that by connecting twice a week as a dedicated identity **that belongs to no household**. The why is
in `CLAUDE.md`, "PowerSync keep-alive"; day-to-day operations are in
[`powersync_keepalive.md`](powersync_keepalive.md).

- **Who:** the project owner. You need admin rights on the Supabase project and on the GitHub repository.
- **Where:** the Supabase dashboard and the GitHub repository settings.
- **Time:** about 10 minutes.

**Do the steps in this order.** Password login needs the Email provider **enabled**. The global "Allow new users
to sign up" switch can't be turned off, because it also blocks the app's anonymous sign-in. So the only thing
that keeps public email sign-ups closed is the `before_user_created` hook, and it must be live **before** Email
is turned on.

1. **Ship migration `00028_hook_block_non_anonymous_signups.sql`.** Pushing to `main` applies it through
   `db-migrate.yml`. It only creates `public.hook_before_user_created`, which does nothing until step 2.

2. **Wire the hook.** Supabase → Authentication → **Hooks** → add a **Before User Created** hook → type
   **Postgres** → schema `public`, function `hook_before_user_created` → save, enabled.

3. **Check it before going further:**
   - **Anonymous sign-in still works.** Open the app in a new incognito window. It must bootstrap a household
     (BT-01). If it doesn't, **disable the hook immediately**: no new device can start while it refuses
     anonymous sign-ups. Then investigate.
   - **Email sign-up is refused.** Run the curl in **BT-305** (`docs/Forkast_Browser_Test_Suite.md`).

4. **Turn the Email provider on.** Authentication → Sign In / Providers → **Email** → enabled. "Confirm email"
   doesn't matter here: the keep-alive user is created already confirmed.
   - If Email was **already** on (new Supabase projects ship with it enabled), public email sign-ups were open
     until step 2 closed them. Look in Authentication → Users for email users you don't recognize.
   - Run BT-305 again. It must answer **403** "Sign-ups are closed…", not `email_provider_disabled`.

5. **Create the keep-alive user.** Authentication → Users → **Add user** → *Create new user*. Admin creation
   doesn't go through the hook or the sign-up switches; that is intended.
   - **Email:** a non-personal address that nobody receives mail at, e.g.
     `powersync-keepalive@forkast.invalid`. `.invalid` is reserved by RFC 2606 and never delivers, and the
     auth server accepts it for admin-created users. Don't use a real person's address: there is no PII in
     this phase (ADR-008).
   - **Password:** generate a long one, e.g. `openssl rand -base64 36`. Paste it only here and into the GitHub
     secret in step 7.
   - **Auto Confirm User:** ✅. Without it, sign-in fails with `email_not_confirmed`.

6. **Check the user exists, is confirmed and has no household.** In the SQL Editor:
   ```sql
   SELECT u.id,
          u.email_confirmed_at IS NOT NULL AS confirmed,
          (SELECT count(*) FROM membership m WHERE m.device_id = u.id) AS memberships
   FROM auth.users u
   WHERE u.email = 'powersync-keepalive@forkast.invalid';
   ```
   Expect **exactly one row** with `confirmed = true` and `memberships = 0`.
   - **No rows** means the address doesn't match the one created in step 5. A plain
     `count(*) FROM membership` would hide that by returning 0 anyway.
   - `memberships` must stay 0. Never sign into the app with these credentials, and never call
     `bootstrap_household` or `redeem_pairing_code` as this user.

7. **Add the GitHub secrets.** Repository → Settings → Secrets and variables → Actions → *New repository secret*:
   - `POWERSYNC_KEEPALIVE_EMAIL`: the address from step 5;
   - `POWERSYNC_KEEPALIVE_PASSWORD`: the password from step 5.

   `SUPABASE_URL`, `SUPABASE_ANON_KEY` and `POWERSYNC_URL` already exist for `deploy.yml` and are reused. Don't
   put credentials anywhere else: not in the repo, not in a variable, not in an issue.

8. **Run it once by hand.** Actions → **PowerSync keep-alive** → *Run workflow* (branch `main`). Both jobs must
   be green and the connection must be visible in the PowerSync dashboard (**BT-304**). Make sure GitHub
   notifications for failed workflows are on (GitHub → Settings → Notifications → Actions): a red scheduled
   run emails whoever last edited the workflow's `cron:` line.

> ⚠️ **CAPTCHA (P1.3)** also guards password sign-in. Enabling it turns this job red, so read
> [`powersync_keepalive.md`](powersync_keepalive.md), "CAPTCHA", before turning it on.

---

## Checklist

- [ ] Supabase project created (EU region)
- [ ] All migrations applied (full `00001` … `00023` range in `supabase/migrations/`)
- [ ] Anonymous sign-in enabled
- [ ] PowerSync instance created and connected to Supabase
- [ ] Sync rules deployed
- [ ] JWT auth configured (JWKS mode)
- [ ] App runs on first device
- [ ] Second device paired successfully
- [ ] Sync working (changes on one device appear on the other)
- [ ] (Web) `dart run powersync:setup_web` run before the web build
- [ ] (Web) deployed via Cloudflare Worker; `crossOriginIsolated === true` in the browser
- [ ] Sign-up hook wired (`before_user_created` → `public.hook_before_user_created`): anonymous sign-in OK, email sign-up → 403 (BT-305)
- [ ] Email provider enabled only AFTER the hook; keep-alive user created with "Auto Confirm User", 0 memberships
- [ ] `POWERSYNC_KEEPALIVE_EMAIL` / `POWERSYNC_KEEPALIVE_PASSWORD` secrets set; manual run of "PowerSync keep-alive" green (BT-304)
