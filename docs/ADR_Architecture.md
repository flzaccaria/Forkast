# Architecture Decision Record (ADR) — Weekly Menu & Shopping List App

*v1.2 • 14 July 2026 • Architecture of the phase*

| | |
| --- | --- |
| **Document** | Architecture Decision Record — architecture of the initial phase |
| **Status** | Decisions accepted (validated with the product owner (PO)) |
| **Author** | Software & Data Architect |
| **Related documents** | Functional Requirements v0.8 • Flow and Screen Map v1.2 |
| **Scope** | First version for private, family use — dinners only, two devices + web |

## 1. Purpose and context

This document records the architectural decisions of the app's first phase. It accompanies the Functional Requirements v0.8 (what the app must do) and the Flow Map v1.2 (where and how one moves around): here we establish the technical foundations on which everything else rests.

The parent decision is where the data lives and how it is synced between the phones: every other choice follows from it. The guiding constraint is the real use of the app: the shopping list is consulted and edited at the supermarket, where the connection is unreliable. The app must therefore work offline and resync later.

The deploy target includes iOS, Android and web (Cloudflare Workers). Adding the web does not alter the offline constraint: the PWA uses the same local-first primitives (SQLite via WASM + PowerSync) as the native clients.

Three long-term goals guide the choices without being implemented now, because today they cost almost nothing and avoid a rewrite tomorrow: modeling the concept of family/household as the container of the data; preparing for authentication; collecting the bare minimum of personal data (privacy by design).

## 2. Summary of the decisions

| ID | Topic | Decision | Req. |
| --- | --- | --- | --- |
| **ADR-001** | Data model | Local-first: SQLite on the device as the source of truth | FR-10–13, 21 |
| **ADR-002** | Backend and sync | Supabase (Postgres, EU region) + PowerSync | FR-4, 12, 16–18 |
| **ADR-003** | Conflicts | Last-write-wins + client-side UUIDs + idempotency (no CRDT) | FR-13, 21 |
| **ADR-004** | Shopping list | Materialized snapshot + per-ingredient override/check layer | FR-10–13, 21 |
| **ADR-005** | Data container | Household as aggregate root on every entity | §2 requirements |
| **ADR-006** | Identity and pairing | Anonymous access per device + pairing code/QR | §2 requirements |
| **ADR-007** | Client stack | Cross-platform (iOS, Android, Web): Flutter + drift (SQLite), web deploy on Cloudflare Workers | — |
| **ADR-008** | Privacy and residency | Data minimization + data in the EU region from day zero | §2 requirements |
| **ADR-009** | Bootstrap & pairing | Cross-household writes only via `SECURITY DEFINER` RPCs; the client never inserts `membership` locally | ADR-006, §2 requirements |
| **ADR-010** | Authorization (RLS) | RLS as the only real boundary; `auth_household_ids()` (`SECURITY DEFINER`) to avoid the `42P17` recursion | ADR-005, ADR-006 |
| **ADR-011** | Cross-origin isolation (web) | COOP `same-origin` + COEP `credentialless` injected by the Cloudflare Worker (`run_worker_first`): deploy requirement for PowerSync's WASM | ADR-002, ADR-007 |
| **ADR-012** | Localization | UI i18n (it/en/da) + translatable seed content via `seed_key`/`name_modified`, resolved at display time | FR-5, §10 requirements |

## 3. Architectural decisions

### ADR-001 — Data model: local-first

**Status:** Accepted • **Related requirements:** FR-10, 11, 12, 13, 21

**Context.** The shopping list is used at the supermarket, where the connection is intermittent. The "cloud-first" model (the app always queries the server and keeps a cache as a fallback) turns offline operation into a makeshift add-on, with the classic symptoms: an interface blocked waiting for the server, or changes lost at resync.

**Options evaluated.**

- **Cloud-first with cache** — Simple to get started but fragile offline; offline writes become a special case to be handled by hand.
- **Local-first** — The database lives on the device; the app always reads and writes locally (instant), and a sync layer replicates to the backend when there is network.
- **Pure peer-to-peer between the two phones** — No backend, but the two phones are rarely online at the same time and there is no durable storage point: unreliable.

