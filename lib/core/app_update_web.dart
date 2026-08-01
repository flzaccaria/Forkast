import 'dart:js_interop';
import 'dart:js_interop_unsafe';

bool get canForceAppUpdate => true;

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
