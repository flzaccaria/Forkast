# Forkast — Dev Prompt: PowerSync keep-alive (avoid Free-plan deprovisioning)

*For Claude Code on the repo. Operational change: no new product requirement.*

> **Problem.** On the PowerSync Free plan an instance is deactivated after **more than 7 days without activity**. Only two things count as activity: a **deploy** or a **client connection**. Restoring it means a redeploy, which **reprocesses everything from scratch and re-syncs every device** (~30k rows with the recipe batches). Normal family use keeps it alive, but any break of more than a week (holidays) kills it.
>
> **Decision (product owner).** A scheduled GitHub Actions job that behaves like a **real PowerSync client**: authenticate, connect, wait for the first checkpoint, disconnect. Twice a week.
>
> **Explicitly rejected.** A scheduled **redeploy** of the sync rules as keep-alive: it counts as activity but triggers the full reprocess/re-sync on every run.
>
> **Constraints.**
> - No change to app code under `lib/`, and no change to sync rules. A migration only if strictly needed (see K1); if so, follow the migration rules in `CLAUDE.md`.
> - The keep-alive identity must **never** belong to a household, never call the bootstrap or pairing RPCs, never write anything.
> - Credentials only in GitHub Actions **secrets**. Never commit them; never log tokens.
> - Do not commit or push unless the product owner asks (per `CLAUDE.md` git workflow).
> - Threat model per `CLAUDE.md`: "authenticated ≈ the whole internet". If any step below would weaken it, **stop and flag it**.

---

## K1 — A dedicated keep-alive identity

- One **persistent** Supabase user dedicated to the keep-alive, **with no membership in any household**. Do **not** use a fresh anonymous sign-in per run: it would create a new auth user every time, and it would break as soon as CAPTCHA is enabled on anonymous sign-in (open security item).
- **Security check before choosing how to create it — stop and flag if unsure.** Today the app uses anonymous auth only. If the identity needs email/password, verify on the Supabase project that enabling the email provider does **not** open public email sign-ups (sign-ups must remain impossible for anyone else). If it would, propose an alternative and stop for a decision. **Never** move the Supabase JWT secret into GitHub to mint tokens: that secret is too valuable to expose to CI.
- Document the one-off creation steps (who creates it, where, which secrets to set) in the setup docs under `docs/`.

## K2 — The keep-alive client script

- Authenticates as the keep-alive identity through the **same auth path the app uses** to obtain the token PowerSync accepts (read the existing connector to mirror it).
- Opens a **real** PowerSync client connection (official SDK or the documented sync protocol, your choice; justify it in `CLAUDE.md`). Waits for the **first checkpoint**, with a timeout. Then disconnects and signs out.
- Read-only by construction: no local writes uploaded, no RPCs.
- Exits **non-zero** on any failure (auth, connection, timeout), with a clear message and no secrets in the output.
- Expected payload: **zero rows** (no household → RLS and sync rules return nothing). If it ever receives data, that is a bug: fail loudly.

## K3 — The scheduled workflow

- New workflow next to the existing ones: `schedule` **twice a week** (e.g. Monday and Thursday, at an off-peak minute that is not `:00`) plus `workflow_dispatch` for manual runs. Short job timeout.
- Uses the secrets from K1 plus the public values already in the deployed bundle (Supabase URL, publishable key, PowerSync URL).
- A failed scheduled run must be visible: rely on GitHub's failure notification for scheduled workflows and say so in the runbook.
- ⚠️ **GitHub gotcha to document**: in a **public** repository, scheduled workflows are **disabled automatically after 60 days without repository activity**. The keep-alive would then stop silently. Document it in `CLAUDE.md` and the runbook (how to notice it, how to re-enable it).

## K4 — Tests

- **pgTAP**: an explicit case showing that an authenticated user **without membership** sees zero rows on every household table. Check first whether the isolation group already covers exactly this; if it does, reference it instead of duplicating it.
- **Browser test suite**: a BT case per the maintenance convention (with the "Previene" column): manual `workflow_dispatch` run → green job, connection visible on the PowerSync dashboard, zero rows received.

## Documentation (mandatory)

1. **`CLAUDE.md`**: new section — why the keep-alive exists (7-day Free-plan rule, cost of a redeploy), how it works, the "no household, read-only, never bootstrap" invariant, the 60-day scheduled-workflow gotcha, and why a scheduled redeploy was rejected.
2. **Runbook in `docs/`**:
   - how to check the keep-alive is working;
   - what to do if the instance gets deprovisioned anyway: redeploy via the existing PowerSync deploy workflow, and expect a full re-sync on every device;
   - how to rotate the keep-alive credentials.
3. The ADR mentions small-project Postgres/WAL settings for idle instances: add a short note next to it pointing to the keep-alive.

## Done when

The scheduled workflow runs twice a week and on demand, opens a real PowerSync client connection as an identity with no household, receives zero rows, and fails visibly on error. Credentials live only in secrets, and no public sign-up path was opened. Tests are green. `CLAUDE.md`, the runbook and the ADR note are updated.
