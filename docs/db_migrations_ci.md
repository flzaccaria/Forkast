# DB migrations in CI

The `migrate` job of `.github/workflows/deploy.yml` applies pending migrations in
`supabase/migrations/**` to the **hosted** Supabase project with
`supabase db push`. It runs first on every deploy (push to `main`, or a manual
run), before the sync config and the web build: a client that writes a new
column can no longer go live before the migration that adds it. With nothing
pending, `db push` is a no-op.

This is different from `db-tests.yml`, which runs the pgTAP suite against an
ephemeral **local** Postgres and needs no secrets.

Until 11/12/2026 this was a separate workflow (`db-migrate.yml`), triggered
only by changes under `supabase/migrations/**` and running in parallel with
the web deploy.

---

## The secret

The job connects with `supabase db push --db-url`, using the **Session pooler**
connection string. GitHub-hosted runners are **IPv4-only** and Supabase's
*direct* database endpoint (`db.<ref>.supabase.co`) is **IPv6-only**, so the
pooler (IPv4) is the only thing that connects from CI.

| Secret | Value |
| --- | --- |
| `SUPABASE_DB_URL` | The **Session pooler** URI (port `5432`, not the Transaction pooler on `6543`), with the password **percent-encoded**. |

```
postgresql://postgres.<ref>:<encoded-password>@aws-0-<region>.pooler.supabase.com:5432/postgres
```

`node scripts/setup.mjs` (see [`DEPLOY.md`](DEPLOY.md)) builds this URI from the
Supabase API and encodes the password itself. By hand: an unencoded password with
`@ : / ? #` is the most common reason the connection fails
(PowerShell: `[uri]::EscapeDataString("your-password")`).

---

## History: the one-time baseline (owner's project only)

The owner's Supabase project was first set up **by hand**, pasting every
migration into the SQL Editor, so its remote migration history was empty and the
first `db push` would have replayed every migration. It was baselined once with
`supabase migration repair --status applied 00001 … 00019`, which records
versions as applied without running their SQL. The helper script that did it
(`scripts/baseline_supabase.sh`) was removed on 11/12/2026; it is in git history.

**A project created from zero needs no baseline**: its history is written by
the first `db push`.

---

## Duplicate migration versions (resolved)

The CLI derives a migration's **version** from the leading number before the
first `_`, and requires it **unique**. Two pairs used to collide
(`00001_initial_schema` + `00001_powersync_publication`,
`00006_bootstrap_household` + `00006_fix_infinite_recursion`): `supabase db
reset` violated `schema_migrations`'s primary key and `db push` rejected the
extras as out-of-order.

The "extra" file of each pair, the one never applied to the hosted project, was
removed: the publication block was folded into the tail of
`00001_initial_schema.sql`, and the dead `00006_bootstrap_household.sql` (superseded
by `00007`) was deleted. Remote history was unaffected.

---

## Optional approval gate

1. GitHub → Settings → Environments → **New environment** → `production`
2. Add **Required reviewers** (yourself)
3. In `deploy.yml`, uncomment `environment: production` on the jobs that should wait.

---

## Conventions for new migrations

- Prefer `supabase migration new <name>`: it creates a **timestamped**,
  guaranteed-unique version.
- If you keep the `NNNNN_` scheme, **never reuse a number** and never add a
  second file sharing an existing prefix.
- Keep migrations idempotent where practical (`IF NOT EXISTS`, guarded
  `EXCEPTION WHEN duplicate_object`), so a re-run is harmless.
- New migrations go through both workflows: `db-tests.yml` proves them against a
  clean local DB on the PR; `deploy.yml` applies them to prod on merge, before
  the client that uses them.
