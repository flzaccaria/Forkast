/// Politica del fallback di notifica (vedi `AppDatabase._listenPowerSyncStatus`).
///
/// Nato dal bug riprodotto da SM-16 il 04/08/2026: il throttle del fallback
/// **scartava** la notifica invece di rimandarla. `lastSyncedAt` veniva
/// aggiornato prima del controllo, quindi quel checkpoint non sarebbe più
/// stato notificato: su un device fermo (nessun altro checkpoint in arrivo)
/// la modifica dell'altro telefono restava invisibile **per sempre**, finché
/// non si ricaricava la pagina. È il "devo refreshare per vederlo".
library;

enum FallbackAction {
  /// Notifica subito tutte le tabelle.
  notifyNow,

  /// Troppo presto: ri-programma la notifica, NON scartarla.
  defer,
}

/// Decide cosa fare all'arrivo di un checkpoint (status con `lastSyncedAt`
/// nuovo).
///
/// - il **primo** sync notifica sempre e subito (BT-187: idrata gli stream
///   aperti prima del primo checkpoint);
/// - a **coda ferma** (`uploading == false`, cioè l'uso normale) si notifica
///   subito: il throttle esiste per proteggere il drenaggio della coda, non
///   per rallentare la reattività quando non c'è nulla da drenare;
/// - solo **durante l'upload** (es. le ~30k righe dell'import FR-36) si
///   limita a una notifica ogni [minGap] — e le eccedenti si RIMANDANO.
FallbackAction decideFallbackNotify({
  required bool isFirstSync,
  required bool uploading,
  required DateTime now,
  required DateTime? lastNotified,
  Duration minGap = const Duration(seconds: 30),
}) {
  if (isFirstSync) return FallbackAction.notifyNow;
  if (!uploading) return FallbackAction.notifyNow;
  if (lastNotified == null) return FallbackAction.notifyNow;
  if (now.difference(lastNotified) >= minGap) return FallbackAction.notifyNow;
  return FallbackAction.defer;
}
