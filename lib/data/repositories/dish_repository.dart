import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/recipe_source.dart';
import '../../core/week.dart';
import '../../core/what_can_i_make.dart';
import '../database.dart';

/// A dish with its resolved tags, for display in the catalog list.
class DishWithTags {
  DishWithTags({required this.dish, required this.tags});

  final Dish dish;
  final List<Tag> tags;
}

/// A dish with tags and the date it was last planned (FR-24).
class DishWithLastPlanned {
  DishWithLastPlanned({
    required this.dish,
    required this.tags,
    this.lastPlannedDate,
  });

  final Dish dish;
  final List<Tag> tags;
  final DateTime? lastPlannedDate;
}

/// An ingredient row of a dish with its catalog entry, for read-only display
/// (dish detail, FR-40). `qtyBase4` is null for "quanto basta" ingredients.
class DishIngredientLine {
  DishIngredientLine({required this.ingredient, required this.qtyBase4});

  final Ingredient ingredient;
  final double? qtyBase4;
}

/// An ingredient row while editing a dish.
/// `qtyBase4` is null for "quanto basta" ingredients.
class DishIngredientDraft {
  DishIngredientDraft({
    required this.ingredientId,
    required this.qtyBase4,
  });

  final String ingredientId;
  final double? qtyBase4;
}

/// Access to the dish catalog and its ingredient rows.
/// Filtered by household (ADR-005), client-side UUIDs (ADR-003).
class DishRepository {
  DishRepository(this._db, this._householdId);

  final AppDatabase _db;
  final String _householdId;

  static const _uuid = Uuid();

  /// Dish catalog ordered by name, filterable by text, tag, difficulty, time
  /// estimate and recipe source (FR-15, FR-35).
  Stream<List<Dish>> watchAll({
    String query = '',
    String? tagId,
    String? difficulty,
    String? timeEstimate,
    String? recipeSource,
  }) {
    final q = _db.select(_db.dishes)
      ..where((d) => d.householdId.equals(_householdId))
      ..orderBy([(d) => OrderingTerm(expression: d.name)]);
    if (query.trim().isNotEmpty) {
      q.where((d) => d.name.lower().contains(query.trim().toLowerCase()));
    }
    if (tagId != null) {
      final tagged = _db.selectOnly(_db.dishTags)
        ..addColumns([_db.dishTags.dishId])
        ..where(_db.dishTags.tagId.equals(tagId));
      q.where((d) => d.id.isInQuery(tagged));
    }
    if (difficulty != null) {
      q.where((d) => d.difficulty.equals(difficulty));
    }
    if (timeEstimate != null) {
      q.where((d) => d.timeEstimate.equals(timeEstimate));
    }
    if (recipeSource != null) {
      q.where((d) => d.recipeSource.equals(recipeSource));
    }
    return q.watch();
  }

  /// Distinct non-empty `recipe_source` values present in the catalog (FR-35),
  /// ordered by [compareRecipeSources]. Feeds the catalog's source filter, so a
  /// site that is not in the curated vocabulary still shows up as soon as one
  /// dish carries it — no migration, no code change.
  Stream<List<String>> watchDistinctSources() {
    final q = _db.selectOnly(_db.dishes, distinct: true)
      ..addColumns([_db.dishes.recipeSource])
      ..where(_db.dishes.householdId.equals(_householdId) &
          _db.dishes.recipeSource.isNotNull());
    return q.watch().map((rows) {
      final sources = rows
          .map((r) => r.read(_db.dishes.recipeSource))
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList()
        ..sort(compareRecipeSources);
      return sources;
    });
  }

