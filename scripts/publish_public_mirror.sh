#!/usr/bin/env bash
#
# publish_public_mirror.sh: push a CLEANED copy of this repository's history
# to a separate public repository.
#
# Layout (14/12/2026): this private repository is flzaccaria/Forkast-private
# (production deploy, secrets, PRs); the public one is flzaccaria/Forkast.
#
# Why a separate repository and not "make this one public": this repository's
# history still holds things that must not be published (see CLAUDE.md,
# "Public mirror"): the generated recipe batch built from third-party sites
# (assets/import_ricette*.csv, removed from the tree on 17/10/2026 but not
# from history), Supabase CLI link state (supabase/.temp/: project ref, org id,
# pooler host), two stray source zips, and the owner's live app URL. Its
# Actions logs and pull requests would become public too, and GitHub keeps
# every pull request's commits even after a history rewrite.
#
# The rewrite is DETERMINISTIC: the same input history gives the same output
# commit ids, so every later run is a plain fast-forward push on the public
# repository (verified: two independent runs on 14/12/2026 gave the same HEAD).
# Never commit to the public repository directly: the next run would then need
# a force push, and its commits would be lost.
#
# Usage:
#   pip install git-filter-repo          # once
#   scripts/publish_public_mirror.sh <public-remote-url> [--push [--force]]
#
# Without --push it only builds and checks the cleaned copy, and prints where
# it is. Private strings to replace are read from .public-mirror.local
# (git-ignored, one "literal==>replacement" per line, git filter-repo's
# --replace-text format), so they are never written into this repository.
# Example line:   myname.workers.dev==>your-subdomain.workers.dev

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REMOTE="${1:-}"
PUSH=0
[[ "${2:-}" == "--push" ]] && PUSH=1
# --force: only after a change to the paths dropped below, which rewrites
# history and makes the next push a non-fast-forward (16/12/2026: the
# "How it was built" document). Never needed otherwise.
FORCE=0
[[ "${3:-}" == "--force" ]] && FORCE=1
[[ -n "$REMOTE" ]] || { echo "usage: $0 <public-remote-url> [--push]" >&2; exit 2; }

command -v git-filter-repo >/dev/null || { echo "git-filter-repo not found: pip install git-filter-repo" >&2; exit 1; }
command -v gitleaks >/dev/null || { echo "gitleaks not found: needed to check the result" >&2; exit 1; }

REPL="$REPO_ROOT/.public-mirror.local"
[[ -f "$REPL" ]] || { echo "missing $REPL (see the header of this script)" >&2; exit 1; }

WORK="$(mktemp -d)"
echo "Working copy: $WORK"
git clone --quiet --no-local --branch main --single-branch "$REPO_ROOT" "$WORK"
cd "$WORK"

git filter-repo --force \
  --invert-paths \
  --path assets/import_ricette.csv \
  --path assets/import_ricette_ingredienti.csv \
  --path-glob 'supabase/.temp/*' \
  --path forkast_essentials_2.zip \
  --path lib/data.zip \
  --path docs/HOW_IT_WAS_BUILT.md \
  --replace-text "$REPL"

# --- checks: refuse to push if anything private survived ---
fail() { echo "❌ $*" >&2; exit 1; }
git log --all --format= --name-only | grep -qxE 'assets/import_ricette(_ingredienti)?\.csv' \
  && fail "recipe batch still in history"
git log --all --format= --name-only | grep -q '^supabase/\.temp/' \
  && fail "supabase/.temp still in history"
git log --all --format= --name-only | grep -qx 'docs/HOW_IT_WAS_BUILT.md' \
  && fail "docs/HOW_IT_WAS_BUILT.md still in history"
while IFS= read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  needle="${line%%==>*}"
  needle="${needle#literal:}"
  git log --all -p -F -S"$needle" --format=%h | grep -q . \
    && fail "a private string from .public-mirror.local is still in history"
done < "$REPL"
gitleaks git --config "$REPO_ROOT/.gitleaks.toml" --redact --no-banner . \
  || fail "gitleaks found something"

echo "✅ Clean. HEAD $(git rev-parse --short HEAD), $(git rev-list --count HEAD) commits."
if (( PUSH )); then
  if (( FORCE )); then git push --force "$REMOTE" main:main; else git push "$REMOTE" main:main; fi
  echo "Pushed to $REMOTE"
else
  echo "Dry run: nothing pushed. Re-run with --push to publish."
fi
