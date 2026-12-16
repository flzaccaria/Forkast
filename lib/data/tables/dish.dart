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
  /// `ricette-di-mamma`. Free text on purpose — the vocabulary in
  /// `lib/core/recipe_source.dart` is controlled but extensible, so a new
  /// source never needs a migration.
  TextColumn get recipeSource => text().nullable()();

  /// Starred by the household (FR-41, migration 00029). Synced. Nullable like
  /// every PowerSync column: rows that never set it (the FR-36 import) read
  /// null, which means "not a favorite".
  BoolColumn get isFavorite => boolean().nullable()();
  TextColumn get seedKey => text().nullable()();
  BoolColumn get nameModified => boolean().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'dish';
}
