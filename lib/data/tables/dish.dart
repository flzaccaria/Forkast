import 'package:drift/drift.dart';

@DataClassName('Dish')
class Dishes extends Table {
  TextColumn get id => text()();
  TextColumn get householdId => text()();
  TextColumn get name => text()();
  TextColumn get difficulty => text().nullable()();
  TextColumn get timeEstimate => text().nullable()();
  TextColumn get recipeUrl => text().nullable()();

  /// Short slug of the recipe's source site/collection (FR-35), e.g.
  /// `giallozafferano`. Free text on purpose — the vocabulary in
  /// `lib/core/recipe_source.dart` is controlled but extensible, so a new
  /// source never needs a migration.
  TextColumn get recipeSource => text().nullable()();
  TextColumn get seedKey => text().nullable()();
  BoolColumn get nameModified => boolean().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'dish';
}
