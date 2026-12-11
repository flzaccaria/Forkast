# PowerSync keep-alive — runbook

> **What it is.** On the PowerSync Free plan an instance with **no deploy and no client connection for more
> than 7 days is deprovisioned**. Bringing it back is a redeploy, which **reprocesses everything and re-syncs
> every device** (~30k rows with the recipe batches). Family use keeps the instance alive; a holiday doesn't.
>
> `.github/workflows/powersync-keepalive.yml` runs **on Mondays at 04:17 UTC** (plus on demand).
> It runs `scripts/powersync_keepalive.mjs`, which acts as a real PowerSync client: it signs in as a dedicated
> Supabase user **that belongs to no household**, opens the sync stream, waits for the first checkpoint
> (**zero buckets, zero rows**), **keeps the connection open for 7 minutes**, disconnects and signs out. It is
> read-only and never bootstraps or pairs.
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
   - after rotating the credentials;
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
| `config` | A secret is missing or empty (the message names it) | Set it: `DEPLOY.md` §7, step 4 |
| `auth` — `invalid_credentials` | Wrong email/password secrets, or the user was deleted | Re-check the secrets; if the user is gone, recreate it ("Rotate the credentials") |
| `auth` — `email_provider_disabled` | Someone turned the Email provider off | Turn it back on **only if the sign-up hook is still wired** (`DEPLOY.md` §2.6 and §7, step 1) |
| `auth` — `email_not_confirmed` | The user was created without "Auto Confirm User" | Confirm it in the dashboard, or recreate it |
| `auth` — `captcha_failed` | CAPTCHA (P1.3) was enabled | See "CAPTCHA" below. This needs a design change, not a retry |
| `auth` — PowerSync `HTTP 401/403` | PowerSync does not accept the Supabase token (Client Auth / JWKS config, e.g. mid P1.2 migration) | Fix PowerSync → Client Auth. **The family's devices are affected too.** |
| `connect` | PowerSync unreachable or answering 5xx/404 | Rerun. If it persists, check the instance in the dashboard: it may already be deprovisioned (next section) |
| `timeout` | No completed checkpoint within 60 s | Rerun; check PowerSync's status page and the instance logs |
| `stream` | The sync stream broke, or PowerSync closed it before the 7-minute hold was over | Rerun. A connection cut short may not have been counted. If it repeats, check the instance logs for the close reason |
| `streams` | A Sync Stream reports an error for this identity | The family's devices probably get the same error: read the message, fix `powersync/sync-rules.yaml`, let CI deploy it |
| `protocol` | The sync stream answered something unexpected | The PowerSync protocol may have changed: compare with the current JS SDK (`AbstractRemote`) and the service's `protocol-types.ts`, then update the script |
| `payload` | **The keep-alive identity received buckets or data** (also during the hold) | Security-relevant. Either the identity has a `membership` row (it was used in the app, or someone added it to a household), or `powersync/sync-rules.yaml` gained a stream that doesn't filter on `my_households`. Find which: the message names the stream. Remove the membership, or, if a global stream is intended, update the script deliberately |
| `signout` | The keep-alive itself worked, but sign-out failed | The connection counted. A single failure is harmless; if it repeats, check Supabase Auth status |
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

## Rotate the credentials

**When to rotate:** you suspect a leak, someone who saw the password no longer should, or periodically (e.g.
yearly).

**What a leak exposes:** the identity has no household. With its credentials an attacker gets what anyone
already gets from anonymous sign-in ("authenticated ≈ the whole internet", `CLAUDE.md`), so the impact is low.
Rotate anyway.

1. **Generate a new password**, e.g. `openssl rand -base64 36`.
2. **Supabase → Authentication → Users** → the keep-alive user → **Delete user**. Recreating is simpler than
   changing the password in place, and it also revokes every session it had. Nothing references its id.
3. **Create it again** exactly as in `DEPLOY.md` §7, step 2: same email, new password, *Auto Confirm User*.
   Admin creation still works with the sign-up hook wired, by design.
4. **Run the membership check** from `DEPLOY.md` §7, step 3. It must return 0.
5. **Update the GitHub secret**: GitHub → Settings → Secrets and variables → Actions →
   `POWERSYNC_KEEPALIVE_PASSWORD` → *Update*. Do the same for `POWERSYNC_KEEPALIVE_EMAIL` if you changed the
   address.
6. **Run the workflow by hand** and check it is green.

**If you suspect misuse:**
- Supabase → Authentication → Logs, filtered on the user's id: look for sign-ins from somewhere other than
  GitHub's runners (two a week, around 04:17 UTC).
- `SELECT * FROM membership WHERE device_id = '<user id>'` must return nothing.

## CAPTCHA (P1.3) — read before enabling it

Supabase's CAPTCHA protection guards **password sign-in** (`/auth/v1/token?grant_type=password`) as well as
sign-up and anonymous sign-in. Only the refresh-token, PKCE and id_token grants are exempt. The only bypass is
admin credentials, and the `service_role` key must never go into CI.

**Turning CAPTCHA on turns this job red** (`captcha_failed`). Plan the replacement in the same change. The
CAPTCHA-proof option already weighed (07/10/2026) is a **persistent session**:
- the job refreshes a stored refresh token instead of signing in with a password;
- each run must write the rotated token back into a GitHub secret, which needs a CI credential that can edit
  this repo's secrets.

Re-evaluate it then, rather than deciding it now.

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

- **The identity never belongs to a household.** Never sign into the app with it, and never call
  `bootstrap_household` or `redeem_pairing_code` as it.
- **The script is read-only.** It makes three requests: sign in, sync stream, sign out. The unit test
  `run › makes exactly three requests` pins this.
- **The sign-up hook stays wired while the Email provider is on.** To unwire the hook, turn Email off first.
  That breaks the keep-alive, but it reopens nothing.
- **A new global (non-membership) stream in the sync config turns the keep-alive red by design.**
- **The connection is held for 7 minutes.** 5 minutes or less and PowerSync Cloud may not see it.
