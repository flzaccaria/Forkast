/// Configurazione iniettata a compile-time via --dart-define.
///
/// Esempio:
///   flutter run \
///     --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///     --dart-define=SUPABASE_ANON_KEY=eyJ... \
///     --dart-define=POWERSYNC_URL=https://xxxx.powersync.journeyapps.com
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const powersyncUrl = String.fromEnvironment('POWERSYNC_URL');
  static const appUrl = String.fromEnvironment('APP_URL');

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
