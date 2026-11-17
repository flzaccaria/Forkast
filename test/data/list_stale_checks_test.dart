import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/list_view.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/list_repository.dart';

/// Spunte e rimozioni che non descrivono più il fabbisogno corrente (FR-21,
/// rivisto 08/08/2026) — vedi `staleManualIngredientIds`.
///
/// Regressione della segnalazione "ho aggiunto la pizza anche la settimana
/// prossima e gli ingredienti non sono comparsi in lista": l'aggregazione era
/// giusta (caso A), ma la riga restava spuntata dalla spesa precedente e
/// l'imbuto "nascondi spuntati" — attivo di default — la faceva sparire senza
/// alcun segnale.
void main() {
  late AppDatabase db;
  late ListRepository repo;
  const householdId = 'hh-1';

  // "Oggi": mercoledì 15 luglio 2026 (settimana ISO 29).
  final asOf = DateTime(2026, 7, 15);
  final curYear = isoWeekYear(asOf);
  final curWeek = isoWeekNumber(asOf);
  final next = asOf.add(const Duration(days: 7));

  Future<void> exec(String sql) => db.customStatement(sql);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await exec('''CREATE TABLE household (
      id TEXT PRIMARY KEY, name TEXT, default_guests INTEGER,
      week_start_day INTEGER, seeded_at TEXT, created_at TEXT, updated_at TEXT)''');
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
    await exec('''CREATE TABLE week_plan (
      id TEXT PRIMARY KEY, household_id TEXT, year INTEGER, week INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day (
      id TEXT PRIMARY KEY, week_plan_id TEXT, household_id TEXT,
      day_of_week INTEGER, guests INTEGER, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE plan_day_dish (
      id TEXT PRIMARY KEY, plan_day_id TEXT, dish_id TEXT, household_id TEXT,
      sort_order INTEGER, auto_assigned INTEGER DEFAULT 0, created_at TEXT)''');
    await exec('''CREATE TABLE shopping_list (
      id TEXT PRIMARY KEY, household_id TEXT,
      generated_at TEXT, plan_hash TEXT, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_generated_row (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty REAL, unit TEXT, is_qb INTEGER, created_at TEXT)''');
    await exec('''CREATE TABLE list_override (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, qty_override REAL, removed INTEGER,
      created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_manual_item (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, household_id TEXT,
      ingredient_id TEXT, name TEXT,
      qty REAL, unit TEXT, created_at TEXT, updated_at TEXT)''');
    await exec('''CREATE TABLE list_check (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      manual_item_id TEXT, household_id TEXT, checked INTEGER, updated_at TEXT)''');
    await exec('''CREATE TABLE list_recurring_exclusion (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, ingredient_id TEXT,
      household_id TEXT, created_at TEXT)''');
    await exec('''CREATE TABLE list_event (
      id TEXT PRIMARY KEY, shopping_list_id TEXT, household_id TEXT,
      action TEXT, ingredient_id TEXT, name TEXT, qty REAL, unit TEXT,
      device TEXT, created_at TEXT)''');

    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: householdId,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),
          createdAt: now,
          updatedAt: now,
        ));
    repo = ListRepository(db, householdId);
  });

  tearDown(() async => db.close());

  Future<void> seedIngredient(String id, String name) async {
    final now = DateTime.now().toUtc();
    await db.into(db.ingredients).insert(IngredientsCompanion.insert(
          id: id,
          householdId: householdId,
          name: name,
          unit: 'g',
          isQb: const Value(false),
          alwaysInList: const Value(false),
          nameModified: const Value(false),
          roundingKind: const Value('weight'),
          createdAt: now,
          updatedAt: now,
        ));
  }

  Future<void> seedDish(String dishId, Map<String, double> ingredients) async {
    final now = DateTime.now().toUtc();
    await db.into(db.dishes).insert(DishesCompanion.insert(
          id: dishId,
          householdId: householdId,
          name: dishId,
          createdAt: now,
          updatedAt: now,
        ));
    for (final e in ingredients.entries) {
      await db.into(db.dishIngredients).insert(DishIngredientsCompanion.insert(
            id: 'di-$dishId-${e.key}',
            dishId: dishId,
            ingredientId: e.key,
            householdId: householdId,
            qtyBase4: Value(e.value),
            createdAt: now,
            updatedAt: now,
          ));
    }
  }

  Future<void> planDinner({
    required int year,
    required int week,
    required int dayOfWeek,
    required String dishId,
    int guests = 4,
  }) async {
    final now = DateTime.now().toUtc();
    final wpId = 'wp-$year-$week';
    final wp = await (db.select(db.weekPlans)..where((w) => w.id.equals(wpId)))
        .getSingleOrNull();
    if (wp == null) {
      await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
            id: wpId,
            householdId: householdId,
            year: year,
            week: week,
            createdAt: now,
            updatedAt: now,
          ));
    }
    final pdId = 'pd-$year-$week-$dayOfWeek';
    final pd = await (db.select(db.planDays)..where((d) => d.id.equals(pdId)))
        .getSingleOrNull();
    if (pd == null) {
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: pdId,
            weekPlanId: wpId,
            householdId: householdId,
            dayOfWeek: dayOfWeek,
            guests: guests,
            createdAt: now,
            updatedAt: now,
          ));
    }
    await db.into(db.planDayDishes).insert(PlanDayDishesCompanion.insert(
          id: 'pdd-$pdId-$dishId',
          planDayId: pdId,
          dishId: dishId,
          householdId: householdId,
          sortOrder: const Value(0),
          createdAt: now,
        ));
  }

  test('A — pizza in due settimane: le quantità si sommano', () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza giovedì di questa settimana (futuro).
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.thursday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    var items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 500);

    // Pizza anche lunedì prossimo.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 1000, reason: '500 + 500');
  });

  test('B — la riga rientra in lista dopo che la cena è passata: non spuntata',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza lunedì di questa settimana → in lista.
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.monday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);

    // L'utente fa la spesa e spunta la farina.
    await repo.setIngredientChecked(id, 'farina', true);

    // Lunedì passa: la cena esce dall'orizzonte, la riga sparisce.
    id = await repo.generate(asOf: asOf); // asOf = mercoledì
    var items = await repo.watchGeneratedItems(id).first;
    expect(items, isEmpty, reason: 'la cena di lunedì è passata');

    // Ora pianifico la pizza la settimana prossima.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    items = await repo.watchGeneratedItems(id).first;

    expect(items.single.displayQty, 500, reason: 'la riga è stata rigenerata');
    expect(items.single.checked, isFalse,
        reason: 'una riga NUOVA non deve nascere già spuntata');

    final visibili = applyCheckedFilter(items,
        showChecked: false, isChecked: (x) => x.checked);
    expect(visibili, isNotEmpty,
        reason: 'con il filtro di default la riga deve essere VISIBILE');
  });

  test('D — riga già spuntata e fabbisogno raddoppiato: torna visibile',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    // Pizza venerdì di questa settimana (ancora futura).
    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.friday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.setIngredientChecked(id, 'farina', true);

    // Aggiungo la pizza anche lunedì prossimo → servono 1000 g, non 500.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    final items = await repo.watchGeneratedItems(id).first;
    expect(items.single.displayQty, 1000);

    final visibili = applyCheckedFilter(items,
        showChecked: false, isChecked: (x) => x.checked);
    expect(visibili, isNotEmpty,
        reason: 'il fabbisogno è aumentato: la riga deve tornare visibile');
  });

  test('E — fabbisogno invariato: la spunta PERSISTE (FR-21)', () async {
    await seedIngredient('farina', 'Farina');
    await seedIngredient('lievito', 'Lievito');
    await seedDish('pizza', {'farina': 500});
    await seedDish('pane', {'lievito': 10});

    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.friday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.setIngredientChecked(id, 'farina', true);

    // Cambia il piano (nuova cena, altro ingrediente): la farina non è toccata.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pane');
    id = await repo.generate(asOf: asOf);

    final items = await repo.watchGeneratedItems(id).first;
    final farina = items.firstWhere((i) => i.ingredientId == 'farina');
    expect(farina.displayQty, 500);
    expect(farina.checked, isTrue,
        reason: 'quantità invariata: la spunta sopravvive alla rigenerazione');
  });

  test('C — riga rimossa a mano: torna quando una nuova cena la richiede',
      () async {
    await seedIngredient('farina', 'Farina');
    await seedDish('pizza', {'farina': 500});

    await planDinner(
        year: curYear, week: curWeek, dayOfWeek: DateTime.monday, dishId: 'pizza');
    var id = await repo.generate(asOf: asOf);
    await repo.removeGeneratedRow(id, 'farina');

    // Cena passata + nuova cena la settimana prossima.
    await planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'pizza');
    id = await repo.generate(asOf: asOf);
    final items = await repo.watchGeneratedItems(id).first;
    expect(items.single.removed, isFalse,
        reason: 'la rimozione riguardava la lista di allora, non quella nuova');
  });

  // FR-43 — «Cosa posso fare?» → "Pianifica…": pianificare il piatto E
  // spuntare in lista gli ingredienti che l'utente ha. Pianificare fa
  // crescere/comparire il fabbisogno, cioè esattamente ciò che fa azzerare le
  // spunte (casi B/D): l'ordine pianifica → generate → spunte È la feature.
  group('F — pianifica da «Cosa posso fare?» (FR-43)', () {
    final thursday = planWindow(asOf, DateTime.monday)
        .firstWhere((d) => d.dayOfWeek == DateTime.thursday);

    Future<void> seedPizza() async {
      for (final i in ['farina', 'mozzarella', 'pomodoro', 'basilico']) {
        await seedIngredient(i, i);
      }
      await seedDish(
          'pizza', {'farina': 500, 'mozzarella': 250, 'pomodoro': 300});
    }

    Future<Map<String, GeneratedItemView>> listItems() async {
      final listId = (await repo.watchList().first)!.id;
      return {
        for (final i in await repo.watchGeneratedItems(listId).first)
          i.ingredientId: i,
      };
    }

    test('F1 — i posseduti del piatto sono spuntati e restano tali alla '
        'rigenerazione successiva', () async {
      await seedPizza();
      final r = await repo.planDishCheckingOwned(
        dishId: 'pizza',
        day: thursday,
        // basilico: scelto, ma la pizza non lo usa.
        ownedIngredientIds: {'farina', 'mozzarella', 'basilico'},
        asOf: asOf,
      );
      expect(r.planned, isTrue);
      expect(r.checked, 2);
      expect(r.keptForOtherDinners, 0);

      var items = await listItems();
      expect(items['farina']!.checked, isTrue);
      expect(items['mozzarella']!.checked, isTrue);
      expect(items['pomodoro']!.checked, isFalse, reason: 'mancante: da comprare');
      expect(items.containsKey('basilico'), isFalse);

      // La rigenerazione automatica della tab Lista arriva dopo: il
      // fabbisogno non cambia più, quindi le spunte sopravvivono.
      await repo.generate(asOf: asOf);
      items = await listItems();
      expect(items['farina']!.checked, isTrue);
      expect(items['mozzarella']!.checked, isTrue);
    });

    test('F2 — la trappola: spuntare PRIMA di rigenerare non regge', () async {
      // Documenta perché l'operazione non può essere "spunta, poi pianifica":
      // la stessa sequenza a mano, nell'ordine sbagliato, perde la spunta.
      await seedPizza();
      final id = await repo.generate(asOf: asOf); // lista vuota
      await planDinner(
          year: thursday.year,
          week: thursday.week,
          dayOfWeek: thursday.dayOfWeek,
          dishId: 'pizza');
      await repo.setIngredientChecked(id, 'farina', true);
      await repo.generate(asOf: asOf);
      final items = await listItems();
      expect(items['farina']!.checked, isFalse,
          reason: 'la farina è appena comparsa: la rigenerazione azzera la '
              'spunta scritta prima di lei');
    });

    test('F3 — un ingrediente che serve anche a un\'altra cena resta da '
        'comprare', () async {
      await seedPizza();
      await seedDish('lasagne', {'mozzarella': 200});
      await planDinner(
          year: isoWeekYear(next),
          week: isoWeekNumber(next),
          dayOfWeek: DateTime.monday,
          dishId: 'lasagne');
      await repo.generate(asOf: asOf);

      final r = await repo.planDishCheckingOwned(
        dishId: 'pizza',
        day: thursday,
        ownedIngredientIds: {'farina', 'mozzarella'},
        asOf: asOf,
      );
      expect(r.checked, 1);
      expect(r.keptForOtherDinners, 1);

      final items = await listItems();
      expect(items['farina']!.checked, isTrue);
      // Una spunta sulla mozzarella nasconderebbe anche quella delle lasagne
      // (le spunte sono per ingrediente): resta visibile, con la somma.
      expect(items['mozzarella']!.checked, isFalse);
      expect(items['mozzarella']!.displayQty, 450);
    });

    test('F4 — piatto già in quella cena: niente da scrivere', () async {
      await seedPizza();
      await planDinner(
          year: thursday.year,
          week: thursday.week,
          dayOfWeek: thursday.dayOfWeek,
          dishId: 'pizza');
      final r = await repo.planDishCheckingOwned(
        dishId: 'pizza',
        day: thursday,
        ownedIngredientIds: {'farina'},
        asOf: asOf,
      );
      expect(r.planned, isFalse);
      expect(r.checked, 0);
      expect(await db.select(db.listChecks).get(), isEmpty);
    });

    test('F5 — la selezione si consuma, non si salva (FR-38.6)', () async {
      await seedPizza();
      await repo.planDishCheckingOwned(
        dishId: 'pizza',
        day: thursday,
        ownedIngredientIds: {'farina', 'basilico'},
        asOf: asOf,
      );
      // L'unica traccia è la spunta della farina. Del basilico — scelto ma
      // fuori dal piatto — non resta nulla da nessuna parte.
      final checks = await db.select(db.listChecks).get();
      expect(checks.map((c) => c.ingredientId), ['farina']);
      expect(await db.select(db.listManualItems).get(), isEmpty);
      expect(await db.select(db.listOverrides).get(), isEmpty);
    });
  });

  // 17/10/2026 — "la lista mi dice 700 g di carote": 500 g aggiunti a mano
  // lunedì e già comprati + 200 g di polenta e brasato pianificata per la
  // settimana dopo. Le voci manuali non uscivano mai dalla lista globale e si
  // sommavano a ogni piatto futuro con lo stesso ingrediente; la spunta,
  // azzerata perché il fabbisogno cresceva, riportava a galla anche la parte
  // già comprata. Vedi `boughtManualItemIds`.
  group('G — voci manuali già comprate', () {
    // Istanti espliciti: l'ordine aggiunta → spunta è la regola, e due
    // DateTime.now() consecutivi possono coincidere.
    final addedAt = DateTime.utc(2026, 7, 13, 10);
    final checkedAt = DateTime.utc(2026, 7, 13, 18);
    final addedLater = DateTime.utc(2026, 7, 14, 9);

    Future<void> setAddedAt(String ingredientId, double qty, DateTime t) =>
        (db.update(db.listManualItems)
              ..where((m) => m.ingredientId.equals(ingredientId) & m.qty.equals(qty)))
            .write(ListManualItemsCompanion(createdAt: Value(t)));

    Future<void> setCheckedAt(String ingredientId, DateTime t) =>
        (db.update(db.listChecks)..where((c) => c.ingredientId.equals(ingredientId)))
            .write(ListChecksCompanion(updatedAt: Value(t)));

    Future<void> addManual(String listId, String ingredientId, double qty,
        DateTime at) async {
      await repo.addManualItem(listId,
          name: ingredientId, qty: qty, unit: 'g', ingredientId: ingredientId);
      await setAddedAt(ingredientId, qty, at);
      await repo.generate(asOf: asOf);
    }

    Future<String> carrotsAddedByHand({required bool bought}) async {
      await seedIngredient('carote', 'Carote');
      await seedDish('polenta', {'carote': 200});
      final id = await repo.generate(asOf: asOf);
      await addManual(id, 'carote', 500, addedAt);
      if (bought) {
        await repo.setIngredientChecked(id, 'carote', true);
        await setCheckedAt('carote', checkedAt);
      }
      return id;
    }

    Future<void> planPolentaNextMonday() => planDinner(
        year: isoWeekYear(next),
        week: isoWeekNumber(next),
        dayOfWeek: DateTime.monday,
        dishId: 'polenta');

    Future<GeneratedItemView> carrots(String id) async =>
        (await repo.watchGeneratedItems(id).first)
            .firstWhere((i) => i.ingredientId == 'carote');

    test('G1 — il caso segnalato: 200 g da comprare, non 700', () async {
      final id = await carrotsAddedByHand(bought: true);

      await planPolentaNextMonday();
      await repo.generate(asOf: asOf);

      final row = await carrots(id);
      expect(row.displayQty, 200,
          reason: 'i 500 g aggiunti a mano erano già comprati');
      expect(row.checked, isFalse,
          reason: 'i 200 g della polenta sono ancora da comprare');
      expect(await db.select(db.listManualItems).get(), isEmpty,
          reason: 'la voce comprata esce dalla lista');
    });

    test('G2 — voce non ancora comprata: si somma e resta', () async {
      final id = await carrotsAddedByHand(bought: false);

      await planPolentaNextMonday();
      await repo.generate(asOf: asOf);

      final row = await carrots(id);
      expect(row.displayQty, 700, reason: '500 a mano + 200 di polenta (FR-12)');
      expect(row.checked, isFalse);
      expect((await db.select(db.listManualItems).get()).single.qty, 500);
    });

    test('G3 — voce aggiunta DOPO la spunta: è un fabbisogno nuovo', () async {
      final id = await carrotsAddedByHand(bought: true);

      await addManual(id, 'carote', 300, addedLater);

      final row = await carrots(id);
      expect(row.displayQty, 300, reason: 'i 500 g erano comprati, i 300 no');
      expect(row.checked, isFalse);
      expect((await db.select(db.listManualItems).get()).single.qty, 300);
    });

    test('G4 — fabbisogno invariato: spunta e voce restano (FR-21)', () async {
      final id = await carrotsAddedByHand(bought: true);
      await seedIngredient('farina', 'Farina');
      await seedDish('pizza', {'farina': 500});

      await planDinner(
          year: isoWeekYear(next),
          week: isoWeekNumber(next),
          dayOfWeek: DateTime.monday,
          dishId: 'pizza');
      await repo.generate(asOf: asOf);

      final row = await carrots(id);
      expect(row.displayQty, 500);
      expect(row.checked, isTrue);
      expect(await db.select(db.listManualItems).get(), hasLength(1),
          reason: 'esce con "Reset spesa" o quando il fabbisogno cambia');
    });

    test('G5 — dopo aver tolto la voce comprata la lista non diverge',
        () async {
      // L'hash salvato deve escludere la voce cancellata: altrimenti la tab
      // Lista vede un fingerprint diverso a ogni notifica e rigenera in loop.
      final id = await carrotsAddedByHand(bought: true);

      await planPolentaNextMonday();
      await repo.generate(asOf: asOf);

      final saved = (await repo.watchList().first)!.planHash;
      expect(await repo.currentPlanHash(listId: id, asOf: asOf), saved);
      expect(await repo.watchPlanHash(listId: id).first,
          await repo.currentPlanHash(listId: id),
          reason: 'stream e lettura one-shot vedono lo stesso insieme');
    });

    test('G6 — "Reset spesa" toglie le voci comprate, tiene le altre',
        () async {
      await seedIngredient('carote', 'Carote');
      await seedIngredient('latte', 'Latte');
      final id = await repo.generate(asOf: asOf);
      await addManual(id, 'carote', 500, addedAt);
      await addManual(id, 'latte', 1000, addedAt);
      await repo.addManualItem(id, name: 'Tovaglioli');
      await repo.addManualItem(id, name: 'Spugne');

      await repo.setIngredientChecked(id, 'carote', true);
      await setCheckedAt('carote', checkedAt);
      final tovaglioli = (await repo.watchManualItems(id).first)
          .firstWhere((m) => m.name == 'Tovaglioli');
      await repo.setManualChecked(id, tovaglioli.id, true);

      await repo.resetChecks(id);
      await repo.generate(asOf: asOf);

      final left = await db.select(db.listManualItems).get();
      expect(left.map((m) => m.name).toSet(), {'latte', 'Spugne'});
      final items = await repo.watchGeneratedItems(id).first;
      expect(items.map((i) => i.ingredientId), ['latte']);
      expect(await db.select(db.listChecks).get(), isEmpty);
    });

    test('G7 — «Pianifica…» (FR-43): una voce già comprata non blocca la '
        'spunta del posseduto', () async {
      final id = await carrotsAddedByHand(bought: true);
      final thursday = planWindow(asOf, DateTime.monday)
          .firstWhere((d) => d.dayOfWeek == DateTime.thursday);

      final r = await repo.planDishCheckingOwned(
        dishId: 'polenta',
        day: thursday,
        ownedIngredientIds: {'carote'},
        asOf: asOf,
      );
      expect(r.checked, 1);
      expect(r.keptForOtherDinners, 0,
          reason: 'le carote a mano erano comprate, non di un\'altra cena');

      final row = await carrots(id);
      expect(row.displayQty, 200);
      expect(row.checked, isTrue);
    });
  });

  group('H — q.b. ri-aggiunto dopo la spunta (caso "biscotti per bambini")',
      () {
    final addedAt = DateTime.utc(2026, 7, 13, 10);
    final checkedAt = DateTime.utc(2026, 7, 13, 18);
    final reAddedAt = DateTime.utc(2026, 7, 14, 9);

    Future<void> seedQb(String id, String name) async {
      final now = DateTime.now().toUtc();
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: id,
            householdId: householdId,
            name: name,
            unit: 'pz',
            isQb: const Value(true),
            alwaysInList: const Value(false),
            nameModified: const Value(false),
            roundingKind: const Value('whole'),
            createdAt: now,
            updatedAt: now,
          ));
    }

    Future<void> setAddedAt(String ingredientId, DateTime t) =>
        (db.update(db.listManualItems)
              ..where((m) => m.ingredientId.equals(ingredientId)))
            .write(ListManualItemsCompanion(createdAt: Value(t)));

    Future<void> setCheckedAt(String ingredientId, DateTime t) =>
        (db.update(db.listChecks)
              ..where((c) => c.ingredientId.equals(ingredientId)))
            .write(ListChecksCompanion(updatedAt: Value(t)));

    Future<GeneratedItemView?> biscotti(String id) async {
      final rows = (await repo.watchGeneratedItems(id).first)
          .where((i) => i.ingredientId == 'biscotti')
          .toList();
      return rows.isEmpty ? null : rows.first;
    }

    test('H1 — ri-aggiunto a mano dopo la spunta: la spunta si azzera e '
        'riappare', () async {
      await seedQb('biscotti', 'Biscotti per bambini');
      final id = await repo.generate(asOf: asOf);

      // Primo giro: aggiunto, spuntato, comprato.
      await repo.addManualItem(id,
          name: 'Biscotti per bambini', ingredientId: 'biscotti');
      await setAddedAt('biscotti', addedAt);
      await repo.generate(asOf: asOf);
      await repo.setIngredientChecked(id, 'biscotti', true);
      await setCheckedAt('biscotti', checkedAt);
      await repo.generate(asOf: asOf);

      // Un q.b. non "cresce": la riga resta, ma spuntata e nascosta
      // dall'imbuto. È lo stato che l'utente ha segnalato.
      expect((await biscotti(id))!.checked, isTrue);

      // Secondo giro: l'utente lo ri-aggiunge a mano.
      await repo.addManualItem(id,
          name: 'Biscotti per bambini', ingredientId: 'biscotti');
      await setAddedAt('biscotti', reAddedAt);
      await repo.generate(asOf: asOf);

      final row = await biscotti(id);
      expect(row, isNotNull, reason: 'la riga deve esistere nel layer generato');
      expect(row!.checked, isFalse,
          reason: 'la spunta vecchia va azzerata: è un fabbisogno nuovo');
      expect(await db.select(db.listChecks).get(), isEmpty);
    });

    test('H2 — ricorrente q.b. spuntato e NON ri-aggiunto: resta nascosto '
        'fino a "Reset spesa"', () async {
      // Il discriminante è la ri-aggiunta, non il solo essere q.b.: un
      // ricorrente comprato deve restare spuntato (FR-29/31).
      final now = DateTime.now().toUtc();
      await db.into(db.ingredients).insert(IngredientsCompanion.insert(
            id: 'sale',
            householdId: householdId,
            name: 'Sale',
            unit: 'pz',
            isQb: const Value(true),
            alwaysInList: const Value(true),
            nameModified: const Value(false),
            roundingKind: const Value('whole'),
            createdAt: now,
            updatedAt: now,
          ));
      final id = await repo.generate(asOf: asOf);
      await repo.setIngredientChecked(id, 'sale', true);
      await setCheckedAt('sale', checkedAt);
      await repo.generate(asOf: asOf);

      final row = (await repo.watchGeneratedItems(id).first)
          .firstWhere((i) => i.ingredientId == 'sale');
      expect(row.checked, isTrue,
          reason: 'nessuna ri-aggiunta: la spunta persiste come per gli altri');
    });
  });
}
