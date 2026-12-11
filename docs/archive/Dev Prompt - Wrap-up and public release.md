# Forkast — Dev Prompt: Wrap-up and public release

*For Claude Code on the repo. Operational and documentation work: no new product feature. Read `CLAUDE.md` first.*

> **Goal.** Close Forkast as a finished personal project and leave the GitHub repository in a state where a developer can understand it, and **deploy their own instance from zero on free plans** (Supabase, PowerSync, Cloudflare, GitHub Actions).
>
> **Product owner decisions (do not revisit):**
> - **Recipe batches**: remove the generated recipe batch files from the **current tree** and stop tracking them. **Git history is NOT rewritten** (deliberate choice). Publish the **tools** that generate the batches (crawlers, generator, mappings) so each deployer can build their own batch for private use.
> - **License**: **MIT** for the code.
> - **Documentation**: everything in **English**, including the requirements, flow map, ADR and test suite, which are currently in Italian.
> - **"How it was built"**: a narrative document about the method is part of the release.
>
> **Constraints.**
> - Do not commit or push unless the product owner asks (per `CLAUDE.md` git workflow). Work phase by phase and stop at the marked **STOP** points.
> - The product owner's **own production instance must keep working** throughout. Nothing here may break its deploy, data or sync.
> - Discover what exists by reading the repo; don't rely on file lists written here. Define file sets by **rule**, e.g. "all Markdown under `docs/` written in Italian".
> - If anything contradicts `CLAUDE.md` or an ADR, **stop and flag it**.

---

## Phase 0 — Pre-publication audit (read-only) — **STOP after the report**

1. **Secrets, full history.** Scan the whole git history (all branches) with a dedicated scanner (e.g. gitleaks or equivalent) plus targeted searches for Supabase service-role/secret keys, JWT secrets, PowerSync admin tokens, Cloudflare API tokens, and passwords in workflows or env files. Classify each hit: real credential, placeholder, or variable name.
   **If a real credential is found: STOP and report it.** Rotation is the product owner's action, and it comes before anything else.
2. **Personal data.** Look for names, email addresses, household/device/membership ids, pairing codes, and screenshots or logs from the family instance, in tracked files and in docs/test logs.
3. **Instance-specific values.** List every place where the product owner's own instance is hardcoded: Supabase project ref/URL, PowerSync URL, `workers.dev` URL, Cloudflare account/worker names, keys in bundles or configs.
4. **Report** (Markdown, not committed): findings per category, with the proposed fix for each. Wait for the product owner's go.

## Phase 1 — Recipe batches out of the tree

- Delete the generated recipe batch files from the tracked tree and add them to `.gitignore`. Keep a local copy for the product owner. **Keep** the ingredient catalog seed, its translations, the family dish seed, and the tools with their mappings.
- **The app must tolerate their absence**: when no batch asset is bundled, the recipe import is a clean no-op (logged), never an error, and the startup chain keeps working.
- **Tests must not depend on them**: replace the real-asset end-to-end tests with a **small committed synthetic fixture** (invented recipes, no third-party content) that still exercises deterministic ids, base-4 rescaling, missing-ingredient creation and no duplicates on re-run. Integrity checks over the real batch run **only if** the files are present locally (skipped otherwise, with a visible skip reason).
- **Production impact — check and report**: data already imported lives in Supabase and keeps syncing to existing and newly paired devices. Confirm this holds, and state explicitly what changes: a **brand-new** household created on this deploy would no longer receive the recipe batches.
- Remove any other committed third-party recipe content you find (e.g. raw dumps, caches). Small samples quoted in reports may stay, inside the archive.

## Phase 2 — Configuration hygiene

