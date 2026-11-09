import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/tag_repository.dart';
import 'package:forkast/data/seed_catalog.dart';
import 'package:forkast/data/seed_dishes.dart';

/// Verifies the dish importer ([seedDishesIfNeeded]) against a "PowerSync-style"
/// schema (no DEFAULTs) and — crucially — against the real committed seed
/// assets, proving the shipped data imports with zero unresolved ingredients.
void main() {
  late AppDatabase db;
  const householdId = 'hh-1';

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await exec('''CREATE TABLE ingredient (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, unit TEXT,
      is_qb INTEGER, category TEXT, rounding_kind TEXT,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      always_in_list INTEGER DEFAULT 0, default_qty REAL,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT,
      difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT, is_favorite INTEGER,
      seed_key TEXT, name_modified INTEGER DEFAULT 0,
      always_in_list INTEGER DEFAULT 0, default_qty REAL,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_ingredient (
      id TEXT PRIMARY KEY, dish_id TEXT, ingredient_id TEXT, household_id TEXT,
      qty_base4 REAL, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE tag (
      id TEXT PRIMARY KEY, household_id TEXT, name TEXT, "group" TEXT,
      color TEXT, sort_order INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE dish_tag (
      id TEXT PRIMARY KEY, dish_id TEXT, tag_id TEXT, household_id TEXT,
      created_at TEXT)''');
  });

  tearDown(() async => db.close());

  Future<void> seedIngredient(String name, {bool isQb = false}) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: 'ing-$name',
          householdId: householdId,
          name: name,
          unit: isQb ? 'q.b.' : 'g',
          isQb: Value(isQb),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<int> count(TableInfo table) async {
    final rows = await db.customSelect('SELECT COUNT(*) AS c FROM ${table.actualTableName}').getSingle();
    return rows.read<int>('c');
  }

  const dishesCsv = '''nome,portata,difficolta,tempo,ricetta_url
Pasta al ragu',Primo,facile,lento,
Insalatona,Unico,facile,veloce,''';

  const mappingCsv = '''piatto,ingrediente,quantita
Pasta al ragu',Pasta fusilli,500
Pasta al ragu',Sale fino,
Insalatona,Insalata,2
Insalatona,Fantasma,999''';

  Future<void> seedBaseIngredients() async {
    await seedIngredient('Pasta fusilli');
    await seedIngredient('Sale fino', isQb: true);
    await seedIngredient('Insalata');
  }

  group('dishSeedKey', () {
    test('slugifies name (accents, apostrophes, spaces)', () {
      expect(dishSeedKey("Pasta al ragu'"), 'pasta-al-ragu');
      expect(dishSeedKey('Gnocchi burro e salvia'), 'gnocchi-burro-e-salvia');
      expect(dishSeedKey('Okonomiyaki'), 'okonomiyaki');
      expect(dishSeedKey('Melone e prosciutto'), 'melone-e-prosciutto');
    });
  });

  group('parsers', () {
    test('parseDishSeedCsv keeps url and nulls empty cells', () {
      final rows = parseDishSeedCsv(
          'nome,portata,difficolta,tempo,ricetta_url\nX,Primo,facile,lento,https://a.b/c\nY,Secondo,,,');
      expect(rows.length, 2);
      expect(rows[0].name, 'X');
      expect(rows[0].recipeUrl, 'https://a.b/c');
      expect(rows[1].difficulty, isNull);
      expect(rows[1].timeEstimate, isNull);
      expect(rows[1].recipeUrl, isNull);
    });

    test('parseDishIngredientSeedCsv nulls empty quantity', () {
      final rows = parseDishIngredientSeedCsv(
          'piatto,ingrediente,quantita\nX,A,500\nX,B,');
      expect(rows.length, 2);
      expect(rows[0].qtyBase4, 500);
      expect(rows[1].qtyBase4, isNull);
    });
  });

  group('seedDishesIfNeeded', () {
    test('does nothing when the catalog is empty', () async {
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);
      expect(await count(db.dishes), 0);
    });

    test('creates dishes, portata tags and resolved ingredient rows', () async {
      await seedBaseIngredients();
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);

      expect(await count(db.dishes), 2);
      // Primo + Unico.
      expect(await count(db.tags), 2);
      expect(await count(db.dishTags), 2);
      // Pasta fusilli + Sale fino + Insalata (Fantasma is unknown → skipped).
      expect(await count(db.dishIngredients), 3);

      final pasta = await (db.select(db.dishes)
            ..where((d) => d.seedKey.equals('pasta-al-ragu')))
          .getSingle();
      expect(pasta.name, "Pasta al ragu'");
      expect(pasta.difficulty, 'facile');
      expect(pasta.timeEstimate, 'lento');

      // The q.b. row carries a null quantity.
      final sale = await (db.select(db.ingredients)
            ..where((i) => i.name.equals('Sale fino')))
          .getSingle();
      final saleRow = await (db.select(db.dishIngredients)
            ..where((di) => di.ingredientId.equals(sale.id)))
          .getSingle();
      expect(saleRow.qtyBase4, isNull);
    });

    test('is idempotent across repeated runs', () async {
      await seedBaseIngredients();
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);

      expect(await count(db.dishes), 2);
      expect(await count(db.tags), 2);
      expect(await count(db.dishTags), 2);
      expect(await count(db.dishIngredients), 3);
    });

    test('reuses a pre-existing portata tag instead of duplicating it', () async {
      final now = DateTime.now().toUtc();
      await db.into(db.tags).insert(TagsCompanion.insert(
            id: 'tag-primo',
            householdId: householdId,
            name: 'Primo',
            tagGroup: TagGroup.portata,
            sortOrder: const Value(0),
            createdAt: now,
            updatedAt: now,
          ));
      await seedBaseIngredients();
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);

      final primo = await (db.select(db.tags)
            ..where((t) => t.name.equals('Primo')))
          .get();
      expect(primo.length, 1);
      expect(primo.first.id, 'tag-primo');
    });

    test('a dish with no ingredient rows is seeded with its portata', () async {
      await seedBaseIngredients();
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: '''nome,portata,difficolta,tempo,ricetta_url
Leftovers,Unico,facile,veloce,''',
          mappingCsvOverride: mappingCsv);

      expect(await count(db.dishes), 1);
      expect(await count(db.dishTags), 1);
      expect(await count(db.dishIngredients), 0);
    });

    test('a dish added to the CSV later reaches an already-seeded household',
        () async {
      await seedBaseIngredients();
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishesCsv, mappingCsvOverride: mappingCsv);
      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: '$dishesCsv\nLeftovers,Unico,facile,veloce,',
          mappingCsvOverride: mappingCsv);

      expect(await count(db.dishes), 3);
      // Unico already exists: reused, not duplicated.
      expect(await count(db.tags), 2);
      expect(await count(db.dishTags), 3);
      expect(await count(db.dishIngredients), 3);
    });
  });

  group('real seed assets import cleanly', () {
    test('every dish and every mapping row is imported (0 unresolved)', () async {
      // Populate the catalog from the real ingredient seed so name resolution
      // exercises the shipped data.
      final ingredientRows = parseSeedCsv(_read('assets/seed_ingredienti.csv'));
      final now = DateTime.now().toUtc();
      await db.batch((b) {
        for (final r in ingredientRows) {
          b.insert(
            db.ingredients,
            IngredientsCompanion.insert(
              id: 'ing-${r.seedKey ?? r.name}',
              householdId: householdId,
              name: r.name,
              unit: r.isQb ? 'q.b.' : r.unit,
              isQb: Value(r.isQb),
              seedKey: Value(r.seedKey),
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      });

      final dishCsv = _read('assets/seed_piatti_template.csv');
      final mappingCsv = _read('assets/seed_piatti_ingredienti_template.csv');

      await seedDishesIfNeeded(db, householdId,
          dishesCsvOverride: dishCsv, mappingCsvOverride: mappingCsv);

      final expectedDishes = parseDishSeedCsv(dishCsv).length;
      final expectedRows = parseDishIngredientSeedCsv(mappingCsv).length;
      final expectedPortate = parseDishSeedCsv(dishCsv)
          .map((d) => d.portata)
          .whereType<String>()
          .toSet()
          .length;

      expect(await count(db.dishes), expectedDishes);
      // Equality (not >=) proves no mapping row was dropped as unresolved.
      expect(await count(db.dishIngredients), expectedRows);
      // Every seeded dish has a portata → one dish_tag each.
      expect(await count(db.dishTags), expectedDishes);
      expect(await count(db.tags), expectedPortate);

      final leftovers = await (db.select(db.dishes)
            ..where((d) => d.seedKey.equals('leftovers')))
          .getSingle();
      final leftoversRows = await (db.select(db.dishIngredients)
            ..where((di) => di.dishId.equals(leftovers.id)))
          .get();
      expect(leftoversRows, isEmpty);
    });
  });
}

String _read(String relativePath) => File(relativePath).readAsStringSync();
