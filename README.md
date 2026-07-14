# Forkast

Weekly dinner planning and shopping-list app for a household. Built **local-first**, so it stays fully usable offline (e.g. in the supermarket) and syncs across devices in the background.

**Live:** https://forkast.your-subdomain.workers.dev

[![db-tests](https://github.com/flzaccaria/Forkast/actions/workflows/db-tests.yml/badge.svg)](https://github.com/flzaccaria/Forkast/actions/workflows/db-tests.yml)
[![deploy](https://github.com/flzaccaria/Forkast/actions/workflows/deploy.yml/badge.svg)](https://github.com/flzaccaria/Forkast/actions/workflows/deploy.yml)

---

## Overview

Forkast connects three moments into one flow: cataloguing reusable **dishes** (with ingredient quantities defined per 4 people), planning **dinners** across the week, and auto-generating an aggregated **shopping list** with quantities rescaled to each evening's guest count. Reads and writes hit a local database instantly; sync happens in the background when a connection is available.

**Scope:** private, family use. Dinners only. Two devices, paired with a 6-digit code or QR. Accounts, invites and formal sharing are intentionally deferred — but the data model and backend are built so they can be added later without restructuring.

## Architecture

Local-first: each device holds the source-of-truth data in an on-device **SQLite** database; a sync engine replicates to a durable cloud hub in the background. `household_id` is the scoping and authorization boundary throughout, and the same key becomes the future multi-user boundary.

| Layer | Choice |
| --- | --- |
| Client | Flutter + drift (SQLite) — iOS, Android, Web |
| Sync | PowerSync (Postgres ↔ SQLite, offline upload queue) |
| Backend | Supabase — Postgres + Auth + Row-Level Security (EU region) |
| Hosting (web) | Cloudflare Workers (static assets, COOP/COEP headers) |
| Identity | Supabase anonymous sign-in per device; 6-digit + QR pairing |

The authoritative record of design decisions, invariants and implementation notes is [`CLAUDE.md`](CLAUDE.md).

## Key features

- Dish catalog with course + attribute tags and filtering
- Weekly dinner planner with a per-evening guest-count override
- Two-layer shopping list: an auto-generated layer (rescaled, aggregated, grouped by store aisle) plus a persistent manual layer (additions, reversible overrides, purchase checks)
- Ingredient catalog with a locked unit per item and protected deletion, so list aggregation stays coherent
- Localization: Italian / English / Danish
- Extras: "Sorprendimi" (surprise pick), recurring "always on the list" items, plan history

## Getting started

### Prerequisites

- Flutter SDK ≥ 3.24 (Dart ≥ 3.5)
- A Supabase project (Postgres, EU) and a PowerSync instance
- For the RLS test suite: Docker + the Supabase CLI

### Configure

The app is compiled with its backend endpoints as **build-time** defines (Supabase URL + anon key, PowerSync URL, and the app URL used in QR pairing links). These are baked in at compile time — hosting-level environment variables have no effect. See [`docs/setup.md`](docs/setup.md) for the exact variables and how they're passed (`--dart-define` / `--dart-define-from-file`).

### Run

```bash
flutter pub get
flutter gen-l10n            # generate localization code from lib/l10n/*.arb
flutter run                # mobile device / emulator
flutter run -d chrome      # web
```

For the web target, download the PowerSync SQLite WASM + worker assets once:

```bash
dart run powersync:setup_web
```

### Build (web)

```bash
flutter build web          # -> build/web (static site, deployed to Cloudflare Workers)
```

## Testing

```bash
flutter analyze
flutter test               # unit tests: rescaling/rounding, list aggregation, repository logic, ...
```

Row-Level Security is the real access-control boundary (the Supabase anon key is public, bundled in the client), so it has a dedicated **pgTAP** suite run against a local Postgres:

```bash
supabase start
supabase db reset          # applies supabase/migrations/** then supabase/seed.sql
supabase test db           # runs supabase/tests/*.sql
```

CI runs both paths: `.github/workflows/deploy.yml` (Flutter + Cloudflare) and `.github/workflows/db-tests.yml` (pgTAP, fully local — no secrets). A manual end-to-end checklist for the deployed web app lives in [`docs/Forkast_Browser_Test_Suite.md`](docs/Forkast_Browser_Test_Suite.md).

## Documentation

- [`CLAUDE.md`](CLAUDE.md) — architecture, invariants, implementation notes (authoritative)
- [`docs/setup.md`](docs/setup.md) — backend setup and build configuration
- [`docs/bootstrap_household.md`](docs/bootstrap_household.md) — household bootstrap & device pairing rationale
- [`docs/auth_jwt_migration.md`](docs/auth_jwt_migration.md) — HS256 → ES256/JWKS migration guide
- [`docs/db_migrations_ci.md`](docs/db_migrations_ci.md) — migration ordering & CI notes
- [`docs/Forkast_Browser_Test_Suite.md`](docs/Forkast_Browser_Test_Suite.md) — manual E2E checklist

## Known open items

Security hardening to apply before any use beyond the trusted family circle (Supabase/PowerSync dashboard config, not code):

- **P1.2** — migrate the Supabase JWT from the shared HS256 secret to asymmetric ES256/JWKS (guide written, not yet applied).
- **P1.3** — enable CAPTCHA/attestation on anonymous sign-in. This is the prerequisite that makes the pairing brute-force throttle effective, since anonymous sign-in otherwise mints device identities for free.

## Status

Private, non-commercial project for personal/family use. Not published to the App Store or Google Play — distribution is via the web PWA ("Add to Home Screen"). Not intended for public contributions.
