/// Diagnostica in memoria della catena "scrittura → notifica → ri-query →
/// schermo", esposta in Impostazioni → Sincronizzazione.
///
/// Perché esiste: il 10/08/2026 SM-16 ha isolato un guasto che gli artefatti
/// del run non riescono a spiegare — il device **che ha scritto** un
/// ingrediente non lo vede nel proprio catalogo per oltre 60 s, e un reload lo
/// mostra. Sappiamo che la riga è in SQLite (il reload la trova) e che lo
/// stream non l'ha mostrata, ma non sappiamo **dove** si spezza la catena, e i
/// tre punti in cui può spezzarsi hanno cause e fix completamente diversi:
///
///  1. l'evento non arriva proprio da PowerSync (`db.updates` muto);
///  2. arriva, ma la ri-query di drift non parte (invalidazione persa);
///  3. parte, ma torna dati stantii (problema di snapshot/connessione in lettura).
///
/// ⚠️ **`debugPrint` non raggiunge la console in una build web release**
/// (verificato, vedi CLAUDE.md): una diagnostica basata sui log sarebbe muta
/// proprio dove serve. Perciò questi contatori vivono in una **superficie UI**.
/// E non è una scelta solo per gli umani: `diagnosticaRiga` in
/// `test/browser/pairing.spec.ts` stampa già il pannello Sincronizzazione nel
/// messaggio di fallimento, quindi al prossimo run rosso i tre numeri sono nel
/// messaggio, senza dover riprodurre niente a mano.
///
/// Tutto volatile: niente DB, niente sync, azzerato a ogni avvio. Nessun dato
/// personale — solo conteggi e nomi di tabella (ADR-008).
library;

class SyncDiagnostics {
  SyncDiagnostics._();

  static final SyncDiagnostics instance = SyncDiagnostics._();

  /// Eventi ricevuti dal bridge `PowerSyncDatabase.updates` → `notifyUpdates`.
  int bridgeEvents = 0;
  DateTime? lastBridgeAt;

  /// Tabelle dell'ultimo evento di bridge (troncate: serve il nome, non l'elenco).
  String lastBridgeTables = '';

  /// Eventi di bridge che includevano `ingredient`: è la tabella su cui SM-16
  /// fallisce, e distinguerla dal totale evita di leggere "il bridge vive"
  /// come "il bridge ha notificato la tabella giusta".
  int bridgeIngredientEvents = 0;
  DateTime? lastBridgeIngredientAt;

  /// Notifiche forzate dal fallback su `statusStream` (tutte le tabelle).
  int fallbackNotifies = 0;
  DateTime? lastFallbackAt;

  /// Emissioni effettivamente arrivate allo StreamBuilder del catalogo
  /// ingredienti, con il numero di righe dell'ultima: è l'unico punto che
  /// dice se la ri-query è arrivata **allo schermo** e con quali dati.
  int ingredientEmissions = 0;
  DateTime? lastIngredientEmissionAt;
  int lastIngredientRowCount = -1;

  void recordBridge(Iterable<String> tables) {
    final names = tables.toList();
    bridgeEvents++;
    lastBridgeAt = DateTime.now();
    lastBridgeTables = names.take(4).join(',');
    if (names.length > 4) lastBridgeTables += '…';
    if (names.contains('ingredient')) {
      bridgeIngredientEvents++;
      lastBridgeIngredientAt = DateTime.now();
    }
  }

  void recordFallback() {
    fallbackNotifies++;
    lastFallbackAt = DateTime.now();
  }

  void recordIngredientEmission(int rowCount) {
    ingredientEmissions++;
    lastIngredientEmissionAt = DateTime.now();
    lastIngredientRowCount = rowCount;
  }

  /// "quanto tempo fa", non l'ora del muro.
  ///
  /// ⚠️ Deliberato: un `hh:mm:ss` obbliga chi legge — umano o test — a
  /// confrontarlo con un altro orologio, e i due non coincidono (l'app formatta
  /// in ora locale, il runner CI gira in UTC). Al primo run con la diagnostica
  /// (10/08/2026) è servito esattamente questo dato — "lo stream ha ri-emesso
  /// **1 s fa**" — per stabilire che la UI era viva; con l'ora assoluta la
  /// deduzione dipendeva da un fuso che nessuno aveva verificato.
  static String _ago(DateTime? t) {
    if (t == null) return 'mai';
    return '${DateTime.now().difference(t).inSeconds}s fa';
  }

  /// Riga unica, compatta, pensata per essere letta d'un fiato in un messaggio
  /// di fallimento. L'ordine segue la catena: bridge → fallback → schermo.
  /// Il formato è anche PARSATO da `diagnosticaRiga` (SM-16) per emettere un
  /// verdetto: cambiandolo, aggiorna anche la regexp lì.
  String get summary =>
      'Bridge $bridgeEvents (ing $bridgeIngredientEvents, ult ${_ago(lastBridgeIngredientAt)}'
      '${lastBridgeTables.isEmpty ? '' : ' [$lastBridgeTables]'}) · '
      'Fallback $fallbackNotifies (ult ${_ago(lastFallbackAt)}) · '
      'Catalogo $ingredientEmissions emissioni '
      '(ult ${_ago(lastIngredientEmissionAt)}, $lastIngredientRowCount righe)';
}
