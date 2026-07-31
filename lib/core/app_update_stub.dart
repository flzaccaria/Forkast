/// Nessuna piattaforma: vedi `app_update.dart`.
bool get canForceAppUpdate => false;

Future<void> forceAppUpdate() =>
    throw UnsupportedError('Platform not supported');
