# Auto-apply DB migrations to Supabase (CI)

`.github/workflows/db-migrate.yml` applies pending migrations in
`supabase/migrations/**` to the **hosted** Supabase project on every push to
`main` that touches a migration (and on manual `workflow_dispatch`), via
`supabase db push`.

This is different from `db-tests.yml`, which runs the pgTAP suite against an
ephemeral **local** Postgres and needs no secrets. This one writes to the live
database, so it needs credentials — and a careful one-time setup.

---

## ⚠️ Why you can't just enable it

The Forkast Supabase project was set up **by hand**: every migration was pasted
into the dashboard SQL Editor (see `docs/setup.md`). The CLI's migration-history
table on the remote (`supabase_migrations.schema_migrations`) is therefore
**empty** — the remote has the schema but no record of *which* migrations
produced it.

`supabase db push` applies every local migration that is **not** recorded as
applied on the remote. With an empty remote history that means **all of
00001–00019** — replayed against a database that already has those objects.
Most are not idempotent (`CREATE TABLE`, `ALTER PUBLICATION … ADD TABLE`, …), so
the push would error partway through. **You must baseline the remote history
first.**

There is also a **duplicate-version** issue (see below) to resolve before
`db push` will behave.

---

## Step 1 — Create the repository secret

The workflow connects with `supabase db push --db-url`, using the **Session
pooler** connection string. This is deliberate: GitHub-hosted runners are
**IPv4-only** and Supabase's *direct* database endpoint
(`db.<ref>.supabase.co`) is **IPv6-only**, so the pooler (IPv4) is the only
thing that connects from CI. (Same reason the direct connection "Failed to
connect" on a home network.)

GitHub → Settings → Secrets and variables → Actions → **New repository secret**:

| Secret | Value |
| --- | --- |
| `SUPABASE_DB_URL` | The **Session pooler** URI: Dashboard → **Connect** → **Session pooler** (port `5432`), with the password **percent-encoded**. |

Format:

```
postgresql://postgres.<ref>:<encoded-password>@aws-0-<region>.pooler.supabase.com:5432/postgres
```

⚠️ **Percent-encode the password** if it has special characters (`@ : / ? # …`),
otherwise the URL is malformed and the connection fails — this is the single
most common trip-up. In PowerShell: `[uri]::EscapeDataString("your-password")`.
Use the **Session** pooler (`5432`), **not** the Transaction pooler (`6543`):
migrations need session mode.

> Add the secret only **after** Step 2 (baseline), so an accidental run can't
> replay migrations first. (Without it the job just fails at `db push` and
> changes nothing.)

---

## Step 2 — One-time baseline of the remote history (LOCAL, do it once)

**Shortcut:** `scripts/baseline_supabase.sh` does the whole of Step 2 in one go
(link → list → repair every version → list), with prerequisite checks and a
confirmation prompt:

```bash
export SUPABASE_DB_PASSWORD=...      # Dashboard → Settings → Database
export SUPABASE_ACCESS_TOKEN=...     # or run `supabase login` first
scripts/baseline_supabase.sh <project-ref>
```

**On an IPv4-only network** the direct connection above fails with
`failed to connect to postgres`. Use the pooler instead — set `SUPABASE_DB_URL`
to the Session-pooler string (same as the CI secret, password percent-encoded)
and the script skips `link` and talks to the pooler directly:

```bash
export SUPABASE_DB_URL='postgresql://postgres.<ref>:<enc-pw>@aws-0-<region>.pooler.supabase.com:5432/postgres'
scripts/baseline_supabase.sh          # no project-ref / DB password needed here
```

The manual equivalent, if you'd rather run it step by step:

Run these on your machine (needs the Supabase CLI + network; Docker not required
for `link`/`repair`):

```bash
supabase login                       # or: export SUPABASE_ACCESS_TOKEN=...
supabase link --project-ref <ref>    # <ref> = SUPABASE_PROJECT_ID above

# See the current state: every local migration will show as NOT applied
# on the remote (empty "Remote" column).
supabase migration list
```

Now mark the already-applied migrations as applied **without running their
SQL** (`repair` only writes rows into the remote history table):

```bash
supabase migration repair --status applied \
  00001 00002 00003 00004 00005 00006 00007 00008 00009 00010 \
  00011 00012 00013 00014 00015 00016 00017 00018 00019
```

Then confirm both sides now match:

```bash
supabase migration list   # every row should show applied locally AND remotely
```

From here on, `supabase db push` applies **only new** migrations (00020+).

> Note on the two migrations that were **never** applied to the hosted project
> (`00001_powersync_publication` — a no-op there, the publication already
> exists; `00006_bootstrap_household` — dead, superseded by
> `00006_fix_infinite_recursion`): they share versions `00001`/`00006` with
> files that *were* applied, so marking those versions "applied" is correct for
> the remote. See the duplicate-version note below.

---

## ⚠️ Duplicate migration versions (must verify / resolve)

The CLI derives a migration's **version** from the leading number before the
first `_`, and expects it to be **unique**. Two pairs currently collide:

- `00001_initial_schema.sql` **and** `00001_powersync_publication.sql` → both `00001`
- `00006_bootstrap_household.sql` **and** `00006_fix_infinite_recursion.sql` → both `00006`

`supabase db reset` (used by `db-tests.yml`) tolerates this — it just runs files
in lexicographic order. `supabase db push` / `migration list` track by version
and **may reject the duplicates**.

**Do this before trusting the workflow:** after `supabase link` (Step 2), run
`supabase migration list`. If it errors on the duplicate versions, resolve them
— the "extra" file in each pair is the one *not* applied to the hosted project
(`00001_powersync_publication`, `00006_bootstrap_household`), so it's the safe
one to renumber to a unique, correctly-sorting version. Coordinate this with
CLAUDE.md's rules on the migration history and re-run `db-tests` locally
afterwards. If `migration list` is clean, no action needed.

---

## Step 3 — (Recommended) manual-approval gate

Writing DDL to production on every push is a big hammer. Gate it:

1. GitHub → Settings → Environments → **New environment** → `production`
2. Add **Required reviewers** (yourself)
3. In `db-migrate.yml`, uncomment `environment: production`

Every apply then waits for your approval in the Actions tab. (Same pattern the
`deploy.yml` workflow documents.)

---

## Go-forward convention for new migrations

- Prefer `supabase migration new <name>` — it creates a **timestamped**
  (`YYYYMMDDHHMMSS_name.sql`), guaranteed-unique version.
- If you keep the `NNNNN_` scheme, **never reuse a number** and never add a
  second file sharing an existing prefix (see CLAUDE.md's standing footgun note).
- Keep migrations idempotent where practical (`IF NOT EXISTS`, guarded
  `EXCEPTION WHEN duplicate_object`) so a re-run is harmless.
- New migrations flow through both workflows: `db-tests.yml` proves them against
  a clean local DB on the PR; `db-migrate.yml` applies them to prod on merge.
