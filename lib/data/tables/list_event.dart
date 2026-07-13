import 'package:drift/drift.dart';

/// Append-only audit log of the global shopping list (FR-34, v0.7.1).
///
/// Household-synced (both devices see the same history) so the couple can
/// coordinate ("did you already add the milk?"). Append-only: entries are
/// never updated — an undo produces a *new* event. Each row carries a
/// name/qty **snapshot** so it stays readable even if the referenced
/// ingredient is later deleted. Retention-capped (see ListRepository).
class ListEvents extends Table {
  TextColumn get id => text()();
  TextColumn get shoppingListId => text()();
  TextColumn get householdId => text()();

  /// `added` / `removed` (the columns also allow `checked`/`unchecked` for
  /// forward-compat, but the app only emits add/remove — automatic
  /// regeneration churn and check/uncheck are deliberately not logged).
  TextColumn get action => text()();

  /// Catalog reference, when the event concerns a catalog ingredient. Nullable
  /// for free-text manual items and for durability after ingredient deletion.
  TextColumn get ingredientId => text().nullable()();

  /// Snapshot of the item's name and quantity at event time.
  TextColumn get name => text()();
  RealColumn get qty => real().nullable()();
  TextColumn get unit => text().nullable()();

  /// Optional actor/device hint (unused in phase 1: anonymous per-device auth).
  TextColumn get device => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'list_event';
}
