# Forkast

Weekly dinner planning and a shopping list that writes itself. Plan the week's dinners, and the app builds one shopping list with quantities scaled to how many people sit at the table each evening. It is **local-first**, so it keeps working offline at the supermarket and syncs between phones in the background.

[![db-tests](https://github.com/flzaccaria/Forkast/actions/workflows/db-tests.yml/badge.svg)](https://github.com/flzaccaria/Forkast/actions/workflows/db-tests.yml)
[![deploy](https://github.com/flzaccaria/Forkast/actions/workflows/deploy.yml/badge.svg)](https://github.com/flzaccaria/Forkast/actions/workflows/deploy.yml)

> **Status: finished personal project, provided as-is, with no support.** Forkast was built for one family's kitchen and is published so others can read it, learn from it, or run their own copy. There is no hosted service to sign up to: if you want to use it, [deploy your own instance](docs/DEPLOY.md) on free plans.

## Run your own

About 20 minutes, most of it waiting for GitHub Actions. You need:
- free accounts on [Supabase](https://supabase.com), [PowerSync](https://www.powersync.com), [Cloudflare](https://workers.cloudflare.com) and GitHub;
- Node.js 20+, git and the [GitHub CLI](https://cli.github.com) on your computer (one command to install them: [deploy guide](docs/DEPLOY.md#0-fast-path-scriptssetupmjs)). No Flutter: GitHub Actions builds the app.

In the dashboards you create one PowerSync project and two tokens (PowerSync, Cloudflare). Then:

```bash
git clone https://github.com/flzaccaria/Forkast.git forkast
cd forkast
node scripts/setup.mjs
```

The script signs you in to Supabase through the browser and does the rest: database, sync, hosting, your own private repository and the first deploy. Step by step: [deploy guide](docs/DEPLOY.md), §0.

## Why it exists

Every week the same conversation: what are we cooking next week, and what do we need to buy? Things got bought twice, ingredients got forgotten, and the same arithmetic was redone by hand. Forkast connects the three steps: a catalog of dishes, a plan of dinners, and the shopping list that follows from them.

It is also an experiment in building a real, synced, multi-device app by coordinating AI "specialists" rather than writing the code by hand. That story is in [How it was built](docs/HOW_IT_WAS_BUILT.md).

## Features

- **Dishes.** Quantities are defined for 4 people and rescaled per dinner. Each dish has a course, difficulty, time, an optional link to the recipe and its source, and a favorite star. The catalog has filters, search, and "how long since we last made it".
- **Weekly plan.** Dinners with a guest count per evening and a configurable first day of the week. "Copy previous week", "Sorprendimi" (*Surprise me*: fills empty evenings, preferring dishes not made in a while), and a history of past weeks.
- **One shopping list** for all future dinners:
  - quantities rescaled and summed per ingredient, rounded by one shared rule, grouped by store department in the order of the walk through the shop;
  - items added from the catalog, editable quantities, recurring "always on the list" items;
  - tap to check off, with undo, and checked items hidden by default;
  - an audit log of additions and removals, and the screen kept awake while you shop.
- **"What can I make?"** Pick what you have, and see the dishes that use it, ranked by how much of each dish you already have.
- **Ingredient catalog** with closed units, unit lock once an ingredient is used, protected deletion, and duplicate merging, so the list's sums stay right.
- **Offline-first sync** between devices, paired with a 6-digit code or a QR code. No accounts: each device signs in anonymously and joins a household.
- **Optional recipe library.** The app can import a batch of recipes; the tools to build your own batch are included (see below).
- Italian, English and Danish UI. Metric units only.

## Deliberately not included

Leaving these out was a decision, written down with its reasons in the [requirements](docs/Functional_Requirements.md), not an oversight:
- breakfast and lunch: dinners only;
- **pantry management**: "what I have at home" is never stored. The "What can I make?" selection is forgotten on purpose;
- nutrition advice;
- **store prices** and "which supermarket is cheapest";
- accounts, invitations and formal sharing (the data model leaves room for them);
- runtime integration with recipe sites: the import is one-off data, and the app never fetches from those sites;
- native App Store / Play Store apps: Forkast ships as an installable PWA.

## Screenshots

Captured from a test instance, with the seeded family dishes and a week filled by "Surprise me".

<p>
  <img src="docs/screenshots/plan.jpg" width="250" alt="The week's plan, with tonight's dinner on top">
  <img src="docs/screenshots/list.jpg" width="250" alt="The shopping list, grouped by store department">
  <img src="docs/screenshots/dishes.jpg" width="250" alt="The dish catalog, with filters and What can I make?">
</p>

## Architecture

```mermaid
flowchart LR
  subgraph device["Phone or browser (PWA)"]
    ui["Flutter UI"] --> local[("SQLite (drift)")]
  end
  local -- "sync stream" --- ps["PowerSync Cloud"]
  ps -- "logical replication" --- pg[("Supabase Postgres<br/>+ row-level security")]
  local -- "upload queue (PostgREST)" --> pg
  worker["Cloudflare Worker<br/>(COOP/COEP headers)"] -- "serves the app" --> device
  gh["GitHub Actions"] --> worker
  gh --> pg
  gh --> ps
```

- **Local-first.** The SQLite database on each device is the source of truth for the UI; every read and write is local and instant. The backend is a sync hub and a durable archive. ([ADR-001](docs/ADR_Architecture.md))
- **Sync the inputs, derive the outputs.** The shopping list is computed from the plan, the dishes and the catalog, never synced as data.
- **Simple conflicts.** Last write wins per field, client-generated UUIDs, no CRDTs.
- **The household is the aggregate root.** Every row carries a `household_id`, which is the sync bucket key and the authorization boundary.
- **Security model.** The publishable key is in the bundle, and anyone can sign in anonymously, so **row-level security is the access control**. It has its own pgTAP test suite.
- **Hosting.** A Cloudflare Worker serves the PWA and adds the cross-origin isolation headers PowerSync's WASM SQLite needs.
- **CI** (GitHub Actions) applies database migrations, deploys the sync rules and the Worker in one ordered pipeline, runs the RLS tests, keeps the free PowerSync instance alive and runs a browser smoke suite after each deploy.

| Layer | Choice |
| --- | --- |
| Client | Flutter + drift (SQLite), web (PWA); Android scaffold only |
| Sync | PowerSync (Postgres ↔ SQLite, offline upload queue) |
| Backend | Supabase: Postgres, anonymous auth, row-level security (EU region) |
| Hosting | Cloudflare Workers |
| Identity | anonymous sign-in per device; pairing by 6-digit code or QR |

## Documentation

- [**Deploy guide**](docs/DEPLOY.md): your own instance from zero, on free plans (`node scripts/setup.mjs` does most of it).
- [Functional requirements](docs/Functional_Requirements.md), [flow and screen map](docs/Flows_and_Screens.md), [architecture decision records](docs/ADR_Architecture.md).
- [`CLAUDE.md`](CLAUDE.md): the working context file used while building. It holds every invariant, pitfall and implementation note, with the regression test that guards each one.
- [How it was built](docs/HOW_IT_WAS_BUILT.md): the method, with what worked and what didn't.
- [Browser test suite](docs/Forkast_Browser_Test_Suite.md) and its [automated smoke set](test/browser/README.md).
- Operational notes: [household bootstrap and pairing](docs/bootstrap_household.md), [migrations in CI](docs/db_migrations_ci.md), [PowerSync keep-alive](docs/powersync_keepalive.md), [JWT signing-key migration](docs/auth_jwt_migration.md), [re-seeding](docs/reseeding.md).
- [Security](SECURITY.md): the security model and how to report a vulnerability privately.
- [Archive](docs/archive/README.md): dev prompts, reports and superseded documents from the build phases.

## Development

```bash
flutter pub get
flutter analyze
flutter test                      # unit and widget tests
cp env.example.json env.json      # fill in your instance (see the deploy guide)
dart run powersync:setup_web      # before every web build
flutter build web --release --dart-define-from-file=env.json
```

The row-level security suite runs against a local Postgres (Docker + Supabase CLI) and never touches a hosted project:

```bash
supabase start && supabase db reset && supabase test db
```

## Recipes: tools included, content not

The recipe batch the app can import is **not** part of this repository. It was generated from third-party sites for private use, and it is not covered by this project's license. The repository contains the tools to build your own batch for private use only: a polite crawler and the generator with its mappings (see [the deploy guide](docs/DEPLOY.md#9-generating-your-own-recipe-batch-optional-private-use-only)). Respect each site's terms and `robots.txt`.

The site names mentioned in the code and docs (GialloZafferano, Valdemarsro, Arla) belong to their respective owners. This project is not affiliated with them.

## License

The code is released under the [MIT License](LICENSE). Third-party recipe content is not included and is not covered by it.
