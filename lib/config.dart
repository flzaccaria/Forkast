/// Configurazione iniettata a compile-time via --dart-define.
///
/// Copy `env.example.json` to `env.json` (git-ignored), fill it in, then:
///   flutter run --dart-define-from-file=env.json
///
/// `SUPABASE_ANON_KEY` keeps its historical name but takes the publishable key
/// (`sb_publishable_…`): the legacy JWT-based `anon` key is disabled on the
/// owner's project (18/10/2026) and should not be used on a new one.
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const powersyncUrl = String.fromEnvironment('POWERSYNC_URL');
  static const appUrl = String.fromEnvironment('APP_URL');

  /// Cloudflare Turnstile site key (public). Set → the first anonymous
  /// sign-in goes through the human check (P1.3, `core/captcha.dart`).
  /// Empty → plain anonymous sign-in, as before. Ship the build that sets it
  /// BEFORE turning CAPTCHA on in Supabase: Supabase ignores the token while
  /// the protection is off, but refuses a sign-in without one once it is on.
  static const turnstileSiteKey = String.fromEnvironment('TURNSTILE_SITE_KEY');

  /// Sha del commit da cui è stata costruita la build (deploy.yml). Vuoto in
  /// locale: l'auto-update silente (`maybeAutoUpdate`) si disattiva da solo.
  static const buildId = String.fromEnvironment('APP_BUILD_ID');

  /// Numero di build monotono (= `git rev-list --count HEAD` al deploy):
  /// confrontabile a voce ("tu sei alla 158, lei alla 149").
  static const buildNumber = String.fromEnvironment('APP_BUILD_NUMBER');

  /// Data/ora UTC del deploy.
  static const buildDate = String.fromEnvironment('APP_BUILD_DATE');

  /// Etichetta leggibile della build: "#158 · 5b4b243 · 2026-08-04 16:42 UTC".
  /// In locale (nessun dart-define) vale "dev".
  static String get buildLabel {
    if (buildId.isEmpty) return 'dev';
    final shortSha = buildId.length > 7 ? buildId.substring(0, 7) : buildId;
    return [
      if (buildNumber.isNotEmpty) '#$buildNumber',
      shortSha,
      if (buildDate.isNotEmpty) buildDate,
    ].join(' · ');
  }

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty &&
      supabaseAnonKey.isNotEmpty &&
      powersyncUrl.isNotEmpty;
}
