import 'package:drift/drift.dart';

/// Global shopping list, one row per household (FR-10 v0.7.1). No longer
/// scoped by week: `plan_hash` is the fingerprint over all future plan days
/// (date ≥ today), so the same list aggregates every upcoming dinner.
class ShoppingLists extends Table {
  TextColumn get id => text()();
  TextColumn get householdId => text()();
  DateTimeColumn get generatedAt => dateTime()();
  TextColumn get planHash => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'shopping_list';
}
