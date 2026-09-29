import 'package:drift/drift.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/powersync_schema.dart';

/// Gives an in-memory database the shape PowerSync gives the real one.
///
/// Every table in [forkastSchema] becomes a VIEW over
/// `ps_data__<table>(id, data)` whose columns are
/// `CAST(json_extract(data, '$.col') AS <type>)`, and every schema index an
/// index on that expression — which is what decides whether SQLite can use it.
/// `INSTEAD OF` triggers make the views writable, so repositories run against
/// it unchanged.
///
/// The ordinary repository tests use real columns and cannot see a query plan
/// problem: the LEFT JOIN that could not use an expression index cost ~27 s per
/// run on the web and was invisible there (29/09/2026).
Future<void> createPowerSyncShape(AppDatabase db) async {
  for (final t in forkastSchema.tables) {
    String expr(String col) =>
        "CAST(json_extract(data, '\$.$col') as ${t[col].type.sqlite})";
    final data = 'json_object(${[
      for (final c in t.columns) "'${c.name}', NEW.\"${c.name}\""
    ].join(', ')})';

    await db.customStatement('CREATE TABLE "${t.internalName}" '
        '(id TEXT PRIMARY KEY NOT NULL, data TEXT)');
    final names = ['"id"', for (final c in t.columns) '"${c.name}"'];
    final values = ['id', for (final c in t.columns) expr(c.name)];
    await db.customStatement('CREATE VIEW "${t.viewName}"(${names.join(', ')}) '
        'AS SELECT ${values.join(', ')} FROM "${t.internalName}"');
    for (final index in t.indexes) {
      final cols = index.columns.map((c) => expr(c.column)).join(', ');
      await db.customStatement(
          'CREATE INDEX "${index.fullName(t)}" ON "${t.internalName}"($cols)');
    }

    await db.customStatement(
        'CREATE TRIGGER "ps_insert_${t.name}" INSTEAD OF INSERT ON "${t.viewName}" '
        'BEGIN INSERT INTO "${t.internalName}"(id, data) VALUES (NEW.id, $data); END');
    await db.customStatement(
        'CREATE TRIGGER "ps_update_${t.name}" INSTEAD OF UPDATE ON "${t.viewName}" '
        'BEGIN UPDATE "${t.internalName}" SET data = $data WHERE id = OLD.id; END');
    await db.customStatement(
        'CREATE TRIGGER "ps_delete_${t.name}" INSTEAD OF DELETE ON "${t.viewName}" '
        'BEGIN DELETE FROM "${t.internalName}" WHERE id = OLD.id; END');
  }
}

/// One SELECT drift sent, with its arguments.
class RecordedSelect {
  RecordedSelect(this.sql, this.args);
  final String sql;
  final List<Object?> args;
}

/// Records every SELECT drift sends, so its plan can be inspected.
class SelectLog extends QueryInterceptor {
  final selects = <RecordedSelect>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (!statement.startsWith('EXPLAIN')) {
      selects.add(RecordedSelect(statement, args));
    }
    return super.runSelect(executor, statement, args);
  }
}

/// `EXPLAIN QUERY PLAN` details of [select].
Future<List<String>> queryPlan(AppDatabase db, RecordedSelect select) async {
  final rows = await db
      .customSelect('EXPLAIN QUERY PLAN ${select.sql}',
          variables: [for (final a in select.args) Variable(a)])
      .get();
  return [for (final r in rows) r.read<String>('detail')];
}
