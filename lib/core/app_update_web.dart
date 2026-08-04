import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'auto_update_decision.dart';

bool get canForceAppUpdate => true;

const _kAttemptKey = 'forkast_autoupdate_target';

/// Deregistra i service worker, svuota la CacheStorage e ricarica.
///
/// I due passi servono entrambi e in quest'ordine: deregistrare il worker
/// toglie il controllo sulle richieste future, ma le risposte già memorizzate
/// restano in CacheStorage — un reload potrebbe ripescare da lì lo stesso
/// `main.dart.js` vecchio. Svuotare le cache senza deregistrare il worker è
/// altrettanto inutile, perché il worker le ricostruirebbe.
///
/// È l'equivalente programmatico di "Unregister + Clear site data" di DevTools,
/// che è l'unica procedura che risolve davvero il caso "il server ha il build
/// nuovo, il browser esegue quello vecchio".
Future<void> forceAppUpdate() async {
  final navigator = globalContext['navigator'] as JSObject?;

  // Guard offline: deregistrare i SW e svuotare la cache SENZA rete lascia la
  // PWA senza niente da servire al reload — schermo bianco finché la
  // connessione non torna. Peggio del problema che il bottone risolve. Se
  // `onLine` è false si esce senza toccare nulla: l'utente ci riprova con
  // rete. (`onLine == true` non garantisce la rete, ma false È garanzia di
  // assenza: l'unico caso che dobbiamo bloccare.)
  final onLine = (navigator?['onLine'] as JSBoolean?)?.toDart ?? true;
  if (!onLine) return;

  final sw = navigator?['serviceWorker'] as JSObject?;
  if (sw != null) {
    final regs =
        await (sw.callMethod('getRegistrations'.toJS) as JSPromise<JSArray<JSObject>>)
            .toDart;
    for (final reg in regs.toDart) {
      await (reg.callMethod('unregister'.toJS) as JSPromise).toDart;
    }
  }

  final caches = globalContext['caches'] as JSObject?;
  if (caches != null) {
    final keys =
        await (caches.callMethod('keys'.toJS) as JSPromise<JSArray<JSString>>)
            .toDart;
    for (final key in keys.toDart) {
      await (caches.callMethodVarArgs('delete'.toJS, <JSAny?>[key] ) as JSPromise)
          .toDart;
    }
  }

  (globalContext['location'] as JSObject).callMethod('reload'.toJS);
}

/// Legge lo sha pubblicato dal deploy (`/build_id.txt`, no-store). Null su
/// offline/errore/risposta non-ok: chi chiama tratta null come "non so".
Future<String?> _fetchServedBuildId() async {
  final navigator = globalContext['navigator'] as JSObject?;
  final onLine = (navigator?['onLine'] as JSBoolean?)?.toDart ?? true;
  if (!onLine) return null;
  try {
    final opts = JSObject();
    opts['cache'] = 'no-store'.toJS;
    final resp = await (globalContext.callMethodVarArgs(
            'fetch'.toJS, <JSAny?>['/build_id.txt'.toJS, opts])
        as JSPromise<JSObject>)
        .toDart;
    if (!((resp['ok'] as JSBoolean?)?.toDart ?? false)) return null;
    return (await (resp.callMethod('text'.toJS) as JSPromise<JSString>).toDart)
        .toDart
        .trim();
  } catch (_) {
    return null;
  }
}

JSObject? get _sessionStorage => globalContext['sessionStorage'] as JSObject?;

String? _attemptedTarget() =>
    (_sessionStorage?.callMethodVarArgs('getItem'.toJS, <JSAny?>[_kAttemptKey.toJS])
            as JSString?)
        ?.toDart;

void _markAttempt(String target) => _sessionStorage?.callMethodVarArgs(
    'setItem'.toJS, <JSAny?>[_kAttemptKey.toJS, target.toJS]);

void _clearAttempt() => _sessionStorage
    ?.callMethodVarArgs('removeItem'.toJS, <JSAny?>[_kAttemptKey.toJS]);

/// Auto-update silente a cold start: confronta lo sha compilato nell'app con
/// `/build_id.txt` pubblicato dal deploy e, se diversi, esegue
/// [forceAppUpdate] da solo. La decisione (incluso l'anti-loop) è in
/// [decideAutoUpdate], pura e testata; il marcatore del tentativo vive in
/// sessionStorage, che sopravvive al reload dello stesso tab ma non tiene in
/// ostaggio i lanci futuri.
///
/// Ogni errore (offline, timeout, risposta strana) esce in silenzio: è
/// un'ottimizzazione, non un gate — l'app deve partire anche senza rete.
Future<void> maybeAutoUpdate(String runningBuildId) async {
  if (runningBuildId.isEmpty) return;
  final served = await _fetchServedBuildId();
  if (served == null) return;

  switch (decideAutoUpdate(
    running: runningBuildId,
    served: served,
    attemptedTarget: _attemptedTarget(),
  )) {
    case AutoUpdateDecision.upToDate:
      _clearAttempt();
    case AutoUpdateDecision.skip:
      break;
    case AutoUpdateDecision.update:
      _markAttempt(served);
      await forceAppUpdate();
  }
}

/// Controllo manuale dalla riga "Versione build": come [maybeAutoUpdate] ma
/// IGNORA l'anti-loop (l'intento esplicito dell'utente ritenta sempre) e
/// riferisce l'esito invece di restare silenzioso.
Future<UpdateCheckResult> checkForUpdate(String runningBuildId) async {
  if (runningBuildId.isEmpty) return UpdateCheckResult.unavailable;
  final served = await _fetchServedBuildId();
  if (served == null) return UpdateCheckResult.unavailable;

  switch (decideAutoUpdate(running: runningBuildId, served: served)) {
    case AutoUpdateDecision.upToDate:
      _clearAttempt();
      return UpdateCheckResult.upToDate;
    case AutoUpdateDecision.skip:
      // Risposta sospetta (non è uno sha): mai agire su quella.
      return UpdateCheckResult.unavailable;
    case AutoUpdateDecision.update:
      _markAttempt(served);
      await forceAppUpdate();
      return UpdateCheckResult.updating;
  }
}
