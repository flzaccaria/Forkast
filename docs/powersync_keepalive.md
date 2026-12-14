# PowerSync keep-alive — runbook

> **What it is.** On the PowerSync Free plan an instance with **no deploy and no client connection for more
> than 7 days is deprovisioned**. Bringing it back is a redeploy, which **reprocesses everything and re-syncs
> every device** (~30k rows with the recipe batches). Family use keeps the instance alive; a holiday doesn't.
>
> `.github/workflows/powersync-keepalive.yml` runs **on Mondays at 04:17 UTC** (plus on demand).
> It runs `scripts/powersync_keepalive.mjs`, which acts as a real PowerSync client: it **signs its own
> short-lived token** for an identity (`sub` = `forkast-keepalive`) **that belongs to no household**, opens the
> sync stream, waits for the first checkpoint (**zero buckets, zero rows**), **keeps the connection open for
> 7 minutes** and disconnects. It is read-only, never contacts Supabase, never bootstraps or pairs.
>
> **Why its own token (14/12/2026, P1.3).** Supabase's CAPTCHA protection also guards password sign-in, so the
> old e-mail/password identity could not survive CAPTCHA on anonymous sign-in, and `service_role` must never go
> into CI. The job holds an **ES256 private key** (secret `POWERSYNC_KEEPALIVE_JWK`); PowerSync's Client Auth
> holds the matching **public** key, next to "Use Supabase Auth". PO decision of 14/12/2026.
>
> **Why 7 minutes (05/12/2026).** Until then the run lasted under a second, every run was green, and the instance
> was deprovisioned anyway after a week without family use. PowerSync Cloud learns about connections from the
> `powersync_concurrent_connections` metric, which the service exports **every 5 minutes** and which counts only the
> connections open at that instant: a sub-second connection is reported as 0. Holding for 7 minutes spans at least
> one export. Don't shorten it to 5 minutes or less to save CI time (~8 billable minutes a run, ~35 a month).
>
> Design and invariants: `CLAUDE.md`, section "PowerSync keep-alive". One-off setup: [`DEPLOY.md`](DEPLOY.md#7-powersync-keep-alive-free-plan),
> section 7.

---

## How to check it is working

1. **GitHub → Actions → "PowerSync keep-alive".** Both jobs (`unit`, `keepalive`) are green on the last run,
   the `keepalive` job took **about 7–8 minutes** (a run of a few seconds means the hold is gone), and a run
   appears every Monday. GitHub may start a scheduled run hours late (8–11 hours were seen in Nov 2026).
   The run summary reads:
   `✅ PowerSync keep-alive: connected as the no-household identity, first checkpoint in N ms — 0 buckets, 0 rows; default streams: by_household, by_household_bulk. Connection held for 420 s …`
2. **PowerSync dashboard → the instance → logs** around the run time. You should see one sync connection
   with client id `forkast-keepalive` and user agent `forkast-keepalive/1`, which downloaded no operations.
   The instance is shown as running, not deprovisioned.
3. **PowerSync dashboard → the instance → metrics/usage → concurrent connections** over the run window: at least
   1. On a day with no family device online, that 1 is the keep-alive, and it is what keeps the instance alive
   (BT-352).
4. **Run it by hand at any time**: Actions → "PowerSync keep-alive" → *Run workflow* (branch `main`). Do this
   in each of these cases:
   - after a red run;
   - after rotating the signing key;
   - after changing the script or the sync config (a push only runs the unit tests);
   - before going away for more than a few days.

This is browser-suite case **BT-304** (`docs/Forkast_Browser_Test_Suite.md`).

## Who hears about a failure

GitHub emails a failed **scheduled** run to the user who last edited the `cron:` line of the workflow. Check
that Actions notifications are on (GitHub → Settings → Notifications → Actions → "Send notifications for failed
workflows only"). Nothing else watches this job.

**Margin: none.** Runs are 7 days apart, which is exactly PowerSync's threshold (a PO decision of 05/12/2026, to keep
the Actions bill down). A run that GitHub starts hours late can push the gap past 7 days, and **one** missed or red
run means 14 days. Most weeks the family's own use is what keeps the instance alive. **After any red run, fix the
cause and run it manually the same day, and run it by hand before going away.** To buy margin back, add a second
weekday to the `cron:` line (~35 more billable minutes a month).

## When the job is red

The error annotation reads `[stage] message`. Server messages are included, but secrets are masked.

| Stage | Meaning | What to do |
| --- | --- | --- |
| `config` | The secret is missing, empty, or not an EC P-256 private JWK with a `kid` (the message says which) | "Set up or rotate the signing key" below |
| `auth` — PowerSync `HTTP 401/403` (e.g. `PSYNC_S2101`) | PowerSync's Client Auth doesn't hold the public key for the secret's `kid`, or doesn't accept the token's audience (the instance URL; `PSYNC_S2105`) | PowerSync → Client Auth: the inline JWKS must hold the key printed in the **same** keygen run as the secret, and "Use Supabase Auth" must still be on. If Supabase Auth was turned off, **the family's devices are affected too** |
| `auth` — `token_expires_in ≤ 0` | The runner's clock is far off | Rerun |
| `connect` | PowerSync unreachable or answering 5xx/404 | Rerun. If it persists, check the instance in the dashboard: it may already be deprovisioned (next section) |
| `timeout` | No completed checkpoint within 60 s | Rerun; check PowerSync's status page and the instance logs |
| `stream` | The sync stream broke, or PowerSync closed it before the 7-minute hold was over | Rerun. A connection cut short may not have been counted. If it repeats, check the instance logs for the close reason |
| `streams` | A Sync Stream reports an error for this identity | The family's devices probably get the same error: read the message, fix `powersync/sync-rules.yaml`, let CI deploy it |
| `protocol` | The sync stream answered something unexpected | The PowerSync protocol may have changed: compare with the current JS SDK (`AbstractRemote`) and the service's `protocol-types.ts`, then update the script |
| `payload` | **The keep-alive identity received buckets or data** (also during the hold) | Security-relevant. Either the identity has a `membership` row (it was used in the app, or someone added it to a household), or `powersync/sync-rules.yaml` gained a stream that doesn't filter on `my_households`. Find which: the message names the stream. Remove the membership, or, if a global stream is intended, update the script deliberately |
| `unexpected` | A bug in the script | Fix it; the `unit` job should be red too |

## If the instance gets deprovisioned anyway

**Symptoms:**
- the app stays "connecting", or its Sync panel shows errors;
- the keep-alive is red at `connect`;
- the PowerSync dashboard shows the instance as inactive or deprovisioned.

**Fix:** redeploy the sync config with the existing workflow: GitHub → Actions → **"Deploy"**
→ *Run workflow* (branch `main`), with **"Also deploy the PowerSync sync config"** ticked. The repo file is the source of truth, so don't deploy from the dashboard.

**Expect:**
- **PowerSync reprocesses the Postgres source from scratch.** This takes minutes, more with the full recipe
  batches.
- **Every device re-syncs everything.** The priority-1 bucket (plan, catalog, list) lands first and the
  ~27.6k `dish_ingredient` rows stream in behind it (BT-277).
- Apps that are open reconnect on their own through the `SyncWatchdog` (BT-256). If one doesn't, reload it.
- The app is local-first, so it keeps working on its own local data in the meantime.

**Then:**
1. Run the keep-alive by hand: it should be green.
2. Find out why it didn't prevent the outage. Was the workflow disabled, were two runs red in a row, did a
   secret change, did the `keepalive` job stop lasting ~7 minutes?
3. If none of those, the runs were green **and long** but not counted: PowerSync measures activity some other way.
   The 05/12/2026 analysis found the 5-minute connection metric; the next suspect is *data synced*, which is 0 for an
   identity with no household. Giving it something real to download is a design change (a stream for it alone, on a
   table with one harmless row), not a tweak: decide it with the PO.

Do **not** replace the keep-alive with a scheduled redeploy. A redeploy counts as activity, but each one causes
exactly the reprocess and full re-sync described above.

## Set up or rotate the signing key

**When to rotate:** you suspect a leak, someone who saw the private key no longer should, or periodically (e.g.
yearly).

**What a leak exposes, honestly:** PowerSync accepts any token signed with this key, whatever its `sub`. A
holder of the private key could mint a token carrying a **family device's** user id and **read** that
household's data through PowerSync (not write: uploads go to Supabase, which doesn't trust this key). That is
the blast radius of the secrets CI already holds (`SUPABASE_DB_URL`, `POWERSYNC_ADMIN_TOKEN`), so the key lives
with them and nowhere else. Rotate at once on any doubt.

