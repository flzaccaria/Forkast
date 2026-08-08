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

/// Decide cosa fare all'arrivo di un checkpoint (status con un istante di
/// sincronizzazione nuovo — vedi [newestCheckpoint]).
///
/// - il **primo** sync notifica sempre e subito (BT-187: idrata gli stream
///   aperti prima del primo checkpoint);
/// - a **device fermo** (`busy == false`, cioè l'uso normale) si notifica
///   subito: il throttle esiste per proteggere le fasi di carico, non per
///   rallentare la reattività quando non c'è nulla da drenare;
/// - solo mentre il device è **occupato** si limita a una notifica ogni
///   [minGap] — e le eccedenti si RIMANDANO.
///
/// ⚠️ [busy] copre upload **e** download, e il download non è un dettaglio:
/// dal 04/08/2026 le sync rules hanno due bucket, e su un device appena
/// abbinato quello bulk (`dish_ingredient`, ~27.6k righe) scorre per minuti.
/// In quella finestra `uploading` è false, quindi con la sola condizione
/// sull'upload ogni checkpoint parziale notificherebbe TUTTE le tabelle,
/// rifacendo girare ogni `.watch()` aperto per l'intera durata dello stream —
/// cioè esattamente il carico "app impastata" per cui il throttle era nato.
FallbackAction decideFallbackNotify({
  required bool isFirstSync,
  required bool busy,
  required DateTime now,
  required DateTime? lastNotified,
  Duration minGap = const Duration(seconds: 30),
}) {
  if (isFirstSync) return FallbackAction.notifyNow;
  if (!busy) return FallbackAction.notifyNow;
  if (lastNotified == null) return FallbackAction.notifyNow;
  if (now.difference(lastNotified) >= minGap) return FallbackAction.notifyNow;
  return FallbackAction.defer;
}

/// Istante dell'ultimo checkpoint applicato, **completo o parziale**.
///
/// ⚠️ Non usare `SyncStatus.lastSyncedAt` da solo come segnale di "sono
/// arrivati dati": l'SDK lo documenta come *"time that a last sync has **fully**
/// completed"*, cioè avanza solo quando il ciclo si chiude su **tutte** le
/// priorità. Con le due bucket introdotte il 04/08/2026 un device appena
/// abbinato non ci arriva per minuti — finché il bucket bulk (priorità 3,
/// `dish_ingredient`) scorre, il sync completo non si chiude mai. I checkpoint
/// di priorità 1 (piano, piatti, ingredienti, lista: tutto ciò che la UI
/// mostra) intanto vengono applicati, ma `lastSyncedAt` resta fermo: il
/// fallback non scattava e le modifiche dell'altro device restavano invisibili
/// fino a un reload. È il "devo refreshare per vederlo" riprodotto da SM-16.
///
/// Si prende quindi il **massimo** fra il completo e i parziali. Deliberatamente
/// **agnostico rispetto al numero di priorità**: `powersync/sync-rules.yaml` è
/// la fonte di verità e oggi usa 1 e 3, ma può cambiare senza che questo codice
/// debba saperlo. Con [partials] vuota il risultato è [full], cioè il
/// comportamento precedente — nessuna regressione se l'SDK non popola gli
/// entry per priorità.
DateTime? newestCheckpoint(DateTime? full, Iterable<DateTime?> partials) {
  var best = full;
  for (final t in partials) {
    if (t == null) continue;
    if (best == null || t.isAfter(best)) best = t;
  }
  return best;
}