  /// Dishes with their resolved tags for the catalog list view.
  ///
  /// Combines two drift `.watch()` streams (dishes + tags) with
  /// combineLatest semantics: emits whenever either stream fires,
  /// using the latest value from each.
  Stream<List<DishWithTags>> watchAllWithTags({
    String query = '',
    String? tagId,
    String? difficulty,
    String? timeEstimate,
    String? recipeSource,
  }) {
    final dishStream = watchAll(
      query: query,
      tagId: tagId,
      difficulty: difficulty,
      timeEstimate: timeEstimate,
      recipeSource: recipeSource,
    );
    final tagTable = _db.tags;
    final dtTable = _db.dishTags;
    final tagMapStream = (_db.select(dtTable).join([
      innerJoin(tagTable, tagTable.id.equalsExp(dtTable.tagId)),
    ])
          ..where(dtTable.householdId.equals(_householdId)))
        .watch()
        .map((rows) {
      final map = <String, List<Tag>>{};
      for (final row in rows) {
        final dt = row.readTable(dtTable);
        final tag = row.readTable(tagTable);
        (map[dt.dishId] ??= []).add(tag);
      }
      return map;
    });

    List<Dish>? lastDishes;
    Map<String, List<Tag>>? lastTags;
    StreamSubscription<List<Dish>>? dishSub;
    StreamSubscription<Map<String, List<Tag>>>? tagSub;
    late StreamController<List<DishWithTags>> controller;

    List<DishWithTags> combine() => lastDishes!
        .map((d) => DishWithTags(dish: d, tags: lastTags![d.id] ?? const []))
        .toList();

    controller = StreamController<List<DishWithTags>>(
      onListen: () {
        dishSub = dishStream.listen(
          (dishes) {
            lastDishes = dishes;
            if (lastTags != null) controller.add(combine());
          },
          onError: controller.addError,
        );
        tagSub = tagMapStream.listen(
          (tags) {
            lastTags = tags;
            if (lastDishes != null) controller.add(combine());
          },
          onError: controller.addError,
        );
      },
      onCancel: () {
        dishSub?.cancel();
        tagSub?.cancel();
      },
    );

    return controller.stream;
  }

  /// Last-planned date for each dish (FR-24). Returns a map of dishId to
  /// the Monday of the most recent past ISO week where the dish appears.
  /// Dishes never planned (or only in the future) are absent from the map.
  Stream<Map<String, DateTime>> watchLastPlannedMap() {
    final now = DateTime.now();
    final cy = isoWeekYear(now);
    final cw = isoWeekNumber(now);
    return _db.customSelect(
      'SELECT pdd.dish_id AS dish_id, '
      'MAX(wp.year * 100 + wp.week) AS last_yw '
      'FROM plan_day_dish pdd '
      'JOIN plan_day pd ON pd.id = pdd.plan_day_id '
      'JOIN week_plan wp ON wp.id = pd.week_plan_id '
      'WHERE wp.household_id = ? '
      'AND (wp.year < ? OR (wp.year = ? AND wp.week <= ?)) '
      'GROUP BY pdd.dish_id',
      variables: [
        Variable.withString(_householdId),
        Variable.withInt(cy),
        Variable.withInt(cy),
        Variable.withInt(cw),
      ],
      readsFrom: {_db.planDayDishes, _db.planDays, _db.weekPlans},
    ).watch().map((rows) {
      final map = <String, DateTime>{};
      for (final r in rows) {
        final dishId = r.read<String>('dish_id');
        final yw = r.read<int>('last_yw');
        final year = yw ~/ 100;
        final week = yw % 100;
        map[dishId] = dateOfIsoWeek(year, week, DateTime.monday);
      }
      return map;
    });
  }