1. **Generate a pair**: `node scripts/powersync_keepalive_keygen.mjs`. It prints a public JWKS and a private
   JWK and writes nothing to disk. The `kid` carries today's date. (`scripts/setup.mjs` does steps 1–3 by
   itself on a new instance.)
2. **PowerSync dashboard** → the instance → **Client Auth**. Leave **Use Supabase Auth** on. In the **JWKS**
   (inline) field paste the public JWKS. When rotating, keep the old key next to the new one until step 4 is
   green, then remove it. The token's audience is the instance URL (`POWERSYNC_URL`), which PowerSync Cloud accepts for custom JWTs; not `authenticated`, which Supabase Auth accepts for the Supabase keys only (`PSYNC_S2105`, 14/12/2026). **Save and
   Deploy**: this changes client auth only, not the sync config, so devices don't re-sync.
3. **GitHub secret** `POWERSYNC_KEEPALIVE_JWK` (Settings → Secrets and variables → Actions): paste the private
   JWK, the single line. Then clear the terminal. It goes nowhere else: not a file, not a chat, not the repo.
4. **Run the workflow by hand** and check it is green.
5. **Only when switching from the old e-mail/password identity** (before 14/12/2026): delete the GitHub secrets
   `POWERSYNC_KEEPALIVE_EMAIL` and `POWERSYNC_KEEPALIVE_PASSWORD`, delete the `powersync-keepalive@…` user in
   Supabase → Authentication → Users, and then you may turn the **Email** provider off (Sign In / Providers).
   Keep the sign-up hook wired either way: it costs nothing.

