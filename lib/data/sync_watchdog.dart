import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:powersync/powersync.dart';

import '../core/sync_health.dart';
import 'powersync_connector.dart';

/// Watchdog della connessione sync (04/08/2026).
///
/// Dopo un redeploy dell'istanza PowerSync (o un buco di rete prolungato) gli
/// stream cadono e l'SDK ritenta con backoff crescente: il client può restare
/// a lungo "connesso" ma senza applicare checkpoint, e fin qui l'unico rimedio
/// era un reload manuale ("Aggiorna l'app" lo faceva per effetto collaterale).
/// Questo watchdog osserva lo stato e, quando [shouldResetSync] lo decide, fa
/// `disconnect()` + `connect()` — reset del backoff, credenziali rilette
/// (utile anche al rientro da >1h di background, quando il JWT è scaduto).
///
/// Trigger: un tick periodico da 60 s e il ritorno in foreground
/// (`AppLifecycleState.resumed`). La logica di decisione è pura e testata in
/// `sync_health_test`.
class SyncWatchdog with WidgetsBindingObserver {
  SyncWatchdog(this._powerSync);

  final PowerSyncDatabase _powerSync;
  Timer? _timer;
  DateTime? _lastReset;
  bool _resetting = false;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _check());
  }

  void stop() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (_resetting) return;
    final s = _powerSync.currentStatus;
    final now = DateTime.now();
    if (!shouldResetSync(
      connected: s.connected,
      connecting: s.connecting,
      hasError: s.downloadError != null || s.uploadError != null,
      lastSyncedAt: s.lastSyncedAt,
      now: now,
      lastReset: _lastReset,
    )) {
      return;
    }
    _lastReset = now;
    _resetting = true;
    debugPrint('SyncWatchdog: reset della connessione sync');
    try {
      await _powerSync.disconnect();
      await _powerSync.connect(connector: SupabaseConnector());
    } catch (e) {
      // Niente rete o istanza giù: il prossimo tick riprova (debounced).
      debugPrint('SyncWatchdog: reset fallito: $e');
    } finally {
      _resetting = false;
    }
  }
}
