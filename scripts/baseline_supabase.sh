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
# Usage:
#   export SUPABASE_DB_PASSWORD=...          # Dashboard → Settings → Database
#   export SUPABASE_ACCESS_TOKEN=...         # or run `supabase login` first
#   scripts/baseline_supabase.sh <project-ref>       # or set SUPABASE_PROJECT_ID
#   scripts/baseline_supabase.sh <project-ref> -y    # skip the confirmation
#
# See docs/db_migrations_ci.md for the full context.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MIGRATIONS_DIR="$REPO_ROOT/supabase/migrations"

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
if [[ -z "$PROJECT_REF" ]]; then
  echo "❌ Project ref mancante." >&2
  echo "   Uso: SUPABASE_PROJECT_ID=<ref> $0   oppure   $0 <ref>" >&2
  echo "   (<ref> = Dashboard → Settings → General → Reference ID)" >&2
  exit 1
fi
if [[ -z "${SUPABASE_DB_PASSWORD:-}" ]]; then
  echo "❌ SUPABASE_DB_PASSWORD non impostata (serve per link/repair)." >&2
  echo "   export SUPABASE_DB_PASSWORD=...   (Dashboard → Settings → Database)" >&2
  exit 1
fi
if [[ ! -d "$MIGRATIONS_DIR" ]]; then
  echo "❌ Cartella migration non trovata: $MIGRATIONS_DIR" >&2
  exit 1
fi

# --- collect unique migration versions (leading number before the first '_') ---
versions=()
for f in "$MIGRATIONS_DIR"/*.sql; do
  base="$(basename "$f")"
  versions+=("${base%%_*}")
done
# unique + sorted
mapfile -t VERSIONS < <(printf '%s\n' "${versions[@]}" | sort -u)

if [[ ${#VERSIONS[@]} -eq 0 ]]; then
  echo "❌ Nessuna migration trovata in $MIGRATIONS_DIR" >&2
  exit 1
fi

echo "Progetto hosted:  $PROJECT_REF"
echo "Migration dir:    $MIGRATIONS_DIR"
echo
echo "Queste versioni verranno marcate come GIÀ APPLICATE sul remoto"
echo "(nessuna SQL viene eseguita):"
printf '  - %s\n' "${VERSIONS[@]}"
echo

# --- confirmation ---
if [[ "$ASSUME_YES" -ne 1 ]]; then
  read -r -p "Procedo con link + repair sul progetto hosted? [y/N] " reply
  case "$reply" in
    [Yy]*) ;;
    *) echo "Annullato."; exit 0 ;;
  esac
fi

echo
echo "→ supabase link --project-ref $PROJECT_REF"
supabase link --project-ref "$PROJECT_REF"

echo
echo "→ Stato PRIMA del baseline:"
# NB: se il CLI qui si lamenta di versioni duplicate (00001/00006), fermati e
# risolvi come da docs/db_migrations_ci.md ("Duplicate migration versions").
supabase migration list

echo
echo "→ Marco le migration come applicate (repair, nessuna esecuzione SQL):"
for v in "${VERSIONS[@]}"; do
  echo "   repair $v"
  supabase migration repair --status applied "$v"
done

echo
echo "→ Stato DOPO il baseline (ogni riga dovrebbe risultare applied local + remote):"
supabase migration list

echo
echo "✅ Baseline completato. Da ora 'supabase db push' (e il workflow"
echo "   db-migrate.yml) applicheranno SOLO le nuove migration."