  /// Dishes with tags and last-planned date. Combines three streams.
  Stream<List<DishWithLastPlanned>> watchAllWithTagsAndLastPlanned({
    String query = '',
    String? tagId,
    String? difficulty,
    String? timeEstimate,
    String? recipeSource,
  }) {
    final dishTagStream = watchAllWithTags(
      query: query,
      tagId: tagId,
      difficulty: difficulty,
      timeEstimate: timeEstimate,
      recipeSource: recipeSource,
    );
    final lastPlannedStream = watchLastPlannedMap();

    List<DishWithTags>? lastDishes;
    Map<String, DateTime>? lastMap;
    StreamSubscription<List<DishWithTags>>? dishSub;
    StreamSubscription<Map<String, DateTime>>? mapSub;
    late StreamController<List<DishWithLastPlanned>> controller;

    List<DishWithLastPlanned> combine() => lastDishes!
        .map((dt) => DishWithLastPlanned(
              dish: dt.dish,
              tags: dt.tags,
              lastPlannedDate: lastMap![dt.dish.id],
            ))
        .toList();

    controller = StreamController<List<DishWithLastPlanned>>(
      onListen: () {
        dishSub = dishTagStream.listen(
          (dishes) {
            lastDishes = dishes;
            if (lastMap != null) controller.add(combine());
          },
          onError: controller.addError,
        );
        mapSub = lastPlannedStream.listen(
          (map) {
            lastMap = map;
            if (lastDishes != null) controller.add(combine());
          },
          onError: controller.addError,
        );
      },
      onCancel: () {
        dishSub?.cancel();
        mapSub?.cancel();
      },
    );
    return controller.stream;
  }

  /// Index for "Cosa posso fare?" (FR-38): every `dish_ingredient` row of the
  /// household with its ingredient's q.b. flag, in ONE query. [CoverageIndex]
  /// drops the q.b. rows (FR-38.3); a selection change is then ranked in
  /// memory by `rankByCoverage`, never with a query per tap.
  ///
  /// Two ids and a flag per row, nothing else: with the FR-36 batch this is
  /// ~27.6k rows, and on web every row crosses the SQLite worker boundary.
  /// Subscribe only while the mode is open — at startup the catalog tab is
  /// warmed up late on purpose (`app_shell`), and this join must not undo it.
  ///
  /// The q.b. rows are dropped in SQL, against the small set of the catalog's
  /// non-q.b. ids (`IN`, evaluated once), instead of joining every one of the
  /// ~42k rows to its ingredient: 74 → 55 ms natively and ~20% fewer rows
  /// across the worker boundary (29/09/2026). Same semantics as the inner join
  /// it replaces: a row whose ingredient hasn't synced yet is still left out.
  Stream<CoverageIndex> watchCoverageIndex() {
    final di = _db.dishIngredients;
    final ing = _db.ingredients;
    final comparable = _db.selectOnly(ing)
      ..addColumns([ing.id])
      // PowerSync columns have no NOT NULL: an unset flag reads as "not q.b.".
      ..where(ing.householdId.equals(_householdId) & ing.isQb.isNotValue(true));
    final query = _db.selectOnly(di)
      ..addColumns([di.dishId, di.ingredientId])
      ..where(di.householdId.equals(_householdId) &
          di.ingredientId.isInQuery(comparable));
    return query.watch().map((rows) => CoverageIndex.fromRows(rows.map(
          (r) => CoverageIndexRow(
            dishId: r.read(di.dishId)!,
            ingredientId: r.read(di.ingredientId)!,
            isQb: false,
          ),
        )));
  }

  /// One dish, reactive (dish detail, FR-40). Household-scoped: an id from
  /// another household reads as absent.
  Stream<Dish?> watchDish(String dishId) {
    return (_db.select(_db.dishes)
          ..where(
              (d) => d.id.equals(dishId) & d.householdId.equals(_householdId)))
        .watchSingleOrNull();
  }

  /// A dish's ingredient rows joined to their catalog entries (FR-40). The
  /// WHERE on `dish_id` drives the query, so it uses PowerSync's
  /// `dish_ingredient_dish` index (see `powersync_query_plan_test`). Inner
  /// join: a row whose ingredient hasn't synced yet is left out, like the
  /// coverage index does.
  Stream<List<DishIngredientLine>> watchIngredientLines(String dishId) {
    final di = _db.dishIngredients;
    final ing = _db.ingredients;
    final query = _db.select(di).join([
      innerJoin(ing, ing.id.equalsExp(di.ingredientId)),
    ])
      ..where(di.dishId.equals(dishId) & di.householdId.equals(_householdId));
    return query.watch().map((rows) => [
          for (final r in rows)
            DishIngredientLine(
              ingredient: r.readTable(ing),
              qtyBase4: r.readTable(di).qtyBase4,
            ),
        ]);
  }

