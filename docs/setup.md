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
