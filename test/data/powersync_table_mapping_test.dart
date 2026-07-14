import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';

// Guards the PowerSync → drift notification bridge: an `updates` event carrying
// PowerSync's physical table name (`ps_data__ingredient`) must be translated to
// a drift TableUpdate on the *logical* table (`ingredient`), otherwise
// sync-down changes never invalidate the `.watch()` streams and the UI silently
// stops refreshing. See AppDatabase.mapPowerSyncTables + the fragile-bridge note
// in CLAUDE.md.
void main() {
  const known = {'ingredient', 'dish', 'plan_day', 'shopping_list'};

  test('ps_data__ingredient maps to TableUpdate(ingredient)', () {
    // regressione: sync-down non invalidava gli stream (prefisso ps_data__)
    final result =
        AppDatabase.mapPowerSyncTables({'ps_data__ingredient'}, known);
    expect(result, {const TableUpdate('ingredient')});
  });

  test('already-logical names pass through unchanged', () {
    // The SDK usually strips the prefix before emitting; the bridge must still
    // map the logical name.
    final result = AppDatabase.mapPowerSyncTables({'dish'}, known);
    expect(result, {const TableUpdate('dish')});
  });

  test('unknown / PowerSync-internal tables are dropped', () {
    final result = AppDatabase.mapPowerSyncTables(
      {'ps_data__ingredient', 'ps_oplog', 'ps_data__unknown_table'},
      known,
    );
    expect(result, {const TableUpdate('ingredient')});
  });

  test('maps a mixed batch of physical and logical names', () {
    final result = AppDatabase.mapPowerSyncTables(
      {'ps_data__ingredient', 'plan_day', 'ps_data__shopping_list'},
      known,
    );
    expect(result, {
      const TableUpdate('ingredient'),
      const TableUpdate('plan_day'),
      const TableUpdate('shopping_list'),
    });
  });

  test('empty event yields no updates', () {
    expect(AppDatabase.mapPowerSyncTables(const {}, known), isEmpty);
  });
}
