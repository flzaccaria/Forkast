// Minimal same-origin stub for the `passkeys_web` plugin.
//
// WHY THIS FILE EXISTS
// --------------------
// Forkast pulls in `passkeys` only *transitively*, via supabase_flutter. The app
// authenticates with Supabase anonymous sign-in and has no passkey/WebAuthn flow
// anywhere in lib/.
//
// The upstream package's boilerplate asks you to put a <script> in index.html
// pointing at a GitHub *release asset*:
//   https://github.com/corbado/flutter-passkeys/releases/download/2.4.0/bundle.js
// That tag was removed because it is a blocking third-party script fetched from
// github.com on every cold start: a supply-chain + availability risk, and an
// origin outside the P2.2 CSP allowlist that would break the boot the moment the
// CSP is flipped from Report-Only to enforce.
//
// It cannot simply be deleted, though. `PasskeysWeb.registerWith()` runs for
// every web boot (it is emitted into Flutter's generated web_plugin_registrant,
// which cannot be opted out of) and calls `PasskeyAuthenticator.init()`
// *unconditionally* — its own "SDK not loaded" guard never fires, because
// reading a missing property returns undefined instead of throwing. With no
// global at all, plugin registration dies with
//   TypeError: Cannot read properties of undefined (reading 'init')
// and the Flutter view never mounts (verified: no flutter-view in the DOM, zero
// Supabase calls).
//
// So we satisfy the registration contract locally. `init()` is the only member
// touched at startup and is a no-op. Every other member throws a loud, explicit
// error: nothing in the app calls them today, and if a real passkey flow is ever
// added, it must fail visibly here rather than silently no-op.
//
// IF YOU EVER NEED REAL PASSKEYS: delete this stub and vendor the real bundle
// into web/ as a same-origin asset (do NOT re-add the github.com <script>), then
// re-check `script-src` in worker/index.js.
//
// Covered by BT-08 in docs/Forkast_Browser_Test_Suite.md.
(function () {
  'use strict';

  function unsupported(name) {
    return function () {
      throw new Error(
        'PasskeyAuthenticator.' +
          name +
          '() is not available: Forkast ships a stub for the transitive ' +
          'passkeys_web plugin and implements no passkey flow. See ' +
          'web/passkeys_stub.js.',
      );
    };
  }

  self.PasskeyAuthenticator = {
    // Called by PasskeysWeb.registerWith() on every boot. Must not throw.
    init: function () {},

    register: unsupported('register'),
    login: unsupported('login'),
    cancelCurrentAuthenticatorOperation: unsupported(
      'cancelCurrentAuthenticatorOperation',
    ),
    isUserVerifyingPlatformAuthenticatorAvailable: unsupported(
      'isUserVerifyingPlatformAuthenticatorAvailable',
    ),
    isConditionalMediationAvailable: unsupported(
      'isConditionalMediationAvailable',
    ),
    hasPasskeySupport: function () {
      return false;
    },
  };
})();
