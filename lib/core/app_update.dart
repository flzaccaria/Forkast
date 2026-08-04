/// Forza il download dell'ultima versione dell'app.
///
/// Serve solo sul web, ed è lì che serve davvero: Forkast è una PWA, il service
/// worker di Flutter serve il bundle dalla cache, e una PWA aggiunta alla home
/// può continuare a eseguire un `main.dart.js` vecchio anche a deploy avvenuto.
/// Il sintomo è particolarmente insidioso perché **non assomiglia a un problema
/// di cache**: il server serve già gli asset nuovi, ma il codice che li legge
/// non è in esecuzione, quindi le funzionalità nuove semplicemente "non
/// esistono" — nessun errore, nessun avviso.
///
/// L'unica via d'uscita, finora, era il rituale manuale (DevTools → Service
/// Workers → Unregister → Clear site data → ricarica), impossibile da spiegare
/// su un telefono. Da qui è un pulsante in Impostazioni.
library;

export 'app_update_stub.dart'
    if (dart.library.io) 'app_update_native.dart'
    if (dart.library.js_interop) 'app_update_web.dart';
export 'auto_update_decision.dart' show UpdateCheckResult;