  /// When this one dish was last planned (FR-24), as [watchLastPlannedMap]
  /// computes it for the whole catalog: the Monday of the most recent past or
  /// current ISO week it appears in; null if never.
  Stream<DateTime?> watchLastPlannedDate(String dishId) {
    final now = DateTime.now();
    final cy = isoWeekYear(now);
    final cw = isoWeekNumber(now);
    return _db.customSelect(
      'SELECT MAX(wp.year * 100 + wp.week) AS last_yw '
      'FROM plan_day_dish pdd '
      'JOIN plan_day pd ON pd.id = pdd.plan_day_id '
      'JOIN week_plan wp ON wp.id = pd.week_plan_id '
      'WHERE pdd.dish_id = ? AND wp.household_id = ? '
      'AND (wp.year < ? OR (wp.year = ? AND wp.week <= ?))',
      variables: [
        Variable.withString(dishId),
        Variable.withString(_householdId),
        Variable.withInt(cy),
        Variable.withInt(cy),
        Variable.withInt(cw),
      ],
      readsFrom: {_db.planDayDishes, _db.planDays, _db.weekPlans},
    ).watch().map((rows) {
      final yw = rows.isEmpty ? null : rows.first.readNullable<int>('last_yw');
      return yw == null ? null : dateOfIsoWeek(yw ~/ 100, yw % 100, DateTime.monday);
    });
  }

  /// Stars or un-stars a dish (FR-41). Household data, synced: last write
  /// wins per field (ADR-003).
  Future<void> setFavorite(String dishId, bool isFavorite) {
    return (_db.update(_db.dishes)
          ..where(
              (d) => d.id.equals(dishId) & d.householdId.equals(_householdId)))
        .write(DishesCompanion(
      isFavorite: Value(isFavorite),
      updatedAt: Value(DateTime.now().toUtc()),
    ));
  }

  /// Ingredient rows of a dish.
  Stream<List<DishIngredient>> watchIngredients(String dishId) {
    return (_db.select(_db.dishIngredients)
          ..where((di) => di.dishId.equals(dishId)))
        .watch();
  }

  /// One-time read of the dish (to preload the editor).
  Future<Dish?> getDish(String dishId) {
    return (_db.select(_db.dishes)..where((d) => d.id.equals(dishId)))
        .getSingleOrNull();
  }

  /// One-time read of the ingredient rows (to preload the editor).
  Future<List<DishIngredient>> getIngredients(String dishId) {
    return (_db.select(_db.dishIngredients)
          ..where((di) => di.dishId.equals(dishId)))
        .get();
  }