**Decision.** Local-first architecture. On every device a SQLite database is the source of truth for the interface. The backend acts as a sync hub and durable archive, not as a mandatory intermediary for every read.

**Consequences.**

- *Advantage:* the app is always responsive and fully usable offline; sync is a background process.
- *Advantage:* generating and consulting the list do not depend on the network.
- *Cost:* strong, immediate consistency between the two devices is given up: it is the structural trade-off of offline-first (see ADR-003 and §6).

### ADR-002 — Backend and sync engine

**Status:** Accepted • **Related requirements:** FR-4, 5, 12, 16, 17, 18

**Context.** A durable archive and a robust sync mechanism are needed. Two technology families: a document store (NoSQL, e.g. Firebase/Firestore) or a relational one (Postgres). The catalog requirements — shared ingredient as a single item, aggregation per item, unit locked after use, protected deletion — are all referential integrity, the native ground of relational databases.

**Options evaluated.**

- **Firebase / Firestore** — Built-in offline support and a very fast start, but a document model: catalog integrity has to be rewritten by hand and becomes a growing burden.
- **Supabase (Postgres) + PowerSync** — Relational Postgres (suited to the model) with authentication and access rules, plus a mature sync layer that replicates to a local SQLite on every client.
- **ElectricSQL / Triplit and similar** — Promising but risky today: very polarized production feedback for the former; the latter moved to community maintenance after an acquisition. Discarded for continuity.

**Decision.** Supabase (Postgres) as the backend, in the EU region, with PowerSync as the sync layer. PowerSync replicates Postgres to a local SQLite database on every device, with a sync config (Sync Rules until 05/12/2026, Sync Streams since) that determines which data reaches whom; local writes end up in an upload queue sent as soon as there is a connection. PowerSync is today the mature choice when sync correctness is a requirement and not a nice-to-have; it has first-class SDKs for Flutter, and it can also be self-hosted in the future to reduce vendor dependency.

**Consequences.**

- *Advantage:* a relational model that respects the catalog constraints without acrobatics; authentication and access rules already available for the "auth" door (ADR-006).
- *Cost:* some lock-in on the sync model: it is the price for not writing a sync engine of our own, well worth it for this project.
- *Note:* PowerSync uses Postgres logical replication; on Supabase a WAL configuration (e.g. a lower `max_wal_size`) has to be set for small projects, otherwise idle instances bloat the disk. It is one line of configuration, to be done at setup.
- *Note (inactivity on the PowerSync side, 07/10/2026):* the WAL protects the Postgres side of an idle project; the PowerSync side has a different risk. On the Free plan an instance with no deploy and no client connections for more than 7 days is deprovisioned, and restoring it (redeploy) reprocesses everything and re-syncs every device. A GitHub Actions job scheduled once a week connects as a real client with an identity that has no household and keeps the connection open for 7 minutes (05/12/2026: PowerSync counts open connections only every 5 minutes, so the earlier sub-second connection was never seen and the instance was deprovisioned anyway): see `CLAUDE.md` ("PowerSync keep-alive") and `docs/powersync_keepalive.md`.

### ADR-003 — Conflict resolution strategy

**Status:** Accepted • **Related requirements:** FR-13, 21

**Context.** With offline-first, two phones can edit the same thing while disconnected. A reconciliation rule is needed, decided now at least as a principle. It must however be calibrated on real use: only two people in a family, with a tiny conflict surface.

**Options evaluated.**

- **CRDT (e.g. Automerge/Yjs)** — Robust automatic merging even with many concurrent editors, but unjustified complexity for two users: over-engineering.
- **Last-write-wins (LWW) per field** — The last write wins at the level of the single field. Simple and more than sufficient when real concurrent edits are extremely rare.
- **Custom server-authoritative merge** — Possible with PowerSync, but not needed in this phase.

**Decision.** A three-move principle, with no CRDT engine at all:

1. Last-write-wins per field on most entities.
2. Identifiers (UUIDs) generated by the client on every insert, so that two concurrent additions (dishes, manual list items) never collide — they are conflict-free by construction.
3. Purchase checks are idempotent booleans per (list, ingredient) pair: "checked" is rarely undone concurrently, and LWW is enough.

**Consequences.**

