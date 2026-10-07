-- Group 11 — the `before_user_created` Auth Hook (migration 00028).
--
-- The hook is what keeps public sign-ups impossible once the Email provider is
-- enabled for the PowerSync keep-alive identity (CLAUDE.md, "PowerSync
-- keep-alive"). It is also on the critical path of EVERY new device: GoTrue
-- calls it on anonymous sign-in too, so a hook that wrongly refuses (or
-- errors on) the anonymous payload means no new device can bootstrap.
--
-- What pgTAP can and cannot see: this group pins the function's decisions and
-- its privileges. Whether the hook is actually WIRED (Dashboard →
-- Authentication → Hooks) is auth-server config, invisible from Postgres --
-- that is BT-305 in docs/Forkast_Browser_Test_Suite.md.
--
-- Payload shapes mirror GoTrue's BeforeUserCreatedInput ({metadata, user}
-- with user = models.User). For anonymous sign-ups `is_anonymous` is true and
-- app_metadata carries no provider; for every other path the provider is set.

BEGIN;
SELECT plan(11);

-- ------------------------------------------------------------
-- Decisions (as the owner role: the function itself, not its grants).
-- ------------------------------------------------------------

-- 1-2. Anonymous sign-in passes: the app's bootstrap depends on it.
SELECT is(
    public.hook_before_user_created($j${"user": {"is_anonymous": true}}$j$::jsonb),
    '{}'::jsonb,
    'anonymous sign-up is allowed (minimal payload)'
);

SELECT is(
    public.hook_before_user_created($j${
        "metadata": {"uuid": "8b3f6a0e-1111-4c1e-9a55-000000000001", "time": "2026-10-07T10:00:00Z",
                     "name": "before-user-created", "ip_address": "203.0.113.7"},
        "user": {"id": "8b3f6a0e-2222-4c1e-9a55-000000000002", "aud": "authenticated", "role": "",
                 "email": "", "phone": "", "app_metadata": {}, "user_metadata": {},
                 "identities": [], "is_anonymous": true}
    }$j$::jsonb),
    '{}'::jsonb,
    'anonymous sign-up is allowed (realistic payload)'
);

-- 3-5. Every other self-service path is refused with 403.
SELECT is(
    (public.hook_before_user_created($j${
        "user": {"email": "someone@example.com", "is_anonymous": false,
                 "app_metadata": {"provider": "email", "providers": ["email"]}}
    }$j$::jsonb) -> 'error' ->> 'http_code')::int,
    403,
    'email sign-up is refused (403)'
);

SELECT is(
    (public.hook_before_user_created($j${
        "user": {"phone": "4512345678", "is_anonymous": false,
                 "app_metadata": {"provider": "phone", "providers": ["phone"]}}
    }$j$::jsonb) -> 'error' ->> 'http_code')::int,
    403,
    'phone sign-up is refused (403)'
);

SELECT is(
    (public.hook_before_user_created($j${
        "user": {"email": "someone@example.com", "is_anonymous": false,
                 "app_metadata": {"provider": "google", "providers": ["google"]}}
    }$j$::jsonb) -> 'error' ->> 'http_code')::int,
    403,
    'OAuth sign-up is refused (403)'
);

-- 6-7. Fail closed: a payload without a usable flag is refused, never let
--      through and never an exception (an exception would break anonymous
--      sign-in for everyone).
SELECT is(
    (public.hook_before_user_created($j${"user": {"email": "someone@example.com"}}$j$::jsonb)
        -> 'error' ->> 'http_code')::int,
    403,
    'payload without is_anonymous is refused (fail closed)'
);

SELECT is(
    (public.hook_before_user_created('{}'::jsonb) -> 'error' ->> 'http_code')::int,
    403,
    'empty payload is refused without raising'
);

-- ------------------------------------------------------------
-- Privileges: only the Auth server's role may run it.
-- ------------------------------------------------------------
SELECT ok(
    has_function_privilege('supabase_auth_admin', 'public.hook_before_user_created(jsonb)', 'EXECUTE'),
    'supabase_auth_admin can execute the hook'
);

SELECT ok(
    NOT has_function_privilege('authenticated', 'public.hook_before_user_created(jsonb)', 'EXECUTE'),
    'authenticated cannot execute the hook'
);

SELECT ok(
    NOT has_function_privilege('anon', 'public.hook_before_user_created(jsonb)', 'EXECUTE'),
    'anon cannot execute the hook'
);

-- 11. End to end through the role switch: not callable as an RPC.
SELECT tests.login_as(tests.device_stranger());
SELECT throws_ok(
    $sql$ SELECT public.hook_before_user_created('{"user": {"is_anonymous": true}}'::jsonb) $sql$,
    '42501',
    NULL,
    'an authenticated client cannot call the hook (not exposed as /rpc)'
);
SELECT tests.logout();

SELECT * FROM finish();
ROLLBACK;
