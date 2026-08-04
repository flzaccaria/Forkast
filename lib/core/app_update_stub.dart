import 'auto_update_decision.dart';

/// Nessuna piattaforma: vedi `app_update.dart`.
bool get canForceAppUpdate => false;

Future<void> forceAppUpdate() =>
    throw UnsupportedError('Platform not supported');

/// Solo web: altrove non c'è service worker, quindi niente da aggiornare.
Future<void> maybeAutoUpdate(String runningBuildId) async {}

Future<UpdateCheckResult> checkForUpdate(String runningBuildId) async =>
    UpdateCheckResult.unavailable;