  /// Creates a dish with its ingredient rows and tags in a single
  /// transaction. `tagIds` gathers the portata (at most one) and attributes (FR-14).
  Future<String> create({
    required String name,
    required List<DishIngredientDraft> ingredients,
    List<String> tagIds = const [],
    String? difficulty,
    String? timeEstimate,
    String? recipeUrl,
    String? recipeSource,
  }) async {
    final now = DateTime.now().toUtc();
    final dishId = _uuid.v4();

    await _db.transaction(() async {
      await _db.into(_db.dishes).insert(
            DishesCompanion.insert(
              id: dishId,
              householdId: _householdId,
              name: name,
              difficulty: Value(difficulty),
              timeEstimate: Value(timeEstimate),
              recipeUrl: Value(recipeUrl),
              recipeSource: Value(recipeSource),
              isFavorite: const Value(false),
              nameModified: const Value(false),
              createdAt: now,
              updatedAt: now,
            ),
          );
      // Insert singole, NON `batch()`: stesso motivo documentato in `update()`
      // — sul backend web di PowerSync un `batch()` dentro una transazione che
      // contiene già altre scritture non si comporta come atteso. Qui il
      // sintomo era diverso e peggiore: il piatto veniva scritto ma restava
      // invisibile alle query fino a un reload della pagina, quindi dopo il
      // salvataggio non compariva nel catalogo. Le righe per piatto sono
      // poche: il costo del batch non vale il rischio.
      for (final ing in ingredients) {
        await _db.into(_db.dishIngredients).insert(
              DishIngredientsCompanion.insert(
                id: _uuid.v4(),
                dishId: dishId,
                ingredientId: ing.ingredientId,
                householdId: _householdId,
                qtyBase4: Value(ing.qtyBase4),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
      for (final tagId in tagIds) {
        await _db.into(_db.dishTags).insert(
              DishTagsCompanion.insert(
                id: _uuid.v4(),
                dishId: dishId,
                tagId: tagId,
                householdId: _householdId,
                createdAt: now,
              ),
            );
      }
    });

    return dishId;
  }

  /// Updates an existing dish: name, ingredient rows and tags are fully
  /// rewritten in a single transaction. The row IDs are regenerated (the list
  /// layer is a derived snapshot, it regenerates).
  Future<void> update(
    String dishId, {
    required String name,
    required List<DishIngredientDraft> ingredients,
    List<String> tagIds = const [],
    Value<String?> difficulty = const Value.absent(),
    Value<String?> timeEstimate = const Value.absent(),
    Value<String?> recipeUrl = const Value.absent(),
    Value<String?> recipeSource = const Value.absent(),
  }) async {
    final now = DateTime.now().toUtc();
    await _db.transaction(() async {
      await (_db.update(_db.dishes)..where((d) => d.id.equals(dishId))).write(
          DishesCompanion(
            name: Value(name),
            difficulty: difficulty,
            timeEstimate: timeEstimate,
            recipeUrl: recipeUrl,
            recipeSource: recipeSource,
            updatedAt: Value(now),
          ));
      await (_db.delete(_db.dishIngredients)
            ..where((di) => di.dishId.equals(dishId)))
          .go();
      await (_db.delete(_db.dishTags)..where((dt) => dt.dishId.equals(dishId)))
          .go();
      // Individual inserts instead of batch: on the PowerSync web backend,
      // batch() inside a transaction after DELETE on the same table only
      // commits the last statement, silently dropping earlier inserts.
      for (final ing in ingredients) {
        await _db.into(_db.dishIngredients).insert(
              DishIngredientsCompanion.insert(
                id: _uuid.v4(),
                dishId: dishId,
                ingredientId: ing.ingredientId,
                householdId: _householdId,
                qtyBase4: Value(ing.qtyBase4),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
      for (final tagId in tagIds) {
        await _db.into(_db.dishTags).insert(
              DishTagsCompanion.insert(
                id: _uuid.v4(),
                dishId: dishId,
                tagId: tagId,
                householdId: _householdId,
                createdAt: now,
              ),
            );
      }
    });
  }

  /// Number of planned dinners that include this dish (plan_day_dish rows).
  Future<int> plannedDinnerCount(String dishId) async {
    final count = _db.planDayDishes.id.count();
    final query = _db.selectOnly(_db.planDayDishes)
      ..addColumns([count])
      ..where(_db.planDayDishes.dishId.equals(dishId));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Deletes a dish and its links: ingredient rows, tags and plan
  /// assignments (plan_day_dish). The list layer is derived and regenerates,
  /// so it is not touched here.
  Future<void> delete(String dishId) async {
    await _db.transaction(() async {
      await (_db.delete(_db.dishIngredients)
            ..where((di) => di.dishId.equals(dishId)))
          .go();
      await (_db.delete(_db.dishTags)..where((dt) => dt.dishId.equals(dishId)))
          .go();
      await (_db.delete(_db.planDayDishes)
            ..where((p) => p.dishId.equals(dishId)))
          .go();
      await (_db.delete(_db.dishes)..where((d) => d.id.equals(dishId))).go();
    });
  }
}
