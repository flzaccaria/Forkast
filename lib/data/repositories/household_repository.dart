import 'package:drift/drift.dart';

import '../database.dart';

/// Global household settings (FR-8/20): default guests, week start day.
/// Always filtered by household (ADR-005), local-first writes.
class HouseholdRepository {
  HouseholdRepository(this._db, this._householdId);

  final AppDatabase _db;
  final String _householdId;

  /// Emette `null` finché la riga household non è arrivata in sync-down.
  ///
  /// Non è un caso di bordo teorico: `ensureHousehold` non scrive household e
  /// membership in locale (le crea `bootstrap_household()` lato server e
  /// arrivano via sync), quindi al primo avvio esiste una finestra in cui
  /// l'`householdId` è valido ma la riga non c'è. `watchSingle()`/`getSingle()`
  /// lì sollevavano; `null` è la risposta onesta, e la UI mostra "—".
  Stream<Household?> watch() {
    return (_db.select(_db.households)
          ..where((h) => h.id.equals(_householdId)))
        .watchSingleOrNull();
  }

  Future<Household?> get() {
    return (_db.select(_db.households)
          ..where((h) => h.id.equals(_householdId)))
        .getSingleOrNull();
  }

  /// Default guests for new evenings (FR-8). Minimum 1.
  Future<void> setDefaultGuests(int guests) {
    return _write(HouseholdsCompanion(defaultGuests: Value(guests.clamp(1, 99))));
  }

  /// Week start day (FR-20), `DateTime.weekday` convention
  /// (1 = Monday … 7 = Sunday).
  Future<void> setWeekStartDay(int weekday) {
    return _write(HouseholdsCompanion(weekStartDay: Value(weekday)));
  }

  Future<void> _write(HouseholdsCompanion patch) {
    return (_db.update(_db.households)
          ..where((h) => h.id.equals(_householdId)))
        .write(patch.copyWith(updatedAt: Value(DateTime.now().toUtc())));
  }
}
