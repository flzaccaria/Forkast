#!/usr/bin/env bash
#
# baseline_supabase.sh — ONE-TIME baseline of the hosted Supabase project's
# migration history.
#
# Why: this project's migrations were applied by hand in the dashboard, so the
# remote migration-history table (supabase_migrations.schema_migrations) is
# empty. `supabase db push` would therefore try to REPLAY every migration
# against the live database. This script marks the migrations already present
# in supabase/migrations/ as *applied* on the remote WITHOUT running their SQL
# (`supabase migration repair --status applied`), so that from now on `db push`
# only applies genuinely new migrations.
#
# It is safe to re-run (repair is idempotent) and it NEVER runs `db push`.
#
# ── Two connection modes ─────────────────────────────────────────────────────
#
# A) Direct (default): `supabase link` + direct DB connection. Works only where
#    Supabase's direct endpoint (db.<ref>.supabase.co) is reachable — it is
#    IPv6-only, so this fails on IPv4-only home networks and GitHub runners.
#
#      export SUPABASE_DB_PASSWORD=...      # Dashboard → Settings → Database
#      export SUPABASE_ACCESS_TOKEN=...     # or run `supabase login` first
#      scripts/baseline_supabase.sh <project-ref>
#
# B) Pooler / IPv4 (recommended when the direct connection "Failed to connect"):
#    set SUPABASE_DB_URL to the *Session pooler* connection string
#    (Dashboard → Connect → Session pooler, port 5432), with the password
#    percent-encoded. The script then talks to that URL directly and skips
#    `link`. No SUPABASE_DB_PASSWORD / project-ref needed.
#
#      export SUPABASE_DB_URL='postgresql://postgres.<ref>:<enc-pw>@aws-0-<region>.pooler.supabase.com:5432/postgres'
#      scripts/baseline_supabase.sh
#
#    (To percent-encode a password with special chars, in PowerShell:
#       [uri]::EscapeDataString("your-password") )
#
# See docs/db_migrations_ci.md for the full context.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MIGRATIONS_DIR="$REPO_ROOT/supabase/migrations"

DB_URL="${SUPABASE_DB_URL:-}"   # non-empty → pooler/db-url mode (skips link)

# --- parse args (project ref + optional -y) ---
ASSUME_YES=0
PROJECT_REF="${SUPABASE_PROJECT_ID:-}"
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    -*) echo "❌ Opzione sconosciuta: $arg" >&2; exit 2 ;;
    *) [[ -z "$PROJECT_REF" ]] && PROJECT_REF="$arg" ;;
  esac
done

# --- prerequisites ---
if ! command -v supabase >/dev/null 2>&1; then
  echo "❌ Supabase CLI non trovato. Installa: https://supabase.com/docs/guides/cli" >&2
  exit 1
fi
if [[ ! -d "$MIGRATIONS_DIR" ]]; then
  echo "❌ Cartella migration non trovata: $MIGRATIONS_DIR" >&2
  exit 1
fi

if [[ -n "$DB_URL" ]]; then
  MODE="pooler"
else
  MODE="direct"
  if [[ -z "$PROJECT_REF" ]]; then
    echo "❌ Project ref mancante (modalità diretta)." >&2
    echo "   Uso: SUPABASE_PROJECT_ID=<ref> $0   oppure   $0 <ref>" >&2
    echo "   Oppure passa alla modalità pooler impostando SUPABASE_DB_URL." >&2
    exit 1
  fi
  if [[ -z "${SUPABASE_DB_PASSWORD:-}" ]]; then
    echo "❌ SUPABASE_DB_PASSWORD non impostata (serve in modalità diretta)." >&2
    echo "   export SUPABASE_DB_PASSWORD=...   (Dashboard → Settings → Database)" >&2
    exit 1
  fi
fi

# --- collect unique migration versions (leading number before the first '_') ---
versions=()
for f in "$MIGRATIONS_DIR"/*.sql; do
  base="$(basename "$f")"
  versions+=("${base%%_*}")
done
mapfile -t VERSIONS < <(printf '%s\n' "${versions[@]}" | sort -u)

if [[ ${#VERSIONS[@]} -eq 0 ]]; then
  echo "❌ Nessuna migration trovata in $MIGRATIONS_DIR" >&2
  exit 1
fi

# --- build the per-command connection flags for the chosen mode ---
CONN_FLAGS=()
if [[ "$MODE" == "pooler" ]]; then
  CONN_FLAGS=(--db-url "$DB_URL")
  echo "Modalità:         pooler (--db-url, salto 'link')"
else
  echo "Modalità:         diretta (link + connessione diretta)"
  echo "Progetto hosted:  $PROJECT_REF"
fi
echo "Migration dir:    $MIGRATIONS_DIR"
echo
echo "Queste versioni verranno marcate come GIÀ APPLICATE sul remoto"
echo "(nessuna SQL viene eseguita):"
printf '  - %s\n' "${VERSIONS[@]}"
echo

# --- confirmation ---
if [[ "$ASSUME_YES" -ne 1 ]]; then
  read -r -p "Procedo con il baseline sul progetto hosted? [y/N] " reply
  case "$reply" in
    [Yy]*) ;;
    *) echo "Annullato."; exit 0 ;;
  esac
fi

if [[ "$MODE" == "direct" ]]; then
  echo
  echo "→ supabase link --project-ref $PROJECT_REF"
  supabase link --project-ref "$PROJECT_REF"
fi

echo
echo "→ Stato PRIMA del baseline:"
# NB: se il CLI qui si lamenta di versioni duplicate (00001/00006), fermati e
# risolvi come da docs/db_migrations_ci.md ("Duplicate migration versions").
supabase migration list "${CONN_FLAGS[@]}"

echo
echo "→ Marco le migration come applicate (repair, nessuna esecuzione SQL):"
for v in "${VERSIONS[@]}"; do
  echo "   repair $v"
  supabase migration repair --status applied "$v" "${CONN_FLAGS[@]}"
done

echo
echo "→ Stato DOPO il baseline (ogni riga dovrebbe risultare applied local + remote):"
supabase migration list "${CONN_FLAGS[@]}"

echo
echo "✅ Baseline completato. Da ora 'supabase db push' (e il workflow"
echo "   db-migrate.yml) applicheranno SOLO le nuove migration."
