/// Decisione pura dell'auto-update silente (scelta di prodotto 04/08/2026):
/// a cold start l'app confronta lo sha della build in esecuzione
/// (`AppConfig.buildId`, iniettato dal deploy) con quello pubblicato
/// (`/build_id.txt`, scritto dallo stesso deploy) e, se diversi, esegue da
/// sola `forceAppUpdate()`. Una PWA ferma a una build vecchia è il guasto più
/// costoso da diagnosticare che quest'app abbia avuto (telefono fermo al
/// 24.07 con sync "rotta": era solo il bundle stantio).
library;

/// Esito del controllo aggiornamenti MANUALE (riga "Versione build" in
/// Impostazioni). A differenza dell'auto-update silente, il controllo manuale
/// IGNORA l'anti-loop: un tap dell'utente è intento esplicito e ritenta
/// sempre — è la scialuppa quando un tentativo automatico è stato soppresso.
enum UpdateCheckResult {
  /// La build in esecuzione è quella pubblicata.
  upToDate,

  /// Trovata una build nuova: l'aggiornamento è partito (l'app si ricarica).
  updating,

  /// Impossibile controllare (offline, risposta sospetta, o piattaforma
  /// senza service worker).
  unavailable,
}

enum AutoUpdateDecision {
  /// La build servita coincide con quella in esecuzione: pulire l'eventuale
  /// marcatore anti-loop e non fare nulla.
  upToDate,

  /// Non fare nulla (config assente, risposta sospetta, o target già tentato).
  skip,

  /// Build nuova mai tentata: eseguire l'aggiornamento forzato.
  update,
}

/// [running] = sha compilato nell'app; [served] = contenuto di
/// `/build_id.txt`; [attemptedTarget] = sha dell'ultimo tentativo (persistito
/// in sessionStorage, sopravvive al reload dello stesso tab).
///
/// L'anti-loop è essenziale: se dopo un `forceAppUpdate()` lo sha ancora non
/// coincide (es. cache edge incoerente), senza marcatore l'app ricaricherebbe
/// all'infinito.
AutoUpdateDecision decideAutoUpdate({
  required String running,
  required String? served,
  String? attemptedTarget,
}) {
  if (running.isEmpty) return AutoUpdateDecision.skip;
  final s = served?.trim() ?? '';
  // Uno sha git (7..64 hex). Qualsiasi altra cosa è una risposta inattesa —
  // tipicamente una pagina HTML di errore servita al posto del file: mai
  // agire su quella.
  if (!RegExp(r'^[0-9a-fA-F]{7,64}$').hasMatch(s)) {
    return AutoUpdateDecision.skip;
  }
  if (s == running) return AutoUpdateDecision.upToDate;
  if (s == attemptedTarget) return AutoUpdateDecision.skip;
  return AutoUpdateDecision.update;
}