- Everything instance-specific must come from configuration: `--dart-define` values, Worker vars/secrets, GitHub Actions secrets/vars. Nothing about the owner's instance should be hardcoded in code or workflows.
- Provide **example files** for every config a deployer must fill in (e.g. the `--dart-define` JSON and the Worker's local vars), with placeholders and comments. Make sure the real ones are git-ignored.
- Where the docs mention the owner's live URL, either remove it or label it clearly: "personal instance, not a service — deploy your own".

## Phase 3 — Documentation (English)

1. **`README.md`** (rewrite):
   - what Forkast is and why it exists;
   - features, and **deliberate non-goals** (pantry, nutrition, store prices…);
   - screenshots (ask the product owner, or capture them from a local build with demo data, never from the family instance);
   - an architecture overview (local-first, Supabase, PowerSync, Cloudflare Worker, GitHub Actions) with a small diagram;
   - status: **finished personal project, provided as-is, no support**;
   - links to the deploy guide, the architecture docs and "How it was built";
   - license.
2. **`docs/DEPLOY.md`** — from zero, on free plans, written to be followed literally:
   - prerequisites, with versions taken from the repo;
   - **Supabase**: project in an EU region, anonymous sign-ins, JWT settings (and the pending JWKS migration), applying migrations, small-project WAL settings;
   - **PowerSync**: instance, connection to Postgres (replication role, publication), Supabase auth, deploying the sync rules;
   - **Cloudflare Worker**: deploy, and the **required headers** (COOP/COEP and the known pitfalls from `CLAUDE.md`);
   - **build flags**;
   - **GitHub Actions**: which workflows exist and which secrets/vars each one needs, **derived from the workflow files**;
   - the **keep-alive** setup;
   - **generating your own recipe batch** with the tools: private use only, respect `robots.txt` and the sites' terms, crawl slowly and identify honestly; non-commercial and EU database-right caveats;
   - **free-plan limits**: PowerSync deactivates after 7 days of inactivity; Supabase's current pausing policy for inactive free projects (**verify the current rule at writing time**, cite the source); GitHub disables scheduled workflows after 60 days of repo inactivity in public repos;
   - **troubleshooting**: the hard-won pitfalls already recorded in `CLAUDE.md`.
3. **Translate to English** every project document currently in Italian: requirements, flow map, ADR, browser test suite, and the Italian parts of `CLAUDE.md`, plus any other Italian Markdown in the repo. Keep content and IDs (FR-, BT-, SM-, ADR numbers) unchanged; don't "improve" content while translating.
4. **Archive**: move phase artifacts (dev prompts, PoC and batch reports, addenda superseded by the consolidated requirements, QA plans, design brief drafts) into `docs/archive/`, with a short index explaining what they are. The repo root keeps only what a visitor needs.
5. **`LICENSE`**: MIT, `Copyright (c) 2026 Francesco Zaccaria`. In the README, add a note that third-party recipe content is **not** included and **not** covered by the license, and that site names belong to their owners.
6. **`docs/HOW_IT_WAS_BUILT.md`**: a draft is already in place. Your job is a **factual accuracy review** against the repo (dates, numbers, mechanisms, migration and test counts): fix facts, and flag anything you can't verify. Don't rewrite the voice or the opinions.

## Phase 4 — Fresh-deploy validation — **STOP for the product owner**

`DEPLOY.md` is not done until someone has followed it from zero. With **new free accounts created by the product owner** (you cannot create accounts), walk through the guide literally on a clean clone, using the synthetic fixture instead of real recipe batches. Record every step that fails, is ambiguous or is missing; fix the guide; repeat until a clean pass. Report the run.

## Phase 5 — Release checklist

- GitHub settings to recommend to the product owner: repository description, topics, website field (or none), secret scanning and Dependabot alerts on.
- Tag a release (e.g. `v1.0.0`) with short release notes.
- Final checks: tests green, CI green, no Italian left in docs (except quoted UI strings and proper names), no instance-specific values outside config examples.

## Done when

The audit is clean (or every real issue is resolved by the product owner). Recipe batches are out of the tree and the app and tests work without them. The owner's production is unaffected. All documentation is in English, with the README, deploy guide, "How it was built" and MIT license in place. A from-zero deploy has passed. The release checklist is complete.
