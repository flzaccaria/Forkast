import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/powersync_schema.dart';
import 'package:forkast/data/repositories/ingredient_repository.dart';

/// Queries against the shape PowerSync actually gives the database.
///
/// Every PowerSync table is a VIEW over `ps_data__<table>(id, data)` whose
/// columns are `CAST(json_extract(data, '$.col') AS <type>)`, and every schema
/// index is an index on that expression. The other repository tests use real
/// columns, which hide the one thing that matters here: whether SQLite can use
/// the index at all. It cannot for a column on the right of a LEFT JOIN, and
/// that is how the ingredient usage count cost ~27 s of SQLite worker per run
/// on the web (93% of a ~5 min first launch, 29/09/2026).
///
/// The shape is rebuilt from [forkastSchema], so a new index or column is
/// covered without touching this file.
void main() {
  late AppDatabase db;
  late _SqlLog log;
  const householdId = 'hh-1';
  const now = '2026-09-29T10:00:00.000Z';

  Future<void> put(String table, String id, Map<String, Object?> data) =>
      db.customStatement('INSERT INTO "ps_data__$table"(id, data) VALUES (?, ?)',
          [id, jsonEncode(data)]);

  Future<void> addIngredient(String id, String name) => put('ingredient', id, {
        'household_id': householdId,
        'name': name,
        'unit': 'g',
        'is_qb': 0,
        'category': 'Dispensa',
        'rounding_kind': 'weight',
        'name_modified': 0,
        'always_in_list': 0,
        'created_at': now,
        'updated_at': now,
      });

  var nextRow = 0;
  Future<void> useIn(String dishId, String ingredientId) =>
      put('dish_ingredient', 'di-${nextRow++}', {
        'dish_id': dishId,
        'ingredient_id': ingredientId,
        'household_id': householdId,
        'qty_base4': 100,
        'created_at': now,
        'updated_at': now,
      });

  setUp(() async {
    log = _SqlLog();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(log));
    for (final t in forkastSchema.tables) {
      String expr(String col) =>
          "CAST(json_extract(data, '\$.$col') as ${t[col].type.sqlite})";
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
    }
  });

  tearDown(() async => db.close());

  /// `EXPLAIN QUERY PLAN` of the last query that read [table].
  Future<List<String>> planOfLastQueryOn(String table) async {
    final q = log.selects.lastWhere((s) => s.sql.contains('"$table"'));
    final rows = await db
        .customSelect('EXPLAIN QUERY PLAN ${q.sql}',
            variables: [for (final a in q.args) Variable(a)])
        .get();
    return [for (final r in rows) r.read<String>('detail')];
  }

  group('ingredient usage count (watchAllWithUsage)', () {
    late IngredientRepository repo;

    setUp(() async {
      repo = IngredientRepository(db, householdId);
      await addIngredient('ing-a', 'Aglio');
      await addIngredient('ing-b', 'Basilico');
      await addIngredient('ing-c', 'Cipolle');
      await useIn('dish-1', 'ing-a');
      await useIn('dish-2', 'ing-a');
      await useIn('dish-2', 'ing-c');
    });

    test('counts each ingredient, including the unused ones', () async {
      final rows = await repo.watchAllWithUsage().first;
      expect({for (final r in rows) r.ingredient.name: r.usageCount},
          {'Aglio': 2, 'Basilico': 0, 'Cipolle': 1});
      expect([for (final r in rows) r.ingredient.name],
          ['Aglio', 'Basilico', 'Cipolle']);
    });

    test('uses the ingredient_id index instead of scanning dish_ingredient',
        () async {
      await repo.watchAllWithUsage().first;
      final plan = await planOfLastQueryOn('dish_ingredient');

      expect(plan, isNot(contains(startsWith('SCAN ps_data__dish_ingredient'))),
          reason: 'a scan here runs once per ingredient: ~27 s on the web '
              'with the full recipe batch. Plan: $plan');
      expect(plan.join('\n'),
          contains('ps_data__dish_ingredient__dish_ingredient_ingredient'));
    });

    test('a new dish_ingredient row re-emits the count', () async {
      final seen = <int>[];
      final first = Completer<void>();
      final second = Completer<void>();
      final sub = repo.watchAllWithUsage().listen((rows) {
        seen.add(rows.firstWhere((r) => r.ingredient.id == 'ing-b').usageCount);
        if (seen.length == 1) first.complete();
        if (seen.length == 2) second.complete();
      });

      await first.future;
      await useIn('dish-3', 'ing-b');
      db.notifyUpdates({const TableUpdate('dish_ingredient')});
      await second.future.timeout(const Duration(seconds: 5));

      expect(seen, [0, 1]);
      await sub.cancel();
    });
  });
}

class _Select {
  _Select(this.sql, this.args);
  final String sql;
  final List<Object?> args;
}

/// Records every SELECT drift sends, so its plan can be inspected.
class _SqlLog extends QueryInterceptor {
  final selects = <_Select>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) {
    if (!statement.startsWith('EXPLAIN')) selects.add(_Select(statement, args));
    return super.runSelect(executor, statement, args);
  }
}
