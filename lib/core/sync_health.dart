/// Decisione pura del sync-watchdog (04/08/2026): quando forzare un
/// `disconnect()` + `connect()` della connessione PowerSync.
///
/// Il caso reale che questo risolve: dopo un redeploy dell'istanza PowerSync
/// gli stream aperti cadono con `ClientException: Failed to fetch`; l'SDK
/// ritenta con backoff crescente, e il client può restare per decine di
/// minuti "Forbundet" ma senza applicare checkpoint — finché un reload manuale
/// non resetta tutto. Il watchdog fa quel gesto da solo.
library;

/// Ritorna true se conviene resettare la connessione sync.
///
/// Regole:
/// - mai più spesso di [debounce] (default 2 min) dall'ultimo reset;
/// - mai se la connessione è sana ([connected] senza errori): il primo sync
///   lungo (download iniziale, `lastSyncedAt` ancora null) non va disturbato;
/// - mai durante un tentativo di connessione senza errori ([connecting]):
///   un handshake lento su rete povera non va interrotto e rifatto da capo;
/// - altrimenti (errore presente, o disconnessi) solo se l'ultimo checkpoint
///   applicato è assente o più vecchio di [staleAfter]: un errore transitorio
///   con sync recente si lascia al retry naturale dell'SDK.
bool shouldResetSync({
  required bool connected,
  required bool connecting,
  required bool hasError,
  required DateTime? lastSyncedAt,
  required DateTime now,
  DateTime? lastReset,
  Duration staleAfter = const Duration(minutes: 2),
  Duration debounce = const Duration(minutes: 2),
}) {
  if (lastReset != null && now.difference(lastReset) < debounce) return false;
  if ((connected || connecting) && !hasError) return false;
  return lastSyncedAt == null || now.difference(lastSyncedAt) > staleAfter;
}
