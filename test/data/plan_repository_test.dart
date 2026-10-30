import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/week.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/repositories/plan_repository.dart';

/// Verifies the planning flow on a "PowerSync-style" schema
/// (tables without DEFAULT), so as to also catch any unapplied drift
/// defaults (e.g. plan_day_dish.sort_order).
void main() {
  late AppDatabase db;
  const householdId = 'hh-1';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customStatement('''
      CREATE TABLE household (
        id TEXT PRIMARY KEY, name TEXT, default_guests INTEGER,
        week_start_day INTEGER, seeded_at TEXT,
        created_at TEXT, updated_at TEXT)''');
    await db.customStatement('''
      CREATE TABLE dish (
        id TEXT PRIMARY KEY, household_id TEXT, name TEXT,
        difficulty TEXT, time_estimate TEXT, recipe_url TEXT, recipe_source TEXT, is_favorite INTEGER,
        seed_key TEXT, name_modified INTEGER DEFAULT 0,
        created_at TEXT, updated_at TEXT)''');
    await db.customStatement('''
      CREATE TABLE week_plan (
        id TEXT PRIMARY KEY, household_id TEXT, year INTEGER, week INTEGER,
        created_at TEXT, updated_at TEXT)''');
    await db.customStatement('''
      CREATE TABLE plan_day (
        id TEXT PRIMARY KEY, week_plan_id TEXT, household_id TEXT,
        day_of_week INTEGER, guests INTEGER,
        created_at TEXT, updated_at TEXT)''');
    await db.customStatement('''
      CREATE TABLE plan_day_dish (
        id TEXT PRIMARY KEY, plan_day_id TEXT, dish_id TEXT, household_id TEXT,
        sort_order INTEGER, auto_assigned INTEGER DEFAULT 0, created_at TEXT)''');

    // A household with default guests 4.
    final now = DateTime.now().toUtc();
    await db.into(db.households).insert(HouseholdsCompanion.insert(
          id: householdId,
          defaultGuests: const Value(4),
          weekStartDay: const Value(1),

          createdAt: now,
          updatedAt: now,
        ));
  });

  tearDown(() async => db.close());

  Future<String> seedDish(String name) async {
    final now = DateTime.now().toUtc();
    final id = 'dish-$name';
    await db.into(db.dishes).insert(DishesCompanion.insert(
          id: id,
          householdId: householdId,
          name: name,
          createdAt: now,
          updatedAt: now,
        ));
    return id;
  }

  test('ensurePlanDay creates the evening with default guests and is idempotent',
      () async {
    final repo = PlanRepository(db, householdId);
    final day1 = await repo.ensurePlanDay(2026, 25, DateTime.monday);
    expect(day1.guests, 4);
    expect(day1.dayOfWeek, DateTime.monday);

    final day2 = await repo.ensurePlanDay(2026, 25, DateTime.monday);
    expect(day2.id, day1.id);

    final count =
        await db.customSelect('SELECT COUNT(*) AS c FROM plan_day').getSingle();
    expect(count.read<int>('c'), 1);
  });

  test('setGuests updates the guests of the evening', () async {
    final repo = PlanRepository(db, householdId);
    final day = await repo.ensurePlanDay(2026, 25, DateTime.tuesday);
    await repo.setGuests(day.id, 6);

    final overview = await repo
        .watchWeekOverview((await repo.watchWeekPlan(2026, 25).first)!.id)
        .first;
    expect(overview[DateTime.tuesday]!.guests, 6);
  });

  test('addDishes assigns the dishes without duplicates and counts them', () async {
    final repo = PlanRepository(db, householdId);
    final pasta = await seedDish('Pasta');
    final sugo = await seedDish('Sugo');

    final day = await repo.ensurePlanDay(2026, 25, DateTime.friday);
    await repo.addDishes(day.id, [pasta, sugo]);
    // Re-adds pasta: it must be ignored (no duplicates).
    await repo.addDishes(day.id, [pasta]);

    final entries = await repo.watchDayDishes(day.id).first;
    expect(entries.map((e) => e.dishName), ['Pasta', 'Sugo']);

    final weekPlan = (await repo.watchWeekPlan(2026, 25).first)!;
    final overview = await repo.watchWeekOverview(weekPlan.id).first;
    expect(overview[DateTime.friday]!.dishCount, 2);
  });

  test('removeDish removes the dish from the evening', () async {
    final repo = PlanRepository(db, householdId);
    final pasta = await seedDish('Pasta');
    final day = await repo.ensurePlanDay(2026, 25, DateTime.saturday);
    await repo.addDishes(day.id, [pasta]);

    var entries = await repo.watchDayDishes(day.id).first;
    expect(entries, hasLength(1));

    await repo.removeDish(entries.single.planDayDishId);
    entries = await repo.watchDayDishes(day.id).first;
    expect(entries, isEmpty);
  });

  test('the same dish can be in different days (FR-9)', () async {
    final repo = PlanRepository(db, householdId);
    final pasta = await seedDish('Pasta');
    final mon = await repo.ensurePlanDay(2026, 25, DateTime.monday);
    final tue = await repo.ensurePlanDay(2026, 25, DateTime.tuesday);
    await repo.addDishes(mon.id, [pasta]);
    await repo.addDishes(tue.id, [pasta]);

    expect(await repo.watchDayDishes(mon.id).first, hasLength(1));
    expect(await repo.watchDayDishes(tue.id).first, hasLength(1));
  });

  group('cross-device duplicate week_plan convergence', () {
    // Simulates two paired devices each lazily creating a week_plan for the
    // same (household, year, week) before syncing: the server's
    // UNIQUE(household_id, year, week) rejects the loser, but locally both rows
    // coexist during the sync window. The repo must converge on the oldest and
    // not throw / lose dishes. Regression for the "dishes disappear / can't add
    // / list doesn't update" report on a two-device setup.
    Future<void> insertWeekPlan(String id, DateTime createdAt) async {
      await db.into(db.weekPlans).insert(WeekPlansCompanion.insert(
            id: id,
            householdId: householdId,
            year: 2026,
            week: 25,
            createdAt: createdAt,
            updatedAt: createdAt,
          ));
    }

    Future<void> insertPlanDay(
        String id, String weekPlanId, int dow, DateTime createdAt) async {
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: id,
            weekPlanId: weekPlanId,
            householdId: householdId,
            dayOfWeek: dow,
            guests: 4,
            createdAt: createdAt,
            updatedAt: createdAt,
          ));
    }

    test('watchWeekPlan returns the oldest row instead of throwing', () async {
      final repo = PlanRepository(db, householdId);
      final t0 = DateTime.utc(2026, 1, 1);
      await insertWeekPlan('wp-old', t0);
      await insertWeekPlan('wp-new', t0.add(const Duration(minutes: 1)));

      final wp = await repo.watchWeekPlan(2026, 25).first;
      expect(wp!.id, 'wp-old');
    });

    test('ensurePlanDay merges duplicates: dishes from both survive', () async {
      final repo = PlanRepository(db, householdId);
      final t0 = DateTime.utc(2026, 1, 1);
      await insertWeekPlan('wp-old', t0);
      await insertWeekPlan('wp-new', t0.add(const Duration(minutes: 1)));

      final pasta = await seedDish('Pasta');
      final riso = await seedDish('Riso');
      // Device A put Pasta on Monday under the canonical (older) plan…
      await insertPlanDay('pd-a-mon', 'wp-old', DateTime.monday, t0);
      await repo.addDishes('pd-a-mon', [pasta]);
      // …Device B put Riso on the same Monday under its own (loser) plan.
      await insertPlanDay('pd-b-mon', 'wp-new', DateTime.monday, t0);
      await repo.addDishes('pd-b-mon', [riso]);

      // Opening any evening triggers convergence.
      final day = await repo.ensurePlanDay(2026, 25, DateTime.monday);
      expect(day.id, 'pd-a-mon'); // canonical evening kept

      // One week_plan, one Monday evening, both dishes present.
      final plans = await db
          .customSelect('SELECT COUNT(*) AS c FROM week_plan')
          .getSingle();
      expect(plans.read<int>('c'), 1);
      final entries = await repo.watchDayDishes('pd-a-mon').first;
      expect(entries.map((e) => e.dishName).toSet(), {'Pasta', 'Riso'});
    });

    test('convergeWeek re-homes an evening the canonical plan lacks', () async {
      final repo = PlanRepository(db, householdId);
      final t0 = DateTime.utc(2026, 1, 1);
      await insertWeekPlan('wp-old', t0);
      await insertWeekPlan('wp-new', t0.add(const Duration(minutes: 1)));

      final pasta = await seedDish('Pasta');
      // Only the loser plan has a Tuesday evening.
      await insertPlanDay('pd-b-tue', 'wp-new', DateTime.tuesday, t0);
      await repo.addDishes('pd-b-tue', [pasta]);

      await repo.convergeWeek(2026, 25);

      final wp = (await repo.watchWeekPlan(2026, 25).first)!;
      expect(wp.id, 'wp-old');
      final overview = await repo.watchWeekOverview(wp.id).first;
      expect(overview[DateTime.tuesday]!.dishes.map((d) => d.name), ['Pasta']);
      final plans = await db
          .customSelect('SELECT COUNT(*) AS c FROM week_plan')
          .getSingle();
      expect(plans.read<int>('c'), 1);
    });
  });

  group('FR-19 copy previous week', () {
    test('hasPlannedDishes reflects the planned dishes', () async {
      final repo = PlanRepository(db, householdId);
      expect(await repo.hasPlannedDishes(2026, 25), false);
      final pasta = await seedDish('Pasta');
      final day = await repo.ensurePlanDay(2026, 25, DateTime.monday);
      expect(await repo.hasPlannedDishes(2026, 25), false); // empty evening
      await repo.addDishes(day.id, [pasta]);
      expect(await repo.hasPlannedDishes(2026, 25), true);
    });

    test('copies dishes and guests into the destination week', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      final mon = await repo.ensurePlanDay(2026, 25, DateTime.monday);
      await repo.setGuests(mon.id, 6);
      await repo.addDishes(mon.id, [pasta]);

      await repo.copyWeek(
          fromYear: 2026, fromWeek: 25, toYear: 2026, toWeek: 26, replace: false);

      final target = await repo.ensurePlanDay(2026, 26, DateTime.monday);
      expect(target.guests, 6);
      final entries = await repo.watchDayDishes(target.id).first;
      expect(entries.map((e) => e.dishName), ['Pasta']);
    });

    test('replace clears the existing dishes of the destination', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      final riso = await seedDish('Riso');
      final src = await repo.ensurePlanDay(2026, 25, DateTime.monday);
      await repo.addDishes(src.id, [pasta]);
      final dst = await repo.ensurePlanDay(2026, 26, DateTime.monday);
      await repo.addDishes(dst.id, [riso]);

      await repo.copyWeek(
          fromYear: 2026, fromWeek: 25, toYear: 2026, toWeek: 26, replace: true);
      final entries = await repo.watchDayDishes(dst.id).first;
      expect(entries.map((e) => e.dishName), ['Pasta']);
    });

    test('merge adds without duplicates', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      final riso = await seedDish('Riso');
      final src = await repo.ensurePlanDay(2026, 25, DateTime.monday);
      await repo.addDishes(src.id, [pasta, riso]);
      final dst = await repo.ensurePlanDay(2026, 26, DateTime.monday);
      await repo.addDishes(dst.id, [riso]);

      await repo.copyWeek(
          fromYear: 2026, fromWeek: 25, toYear: 2026, toWeek: 26, replace: false);
      final entries = await repo.watchDayDishes(dst.id).first;
      expect(entries.map((e) => e.dishName).toSet(), {'Pasta', 'Riso'});
      expect(entries, hasLength(2));
    });
  });

  group('household non ancora sincronizzato', () {
    // `ensureHousehold` (bootstrap.dart) NON scrive household/membership in
    // locale: le crea `bootstrap_household()` lato server e arrivano via
    // sync-down. Fra la RPC e il primo checkpoint l'app gira con un
    // householdId valido ma senza la sua riga — finestra che al primo avvio
    // dura a lungo, perché la coda di upload contiene anche l'intero batch
    // ricette FR-36. Con `getSingle()` la lettura sollevava
    // `Bad state: No element` e la schermata cena restava sullo spinner per
    // sempre; il Piano perdeva il giorno di inizio settimana con
    // un'eccezione asincrona non catturata.
    setUp(() async {
      await db.customStatement('DELETE FROM household');
    });

    test('ensurePlanDay crea la cena con i commensali di default', () async {
      final repo = PlanRepository(db, householdId);
      final day = await repo.ensurePlanDay(2026, 31, DateTime.friday);
      expect(day.guests, 4);
    });

    test('defaultGuests e weekStartDay degradano sui default di schema',
        () async {
      final repo = PlanRepository(db, householdId);
      expect(await repo.defaultGuests(), 4);
      expect(await repo.weekStartDay(), 0);
    });

    test('watchWeekStartDay emette il default anche senza riga household',
        () async {
      final repo = PlanRepository(db, householdId);
      expect(await repo.watchWeekStartDay().first, 0);
    });
  });

  group('watchWeekStartDay (FR-20 reattivo)', () {
    // Il Piano vive in un IndexedStack: il suo State sopravvive alla
    // navigazione e didChangeDependencies non rigira tornando da
    // Impostazioni. Con la lettura one-shot, cambiare il giorno di inizio
    // settimana non sortiva alcun effetto fino a un reload — e un cambio
    // fatto dall'altro device (sync-down) non arrivava mai.
    test('ri-emette quando la riga household cambia', () async {
      final repo = PlanRepository(db, householdId);
      final emitted = <int>[];
      final sub = repo.watchWeekStartDay().listen(emitted.add);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emitted, [1]);

      await (db.update(db.households)
            ..where((h) => h.id.equals(householdId)))
          .write(const HouseholdsCompanion(weekStartDay: Value(7)));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emitted.last, 7);
      await sub.cancel();
    });
  });

  group('finestra di sync cross-device', () {
    test('ensurePlanDay con cena duplicata sceglie la più vecchia, non lancia',
        () async {
      final repo = PlanRepository(db, householdId);
      final day = await repo.ensurePlanDay(2026, 31, DateTime.monday);
      // Simula il duplicato arrivato in sync-down dall'altro device: stessa
      // (week_plan, day_of_week), id diverso, creato DOPO.
      final wp = await (db.select(db.weekPlans)
            ..where((w) => w.year.equals(2026) & w.week.equals(31)))
          .getSingle();
      await db.into(db.planDays).insert(PlanDaysCompanion.insert(
            id: 'pd-dup',
            weekPlanId: wp.id,
            householdId: householdId,
            dayOfWeek: DateTime.monday,
            guests: 6,
            createdAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
            updatedAt: DateTime.now().toUtc(),
          ));

      // Prima: getSingleOrNull → "Too many elements" → schermata cena in
      // errore. Ora: convergenza deterministica sulla riga più vecchia.
      final resolved = await repo.ensurePlanDay(2026, 31, DateTime.monday);
      expect(resolved.id, day.id);
    });
  });

  group('finestra spostata (FR-20 v2 — inizio settimana ≠ lunedì)', () {
    // Finestra con inizio = domenica intorno a martedì 4/8/2026:
    // dom 2/8 (ISO 2026-w31, dow 7) + lun 3 … sab 8 (ISO 2026-w32, dow 1..6).
    // La settimana ISO resta l'unità dati: la finestra ne attraversa due.
    final window = planWindow(DateTime(2026, 8, 4), DateTime.sunday);

    test('watchWindowOverview attraversa due settimane ISO e ignora i giorni '
        'fuori finestra', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      final riso = await seedDish('Riso');
      final polpette = await seedDish('Polpette');

      // Dentro la finestra: la domenica a cavallo (w31) e il lunedì (w32).
      final sun = await repo.ensurePlanDay(2026, 31, DateTime.sunday);
      await repo.addDishes(sun.id, [pasta]);
      final mon = await repo.ensurePlanDay(2026, 32, DateTime.monday);
      await repo.addDishes(mon.id, [riso]);
      // Fuori finestra: la domenica DI CHIUSURA della w32 (9/8).
      final outside = await repo.ensurePlanDay(2026, 32, DateTime.sunday);
      await repo.addDishes(outside.id, [polpette]);

      final overview = await repo.watchWindowOverview(window).first;
      expect(
        overview[(year: 2026, week: 31, dayOfWeek: DateTime.sunday)]!
            .dishes
            .map((d) => d.name),
        ['Pasta'],
      );
      expect(
        overview[(year: 2026, week: 32, dayOfWeek: DateTime.monday)]!
            .dishes
            .map((d) => d.name),
        ['Riso'],
      );
      expect(
        overview.containsKey(
            (year: 2026, week: 32, dayOfWeek: DateTime.sunday)),
        isFalse,
        reason: 'la cena fuori finestra non deve comparire',
      );
    });

    test('hasPlannedDishesWindow vede solo i giorni della finestra', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      // Solo la domenica di chiusura della w32 (fuori finestra) ha una cena.
      final outside = await repo.ensurePlanDay(2026, 32, DateTime.sunday);
      await repo.addDishes(outside.id, [pasta]);
      expect(await repo.hasPlannedDishesWindow(window), isFalse);

      // La domenica a cavallo (w31, dentro la finestra) invece conta.
      final sun = await repo.ensurePlanDay(2026, 31, DateTime.sunday);
      await repo.addDishes(sun.id, [pasta]);
      expect(await repo.hasPlannedDishesWindow(window), isTrue);
    });

    test('surpriseMeWindow riempie il primo giorno vuoto nella SUA settimana '
        'ISO (la domenica a cavallo)', () async {
      final repo = PlanRepository(db, householdId);
      await seedDish('Pasta'); // un solo candidato → riempie un solo giorno
      final result = await repo.surpriseMeWindow(window);
      expect(result.filledCount, 1);

      // Il primo giorno della finestra è la domenica del 2/8: la cena deve
      // stare sotto week_plan (2026, 31) con dow 7 — non sotto la w32.
      final wp = await (db.select(db.weekPlans)
            ..where((w) => w.year.equals(2026) & w.week.equals(31)))
          .getSingle();
      final overview = await repo.watchWeekOverview(wp.id).first;
      expect(overview[DateTime.sunday]!.dishCount, 1);
    });

    test('undoSurpriseMeWindow non tocca gli auto-assegnati fuori finestra',
        () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      final riso = await seedDish('Riso');
      // Auto-assegnato DENTRO (domenica a cavallo, w31)…
      final sun = await repo.ensurePlanDay(2026, 31, DateTime.sunday);
      await repo.addDishes(sun.id, [pasta], autoAssigned: true);
      // …e FUORI finestra (domenica di chiusura, w32).
      final outside = await repo.ensurePlanDay(2026, 32, DateTime.sunday);
      await repo.addDishes(outside.id, [riso], autoAssigned: true);

      expect(await repo.watchHasAutoAssignedWindow(window).first, isTrue);
      await repo.undoSurpriseMeWindow(window);
      expect(await repo.watchHasAutoAssignedWindow(window).first, isFalse,
          reason: 'dentro la finestra non resta nulla di auto-assegnato');
      expect(await repo.watchDayDishes(sun.id).first, isEmpty);
      expect(await repo.watchDayDishes(outside.id).first, hasLength(1),
          reason: 'la cena fuori finestra deve sopravvivere all\'undo');
    });

    test('copyWindow copia giorno-per-giorno attraverso il confine ISO',
        () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      // Finestra precedente: dom 26/7 (ISO w30, dow 7) … sab 1/8 (w31).
      final from = planWindow(DateTime(2026, 7, 28), DateTime.sunday);
      expect(from.first.week, 30); // sanity della fixture

      final srcSun = await repo.ensurePlanDay(2026, 30, DateTime.sunday);
      await repo.setGuests(srcSun.id, 6);
      await repo.addDishes(srcSun.id, [pasta]);

      await repo.copyWindow(from: from, to: window, replace: false);

      // La domenica sorgente (w30) atterra sulla domenica della finestra
      // di destinazione: 2/8, cioè (2026, w31, dow 7).
      final dst = await repo.ensurePlanDay(2026, 31, DateTime.sunday);
      expect(dst.guests, 6);
      final entries = await repo.watchDayDishes(dst.id).first;
      expect(entries.map((e) => e.dishName), ['Pasta']);
    });
  });

  group('Sorprendimi — glue di repository (FR-26/27)', () {
    test('surpriseMe riempie i giorni vuoti e undo li svuota', () async {
      final repo = PlanRepository(db, householdId);
      await seedDish('Pasta');
      final result = await repo.surpriseMe(2026, 32);
      expect(result.filledCount, greaterThan(0));

      expect(await repo.watchHasAutoAssigned(2026, 32).first, true);

      await repo.undoSurpriseMe(2026, 32);
      expect(await repo.watchHasAutoAssigned(2026, 32).first, false);
    });

    test('watchHasAutoAssigned si spegne rimuovendo a mano il piatto',
        () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Riso');
      final day = await repo.ensurePlanDay(2026, 33, DateTime.tuesday);
      await repo.addDishes(day.id, [pasta], autoAssigned: true);

      final stream = repo.watchHasAutoAssigned(2026, 33);
      expect(await stream.first, true);

      // Rimozione manuale (non undoSurpriseMe): prima lo stream non
      // osservava plan_day_dish e il bottone "Annulla" restava acceso.
      final pdd = await db.select(db.planDayDishes).get();
      for (final row in pdd.where((p) => p.planDayId == day.id)) {
        await repo.removeDish(row.id);
      }
      expect(await repo.watchHasAutoAssigned(2026, 33).first, false);
    });
  });

  group('Sorprendimi stasera — un giorno della finestra (FR-46)', () {
    // Una finestra nel futuro lontano: lì nessun piatto ha una "ultima
    // volta" (contano solo le settimane passate/correnti), quindi l'unica
    // cosa che può scartare un candidato è il contesto della finestra.
    final window = planWindow(DateTime(2099, 8, 5), DateTime.monday);
    final today = window[2];
    PlanDayKey keyOf(PlanWindowDay d) =>
        (year: d.year, week: d.week, dayOfWeek: d.dayOfWeek);

    test('riempie SOLO il giorno richiesto, con auto_assigned', () async {
      final repo = PlanRepository(db, householdId);
      await seedDish('Pasta');
      await seedDish('Riso');
      final result = await repo.surpriseMeWindow(window, only: [today]);
      expect(result.requestedCount, 1);
      expect(result.filledCount, 1);

      final overview = await repo.watchWindowOverview(window).first;
      expect(overview.keys, [keyOf(today)],
          reason: 'gli altri sei giorni vuoti restano vuoti');
      expect(await repo.watchHasAutoAssignedWindow([today]).first, isTrue,
          reason: '"Annulla" deve poterlo togliere');
    });

    test('il resto della finestra è contesto: un piatto già in settimana '
        'non viene riproposto', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta'); // primo per id a parità
      final riso = await seedDish('Riso');
      final fri = window[4];
      final day = await repo.ensurePlanDay(fri.year, fri.week, fri.dayOfWeek);
      await repo.addDishes(day.id, [pasta]);

      final result = await repo.surpriseMeWindow(window, only: [today]);
      expect(result.assignments, {today.dayOfWeek: riso});
    });

    test('stasera già pianificata: niente da riempire', () async {
      final repo = PlanRepository(db, householdId);
      final pasta = await seedDish('Pasta');
      await seedDish('Riso');
      final day =
          await repo.ensurePlanDay(today.year, today.week, today.dayOfWeek);
      await repo.addDishes(day.id, [pasta]);

      final result = await repo.surpriseMeWindow(window, only: [today]);
      expect(result.requestedCount, 0);
      expect(result.filledCount, 0);
      expect(await repo.watchDayDishes(day.id).first, hasLength(1));
    });

    test("l'Annulla della SnackBar (finestra di un giorno) toglie solo "
        'stasera', () async {
      final repo = PlanRepository(db, householdId);
      await seedDish('Pasta');
      await seedDish('Riso');
      await repo.surpriseMeWindow(window, only: [today]);
      await repo.surpriseMeWindow(window, only: [window[0]]);
      await repo.undoSurpriseMeWindow([today]);

      final overview = await repo.watchWindowOverview(window).first;
      expect(overview[keyOf(today)]?.dishCount ?? 0, 0);
      expect(overview[keyOf(window[0])]!.dishCount, 1,
          reason: "l'auto-assegnato di un altro giorno sopravvive");
    });
  });
}
