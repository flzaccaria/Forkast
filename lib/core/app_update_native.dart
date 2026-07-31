/// Su iOS/Android non esiste un service worker che possa servire un bundle
/// vecchio: l'aggiornamento è quello dello store o della build installata.
/// L'azione è quindi nascosta dalla UI, non semplicemente inattiva.
bool get canForceAppUpdate => false;

Future<void> forceAppUpdate() async {}
