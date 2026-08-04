import 'auto_update_decision.dart';

/// Su iOS/Android non esiste un service worker che possa servire un bundle
/// vecchio: l'aggiornamento è quello dello store o della build installata.
/// L'azione è quindi nascosta dalla UI, non semplicemente inattiva.
bool get canForceAppUpdate => false;

Future<void> forceAppUpdate() async {}

/// Solo web: su nativo non c'è service worker, quindi niente da aggiornare.
Future<void> maybeAutoUpdate(String runningBuildId) async {}

Future<UpdateCheckResult> checkForUpdate(String runningBuildId) async =>
    UpdateCheckResult.unavailable;
