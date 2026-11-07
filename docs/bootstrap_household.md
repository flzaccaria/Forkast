# Household bootstrap via SECURITY DEFINER

## Problem

The original bootstrap flow inserted `household` + `membership` rows locally
in drift and relied on PowerSync to upload them to Supabase. This caused a
**403 on the `household` table** because RLS policies filter by membership —
and the device is not yet a member of any household at that point
(chicken-and-egg).

## Solution

Household creation now goes through a server-side `SECURITY DEFINER` function
(`bootstrap_household`, migration `00007`), the same pattern used for device
pairing (`create_pairing_code` / `redeem_pairing_code`, migration `00002`).

The function:

1. Reads `auth.uid()` from the anonymous JWT.
2. Checks if the device already has a membership → returns the existing
   `household_id` (idempotent).
3. Otherwise creates `household` + `membership` atomically under elevated
   privileges, bypassing RLS.

The rows then arrive on the device via PowerSync sync (read path, not write).

### Prerequisite: RLS recursion fix (migration `00006`)

Before `bootstrap_household` could work, the RLS policies themselves had to be
fixed. The original `00001` policies used sub-selects on `membership` directly,
which caused **infinite recursion** (Postgres error `42P17`) whenever a
policy on `membership` referenced itself.

Migration `00006` introduces `auth_household_ids()`, a `SECURITY DEFINER`
function that reads `membership.household_id` without going through RLS, and
rewrites every policy to call it. This also unblocked cross-device sync, which
had never worked before this fix.

## Client flow (`lib/data/bootstrap.dart`)

```
ensureAnonAuth()          — anonymous sign-in (cached after first launch)
ensureHousehold(db, id)   — 1. check local DB (offline-fast path)
                            2. if not found → rpc('bootstrap_household')
                            3. return household_id
powerSyncDb.connect()     — starts sync; household/membership arrive via read
```

- **First launch**: requires network (auth + RPC). PowerSync syncs the rows
  down afterwards.
- **Subsequent launches**: membership exists locally → returned immediately,
  no network needed.
- **Network failure after auth**: `BootstrapException` is thrown; the error
  screen tells the user to check connectivity and restart. The RPC is
  idempotent, so retry is safe.
- **`not_authenticated`**: separate error message; the session may have expired
  or been revoked.
- **`bootstrap_closed`** (migration `00034`): the owner has closed the
  bootstrap gate, so the server creates no new household.
  `BootstrapClosedException` is thrown, and it is deliberately not a
  `BootstrapException`. `main.dart` then shows the join screen
  (`PairingScreen.joinGate`) instead of the error screen. After a successful
  redeem the startup continues as after a bootstrap: CurrentHousehold, sync
  connection, then the seed chain, which waits for the household row. The
  `?code=` the gate consumed is not passed on to the shell.

## The bootstrap gate (migration `00034`)

`bootstrap_gate` is a single-row, server-only flag (deny-all to the client
roles, not synced). The owner flips it with one SQL statement (`docs/DEPLOY.md`
§8). `bootstrap_household()` reads it on its new-household path only:

1. `not_authenticated` if there is no JWT;
2. **already a member → return that household**, never gated. It covers
   relaunches, devices set up before the gate closed, and the first launch
   after a redeem whose membership has not synced down yet;
3. gate closed (or its row missing: fail closed) → `bootstrap_closed`;
4. otherwise create household + membership, as before.

`redeem_pairing_code()` and `create_pairing_code()` are not gated: with the
gate closed, pairing is the only way in. Why it exists: every stranger who
opened the URL used to create a household and seed it on the family's shared
free-plan instance. The gate closes that cost, not sign-in. pgTAP Group 15 pins
the order above; mutating step 2 after step 3, or failing open on a missing
row, turns it red (verified 05/11/2026).

## Why not local-first for bootstrap?

The household is the authorization boundary (ADR-005). Creating it requires a
privileged write that RLS intentionally blocks for unauthenticated devices.
This is the same reason pairing uses `SECURITY DEFINER` functions. All
subsequent data operations (ingredients, dishes, plans, lists) are local-first
as before.