**If you suspect misuse:** PowerSync dashboard → the instance → logs. Look for `forkast-keepalive` connections
outside the Monday ~04:17 UTC runs and your manual ones, or for a family device's user id connecting from an
unknown place. Rotate.

## CAPTCHA (P1.3)

Supabase's CAPTCHA protection guards password sign-in as well as sign-up and anonymous sign-in. That is why,
since 14/12/2026, the job no longer signs in to Supabase at all: it cannot be turned red by CAPTCHA. Turning
CAPTCHA on or off needs nothing here. The app side is in `CLAUDE.md`, "CAPTCHA on anonymous sign-in", and in
[`DEPLOY.md`](DEPLOY.md) §13.

Options weighed and rejected (14/12/2026): a persistent Supabase session whose rotated refresh token is written
back into a GitHub secret at every run (needs a CI credential that edits secrets, and one failed run breaks the
chain); bypassing CAPTCHA with `service_role` (never in CI).

## If the repository is ever made public

GitHub **disables scheduled workflows in a public repository after 60 days without repository activity**, and
it does so silently: there is no failed run to email anyone about. The repo is private today, so the rule
doesn't apply. If that changes:

- **How to notice:** the Actions tab shows a banner on "PowerSync keep-alive" saying the workflow was disabled,
  and no new runs appear.
- **How to re-enable it:** Actions → "PowerSync keep-alive" → *Enable workflow*, or run
  `gh workflow enable powersync-keepalive.yml`. Then run it by hand.
- **How to prevent it:** any commit resets the 60-day timer. Before a long break, push something or check the
  banner when you return.

## Invariants — do not break

- **The identity never belongs to a household.** Its `sub` (`forkast-keepalive`) is not a UUID, so no
  `membership.device_id` can ever match it. Don't make it configurable.
- **The script is read-only and never contacts Supabase.** It makes one request: the sync stream. The unit
  test `run › makes exactly ONE request` pins this.
- **The private key lives only in the GitHub secret.** Its public half lives only in PowerSync's Client Auth.
- **The sign-up hook stays wired while the Email provider is on.** To unwire the hook, turn Email off first.
- **A new global (non-membership) stream in the sync config turns the keep-alive red by design.**
- **The connection is held for 7 minutes.** 5 minutes or less and PowerSync Cloud may not see it.
