import 'package:drift/drift.dart';

class ListManualItems extends Table {
  TextColumn get id => text()();
  TextColumn get shoppingListId => text()();
  TextColumn get householdId => text()();

  /// Catalog reference (FR-13 v0.7.1). When set, the item inherits the
  /// ingredient's reparto/unit and its quantity is aggregated with any
  /// generated/recurring row for the same ingredient. Null only for legacy
  /// free-text items created before the catalog-lookup flow.
  TextColumn get ingredientId => text().nullable()();
  TextColumn get name => text()();
  RealColumn get qty => real().nullable()();
  TextColumn get unit => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'list_manual_item';
}
