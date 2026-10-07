-- 00028: close every self-service sign-up path except anonymous sign-in.
--
-- Why now: the PowerSync keep-alive (see CLAUDE.md, "PowerSync keep-alive")
-- signs in as a dedicated email/password user, and password login needs the
-- Email provider ENABLED (GoTrue: "Email logins are disabled" otherwise). The
-- only global switch that blocks sign-ups ("Allow new users to sign up",
-- GOTRUE_DISABLE_SIGNUP) cannot be used: GoTrue's SignupAnonymously checks the
-- same flag, so it would also block the app's anonymous bootstrap and no new
-- device could ever start. Enabling Email without this hook would therefore
-- open public email sign-ups (verified against supabase/auth master,
-- 07/10/2026). Note that new Supabase projects ship with Email enabled, so
-- this may also close a hole that was already open.
--
-- How: a `before_user_created` Auth Hook (Postgres function, Free plan). GoTrue
-- invokes it on every self-service user creation -- /signup (email, phone),
-- magic link / OTP with create_user, OAuth/SSO, and anonymous sign-in -- and
-- refuses the request when the function returns an `error` object. It is NOT
-- invoked by the admin API, so the dashboard's "Add user" still works: that is
-- how the keep-alive identity is created (docs/setup.md).
--
-- Allowlist, fail closed: only a payload whose user has `is_anonymous = true`
-- passes. Anything else -- email, phone, OAuth, a future provider someone
-- toggles on, or a payload with the flag missing -- is refused with 403. For
-- anonymous sign-ups GoTrue sets `user.IsAnonymous = true` in ToUserModel
-- BEFORE triggering the hook (signup.go / anonymous.go), so the flag is
-- reliably present on the one path we allow.
--
-- ⚠️ This file only CREATES the function. It does nothing until it is wired in
-- the dashboard: Authentication → Hooks → "Before User Created" → Postgres →
-- public.hook_before_user_created. Order matters (docs/setup.md, section 6):
-- wire the hook and verify anonymous sign-in still bootstraps (BT-01) and an
-- email sign-up is refused (BT-305) BEFORE enabling the Email provider.
-- ⚠️ If this function ever errors or exceeds the 2 s hook budget, EVERY
-- sign-up fails -- anonymous included -- and new devices cannot bootstrap.
-- Keep it pure: no table reads, no side effects. Group 11 in supabase/tests/
-- pins its decisions and its privileges.

CREATE OR REPLACE FUNCTION public.hook_before_user_created(event jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
BEGIN
    IF (event -> 'user' ->> 'is_anonymous') = 'true' THEN
        RETURN '{}'::jsonb;
    END IF;

    RETURN jsonb_build_object(
        'error', jsonb_build_object(
            'message', 'Sign-ups are closed: only anonymous device sign-in is allowed.',
            'http_code', 403
        )
    );
END;
$$;

-- Standard grants for a Postgres Auth Hook (Supabase docs): only the Auth
-- server's role may run it. The REVOKE also strips the EXECUTE that Supabase's
-- default privileges hand to anon/authenticated on every new public function,
-- so it is not callable as /rest/v1/rpc/hook_before_user_created.
GRANT USAGE ON SCHEMA public TO supabase_auth_admin;
GRANT EXECUTE ON FUNCTION public.hook_before_user_created(jsonb) TO supabase_auth_admin;
REVOKE EXECUTE ON FUNCTION public.hook_before_user_created(jsonb) FROM authenticated, anon, public;
