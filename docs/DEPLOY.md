# Deploy your own Forkast

Forkast is a finished personal project, provided as-is, with no support. There is no public service to sign up to: if you want to use it, you run your own instance. This guide takes you from zero to a working instance on **free plans**:

| Piece | Role | Plan used here |
| --- | --- | --- |
| [Supabase](https://supabase.com) | Postgres database, anonymous auth, row-level security | Free |
| [PowerSync Cloud](https://www.powersync.com) | Syncs Postgres ↔ the SQLite database on each device | Free |
| [Cloudflare Workers](https://workers.cloudflare.com) | Serves the web app (PWA) with the headers it needs | Free |
| [GitHub Actions](https://github.com/features/actions) | Deploys, migrations, sync rules, keep-alive, tests | Free |

There are two ways through it. The **fast path** (§0) takes a few minutes of your time: you sign up to three services and create a token on two of them, then one script does the rest. Sections 1–7 describe each step by hand; they are the reference for what the script does, and the way to go if you'd rather not run it. Dates in this repository's docs are written DD/MM/YYYY.

> ⚠️ **Anyone who can open your app's URL can use it, until you close the bootstrap gate.** Each new browser signs in anonymously and, while the gate is open, gets its own household on *your* Supabase project, with a seeded catalog that uses your free-plan quota. The gate ships open so that your first device can start; close it once your devices are set up (§8, step 5). After that a stranger who opens the URL only sees a "join with a code" screen and creates nothing. Don't advertise the URL anyway: a signed-in stranger can still try pairing codes, which are throttled per device; turning CAPTCHA on (§13) stops strangers from minting the fresh identities that sidestep that throttle.

---

## 0. Fast path: `scripts/setup.mjs`

What you need on your machine: **Node.js 20+**, **git**, and the **GitHub CLI** (`gh`), logged in to the GitHub account that will own your copy. Not Flutter: the app is built by GitHub Actions.

**Installing them** (once):

| System | Command |
| --- | --- |
| Windows (PowerShell) | `winget install OpenJS.NodeJS.LTS Git.Git GitHub.cli`, then open a **new** terminal |
| macOS ([Homebrew](https://brew.sh)) | `brew install node git gh` |
| Linux | Node.js 20+ from [nodejs.org](https://nodejs.org/en/download) or your distribution, `git` from your package manager, `gh` as in [its install guide](https://github.com/cli/cli#installation) |

Then log in to GitHub, with permission to push workflows (the script creates your repository and pushes `.github/workflows/`):

```bash
gh auth login -s workflow      # GitHub.com → HTTPS → "Login with a web browser"
node --version                 # v20 or newer
```

**In the dashboards (about 5 minutes).** No service lets a script create an account, and PowerSync and Cloudflare need a long-lived token that GitHub Actions keeps using, so these are yours:
1. **Supabase**: sign up. That's all: the script signs you in through the browser (press Enter, then type the verification code the page shows), which creates the access token it uses on your machine. If your browser is already signed in to another Supabase account, open the link the script prints in a private window. You can also paste a token from Account → **Access Tokens** at that prompt. A new account has no organization yet: the script creates one (`forkast`, Free plan).
2. **PowerSync**: sign up and create a **project** (*Create Project*: keep only the **Production** instance, region **EU**; the dashboard requires at least one, and the script uses it). Then account menu → **Personal access tokens** → create one, and copy its value.
3. **Cloudflare**: sign up. My Profile → **API Tokens** → *Create Token* → template **Edit Cloudflare Workers**.

**Then:**

```bash
git clone https://github.com/flzaccaria/Forkast.git forkast
cd forkast
node scripts/setup.mjs
```

It asks for the PowerSync and Cloudflare tokens and signs you in to Supabase through the browser; every other prompt says when pressing Enter is all it takes. Where you already have something, it lists it and lets you pick it instead of creating a new one: a Supabase project, a PowerSync instance, a repository of yours as `origin`.

| Step | Done through | By hand |
| --- | --- | --- |
| creates your **private repository** and makes it `origin` (the original becomes `upstream`) | `gh repo create` | §1 |
| creates the **Supabase project** in an EU region (default Frankfurt), with a generated database password, and waits for it | Supabase Management API | §2.1 |
| asymmetric JWT signing keys (rotates if needed), the publishable API key | Management API | §2.2 |
| builds the Session pooler URI (password percent-encoded) and applies every migration | `supabase db push` | §2.4 |
| anonymous sign-in on, sign-ups left on, the `before_user_created` hook wired | Management API | §2.3, §2.6 |
| `max_wal_size = 1GB` (only if different; restarts the database for a few seconds) | Supabase CLI | §2.8 |
| checks the table grants | SQL | §2.5 |
| creates `powersync_role` with a generated password | SQL | §3.2 |
| uses your project's **PowerSync instance** (creates one if it has none), connects it to Supabase, sets Supabase Auth (JWKS) plus the keep-alive's generated public key, deploys the sync config | `powersync link cloud --create`, `powersync deploy` | §3, §7 |
| registers your **workers.dev subdomain** if you have none, and derives the Worker URL (`APP_URL`) | Cloudflare API | §5.1 |
| writes `env.json` for local builds | | §4 |
| sets every GitHub Actions secret, pushes, starts the first deploy and one keep-alive run | `gh`, `git push` | §6, §7 |

It doesn't ask for names or regions: the Supabase project is `forkast` in Frankfurt (set `FORKAST_SUPABASE_REGION`, e.g. `eu-west-1`, before running it to change the region), the repository is `forkast` (`forkast-2`… if you already have one), the workers.dev subdomain is a random `forkast-xxxxxx`. The browser smoke set stays off: to run it after each deploy, set the `FORKAST_URL` variable yourself (§6, and why it matters with the gate closed).

Notes:
- **Re-runnable.** Each step is idempotent: if something stops it, fix the cause and run it again. Your answers and the generated passwords are kept in `.setup.local.json` (git-ignored, readable only by you); keep it. Without it a re-run asks again from scratch: pick your existing project and instance from the lists, don't create new ones. The Supabase **secret** key is used only on your machine and is never stored in GitHub.
- **Without `gh`**, the script skips the repository and prints the secret names to set by hand (§1, §6); their values are in `.setup.local.json` and `env.json`.
- On a project the script **created**, it also turns off the legacy JWT-based API keys and revokes the legacy JWT secret (§2.2). On a project you picked, it leaves both alone.
- The script uses only public APIs and the pinned CLIs (`supabase@2.109.1`, `powersync@0.10.6`), fetched by `npx`.

**After it finishes:** watch the *Deploy* run in the Actions tab (about 4 minutes), then do §8: open the app, install it on the phones, pair them, and close the gate with

```bash
node scripts/setup.mjs gate close      # also: gate open, gate status
```

The rest of this guide is reference.

---

## 1. Prerequisites

Versions are the ones the repository is built and tested with.

| Tool | Version | Where it comes from |
| --- | --- | --- |
| Flutter (stable) | ≥ 3.24 required; CI pins **3.50.2** | `pubspec.yaml` (`flutter: ">=3.24.0"`, Dart `^3.5.0`), `deploy.yml` (`flutter-version`). Only needed to build locally. |
| Node.js | **20+** (CI uses 20 and 22) | `deploy.yml` (20), `powersync-keepalive.yml` and `browser-smoke.yml` (22); `scripts/setup.mjs` |
| GitHub CLI (`gh`) | any recent | only for `scripts/setup.mjs` (§0) |
| Supabase CLI | **2.109.1** | pinned in `deploy.yml`, `db-tests.yml` and `scripts/setup.mjs` |
| Wrangler (Cloudflare CLI) | **4.x**, via `npx wrangler@4` | `deploy.yml` (`wranglerVersion: "4"`) |
| PowerSync CLI | **0.10.6**, via `npx powersync@0.10.6` | `deploy.yml`, `scripts/setup.mjs` |
| Docker | any recent | only for the local RLS test suite (`supabase start`) |
| Git + a GitHub account | | |

Accounts to create: Supabase, PowerSync, Cloudflare, GitHub (all free).

### Get your own copy of the repository

Create a **new private repository** of your own and push this code to it, rather than forking:

```bash
git clone https://github.com/flzaccaria/Forkast.git forkast
cd forkast
git remote set-url origin https://github.com/<you>/<your-repo>.git
git push -u origin main
```

A fork of a public repository is public, starts with Actions disabled, and GitHub disables scheduled workflows in it by default. A private repository avoids all three. If you do fork, enable Actions in the fork's **Actions** tab, then enable the "PowerSync keep-alive" workflow explicitly.

Don't push anything to `main` until §6 tells you to (or until `scripts/setup.mjs` has set the secrets): every push to `main` triggers the deploy pipeline, which needs them.

---

## 2. Supabase

### 2.1 Create the project

1. Supabase dashboard → **New project**. Pick a **region in the EU** (a project rule, ADR-002/ADR-008), set a strong database password and keep it somewhere safe.
2. Note the **project ref**, the `<ref>` in `https://<ref>.supabase.co`.

### 2.2 Keys and JWT signing

The app uses the **publishable key** (`sb_publishable_…`) and Supabase's **asymmetric JWT signing keys**. It never uses the legacy JWT-based `anon` / `service_role` keys or the legacy HS256 JWT secret.

1. **Settings → API Keys**: copy the **publishable key**. It is public by design: it ships in the web bundle, and row-level security is the access control.
2. **Settings → JWT Keys → JWT Signing Keys**: the **current key** must be an asymmetric one (ECC P-256 / ES256).
   - If the project still uses the **legacy JWT secret**, click **Migrate JWT secret**, then **Rotate keys**.
   - Then revoke the legacy secret (it moves to "Previously used" → **Revoke**). Supabase only lets you do that after disabling the JWT-based API keys (Settings → API Keys); nothing in Forkast uses them.
   - Background: [`auth_jwt_migration.md`](auth_jwt_migration.md) and the [Supabase guide](https://supabase.com/docs/guides/auth/signing-keys).

### 2.3 Anonymous sign-in

**Authentication → Sign In / Providers**:
- **Allow anonymous sign-ins**: **on**. Every device starts with an anonymous identity.
- **Allow new users to sign up**: leave it **on**. Anonymous sign-in checks the same switch, so turning it off would stop new devices from starting.

### 2.4 Apply the database migrations

The schema lives in `supabase/migrations/` (`00001` … `00034` at the time of writing; always apply the full set in the folder). Apply them from your machine with the CLI, through the **Session pooler**:

1. Dashboard → **Connect** → **Session pooler** (port `5432`, *not* the Transaction pooler on `6543`). Copy the URI. It looks like this:
   ```
   postgresql://postgres.<ref>:<password>@aws-0-<region>.pooler.supabase.com:5432/postgres
   ```
2. **Percent-encode the password** if it contains special characters (`@ : / ? #` …). PowerShell: `[uri]::EscapeDataString("your-password")`. An unencoded password is the most common reason the connection fails.
3. Push the migrations:
   ```bash
   export SUPABASE_DB_URL='postgresql://postgres.<ref>:<encoded-password>@aws-0-<region>.pooler.supabase.com:5432/postgres'
   npx supabase@2.109.1 db push --db-url "$SUPABASE_DB_URL" --dry-run   # what would be applied
   npx supabase@2.109.1 db push --db-url "$SUPABASE_DB_URL"
   ```
   Without `--dry-run`, the CLI lists the migrations again and asks for confirmation: answer `Y`.

Notes:
- The pooler is used because Supabase's direct database endpoint is IPv6-only, and many home networks and all GitHub runners are IPv4-only.
- **Do not create the `powersync` publication yourself.** Migration `00001` creates it with the exact list of synced tables, and `00014`/`00022` add to it. A publication created by hand `FOR ALL TABLES` makes `00014` fail.
- **Don't create database objects by hand**, even from a Supabase docs snippet or a dashboard toggle: put them in a migration. Migration `00033` already installs the event trigger from Supabase's RLS guide that turns RLS on for every new table in `public` (`ensure_rls`), with its function locked down. If the dashboard offers to set up "automatic RLS", there is nothing to add.
- No "baseline" is needed on a fresh project. [`db_migrations_ci.md`](db_migrations_ci.md) describes a baseline, but only for a project whose schema was pasted in by hand.
- Later migrations are applied by CI (the `migrate` job of `deploy.yml`, §6) on every deploy, before the new web build goes live.

### 2.5 Check the table grants

Supabase no longer exposes new tables in `public` to the API roles by default: new projects since 30 May 2026 start that way ([announcement](https://github.com/orgs/supabase/discussions/45329), [docs](https://supabase.com/docs/guides/api/securing-your-api)). Migration `00032` grants the app's role (`authenticated`) the tables it syncs, so after §2.4 there is nothing to do. Check it anyway, in the **SQL Editor**:

```sql
SELECT c.relname AS table_name,
       has_table_privilege('authenticated', c.oid, 'INSERT') AS app_can_write
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
ORDER BY 1;
```

Expected result:
- `true` for the 17 synced tables;
- `false` only for `pairing_code`, `pairing_attempt` and `bootstrap_gate`. Those three are deny-all on purpose and are reached only through `SECURITY DEFINER` functions (and, for `bootstrap_gate`, by you in the SQL Editor, §8).

If a synced table shows `false`, a migration is missing: run §2.4 again. Without the grant the app's writes are refused with `42501`. The upload connector treats that code as a permanent error and **skips the row**, so local changes silently disappear after the next sync.

### 2.6 Close email sign-ups (sign-up hook)

New Supabase projects ship with the **Email** provider enabled. With anonymous sign-in on, anyone could also register with an email address. Migration `00028` (applied in §2.4) created `public.hook_before_user_created`, which refuses every sign-up that isn't anonymous. Wire it now:

1. **Authentication → Hooks** → add a **Before User Created** hook → type **Postgres** → schema `public`, function `hook_before_user_created` → save, enabled.
2. You may turn the Email provider off: nothing in Forkast signs in with an email (the keep-alive signs its own token since 14/12/2026, §7). Keep the hook wired anyway.

The hook is on the path of every device's first launch: if it ever errors, anonymous sign-in fails too. §8 checks both directions.

### 2.7 Security Advisor: what to expect

**Advisors → Security Advisor** on a correctly deployed project still shows some findings. They are there by design; don't "fix" them:

| Finding | Why it stays |
| --- | --- |
| *RLS Enabled No Policy* on `pairing_code`, `pairing_attempt`, `bootstrap_gate` (info) | Deny-all on purpose; only the pairing functions and `bootstrap_household` read them. |
| *Signed-In Users Can Execute SECURITY DEFINER Function* on `bootstrap_household`, `create_pairing_code`, `redeem_pairing_code`, `auth_household_ids` | That is how the app works: every device is a signed-in anonymous user calling these RPCs, and `auth_household_ids` is the helper every RLS policy uses. |
| *Anonymous Access Policies* on the synced tables | Every device **is** an anonymous user (the `authenticated` role with an `is_anonymous` claim). Excluding anonymous users from the policies would lock every device out. |
| *Leaked Password Protection Disabled* | The only password is the keep-alive identity's (§7), set by you in the dashboard. Optional. |

Anything else is worth a look: in particular any finding about `anon`, a function whose `search_path` isn't set, or a `SECURITY DEFINER` function not in the list above.

### 2.8 Small-project WAL setting (recommended)

An idle small project can accumulate write-ahead log on disk. Lower `max_wal_size`; on Supabase this setting is changed with the CLI, not with SQL ([docs](https://supabase.com/docs/guides/database/custom-postgres-config)):

```bash
npx supabase@2.109.1 login
npx supabase@2.109.1 postgres-config update --project-ref <ref> --config max_wal_size=1GB --experimental
```

1GB is the lowest value Supabase accepts (checked 14/12/2026: 512MB is refused). The flags go after the subcommand. The update restarts the database, a few seconds of downtime: harmless on a new project.

---

## 3. PowerSync

### 3.1 Create the instance

PowerSync dashboard → create a project and an instance on the **Free** plan. Prefer an EU region if one is offered.

### 3.2 A database role for PowerSync

Run this in the Supabase **SQL Editor**, **after** the migrations, so the grant covers the tables (PowerSync's own [source-database setup](https://docs.powersync.com/configuration/source-db/setup)):

```sql
CREATE ROLE powersync_role WITH REPLICATION BYPASSRLS LOGIN PASSWORD '<a long random password>';
GRANT SELECT ON ALL TABLES IN SCHEMA public TO powersync_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT ON TABLES TO powersync_role;
```

Skip PowerSync's `CREATE PUBLICATION` step: the migrations already created the `powersync` publication (§2.4).

### 3.3 Connect PowerSync to Supabase

PowerSync instance → **Database Connection** → **Postgres** tab ([docs](https://docs.powersync.com/configuration/source-db/connection)):

1. In Supabase: **Connect** → copy the **Direct connection** string.
2. Paste it into the **URI** field. PowerSync fills in host, port and database.
3. Set **Username** `powersync_role` and its **Password**.
4. **Test Connection**, then **Save Connection**. SSL mode `verify-full` works out of the box (PowerSync ships Supabase's CA certificate).

The dashboard also offers a guided **Set Up with Supabase** flow. The manual steps above are the ones that keep the publication created by the migrations.

### 3.4 Client auth

PowerSync instance → **Client Auth**:
- enable **Use Supabase Auth**;
- leave the **Supabase JWT Secret (legacy)** field **empty**: with asymmetric signing keys PowerSync fetches Supabase's public keys (JWKS) by itself;
- **Save and Deploy**.

### 3.5 Note these values

- **PowerSync URL**: `https://<instance-id>.powersync.journeyapps.com`
- **Instance ID**: the `<instance-id>` above (also shown in the instance settings)
- **Admin token** for CI: PowerSync dashboard → account menu → **Personal access tokens** → create one.

### 3.6 Deploy the sync config

The sync config is `powersync/sync-rules.yaml` (a Sync Streams config; the file keeps its historic name). **The repository file is the source of truth**, and CI deploys it (the `sync-config` job of `deploy.yml`, §6) whenever a push changes `powersync/`. For the first deploy, from your machine:

```bash
export PS_ADMIN_TOKEN='<admin token>'
export INSTANCE_ID='<instance-id>'
npx --yes powersync@0.10.6 validate --validate-only sync-config --sync-config-file-path=powersync/sync-rules.yaml
npx --yes powersync@0.10.6 deploy sync-config --sync-config-file-path=powersync/sync-rules.yaml
```

Don't edit the config in the dashboard: the next deploy from the repository overwrites it.

The validation passes with no warnings. (Until 05/12/2026 the file used the deprecated Sync Rules format and the validation warned about it; it was migrated to Sync Streams.)

---

## 4. Build configuration

Everything instance-specific is a **build-time** define (`--dart-define`). Hosting-level environment variables have no effect on a Flutter web build.

| Define | Value | Needed for |
| --- | --- | --- |
| `SUPABASE_URL` | `https://<ref>.supabase.co` | all builds |
| `SUPABASE_ANON_KEY` | the **publishable** key `sb_publishable_…` (historical name) | all builds |
| `POWERSYNC_URL` | `https://<instance-id>.powersync.journeyapps.com` | all builds |
| `APP_URL` | your Worker URL, e.g. `https://forkast.<subdomain>.workers.dev` | web builds: QR pairing links encode `APP_URL?code=123456` (without it the QR holds only the 6 digits) |
| `APP_BUILD_ID`, `APP_BUILD_NUMBER`, `APP_BUILD_DATE` | set by `deploy.yml` | CI only: build label in Settings and the silent auto-update. Leave them unset locally. |

For local builds, copy the example file and fill it in. `env.json` is git-ignored.

```bash
cp env.example.json env.json      # then edit env.json
flutter pub get
```

**Before every `flutter build web`**, download PowerSync's SQLite WASM and web worker into `web/`:

```bash
dart run powersync:setup_web
flutter build web --release --dart-define-from-file=env.json
```

The repository already carries both files for the pinned `powersync` package, so today a build without this step still works. Run it anyway: after a `powersync` upgrade a stale copy doesn't fail the build, it fails **at runtime** (the app loads, then database initialisation crashes). On Windows, `git status` may then list `web/powersync_db.worker.js` as modified: line endings only, nothing to commit.

### Recipe batch: none by default

The app imports a recipe library at startup from `assets/import_ricette*.csv`. Those files are **not in the repository**: a build without them is the default, and the import is then a logged no-op. See §9 to generate your own.

To see the import work on a **test** instance, you can copy the synthetic fixture (8 invented recipes) into `assets/` before building:

```bash
cp test/fixtures/recipe_batch/import_ricette*.csv assets/
```

Never do this on an instance with real households: the recipes would be imported into them.

---

## 5. Cloudflare Worker

The web build is served by a **Cloudflare Worker** (`worker/index.js` + `wrangler.toml`), **not** by Cloudflare Pages or plain static hosting. The Worker is required.

PowerSync's SQLite runs as WASM and needs `SharedArrayBuffer`, which browsers only allow on a **cross-origin isolated** page. The Worker adds these headers to every response:
- `Cross-Origin-Opener-Policy: same-origin`
- `Cross-Origin-Embedder-Policy: credentialless`
- `Cross-Origin-Resource-Policy: same-origin`
- the security headers (CSP, HSTS, …). The CSP is report-only unless the GitHub variable `CSP_ENFORCE` is `true` (§5.4).

### 5.1 First deploy, from your machine

1. Cloudflare dashboard → **Workers & Pages**: register your `workers.dev` subdomain if asked.
2. The Worker name comes from `wrangler.toml` (`name = "forkast"`), so the URL will be `https://forkast.<subdomain>.workers.dev`. If you change the name, use the new URL as `APP_URL`.
3. Build (§4), then deploy from the repository root:
   ```bash
   npx wrangler@4 login
   npx wrangler@4 deploy        # serves ./build/web through worker/index.js
   ```

To try the production setup locally, `npx wrangler@4 dev` serves `build/web` through the same Worker.

### 5.2 Pitfalls that cost real debugging time

- **`run_worker_first = true`** under `[assets]` in `wrangler.toml` makes the Worker run before the static asset server, so it can add headers to every asset. The older `serve_directly` key is **silently ignored** by Wrangler 4.
- The headers **cannot** go in a `_headers` file or on Pages: the Worker is the mechanism.
- `credentialless` (not `require-corp`) is deliberate: it lets cross-origin resources such as CanvasKit from gstatic load without their own CORP header.
- `web/passkeys_stub.js` must stay and load before `flutter_bootstrap.js`. Without it the Flutter view never mounts. The details are in `CLAUDE.md`.

### 5.3 Check the deploy

```bash
curl -sI "https://forkast.<subdomain>.workers.dev/?nocache=$RANDOM" | grep -i cross-origin
```

You should see the COOP and COEP headers. In the browser console, `crossOriginIsolated` must be `true`. If a browser keeps an old build, see §11.

### 5.4 Credentials for CI

- **API token**: Cloudflare dashboard → My Profile → **API Tokens** → *Create Token* → template **Edit Cloudflare Workers**.
- **Account ID**: shown on the Workers & Pages overview page.

---

### 5.4 Enforcing the CSP (optional, recommended)

The Worker sends its Content-Security-Policy in **report-only** mode by default: violations show up in the browser console and nothing is blocked. To enforce it, set the GitHub variable `CSP_ENFORCE` to `true` and redeploy (any value other than exactly `true` keeps report-only).

- With a staging instance (§14), set it first on the `staging` **Environment** (Settings → Environments → staging → variables), redeploy, and check that the smoke set is green there: BT-07 fails on any blocked resource. Then set it as a **repository** variable for production.
- Without staging: set it as a repository variable, redeploy, open the app in a private window and check the console (no "Refused to …" errors) and that sync works.
- To go back: delete the variable and redeploy.

## 6. GitHub Actions

Repository → **Settings → Secrets and variables → Actions**. The table is derived from the workflow files in `.github/workflows/`.

| Workflow | Runs on | Secrets (S) / variables (V) | What it does |
| --- | --- | --- | --- |
| `deploy.yml` — *Deploy* | every push to `main` except docs/tests/tooling-only ones; manual (with an option to also deploy the sync config) | S `SUPABASE_DB_URL` (Session pooler URI, password percent-encoded), `POWERSYNC_ADMIN_TOKEN`, `POWERSYNC_INSTANCE_ID`, `SUPABASE_URL`, `SUPABASE_ANON_KEY` (publishable key), `POWERSYNC_URL`, `APP_URL`, `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`; optional V `TURNSTILE_SITE_KEY` (§13) | one pipeline, in order: **migrate** (`supabase db push`, a no-op when nothing is pending) → **sync-config** (validates and deploys `powersync/sync-rules.yaml`, only when it changed) → **web** (`setup_web`, release build with the defines, `build_id.txt` for the silent auto-update, `wrangler deploy`). A failed step stops the ones after it, so the app never goes live before its migration. |
| `db-tests.yml` — *Database RLS tests (pgTAP)* | PRs/pushes touching `supabase/**`, manual | none | local Supabase stack in Docker: migrations + `seed.sql` + pgTAP suite. Never touches your project. |
| `powersync-keepalive.yml` — *PowerSync keep-alive* | Mondays 04:17 UTC, manual; push (unit tests only) | S `POWERSYNC_URL`, `POWERSYNC_KEEPALIVE_JWK` | connects to PowerSync as a no-household identity, with a token it signs itself (§7) |
| `browser-smoke.yml` — *Browser smoke set (Playwright)* | after a successful deploy, manual | V `FORKAST_URL` (your Worker URL; without it the job is skipped with a notice); optional V `BROWSER_SMOKE_SEED`; optional S `SUPABASE_DB_URL` (QA cleanup) | Playwright smoke set against your deployed app (against staging when `STAGING_ENABLED` is on, §14) |
| `deploy-instance.yml` | called by `deploy.yml` only | — | the three jobs above, for one instance: `production` always, `staging` when V `STAGING_ENABLED` is `true` (§14) |

Set the secrets **before** your first push to `main`, otherwise that push's deploy fails (harmlessly; re-run it from the Actions tab).

About the smoke set:
- Every run creates a new anonymous user and household on your Supabase project. The last step deletes old `[QA]` households if `SUPABASE_DB_URL` is set.
- Supabase limits anonymous sign-ins to 30 per hour per IP ([docs](https://supabase.com/docs/guides/deployment/going-into-prod)).
- If you'd rather not test against your real instance, leave `FORKAST_URL` unset.
- ⚠️ **The smoke set needs the bootstrap gate open on the instance it tests.** Its virgin profiles bootstrap real households (SM-5, device A of SM-15); with the gate closed (§8, step 5) they stop at the join screen and the run goes red. SM-17 tests the closed-gate screen by simulating it for one profile only, so it doesn't need the real gate closed. `browser-smoke.yml` handles it when the `SUPABASE_DB_URL` secret is set: it opens the gate for the duration of the run and puts back the state it found (closed stays closed, open stays open), one run at a time. Without that secret it leaves the gate alone, so a closed instance needs `FORKAST_URL` pointed elsewhere or unset. A run that ends with "Gate di bootstrap NON richiuso" needs `node scripts/setup.mjs gate close` by hand.

Optional: to require approval before every deploy and migration, give the GitHub **Environment** `production` (created by the first deploy) required reviewers: Settings → Environments → production.

Now push to `main` (or run *Deploy* by hand from the Actions tab, ticking the sync-config option the first time). Check that all three jobs are green.

---

## 7. PowerSync keep-alive (Free plan)

On the PowerSync Free plan, an instance with **no deploy and no client connection for more than 7 days** is deprovisioned ([PowerSync docs](https://docs.powersync.com/resources/usage-and-billing)). Restarting it means redeploying the sync rules, which reprocesses everything and re-syncs every device.

`powersync-keepalive.yml` prevents this by connecting once a week as a dedicated identity that **belongs to no household**, and keeping the connection open for 7 minutes: PowerSync counts connections every 5 minutes, so a shorter one isn't seen. It receives zero buckets and zero rows, never bootstraps, never pairs. The runbook is [`powersync_keepalive.md`](powersync_keepalive.md); the design is in `CLAUDE.md`, "PowerSync keep-alive".

It doesn't sign in to Supabase: it signs its own short-lived ES256 token, and PowerSync accepts it because its Client Auth holds the matching public key, next to "Use Supabase Auth". So Supabase's CAPTCHA (§13) can't affect it, and it needs no Supabase user. (Until 14/12/2026 it signed in with an e-mail/password user; switching over is step 5 of "Set up or rotate the signing key" in the runbook.)

`scripts/setup.mjs` does steps 1–3 by itself. By hand:

1. **Generate the key pair**: `node scripts/powersync_keepalive_keygen.mjs`. It prints a public JWKS and a private JWK and writes nothing to disk.
2. **PowerSync dashboard** → the instance → **Client Auth**: keep **Use Supabase Auth** on, paste the public JWKS in the inline **JWKS** field, **Save and Deploy**.
3. **Add the secret** `POWERSYNC_KEEPALIVE_JWK` (§6) = the private JWK, the single line. It goes nowhere else.
4. **Run it once by hand**: Actions → *PowerSync keep-alive* → *Run workflow*. Both jobs must be green, and the connection must be visible in the PowerSync dashboard (BT-304).
5. Turn on GitHub notifications for failed workflows: a red scheduled run emails whoever last edited the workflow's `cron:` line.

The token's subject (`forkast-keepalive`) is not a UUID, so it can never match a device's `membership` row: it always gets zero buckets. Treat the private key like `SUPABASE_DB_URL`: with it, someone could read a household through PowerSync (runbook, "What a leak exposes").

---

## 8. First run and a second device

1. Open your Worker URL in a fresh browser window. The app signs in anonymously and creates a household, with the seeded ingredient catalog and family dishes. It needs network on the very first launch.
2. On a phone: open the URL, then *Add to Home Screen* to install the PWA.
3. **Pair a second device**: on the first one, Settings → pairing → show the code. A 6-digit code and a QR appear. On the second device, scan the QR (it opens the PWA with the code filled in) or type the code. The second device joins the first one's household.
   - If the second device already holds data of its own (a dish created by hand, a planned dinner), the app asks before discarding it. It can also be done the other way round.
4. Change something on one device and watch it appear on the other within seconds, without reloading.
5. **Close the bootstrap gate** once every device you want is set up: `node scripts/setup.mjs gate close`, or in Supabase → **SQL Editor**:
   ```sql
   UPDATE bootstrap_gate SET is_open = false, updated_at = now() WHERE id;
   ```
   It takes effect at once. From now on a browser with no household gets a "join with a code" screen instead of a new household: your devices keep working, and a new phone joins with a code from one of them (step 3 works unchanged). Check it: open the URL in a new incognito window; you should see *"Questa app è già configurata per una famiglia…"* (*This app is already set up for a family…*), not the app. BT-347…349 in [`Forkast_Browser_Test_Suite.md`](Forkast_Browser_Test_Suite.md) are the full checks.
   - Close it only with a web build from migration `00034` onwards deployed: an older build shows its generic startup error instead of the join screen.
   - Read the state with `SELECT is_open, updated_at FROM bootstrap_gate;`. A deleted row counts as closed; recreate it with `INSERT INTO bootstrap_gate (id, is_open) VALUES (true, false);`.
6. Optional: the manual checks in [`Forkast_Browser_Test_Suite.md`](Forkast_Browser_Test_Suite.md), the "SMOKE SET" at the top first. The automated version is `browser-smoke.yml` (§6), which opens the gate for its own run and restores it afterwards (§6).

### Opening the gate again

A new phone for the family does **not** need the gate: pair it from a device you still have (step 3). Open the gate only when a device must create a household of its own, for example a test profile. `node scripts/setup.mjs gate open` / `gate close`, or:

```sql
UPDATE bootstrap_gate SET is_open = true, updated_at = now() WHERE id;   -- open
UPDATE bootstrap_gate SET is_open = false, updated_at = now() WHERE id;  -- close again when done
```

A phone already sitting on the join screen picks up the change when the app is reloaded.

⚠️ **If every device is lost, opening the gate does not bring your data back.** The identity of a device is its anonymous session, and nothing else links a new phone to the old household: with the gate open the new phone simply creates a new, empty household. The old household stays in the database, but no device can reach it. Re-attaching it is a manual SQL step:
1. Leave the gate **closed** and open the app on the new phone: it waits on the join screen and creates nothing.
2. In the SQL Editor, find the anonymous user the phone just created. It is the most recent one with no household; check that `created_at` matches the moment you opened the app, because strangers on the join screen look the same:
   ```sql
   SELECT u.id, u.created_at FROM auth.users u
   WHERE u.is_anonymous AND NOT EXISTS (SELECT 1 FROM membership m WHERE m.device_id = u.id)
   ORDER BY u.created_at DESC LIMIT 5;
   ```
3. Add it to your household (`SELECT id, created_at FROM household ORDER BY created_at;` lists them):
   ```sql
   INSERT INTO membership (id, household_id, device_id, role, joined_at, updated_at)
   VALUES (gen_random_uuid(), '<your household id>', '<that user id>', 'member', now(), now());
   ```
4. Reload the app on the phone: it finds its household and syncs it down.

---

## 9. Generating your own recipe batch (optional, private use only)

The app can import a recipe library: dishes with ingredients, quantities and a link back to the source. Third-party recipe content is **not** included in this repository and is **not** covered by its license. What is included are the tools to build a batch for your own private use:

- `tool/recipe_crawl.dart`: a polite one-off exporter. It is generic: the site, its sitemap and how its ingredient list is written are configured in the `crawl` section of that site's mapping.
  - It re-reads `robots.txt` on every run and takes recipe URLs only from the sitemaps the site declares.
  - It uses one connection, waits at least 5 seconds between requests (also across runs), and stops on the first 403/429/503.
  - It identifies itself honestly (`ForkastRecipeExport/0.1 (personal, non-commercial …)`).
  - It keeps only title, category, ingredient lines, servings, total time and URL: no procedure, no images.
- `tool/recipe_import.dart`: turns normalized dumps into `assets/import_ricette*.csv`, using the curated mapping of each source. Its rule is "discard, never guess": a recipe is kept only if every ingredient resolves and every quantity converts.

**Mappings.** One file per site, `tool/mappings/<site>.json`, git-ignored: which sites you read is your choice, and nothing in the repository names them. Start from `tool/mappings/example.json`, the documented template (schema in the header of `tool/recipe_import/mapping.dart`): copy it to `tool/mappings/<site>.json`, set `source` to `<site>`, point `crawl.base` and the patterns at the site, then curate aliases, measures and piece weights as the generator's report tells you what does not resolve.

```bash
dart run tool/recipe_crawl.dart --site <site> --sitemap        # list recipe URLs
dart run tool/recipe_crawl.dart --site <site> --sample 50      # try a sample first
dart run tool/recipe_crawl.dart --site <site> --all            # everything, resumable
dart run tool/recipe_import.dart --source tool/.cache/dumps/<site> --report-only --report-md report.md
dart run tool/recipe_import.dart --source tool/.cache/dumps/<site> --apply
```

Everything fetched stays in `tool/.cache/` and the generated CSVs in `assets/`; both are git-ignored. The generator also accepts any directory of dumps in the normalized format (see the header of `tool/recipe_import/generator.dart`).

**Before you crawl anything:**
- Read and respect each site's **terms of use** and `robots.txt`. If the terms forbid automated access or reuse, don't.
- Keep it **personal and non-commercial**, and **never redistribute** the generated batch: no public repository, no shared download.
- Crawl **slowly**: the delays are built in, don't remove them. And identify honestly: don't change the user agent to imitate a browser.
- In the EU, databases are protected by the **sui generis database right** (Directive 96/9/EC). It can apply when someone extracts a substantial part of a site's recipe collection, even if no single recipe is protected by copyright. This is not legal advice; the responsibility for what you fetch is yours.

**Getting the batch into your deployment.** CI builds from the repository, which has no batch, so a deploy from `main` ships none.
- Build and deploy from your machine with the batch in `assets/` (§4, §5.1). Note that the next CI deploy replaces it with a batch-less build.
- Or, in a **private** repository only, remove the two `assets/import_ricette*.csv` lines from `.gitignore` and commit the batch.
- Either way, the import runs once per household at startup, so the recipes then live in your Supabase project. Existing and paired devices keep them even after a batch-less deploy; only a brand-new, unpaired household would start without them.

---

## 10. Free-plan limits

| Service | Rule | What to do |
| --- | --- | --- |
| PowerSync | Free instances with **no deploys or client connections for over 7 days are deprovisioned**; restarting means redeploying the sync config, which reprocesses and re-syncs everything ([docs](https://docs.powersync.com/resources/usage-and-billing), [pricing](https://www.powersync.com/pricing)) | the keep-alive (§7) |
| Supabase | Free projects with **low database activity over a 7-day period are paused**. A warning email arrives about a week before; a paused project can be restored from the dashboard within 90 days ([docs](https://supabase.com/docs/guides/platform/free-project-pausing), checked 19/10/2026) | regular use keeps it active; the keep-alive targets PowerSync and is not designed to keep Supabase awake. If paused: dashboard → project → **Resume project** |
| GitHub | In a **public** repository, scheduled workflows are disabled after **60 days without repository activity**; in a fork of a public repository they are disabled by default ([docs](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows)) | prefer a private repository; otherwise re-enable with `gh workflow enable powersync-keepalive.yml` |

These rules change from time to time; check the linked pages.

---

## 11. Troubleshooting

These are the failures that actually happened while building Forkast. `CLAUDE.md` has the full story behind each one.

| Symptom | Cause | Fix |
| --- | --- | --- |
| The web app loads, then crashes initialising the database | the PowerSync worker and WASM in `web/` don't match the `powersync` package: `dart run powersync:setup_web` was not run after an upgrade | run it, rebuild, redeploy |
| `crossOriginIsolated` is `false`; sync never starts in the browser | COOP/COEP missing: deployed to Pages or static hosting, or a stale service worker | deploy through the Worker (§5); check the headers with `curl -I`; clear the stale build (next row) |
| The server has the new build, the browser runs the old one | stale service worker or cache | Settings → Manutenzione → "Aggiorna l'app" (*Update the app*); or DevTools → Application → Service Workers → Unregister + Clear site data. A build that already runs the silent auto-update fixes itself at the next cold start |
| Changes made on a device vanish a few seconds later | the server rejected the upload with a permanent error (Postgres class 22/23 or `42501`), so the row was skipped and the next sync reverted it | first check the table grants (§2.5); then Supabase → Logs → API for the failing request |
| Sync status stuck on "Upload in corso" (*uploading*) after a deploy | the new client writes a column whose migration isn't applied yet (`PGRST204` / `42703`, deliberately treated as temporary) | let the `migrate` job of *Deploy* finish (or re-run *Deploy* by hand); the queue drains by itself, nothing is lost |
| After a PowerSync redeploy a device is "connected" but receives nothing | the open sync streams died | the app's sync watchdog reconnects within about 2 minutes; a reload also works |
| `db push` fails to connect from your machine | the direct database endpoint is IPv6-only | use the Session pooler URI (§2.4) |
| `db push` / `db reset` fails with `Key (version)=(…) already exists` | two migration files share a version number | never reuse a number; prefer `supabase migration new` (`db_migrations_ci.md`) |
| Pairing refused with "this device has data" | the joining device holds a hand-made dish or a planned dinner | confirm "Elimina e unisciti" (*Delete and join*), or pair in the other direction |
| A new browser shows "Questa app è già configurata per una famiglia…" (*already set up for a family*) | the bootstrap gate is closed (§8, step 5): that is the intended behaviour | join with a code from one of your devices; open the gate only for a device that must start a household of its own (§8, "Opening the gate again") |
| After closing the gate, new browsers show "Errore di avvio" (*Startup error*) instead of the join screen | the deployed web build predates migration `00034` | deploy a current build, or reopen the gate until you do |
| After closing the gate, the smoke set fails at SM-5 / SM-15 | its virgin profiles can't bootstrap on a closed instance, and the workflow could not open the gate (no `SUPABASE_DB_URL` secret) | set the `SUPABASE_DB_URL` secret so the run opens and restores the gate, or unset `FORKAST_URL` (§6) |
| New devices can't start: anonymous sign-in refused | the sign-up hook errors, or "Allow new users to sign up" was turned off | check the hook (§2.6, BT-01/BT-305); keep the switch on (§2.3) |
| The keep-alive turns red at `auth` (HTTP 401/403) | PowerSync's Client Auth lost the keep-alive's public key, or "Use Supabase Auth" was turned off | runbook, "When the job is red" |
| New browsers fail with "La verifica anti-robot non è andata a buon fine" (*robot check failed*) | the Turnstile token expired (300 s) or the Supabase secret key doesn't match the widget's site key | tap the retry button; if it persists, re-check steps 1, 2 and 5 of §13 |
| After turning CAPTCHA on, new devices fail to start with a generic error | the deployed build has no `TURNSTILE_SITE_KEY` | set the variable and deploy (§13, steps 2–3), or turn CAPTCHA off until you do |
| After turning CAPTCHA on, the smoke set fails at SM-5 / SM-15 | its virgin profiles can't pass a real CAPTCHA | test against a staging instance with Turnstile's test keys (§13, step 4) |
| PowerSync instance deprovisioned | 7 days with no connection or deploy | run *Deploy* by hand with the sync-config option ticked; devices re-sync once |
| Supabase returns HTTP 540 | the project is paused | dashboard → **Resume project** |
| You look for a log line in the browser console and it isn't there | `debugPrint` is silent in a `--release` web build | build with `--profile` to read the app's logs |

---

## 12. What this guide does not cover

- **Native apps.** The project ships as a PWA only; `android/` is an unpublished scaffold and there is no `ios/` project.
- Local development and the test suites: `README.md` and `CLAUDE.md`, "Test infrastructure" and "Test RLS".

---

## 13. CAPTCHA on anonymous sign-in (recommended)

Every device starts with an anonymous sign-in, and anonymous identities are free to mint. With the bootstrap gate closed (§8) a stranger can't create a household any more, but can still mint identities and try pairing codes, sidestepping the per-device throttle. CAPTCHA closes that: the **first** anonymous sign-in of a device needs a Cloudflare Turnstile token. A device that already has a session never sees it (token refresh is exempt). Design: `CLAUDE.md`, "CAPTCHA on anonymous sign-in".

How it looks: a brand-new browser lands on `/captcha.html` ("Un attimo: controlliamo che tu non sia un robot"), Turnstile checks it (usually with no click), and the app starts. A pairing link (`?code=`) survives the detour.

**The order matters.** A build with a site key asks for the check and sends the token; Supabase ignores the token while CAPTCHA is off. A build *without* a site key sends no token, and Supabase refuses it once CAPTCHA is on: **every new device would fail to start.**

1. **Cloudflare dashboard → Turnstile → Add widget.** Name `forkast`, hostname = your Worker's host (`<name>.<subdomain>.workers.dev`, without `https://`), widget mode **Managed**. Copy the **site key** and the **secret key**.
2. **GitHub → Settings → Secrets and variables → Actions → Variables** → `TURNSTILE_SITE_KEY` = the site key. A variable, not a secret: a site key is public by design.
3. **Deploy** (push to `main`, or run *Deploy* by hand). Open the app in a private window: it must go through `/captcha.html` and start normally (BT-357). Your own devices are unaffected.
4. **The smoke set** (§6): once step 5 is done, its virgin profiles can't pass a real CAPTCHA on this instance. Move it to a staging instance first (§14: `node scripts/setup.mjs staging` does it, with Turnstile's **test** keys), or leave `FORKAST_URL` unset.
5. **Supabase → Authentication → Attack Protection → Enable Captcha protection** → provider **Turnstile by Cloudflare** → paste the **secret key** → Save.
6. Check: a private window still starts (BT-357), and an anonymous sign-in without a token is refused (BT-358):
   ```bash
   curl -s -X POST "https://<ref>.supabase.co/auth/v1/signup" \
     -H "apikey: <publishable key>" -H "content-type: application/json" -d '{}'
   # → HTTP 400, "error_code":"captcha_failed"
   ```

**To turn it off:** step 5 in reverse (Supabase first, then you may clear the variable). The keep-alive (§7) doesn't care either way: it never signs in to Supabase.

> ⚠️ Native builds (unpublished, §12) have no captcha page: with CAPTCHA on, their first sign-in is refused.

---

## 14. Staging instance for the smoke set (recommended with CAPTCHA)

The browser smoke set (§6) opens a brand-new browser profile at every run, and a brand-new profile is exactly what CAPTCHA (§13) stops. A second, throwaway instance solves that and keeps the test households out of your real database: the smoke set tests **staging**, never production.

Staging is a full copy of the stack, on the same free plans: a second Supabase project (`forkast-staging`; the Free plan allows two), a PowerSync instance production doesn't use (a new PowerSync project has a **Development** instance next to the production one, but check by ID: the host in the app's `<id>.powersync.journeyapps.com` requests is production's), and a second Worker on your workers.dev subdomain (`<name>-staging`). On it CAPTCHA is **on**, with Cloudflare's published Turnstile [test keys](https://developers.cloudflare.com/turnstile/troubleshooting/testing/): the site key always passes, and the secret accepts the dummy token the suite's fake widget sends. The smoke set therefore runs the real P1.3 path (`/captcha.html` → token → sign-in) without a human.

**Set it up** (≈10 minutes, from your clone, with `gh` logged in):

```bash
node scripts/setup.mjs staging
```

It keeps its answers in `.setup.staging.local.json` (git-ignored) and asks the same tokens as §0; at the Supabase prompt press Enter to create `forkast-staging`, at the PowerSync prompt paste the ID of an instance production does **not** use (check it against the host the production app syncs with), or press Enter to create one. It then:
- applies every migration, turns anonymous sign-in, the sign-up hook and **CAPTCHA with the Turnstile test secret** on;
- deploys connection, auth and sync config to the staging PowerSync instance (no keep-alive key: staging has no keep-alive);
- creates the GitHub **Environment** `staging` with the same secret names as production (§6) plus the variables `WORKER_NAME` and `TURNSTILE_SITE_KEY` (the test site key);
- sets the repository variables `STAGING_ENABLED=true` and `FORKAST_URL=<staging URL>`, and starts a deploy.

**What changes from then on:**
- `deploy.yml` deploys staging first and production only if staging succeeded (`deploy-instance.yml`, one call each; 15/12/2026). A red staging blocks production: fix it, or unset `STAGING_ENABLED` to deploy production alone. Staging **always** redeploys its sync config: no device of yours re-syncs there, and a deploy is what brings back a staging instance the PowerSync Free plan deprovisioned after 7 idle days. The first smoke run after a long pause may still go red while it comes back: re-run it.
- `browser-smoke.yml` runs in the `staging` Environment, so `SUPABASE_DB_URL` (gate and QA cleanup) is staging's. Production's gate is no longer touched by any run; staging's gate stays open (only the smoke set uses it).
- You can now turn CAPTCHA on in production (§13 step 5).

**To turn it off:** set `STAGING_ENABLED` to `false` (or delete it) and point `FORKAST_URL` back at production or unset it. Then delete the staging Supabase project, the `<name>-staging` Worker and the `staging` Environment if you want them gone.

> ⚠️ A manual smoke run with the `url` input pointed at **production** while staging is on would use staging's database for the gate and the cleanup. With staging on, test staging.