- *Advantage:* a simple, predictable model, adequate to the real scale; no merge library to maintain.
- *Note:* the data model must nevertheless be kept "friendly": stable IDs and no structures that require positional merging. If manual reordering of shared lists were ever needed, fractional indexing will be used.

### ADR-004 — Shopping list: two-layer materialized snapshot

**Status:** Accepted • **Related requirements:** FR-10, 11, 12, 13, 21

**Context.** The generated list is a function of the plan (rescaling the dishes from base 4 to the number of guests, aggregation per catalog item). The temptation is to treat it as yet another table to sync, with all its conflicts. But FR-21 establishes that regeneration, by default, is NOT automatic: when the plan changes, the app signals it and the user decides when to update. This changes the nature of the generated layer: it is not a derivation recomputed at every opening, but a snapshot produced by an explicit user action on one device.

**Options evaluated.**

- **Derive at every render (don't sync the generated layer)** — Minimizes the synced state, but conflicts with FR-21 (manual regeneration) and requires identical rounding on both devices at every computation.
- **Synced materialized snapshot + separate override/check layer** — The generated layer is persistent state produced on demand; overrides and checks live in a separate layer, tied to the catalog item.

**Decision.** Two-layer list. Generated layer: a materialized snapshot that carries a fingerprint (hash/version) of the plan it was born from; when the current plan diverges from the fingerprint, the app shows the "Aggiorna" ("Update") warning — it is the clean, free implementation of FR-21's signal. Manual and override layer: items added by hand (with their own ID) and edits/checks tied to the `ingredient_id`; they survive regeneration (the snapshot is thrown away and recreated, overrides and checks remain). Since the snapshot is always generated by only one device at a time, the problem of divergent rounding between phones does not arise (see also §5).

**Consequences.**

- *Advantage:* maps 1:1 onto the requirements: it delivers the "two-layer list", the reversible override and the regeneration warning without acrobatics.
- *Advantage:* reduces the state that is actually synced and eliminates an entire class of conflicts.

### ADR-005 — Household as aggregate root

**Status:** Accepted • **Related requirements:** Scope §2 of the requirements

**Context.** Today there is only one family and no login. If the data were tied to the single device, introducing multi-user tomorrow would be a rewrite. The cost of preventing it now is almost zero.

**Options evaluated.**

- **Data tied to the device** — More immediate, but closes the door on future multi-user.
- **Data tied to a household** — Every entity carries a `household_id`; tomorrow adding accounts and invites is enough.

**Decision.** Model the concept of household (family) as a container: every entity — dish, ingredient, tag, plan, list — carries a `household_id`, even with a single household in this phase. In PowerSync the `household_id` becomes the key of the sync "bucket", i.e. exactly the boundary that tomorrow will be the authorization boundary.

**Consequences.**

- *Advantage:* a single concept serves two purposes: sync scoping today, security boundary tomorrow.
- *Cost:* negligible: one more column on the tables and a query discipline to respect from the start.

### ADR-006 — Identity and device pairing

**Status:** Accepted • **Related requirements:** Scope §2 of the requirements

**Context.** The requirements defer accounts, invites and sharing, but ask for simultaneous use from multiple devices. The two are in tension: syncing two phones is already a minimal form of sharing and requires the second phone to know how to join the first one's household. This piece cannot be deferred — it is the only bit of "auth-lite" to build now.

**Options evaluated.**

- **Everything open, no identity** — Assumes anyone accesses everything: closes the door on auth and goes against privacy by design.
- **Full accounts right away** — Out of scope for this phase and not requested.
- **Anonymous access per device + pairing via code/QR** — Every device receives an anonymous identity, tied to a household through a membership row; the second phone joins by scanning a code generated by the first.

**Decision.** Anonymous access per device (anonymous sign-in), devices tied to a household through a membership row, and the second phone joining through a pairing code/QR generated by the first. No account, no email in this phase. Tomorrow the anonymous identity is "promoted" to a real account with an email without restructuring anything: it is literally the authentication door opening by itself.

**Consequences.**

- *Advantage:* the backend never assumes "anyone sees everything"; the access rules already filter by household.
- *Implemented:* the pairing flow is operational. The inviting device shows a 6-digit code and a QR that encodes the PWA URL with `?code=<code>` (format: `https://<APP_URL>?code=123456`). The joining device can: (a) frame the QR with the system camera → the PWA opens with the code pre-filled; or (b) type the code by hand. Manual entry is the primary mode; no in-app scanner.

### ADR-007 — Client stack: cross-platform Flutter (iOS, Android, Web)

**Status:** Accepted (updated v1.1) • **Related requirements:** —

**Context.** The app must run on iPhone and Android, developed by a very small team. The web was added as a third deploy target after the initial evaluation: the maturity of Flutter's web support and of the WASM version of SQLite makes the incremental cost negligible, and the benefit (access from any browser without installation) is immediate. Among the architectural choices it remains the one with the lowest impact: the sync engine matters far more than the framework.

**Options evaluated.**

- **Native iOS + Android** — Two codebases for two people: unsustainable and unjustified.
- **Flutter + drift (SQLite)** — A single codebase, a very well-proven PowerSync integration (born on Flutter), interface consistency across all three platforms; web support compiles SQLite to WASM, with no dependency on `dart:ffi`.
- **React Native + WatermelonDB** — Valid; the argument of TypeScript reuse for the web is made irrelevant by the fact that Flutter also covers the web with a single codebase.

**Decision.** Flutter with drift (local SQLite) as the client stack for iOS, Android and web.

*Conditional import strategy.* On the web `dart:ffi` is not available; opening the database is isolated in three files with a conditional-import barrel (`lib/data/open_database.dart`):

- `open_database_native.dart` — uses `path_provider` + FFI, selected when `dart.library.io` is available (iOS/Android).
- `open_database_web.dart` — uses the `PowerSyncDatabase` with a simple path (WASM), selected when `dart.library.js_interop` is available.
- `open_database_stub.dart` — fallback that throws `UnsupportedError` on unforeseen platforms.

*Web deploy.* The `flutter build web` artifact is served by **Cloudflare Workers** (configuration in `wrangler.toml`), with SPA routing (`not_found_handling = "single-page-application"`).

**Consequences.**

- *Advantage:* a single codebase, a consistent interface on three platforms, a well-supported sync path.
- *Advantage:* the web allows quick access from any browser without installation, useful for consulting the plan or the list from an unusual device.
- *Cost:* the conditional import adds a minimal maintenance surface (three parallel files for opening the DB); the cost is negligible and already paid.

### ADR-008 — Privacy by design and data residency

**Status:** Accepted • **Related requirements:** Scope §2 of the requirements

**Context.** Collecting only what is needed makes tomorrow's GDPR a formality instead of a major project. The app's data (dishes, ingredients, plans, lists) is not sensitive personal data; the only personal data will be, in the future, an email.

**Options evaluated.**

- **Broad collection + analytics with personal data** — Convenient for the product, but creates a privacy debt to pay off later.
- **Minimization + EU residency from day zero** — The minimum is collected; the backend project is created in a European region from the start.

**Decision.** Data minimization: no analytics with personal data; in this phase the only identifier is an anonymous device identity. Create the Supabase project in the EU region from day zero.

**Consequences.**

- *Advantage:* data residency is a configuration choice made now; moving it later would be a major project. The future GDPR starts out already compliant.
- *Note:* JWT signing moves from a symmetric shared secret (HS256, legacy) to asymmetric keys (ES256/JWKS). It is a dashboard-only configuration migration (Supabase + PowerSync), with no code changes. Complete guide in [`docs/auth_jwt_migration.md`](auth_jwt_migration.md).

### ADR-009 — Household bootstrap and pairing: privileged writes via RPC

**Status:** Accepted (v1.2) • **Related requirements:** ADR-006, §2 requirements

**Context.** RLS (ADR-010) filters every write by the caller's household. But at first launch a device is not yet a member of any household: it can insert neither `household` nor `membership` — it is the chicken-and-egg problem. The same applies to pairing, where the second device has to join a household it is not yet part of.

**Decision.** The only cross-household writes go through Postgres `SECURITY DEFINER` functions (they run as the owner and bypass RLS): `bootstrap_household()`, `create_pairing_code()`, `redeem_pairing_code()`. The client **never inserts `membership` locally**: the rows arrive on the device via sync-down (a read, not a write). `ensureHousehold()` checks the local DB first (offline fast-path) and calls the RPC only if it finds no membership.

**Consequences.**

- *Advantage:* no permissive write policy on `membership`/`household`; the privileged surface is confined to a few verifiable RPCs.
- *Cost:* the first launch requires network (anonymous access + bootstrap are not offline). Without network the app shows an error and retries at the next restart.
- *Invariant:* never reintroduce a `device_id = auth.uid()` write path on `membership` (it was the hole closed by migrations `00016`/`00018`). Full rationale in [`docs/bootstrap_household.md`](bootstrap_household.md).
- *Bootstrap gate (migration `00034`, 05/11/2026):* the instance is single-tenant, so the owner can close self-service household creation with a server-only flag. With it closed, `bootstrap_household()` still returns the household of a device that already has one, but creates none (`bootstrap_closed`); the client shows a join screen and the device gets in with a pairing code, which is not gated. It closes a cost (every visitor seeding a household on the shared free-plan instance), not sign-in.

### ADR-010 — Authorization: RLS as the real boundary, `auth_household_ids()`

**Status:** Accepted (v1.2) • **Related requirements:** ADR-005, ADR-006

**Context.** Supabase's anon key is public (shipped in the bundle) and the identity is an anonymous user: anyone can obtain an `authenticated` JWT. Therefore `authenticated ≈ all of the internet`. RLS plus the `SECURITY DEFINER` RPCs are the **only** real access control.

The initial policies (`00001`) used inline sub-selects on `membership` (`household_id IN (SELECT … FROM membership WHERE device_id = auth.uid())`). On the `membership` table itself this caused **infinite recursion** (`42P17`), which silently broke cross-device sync — it had never worked before the fix.

**Decision.** Migration `00006` introduces `auth_household_ids()`, a `SECURITY DEFINER` `STABLE` function that reads `membership` bypassing RLS, granted only to `authenticated`; every policy of every table calls it. Every table with a `household_id` has RLS + policies with an explicit `WITH CHECK` on every write, and is granted to `authenticated` explicitly in a migration (`00032`, since Supabase no longer grants new tables by default). The server-only tables (`pairing_code`, `pairing_attempt`) are deny-all (RLS with no policy + `REVOKE`) and excluded from sync.

**Consequences.**

- *Advantage:* a single place for the membership logic; no recursion.
- *Verification:* RLS has a dedicated pgTAP suite (`supabase/tests/`), because the Dart tests run on in-memory SQLite, which has no RLS engine. Details in `CLAUDE.md` ("Test RLS (pgTAP)").
- *Open:* the anti-abuse measures on anonymous access (P1.3) remain to be applied (dashboard config). The JWT HS256→ES256/JWKS migration (P1.2) was applied on 18/10/2026.

### ADR-011 — Cross-origin isolation as a web deploy requirement

**Status:** Accepted (v1.2) • **Related requirements:** ADR-002, ADR-007

**Context.** The SQLite WASM used by PowerSync on the web requires `SharedArrayBuffer`, available only if the page is *cross-origin isolated*. COOP/COEP headers are needed on every document response; this cannot be achieved with simple static hosting.

**Decision.** A Cloudflare **Worker** (`worker/index.js`) injects `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: credentialless` (plus CORP) on every response. `credentialless` is used and **not** `require-corp`, so cross-origin resources (CanvasKit from gstatic) keep loading without CORP headers of their own. The Worker runs **before** the static asset service thanks to `run_worker_first = true` in `wrangler.toml`.

**Non-obvious notes (they cost dearly).**

- `run_worker_first = true` is the correct key with Wrangler 4.x to make the Worker run before the assets. The old `serve_directly` is **ignored** by Wrangler 4.x — don't rely on it.
- The headers do **not** go in a static `_headers` file: the Worker is required (Cloudflare **Workers**, not Pages).
- `dart run powersync:setup_web` must be run **before every** `flutter build web` (it downloads PowerSync's JS workers + WASM into `web/`); skipping it produces a failure at **runtime**, not at build time. It is in `deploy.yml` and in the README, but it is easy to forget locally.
- Freshness gate: in the console `crossOriginIsolated` must be `true` and the response headers must show COOP/COEP (see [`docs/Forkast_Browser_Test_Suite.md`](Forkast_Browser_Test_Suite.md)).

**Consequences.**

- *Advantage:* isolation and security headers (report-only CSP, HSTS, etc., P2.2) centralized in a single place, deploy-agnostic.
- *Cost:* the web requires a Worker, not static hosting; the `setup_web` step is a prerequisite that is easy to forget.

### ADR-012 — Localization: UI (L1) and seed content (L2)

**Status:** Accepted (v1.2) • **Related requirements:** FR-5, §10 requirements

**Context.** The app is trilingual (it/en/da). Two different needs: the interface strings, and the names of the pre-loaded content (seed ingredients/dishes), which must be translated without breaking the list aggregation.

**Decision.**

- **L1 (UI):** strings externalized with `flutter_localizations` + `intl` + `gen-l10n` (ARB in `lib/l10n/`). **Per-device** locale (not synced): two phones in the same household can use different languages. Numbers, days and months are locale-aware.
- **L2 (seed content):** `seed_key` (stable slug) + `name_modified` on `ingredient`/`dish`; the translations live in `assets/seed_translations.json`. The name is resolved **at display time** (`SeedNameResolver`): for an unmodified seed item the translation for the current locale is shown, for an item created/renamed by the user the stored name ("edit disconnects" → `name_modified = true`).
- **Aggregation identity:** the list aggregation and the dish→ingredient references use the `id` (UUID), **never** the name string.

**Consequences.**

- *Advantage:* names are re-resolved **reactively** on a language change (screens read the locale from the `context` and rebuild via the notifier), without touching the data; changing language cannot merge or split list rows.
- *Cost:* the translation bundle is data to be maintained separately; en/da are still incomplete (the mechanism, however, is ready).

## 4. Data model — the backbone

The load-bearing entities (not every column; the detail belongs to the design work with the Business Analyst and UX). Every entity carries a `household_id` (ADR-005).

| Entity | Description | Req. |
| --- | --- | --- |
| `household` | Container of all the data. A single one today; extensible tomorrow to accounts and invites. | §2 req. |
| `membership` | Ties a device (and tomorrow a user) to a household. Basis of pairing. | ADR-006 |
| `ingredient` | Item of the shared catalog. Owns the unit of measure and the "quanto basta" ("to taste") flag. | FR-4, 5, 6 |
| `tag` | Dish label. Course group (single) or attribute group (multiple), with color and order. | FR-14 |
| `dish` + `dish_tag` | Reusable dish; link to the tags (one course, several attributes). | FR-1, 14 |
| `dish_ingredient` | Ingredient row of a dish, with the quantity in base 4 (ignored for "quanto basta" items). | FR-2, 3 |
| `week_plan` → `plan_day` → `plan_day_dish` | Week → day (with the evening's number of guests) → assigned dishes. | FR-7, 8, 9, 20 |
| `shopping_list` | Context of the snapshot: week, time of generation, fingerprint of the originating plan. | FR-10, 21 |
| `list_generated_row` | Derived row of the snapshot (ingredient, rescaled quantity, unit). | FR-11, 12 |
| `list_override` | Reversible modification of a generated row, tied to the ingredient. | FR-13, 21 |
| `list_manual_item` | Item added by hand (own ID), additive and persistent. | FR-13, 21 |
| `list_check` | Idempotent purchase check per (list, ingredient); persists across regenerations. | FR-21 |

**Note on the locked unit and protected deletion (FR-16, 17, 18):** they are invariants enforced in the client interface (the user doesn't even see the forbidden action) and reconciled in sync. In an offline-first world an invariant cannot be guaranteed 100% at write time across different devices: it is the accepted limit of §6.

> **The model here is point-in-time (the load-bearing entities, not the current schema).** It has evolved since: `shopping_list` is **single and global** per household (no longer per week; v0.7.1, migration `00021`), `list_manual_item` references a catalog `ingredient_id` (FR-13), the `attributo` tags are archived, and `list_recurring_exclusion` (FR-29) and `list_event` (FR-34 audit log, migration `00022`) have been added. The **current source of truth** for the schema is `CLAUDE.md` ("Data model") + `supabase/migrations/**`.

## 5. Deterministic calculation rule

Rescaling (FR-11) multiplies the base-4 quantities by (guests ÷ 4), excluding "quanto basta" ingredients. Aggregation (FR-12) sums the rescaled quantities per catalog item, always consistent because an item has a single unit.

A single rounding rule must be defined, in shared and tested code. Example: 600 g × 1.5 = 900 g is immediate; 1 head of lettuce × 1.5 requires a choice (rounding up on whole-piece products is the behavior expected at the supermarket). Since the snapshot is generated by a single device (ADR-004), the single rule guarantees reproducible results with no divergence between phones.

## 6. Known limits and accepted consequences

- **Eventual, not immediate, consistency:** between the two devices the data converges after sync, not instantly. It is the structural trade-off of offline-first (ADR-001) and for two users it is entirely acceptable.
- **Best-effort cross-device invariants:** the locked unit and protected deletion are guaranteed in the interface and reconciled in sync, not as a global transaction across devices. The conflict window is minimal and in practice the user does not run into it.
- **Lock-in on the sync layer:** choosing PowerSync means depending on its model; mitigated by the possibility of self-hosting and by the large saving compared with writing an engine of our own.
- **Device pairing to be built now:** it is the minimal "auth-lite" that cannot be deferred (ADR-006).

## 7. Open points that intersect the architecture

- ~~**Ordering the list by department:**~~ Resolved and implemented (FR-22). Nullable `ingredient.category` field (migration `00003`); fixed list of departments in `lib/core/reparto.dart` in the order of the in-store route. The list is grouped by department; ingredients without a department (`null`) at the end. No architectural impact: it is an attribute on the existing `ingredient` entity, derivation and ordering stay client-side.
- ~~**"Copia settimana precedente" ("Copy previous week") onto a non-empty week:**~~ Resolved: the user chooses between **sostituisci** ("Replace") and **aggiungi** ("Add") (FR-19 v0.4). No architectural impact: both operations are ordinary local writes.
- **Removing a tag in use:** protect it, or "unlink from the dishes". Analogous to the protected deletion of ingredients (FR-17), it must be made consistent with it.
- **Automatic list regeneration:** the option exists (FR-21); when it is on, the deterministic rounding of §5 becomes indispensable, because the recomputation can happen on both devices.

## 8. Next steps

- Create the Supabase project in the EU region and configure the WAL for small projects (ADR-002, ADR-008).
- Define the Postgres schema with `household_id` on every table and the sync rules per household bucket (ADR-002, ADR-005).
- Implement the device pairing flow (generate/scan code) with anonymous access (ADR-006).
- Initialize the Flutter project with drift and the PowerSync SDK; isolate the rescaling/rounding rule in a tested module (ADR-007, §5).
- Configure the web deploy on Cloudflare Workers (ADR-007) and verify that SQLite via WASM works in the browser.

---

## Changelog

| Version | Date | Changes |
| --- | --- | --- |
| **v1.0** | 17 June 2026 | Initial version. |
| **v1.1** | 20 June 2026 | **ADR-007 updated:** the web is now the third deploy target (it was explicitly excluded). Recorded the conditional import strategy (`dart.library.io` / `dart.library.js_interop`) to avoid `dart:ffi` on the web, and the deploy on Cloudflare Workers. Updated §1 (purpose), §2 (summary table) and §8 (next steps) accordingly. |
| **v1.2** | 14 July 2026 | **Added ADR-009…012**, which formalize decisions already implemented in prod: bootstrap/pairing via `SECURITY DEFINER` RPCs with the client never writing `membership` locally (ADR-009); RLS authorization as the real boundary, with `auth_household_ids()` and the fix for the `42P17` recursion (ADR-010); COOP/COEP cross-origin isolation injected by the Cloudflare Worker (`run_worker_first`, not `serve_directly`) as a deploy requirement, with the `dart run powersync:setup_web` prerequisite (ADR-011); L1/L2 localization strategy with display-time resolution of seed names (ADR-012). Updated the summary table in §2; added to §4 a note on the evolution of the data model (global list, `list_event`, etc.). File renamed `v1.1 → v1.2`. **Cross-references updated:** «Related documents» and §1 now cite Functional Requirements **v0.8** (was v0.5) and the Flow Map **v1.2** (was v1.1); header aligned to v1.2. |
