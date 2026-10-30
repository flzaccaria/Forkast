import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/list_repository.dart';

import '../support/powersync_shape.dart';

/// Due telefoni che rigenerano la lista insieme (FR-21, 30/10/2026).
///
/// Regressione delle "liste doppie": l'Android aggiunge un piatto e
/// rigenera; l'iPhone riceve il piatto PRIMA delle righe di lista
/// dell'Android e rigenera anche lui. Con id casuali ciascuno cancellava solo
/// le righe che conosceva e inseriva le proprie: sul server restavano entrambe
/// le liste, ogni voce due volte — e l'impronta, calcolata sugli input, le
/// dava per buone. Ora le righe hanno id deterministici per (lista,
/// ingrediente) e si scrivono per differenza.
///
/// Gira sulla forma PowerSync (viste + trigger `INSTEAD OF`), e un trigger
/// sulla tabella interna registra ciò che PowerSync metterebbe in coda
/// d'upload: PUT per un insert, PATCH per un update, DELETE per un delete.
void main() {
  const hh = 'hh-1';

  // "Oggi": mercoledì 15 luglio 2026 (settimana ISO 29).
  final asOf = DateTime(2026, 7, 15);
  final year = isoWeekYear(asOf);
  final week = isoWeekNumber(asOf);

  final devices = <AppDatabase>[];

  Future<AppDatabase> device() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    devices.add(db);
    await createPowerSyncShape(db);
    await db.customStatement('CREATE TABLE upload_log '
        '(seq INTEGER PRIMARY KEY AUTOINCREMENT, op TEXT, id TEXT)');
    for (final (op, event, row) in [
      ('PUT', 'INSERT', 'NEW'),
      ('PATCH', 'UPDATE', 'NEW'),
      ('DELETE', 'DELETE', 'OLD'),
    ]) {
      await db.customStatement(
          'CREATE TRIGGER log_$op AFTER $event ON ps_data__list_generated_row '
          "BEGIN INSERT INTO upload_log(op, id) VALUES ('$op', $row.id); END");
    }

    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: hh,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),
          createdAt: now,
          updatedAt: now,
        ));
    for (final (id, qb) in [
      ('farina', false),
      ('pomodoro', false),
      ('mozzarella', false),
      ('pasta', false),
      ('sale', true),
    ]) {
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: id,
            householdId: hh,
            name: id,
            unit: 'g',
            isQb: Value(qb),
            roundingKind: const Value('weight'),
            createdAt: now,
            updatedAt: now,
          ));
    }
    for (final (dish, ingredients) in [
      ('pizza', {'farina': 500.0, 'pomodoro': 300.0, 'mozzarella': 250.0,
          'sale': null}),
      ('spaghetti', {'pasta': 320.0, 'pomodoro': 400.0, 'sale': null}),
    ]) {
      await db.into(db.dishes).insert(DishesCompanion.insert(
            id: dish,
            householdId: hh,
            name: dish,
            createdAt: now,
            updatedAt: now,
          ));
      for (final MapEntry(:key, :value) in ingredients.entries) {
        await db.into(db.dishIngredients).insert(
              DishIngredientsCompanion.insert(
                id: 'di-$dish-$key',
                dishId: dish,
                ingredientId: key,
                householdId: hh,
                qtyBase4: Value(value),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
    }
    await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
          id: 'wp',
          householdId: hh,
          year: year,
          week: week,
          createdAt: now,
          updatedAt: now,
        ));
    return db;
  }

  tearDown(() async {
    for (final db in devices) {
      await db.close();
    }
    devices.clear();
  });

  /// Cena di [dish] in un giorno della settimana corrente (futuro rispetto
  /// ad [asOf]). Id fissi: la stessa cena ha lo stesso id su ogni
  /// dispositivo, come dopo un sync.
  Future<void> plan(AppDatabase db, int dayOfWeek, String dish,
      {int guests = 4}) async {
    final now = DateTime.now().toUtc();
    final pdId = 'pd-$dayOfWeek';
    final exists = await (db.select(db.planDays)
          ..where((d) => d.id.equals(pdId)))
        .getSingleOrNull();
    if (exists == null) {
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: pdId,
            weekPlanId: 'wp',
            householdId: hh,
            dayOfWeek: dayOfWeek,
            guests: guests,
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.planDayDishes).insert(PlanDayDishesCompanion.insert(
          id: 'pdd-$pdId-$dish',
          planDayId: pdId,
          dishId: dish,
          householdId: hh,
          sortOrder: const Value(0),
          createdAt: now,
        ));
  }

  /// "Sync" di [tables] da [from] a [to]: copia le righe interne così come
  /// sono, id compresi. Svuota il registro d'upload di [to], perché ciò che
  /// arriva dal sync non è una scrittura locale.
  Future<void> sync(AppDatabase from, AppDatabase to, List<String> tables) async {
    for (final table in tables) {
      final rows =
          await from.customSelect('SELECT id, data FROM ps_data__$table').get();
      for (final r in rows) {
        await to.customStatement(
            'INSERT OR REPLACE INTO ps_data__$table(id, data) VALUES (?, ?)',
            [r.read<String>('id'), r.read<String>('data')]);
      }
    }
    await to.customStatement('DELETE FROM upload_log');
  }

  const planTables = ['week_plan', 'plan_day', 'plan_day_dish'];
  const listTables = ['shopping_list', 'list_generated_row'];

  /// Righe generate di [listId]: id → (ingrediente, quantità).
  Future<Map<String, (String, double?)>> rows(
      AppDatabase db, String listId) async {
    final result = await db
        .customSelect(
            'SELECT id, ingredient_id, qty FROM list_generated_row '
            'WHERE shopping_list_id = ?',
            variables: [Variable.withString(listId)])
        .get();
    return {
      for (final r in result)
        r.read<String>('id'): (
          r.read<String>('ingredient_id'),
          r.readNullable<double>('qty'),
        ),
    };
  }

  Future<List<(String, String)>> uploadLog(AppDatabase db) async {
    final result = await db
        .customSelect('SELECT op, id FROM upload_log ORDER BY seq')
        .get();
    return [
      for (final r in result) (r.read<String>('op'), r.read<String>('id')),
    ];
  }

  Future<void> clearLog(AppDatabase db) =>
      db.customStatement('DELETE FROM upload_log');

  /// Lo stato del server dopo che le code di [uploads] sono arrivate, in
  /// quell'ordine, a partire da [before]: un PUT è un upsert, un DELETE
  /// cancella (il PATCH non cambia quali righe esistono).
  Set<String> serverIds(Set<String> before, List<List<(String, String)>> uploads) {
    final ids = {...before};
    for (final queue in uploads) {
      for (final (op, id) in queue) {
        if (op == 'PUT') ids.add(id);
        if (op == 'DELETE') ids.remove(id);
      }
    }
    return ids;
  }

  test(
      'due telefoni rigenerano insieme dagli stessi input: stesse righe, '
      'e sul server una sola per ingrediente', () async {
    final android = await device();
    final iphone = await device();

    // Stato di partenza sincronizzato: pizza giovedì, lista generata
    // dall'Android e arrivata anche all'iPhone.
    await plan(android, DateTime.thursday, 'pizza');
    final listId =
        await ListRepository(android, hh).generate(asOf: asOf);
    await sync(android, iphone, [...planTables, ...listTables]);
    await clearLog(android);
    final before = (await rows(android, listId)).keys.toSet();

    // L'Android aggiunge gli spaghetti venerdì e rigenera.
    await plan(android, DateTime.friday, 'spaghetti');
    await ListRepository(android, hh).generate(asOf: asOf);

    // L'iPhone riceve la cena PRIMA delle righe di lista dell'Android, e
    // rigenera a sua volta (13:40:56 nei log del 30/10/2026).
    await sync(android, iphone, planTables);
    await ListRepository(iphone, hh).generate(asOf: asOf);

    final onAndroid = await rows(android, listId);
    final onIphone = await rows(iphone, listId);
    expect(onIphone, onAndroid,
        reason: 'stessi input → stesse righe, id compresi');
    expect(onAndroid.values.map((r) => r.$1).toSet(),
        {'farina', 'pomodoro', 'mozzarella', 'pasta', 'sale'});
    expect(onAndroid.values.firstWhere((r) => r.$1 == 'pomodoro').$2, 700,
        reason: '300 della pizza + 400 degli spaghetti');

    // Le due code arrivano al server, in un ordine qualsiasi: la lista resta
    // una. Con id casuali qui c'erano due righe per ingrediente.
    final queues = [await uploadLog(android), await uploadLog(iphone)];
    for (final order in [queues, queues.reversed.toList()]) {
      final server = serverIds(before, order);
      final ingredients = [for (final id in server) onAndroid[id]?.$1];
      expect(ingredients, hasLength(5), reason: 'una riga per ingrediente');
      expect(ingredients.toSet(), hasLength(5));
    }
  });

  test('rigenerare senza cambiamenti non accoda nulla', () async {
    final db = await device();
    final repo = ListRepository(db, hh);
    await plan(db, DateTime.thursday, 'pizza');
    final listId = await repo.generate(asOf: asOf);
    final first = await rows(db, listId);
    await clearLog(db);

    await repo.generate(asOf: asOf);

    expect(await uploadLog(db), isEmpty);
    expect(await rows(db, listId), first);
  });

  test('cambiano i commensali: solo PATCH, sugli stessi id', () async {
    final db = await device();
    final repo = ListRepository(db, hh);
    await plan(db, DateTime.thursday, 'pizza');
    final listId = await repo.generate(asOf: asOf);
    final first = await rows(db, listId);
    await clearLog(db);

    await (db.update(db.planDays)..where((d) => d.id.equals('pd-4')))
        .write(const PlanDaysCompanion(guests: Value(8)));
    await repo.generate(asOf: asOf);

    final log = await uploadLog(db);
    expect(log.map((e) => e.$1).toSet(), {'PATCH'},
        reason: 'nessun DELETE/PUT: nessuna finestra con metà lista');
    final idOf = {for (final e in first.entries) e.value.$1: e.key};
    expect(log.map((e) => e.$2).toSet(),
        {idOf['farina'], idOf['pomodoro'], idOf['mozzarella']},
        reason: 'il sale è q.b.: non cambia, non si scrive');
    final after = await rows(db, listId);
    expect(after.keys.toSet(), first.keys.toSet());
    expect(after[idOf['farina']]!.$2, 1000);
  });

  test('una cena tolta: DELETE solo per le righe che escono', () async {
    final db = await device();
    final repo = ListRepository(db, hh);
    await plan(db, DateTime.thursday, 'pizza');
    await plan(db, DateTime.friday, 'spaghetti');
    final listId = await repo.generate(asOf: asOf);
    final idOf = {
      for (final e in (await rows(db, listId)).entries) e.value.$1: e.key,
    };
    await clearLog(db);

    await (db.delete(db.planDayDishes)
          ..where((p) => p.id.equals('pdd-pd-5-spaghetti')))
        .go();
    await repo.generate(asOf: asOf);

    expect(await uploadLog(db), unorderedEquals([
      ('DELETE', idOf['pasta']),
      ('PATCH', idOf['pomodoro']), // 700 → 300
    ]));
  });

  test(
      'righe a id casuale e doppie (versione precedente, coda ferma): '
      'la rigenerazione le sostituisce con quelle canoniche', () async {
    final db = await device();
    final repo = ListRepository(db, hh);
    await plan(db, DateTime.thursday, 'pizza');
    final listId = await repo.generate(asOf: asOf);
    final canonical = await rows(db, listId);

    // Due liste a id casuali, come quelle scritte dai due telefoni il
    // 30/10/2026, al posto di quella canonica.
    await db.customStatement(
        'DELETE FROM ps_data__list_generated_row');
    final now = DateTime.now().toUtc();
    for (final copy in ['a', 'b']) {
      for (final (ingredientId, qty) in canonical.values) {
        await db.into(db.listGeneratedRows).insert(
              ListGeneratedRowsCompanion.insert(
                id: 'legacy-$copy-$ingredientId',
                shoppingListId: listId,
                ingredientId: ingredientId,
                householdId: hh,
                qty: Value(qty),
                unit: 'g',
                isQb: Value(ingredientId == 'sale'),
                createdAt: now,
              ),
            );
      }
    }
    expect(await repo.watchHasDuplicateGeneratedRows(listId).first, isTrue);
    expect((await repo.watchGeneratedItems(listId).first), hasLength(8),
        reason: 'ogni voce compare due volte');

    await repo.generate(asOf: asOf);

    expect(await rows(db, listId), canonical,
        reason: 'gli stessi id che qualunque dispositivo calcola');
    expect(await repo.watchHasDuplicateGeneratedRows(listId).first, isFalse);
  });
}
