import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../core/captcha.dart';
import '../core/web_location.dart';
import 'database.dart';

/// Ensures an anonymous Supabase session. The first launch requires network;
/// afterwards, the session is persisted and startup works offline too.
///
/// **Human check (P1.3)**: with a Turnstile site key in the build, a device
/// with no session first goes to the captcha page (`core/captcha.dart`) and
/// comes back with a single-use token for `signInAnonymously`. The future of
/// that first call never completes: the page is navigating away. A device
/// that already has a session never sees the check (the refresh-token grant
/// is exempt from CAPTCHA), so this happens once per device.
///
/// A refused token throws [CaptchaFailedException]: the error screen offers
/// to take the check again ([restartCaptcha]).
Future<String> ensureAnonAuth() async {
  final auth = Supabase.instance.client.auth;
  final token = Uri.base.queryParameters[kCaptchaTokenParam];
  // Spent or not, a token never stays in the URL bar: a reload must not
  // resend it (single-use), and a link copied from the bar must not carry it.
  if (token != null) replaceUrlInBar(withoutCaptchaToken(Uri.base).toString());
  if (auth.currentSession == null) {
    switch (anonSignInStep(
      siteKey: AppConfig.turnstileSiteKey,
      isWeb: kIsWeb,
      token: token,
    )) {
      case AnonSignInStep.plain:
        await auth.signInAnonymously();
      case AnonSignInStep.goToCaptcha:
        restartCaptcha();
        return Completer<String>().future; // the page is leaving
      case AnonSignInStep.withToken:
        try {
          await auth.signInAnonymously(captchaToken: token);
        } on AuthException catch (e) {
          if (isCaptchaFailure(code: e.code, message: e.message)) {
            throw const CaptchaFailedException();
          }
          rethrow;
        }
    }
  }
  return auth.currentUser!.id;
}

/// Sends the device to the human-check page, keeping the app's own query
/// (e.g. a pairing `?code=`). Web only; a no-op on native.
void restartCaptcha() => replaceLocation(
    captchaPageUri(Uri.base, AppConfig.turnstileSiteKey).toString());

/// Supabase refused the anonymous sign-in's CAPTCHA token (expired after
/// 300 s, already used, or invalid). Not a [BootstrapException]: the error
/// screen shows its own message and a button that takes the check again.
class CaptchaFailedException implements Exception {
  const CaptchaFailedException();

  @override
  String toString() => 'captcha_failed';
}

/// Creates household + membership via the server-side `SECURITY DEFINER`
/// function `bootstrap_household()` (00006), consistent with the pairing flow
/// (00002). The RPC is idempotent: if the device already has a household on
/// the server, it returns the existing id without creating anything.
///
/// **Local-first check**: if sync has already delivered a membership row for
/// this device, it is returned immediately without network (offline-fast
/// path for every launch after the first).
///
/// **Offline fallback**: if the RPC fails due to network, a
/// [BootstrapException] is thrown so the caller can show an error and retry
/// on next app restart. The first launch always requires network (anonymous
/// sign-in), so this only triggers if the connection drops between auth and
/// the RPC call.
///
/// The household and membership rows are NOT written locally: they arrive on
/// the device via PowerSync sync (read), avoiding the RLS chicken-and-egg
/// that blocked the old local-insert approach.
///
/// **Closed gate** (migration 00034): when the owner has closed self-service
/// household creation, a device with no household gets a
/// [BootstrapClosedException] instead. It is not an error: the caller shows
/// the join screen, and the device gets in with a pairing code. A device that
/// already has a household never sees it: the local check above returns
/// first, and the server's idempotent path is not gated either.
///
/// [rpc] is a seam for tests; the app uses the Supabase client.
Future<String> ensureHousehold(
  AppDatabase db,
  String deviceId, {
  Future<dynamic> Function(String fn)? rpc,
}) async {
  final existing = await (db.select(db.memberships)
        ..where((m) => m.deviceId.equals(deviceId)))
      .getSingleOrNull();
  if (existing != null) return existing.householdId;

  try {
    final res = await (rpc ?? _supabaseRpc)('bootstrap_household');
    return res as String;
  } on PostgrestException catch (e) {
    if (e.message.contains('bootstrap_closed')) {
      throw const BootstrapClosedException();
    }
    if (e.message.contains('not_authenticated')) {
      throw BootstrapException(
        'Sessione non valida. Effettua nuovamente l\'accesso.',
      );
    }
    throw BootstrapException(
      'Errore dal server durante la creazione dell\'household: ${e.message}',
    );
  } on Exception {
    throw BootstrapException(
      'Impossibile contattare il server. '
      'Controlla la connessione e riavvia l\'app.',
    );
  }
}

Future<dynamic> _supabaseRpc(String fn) => Supabase.instance.client.rpc(fn);

class BootstrapException implements Exception {
  BootstrapException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The server refused to create a household because the owner closed the
/// bootstrap gate (migration 00034, `bootstrap_closed`). Deliberately NOT a
/// [BootstrapException]: that one ends on the startup error screen, this one
/// on the join screen, and a `catch` written for the first must not swallow
/// the second.
class BootstrapClosedException implements Exception {
  const BootstrapClosedException();

  @override
  String toString() => 'bootstrap_closed';
}
