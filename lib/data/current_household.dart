/// Household attivo del device, visibile al connector di upload.
///
/// Il connector (`SupabaseConnector`) gira fuori dall'albero dei widget e non
/// può leggere `AppScope`; questo holder statico è il ponte minimo. Viene
/// scritto in due soli punti: al bootstrap (main.dart) e al cambio household
/// dopo un pairing (`onHouseholdChanged`).
///
/// Serve allo skip client-side degli upload condannati (04/08/2026): dopo un
/// pairing, le righe che la catena di seed aveva accodato per l'household di
/// bootstrap — che il redeem ha CANCELLATO dal server — venivano respinte una
/// a una (FK), e il fallback per-riga del connector le scontava con ~una
/// richiesta HTTP ciascuna: con l'import FR-36 in coda, ore di "Upload in
/// corso" che bloccavano anche l'applicazione dei download. Conoscere
/// l'household corrente permette di scartarle localmente, a costo zero.
class CurrentHousehold {
  CurrentHousehold._();

  /// Null solo prima del bootstrap (nessun upload possibile a quel punto).
  static String? id;
}
