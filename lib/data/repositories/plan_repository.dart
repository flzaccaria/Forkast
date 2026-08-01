import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/surprise_me.dart';
import '../../core/week.dart';
import '../database.dart';

/// Seed-translatable dish name carried by plan DTOs.
class DishSeedInfo {
  const DishSeedInfo({
    required this.name,
    this.seedKey,
    this.nameModified = false,
  });

  final String name;
  final String? seedKey;
  final bool nameModified;
}

/// Summary of an evening for the weekly view.
class DayOverview {
  DayOverview({
    required this.planDayId,
    required this.guests,
    this.dishes = const [],
  });

  final String planDayId;
  final int guests;
  final List<DishSeedInfo> dishes;

  int get dishCount => dishes.length;
}

/// A dish assigned to an evening, with the name resolved from the catalog.
class PlanDishEntry {
  PlanDishEntry({
    required this.planDayDishId,
    required this.dishId,
    required this.dishName,
    this.seedKey,
    this.nameModified = false,
  });

  final String planDayDishId;
  final String dishId;
  final String dishName;
  final String? seedKey;
  final bool nameModified;
}

/// Weekly planning (FR-7/8/9). All filtered by household (ADR-005),
/// client-side UUIDs (ADR-003), local-first writes.
///
/// `week_plan` and `plan_day` are created lazily: an empty week or evening
/// does not generate rows until the user assigns guests or dishes.
class PlanRepository {
  PlanRepository(this._db, this._householdId);

  final AppDatabase _db;
  final String _householdId;

  static const _uuid = Uuid();

  /// Riga household, **se già presente in locale**.
  ///
  /// Può legittimamente non esserci: `ensureHousehold` (bootstrap.dart) NON
  /// scrive household e membership in locale — le crea il server con
  /// `bootstrap_household()` e arrivano sul dispositivo via sync-down. Fra la
  /// RPC e il primo checkpoint PowerSync l'app gira quindi con un
  /// `householdId` valido ma **senza** la sua riga, e la finestra può durare
  /// parecchio quando la coda di upload è piena (al primo avvio ci finisce
  /// anche l'intero batch ricette FR-36, ~15.000 righe).
  ///
  /// Prima qui c'era `getSingle()`, che in quella finestra solleva
  /// `Bad state: No element`. Le conseguenze non erano un errore visibile ma
  /// due schermate rotte in silenzio: la cena restava sullo spinner per sempre
  /// (`ensurePlanDay` → `defaultGuests`) e il Piano perdeva il giorno di inizio
  /// settimana con un'eccezione asincrona non catturata. Local-first significa
  /// anche degradare su un default, non piantarsi.
  Future<Household?> _householdOrNull() =>
      (_db.select(_db.households)..where((h) => h.id.equals(_householdId)))
          .getSingleOrNull();

  /// Commensali di default (FR-8). In assenza della riga household vale 4,
  /// lo stesso default dello schema.
  Future<int> defaultGuests() async =>
      (await _householdOrNull())?.defaultGuests ?? 4;

  /// Configured week start day (FR-20), `DateTime.weekday` convention
  /// (1 = Monday … 7 = Sunday). 0 = non impostato → lunedì, come da schema.
  Future<int> weekStartDay() async =>
      (await _householdOrNull())?.weekStartDay ?? 0;

  /// Versione reattiva di [weekStartDay]: ri-emette quando la riga household
  /// cambia — modifica locale da Impostazioni O sync-down dall'altro device.
  ///
  /// Serve perché il Piano vive in un `IndexedStack`: il suo State sopravvive
  /// alla navigazione, e `didChangeDependencies` NON rigira tornando da
  /// Impostazioni. Con la lettura one-shot il nuovo giorno di inizio veniva
  /// scritto e sincronizzato ma la griglia restava su quello vecchio fino a
  /// un reload — "l'impostazione non fa niente". Stessa regola delle altre
  /// letture household: la riga può non esserci ancora (sync-down in corso),
  /// si degrada sul default di schema invece di lanciare.
  Stream<int> watchWeekStartDay() {
    return (_db.select(_db.households)
          ..where((h) => h.id.equals(_householdId)))
        .watchSingleOrNull()
        .map((h) => h?.weekStartDay ?? 0);
  }

  /// All past week plans (year/week < current), ordered descending.
  Stream<List<WeekPlan>> watchPastWeekPlans() {
    final now = DateTime.now();
    final currentYear = isoWeekYear(now);
    final currentWeek = isoWeekNumber(now);
    return (_db.select(_db.weekPlans)
          ..where((w) =>
              w.householdId.equals(_householdId) &
              (w.year.isSmallerThanValue(currentYear) |
                  (w.year.equals(currentYear) &
                      w.week.isSmallerThanValue(currentWeek))))
          ..orderBy([
            (w) => OrderingTerm.desc(w.year),
            (w) => OrderingTerm.desc(w.week),
          ]))
        .watch();
  }

  /// The week plan for (household, year, week), or null.
  ///
  /// Two devices can each lazily create a `week_plan` for the same period
  /// before syncing (client UUIDs, ADR-003). The server's
  /// `UNIQUE(household_id, year, week)` rejects the loser's upload, but during
  /// the sync window both rows exist locally. We pick the **oldest**
  /// deterministically (`created_at`, then `id`) so both devices converge on
  /// the same canonical row — mirroring the global shopping-list singleton
  /// guard — instead of throwing on `watchSingleOrNull` and rendering the week
  /// as empty. Physical cleanup of the losers happens in [convergeWeek] /
  /// [_ensureWeekPlan].
  Stream<WeekPlan?> watchWeekPlan(int year, int week) {
    return (_db.select(_db.weekPlans)
          ..where((w) =>
              w.householdId.equals(_householdId) &
              w.year.equals(year) &
              w.week.equals(week))
          ..orderBy([
            (w) => OrderingTerm.asc(w.createdAt),
            (w) => OrderingTerm.asc(w.id),
          ])
          ..limit(1))
        .watchSingleOrNull();
  }

  /// Per-day summary (guests + dishes) of the week, indexed by `dayOfWeek`.
  /// Reactive to changes on evenings and dishes. Carries seed data for
  /// render-time name translation.
  Stream<Map<int, DayOverview>> watchWeekOverview(String weekPlanId) {
    return _db
        .customSelect(
          'SELECT pd.id AS id, pd.day_of_week AS day_of_week, '
          'pd.guests AS guests, '
          'd.name AS dish_name, d.seed_key AS dish_seed_key, '
          'd.name_modified AS dish_name_modified '
          'FROM plan_day pd '
          'LEFT JOIN plan_day_dish pdd ON pdd.plan_day_id = pd.id '
          'LEFT JOIN dish d ON d.id = pdd.dish_id '
          'WHERE pd.week_plan_id = ? '
          'ORDER BY pd.day_of_week, pdd.sort_order',
          variables: [Variable.withString(weekPlanId)],
          readsFrom: {_db.planDays, _db.planDayDishes, _db.dishes},
        )
        .watch()
        .map((rows) {
      final map = <int, _OverviewAccum>{};
      for (final row in rows) {
        final dow = row.read<int>('day_of_week');
        final accum = map.putIfAbsent(
          dow,
          () => _OverviewAccum(
            planDayId: row.read<String>('id'),
            guests: row.read<int>('guests'),
          ),
        );
        final dishName = row.readNullable<String>('dish_name');
        if (dishName != null) {
          accum.dishes.add(DishSeedInfo(
            name: dishName,
            seedKey: row.readNullable<String>('dish_seed_key'),
            nameModified:
                (row.readNullable<int>('dish_name_modified') ?? 0) == 1,
          ));
        }
      }
      return {
        for (final e in map.entries)
          e.key: DayOverview(
            planDayId: e.value.planDayId,
            guests: e.value.guests,
            dishes: e.value.dishes,
          ),
      };
    });
  }

  /// Dishes of an evening, ordered, with the dish name.
  Stream<List<PlanDishEntry>> watchDayDishes(String planDayId) {
    final pdd = _db.planDayDishes;
    final dish = _db.dishes;
    final query = _db.select(pdd).join([
      innerJoin(dish, dish.id.equalsExp(pdd.dishId)),
    ])
      ..where(pdd.planDayId.equals(planDayId))
      ..orderBy([OrderingTerm(expression: pdd.sortOrder)]);
    return query.watch().map((rows) {
      return rows.map((row) {
        final p = row.readTable(pdd);
        final d = row.readTable(dish);
        return PlanDishEntry(
          planDayDishId: p.id,
          dishId: d.id,
          dishName: d.name,
          seedKey: d.seedKey,
          nameModified: d.nameModified ?? false,
        );
      }).toList();
    });
  }

  /// All `week_plan` rows for (household, year, week), oldest first. Normally
  /// one; two only transiently when devices race to create it (see
  /// [watchWeekPlan]).
  Future<List<WeekPlan>> _weekPlanRows(int year, int week) {
    return (_db.select(_db.weekPlans)
          ..where((w) =>
              w.householdId.equals(_householdId) &
              w.year.equals(year) &
              w.week.equals(week))
          ..orderBy([
            (w) => OrderingTerm.asc(w.createdAt),
            (w) => OrderingTerm.asc(w.id),
          ]))
        .get();
  }

  /// Folds duplicate ("loser") week plans into [canonicalId]: re-homes their
  /// `plan_day` rows (merging same-weekday evenings, dropping duplicate dish
  /// rows) and deletes the losers. Convergent because every device picks the
  /// same oldest canonical row, so this can run concurrently on both without
  /// diverging. Best-effort cross-device cleanup (ADR §6): the loser's upload
  /// was rejected server-side by `UNIQUE(household_id, year, week)`, so the
  /// re-homed rows land under the canonical plan (which does exist) rather than
  /// being reverted along with the loser.
  Future<void> _mergeWeekPlans(String canonicalId, List<String> loserIds) async {
    if (loserIds.isEmpty) return;
    await _db.transaction(() async {
      final now = DateTime.now().toUtc();
      for (final loserId in loserIds) {
        final loserDays = await (_db.select(_db.planDays)
              ..where((d) => d.weekPlanId.equals(loserId)))
            .get();
        for (final day in loserDays) {
          final canonDay = await (_db.select(_db.planDays)
                ..where((d) =>
                    d.weekPlanId.equals(canonicalId) &
                    d.dayOfWeek.equals(day.dayOfWeek)))
              .getSingleOrNull();
          if (canonDay == null) {
            // No canonical evening for this weekday: re-home the row wholesale.
            await (_db.update(_db.planDays)..where((d) => d.id.equals(day.id)))
                .write(PlanDaysCompanion(
              weekPlanId: Value(canonicalId),
              updatedAt: Value(now),
            ));
          } else {
            // Merge this evening's dishes into the canonical one, then drop it.
            final canonDishIds = (await (_db.select(_db.planDayDishes)
                      ..where((p) => p.planDayId.equals(canonDay.id)))
                    .get())
                .map((p) => p.dishId)
                .toSet();
            final loserDishes = await (_db.select(_db.planDayDishes)
                  ..where((p) => p.planDayId.equals(day.id)))
                .get();
            for (final pdd in loserDishes) {
              if (canonDishIds.contains(pdd.dishId)) {
                await (_db.delete(_db.planDayDishes)
                      ..where((p) => p.id.equals(pdd.id)))
                    .go();
              } else {
                await (_db.update(_db.planDayDishes)
                      ..where((p) => p.id.equals(pdd.id)))
                    .write(PlanDayDishesCompanion(
                        planDayId: Value(canonDay.id)));
                canonDishIds.add(pdd.dishId);
              }
            }
            await (_db.delete(_db.planDays)..where((d) => d.id.equals(day.id)))
                .go();
          }
        }
        await (_db.delete(_db.weekPlans)..where((w) => w.id.equals(loserId)))
            .go();
      }
    });
  }

  /// Proactively converges duplicate week plans for a period (see
  /// [watchWeekPlan]) without waiting for a write. No-op when there is ≤1 row.
  /// Called from the plan screen so merely viewing a week heals a cross-device
  /// race, not only editing it.
  Future<void> convergeWeek(int year, int week) async {
    final rows = await _weekPlanRows(year, week);
    if (rows.length <= 1) return;
    await _mergeWeekPlans(rows.first.id, rows.skip(1).map((w) => w.id).toList());
  }

  Future<String> _ensureWeekPlan(int year, int week) async {
    final existing = await _weekPlanRows(year, week);
    if (existing.isNotEmpty) {
      final canonical = existing.first.id;
      if (existing.length > 1) {
        await _mergeWeekPlans(
            canonical, existing.skip(1).map((w) => w.id).toList());
      }
      return canonical;
    }

    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    await _db.into(_db.weekPlans).insert(
          WeekPlansCompanion.insert(
            id: id,
            householdId: _householdId,
            year: year,
            week: week,
            createdAt: now,
            updatedAt: now,
          ),
        );
    return id;
  }

  /// Ensures the evening exists (year/week/dayOfWeek), creating week_plan and
  /// plan_day on the fly. A new evening's guests start from the household
  /// default (FR-8), then can be overridden.
  Future<PlanDay> ensurePlanDay(int year, int week, int dayOfWeek) async {
    final weekPlanId = await _ensureWeekPlan(year, week);
    // NON `getSingleOrNull()`: due dispositivi possono creare la stessa cena
    // offline, e nella finestra di sync entrambe le righe esistono in locale
    // (il server le converge poi via UNIQUE(week_plan_id, day_of_week)).
    // `getSingleOrNull` lì solleva "Too many elements" e la schermata cena
    // finisce nello stato d'errore. Si sceglie la più vecchia in modo
    // deterministico, come [watchWeekPlan] fa per i week plan duplicati.
    final existing = await (_db.select(_db.planDays)
          ..where((d) =>
              d.weekPlanId.equals(weekPlanId) & d.dayOfWeek.equals(dayOfWeek))
          ..orderBy([
            (d) => OrderingTerm.asc(d.createdAt),
            (d) => OrderingTerm.asc(d.id),
          ])
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) return existing;

    final now = DateTime.now().toUtc();
    final guests = await defaultGuests();
    final day = PlanDay(
      id: _uuid.v4(),
      weekPlanId: weekPlanId,
      householdId: _householdId,
      dayOfWeek: dayOfWeek,
      guests: guests,
      createdAt: now,
      updatedAt: now,
    );
    await _db.into(_db.planDays).insert(
          PlanDaysCompanion.insert(
            id: day.id,
            weekPlanId: day.weekPlanId,
            householdId: day.householdId,
            dayOfWeek: day.dayOfWeek,
            guests: day.guests,
            createdAt: day.createdAt,
            updatedAt: day.updatedAt,
          ),
        );
    return day;
  }

  /// Sets the evening's guests (FR-8). Applies to all dishes.
  Future<void> setGuests(String planDayId, int guests) {
    return (_db.update(_db.planDays)..where((d) => d.id.equals(planDayId)))
        .write(PlanDaysCompanion(
      guests: Value(guests),
      updatedAt: Value(DateTime.now().toUtc()),
    ));
  }

  /// Assigns the selected dishes to the evening, avoiding already-present
  /// duplicates. The same dish can appear on different days (FR-9).
  Future<void> addDishes(String planDayId, List<String> dishIds,
      {bool autoAssigned = false}) async {
    if (dishIds.isEmpty) return;
    final now = DateTime.now().toUtc();
    final existing = await (_db.select(_db.planDayDishes)
          ..where((p) => p.planDayId.equals(planDayId)))
        .get();
    final already = existing.map((e) => e.dishId).toSet();
    var nextSort = existing.length;

    // Insert singole e awaited, NON `batch()`: questo metodo viene chiamato
    // anche DENTRO la transazione di [copyWeek], insieme ad altre scritture e
    // — con replace=true — dopo un DELETE sulla stessa tabella: esattamente
    // la forma che sul backend web di PowerSync committava solo l'ultimo
    // statement (il bug documentato di DishRepository.update/create). I
    // piatti per cena sono una manciata: il batch non comprava niente.
    for (final dishId in dishIds) {
      if (already.contains(dishId)) continue;
      await _db.into(_db.planDayDishes).insert(
            PlanDayDishesCompanion.insert(
              id: _uuid.v4(),
              planDayId: planDayId,
              dishId: dishId,
              householdId: _householdId,
              sortOrder: Value(nextSort++),
              autoAssigned: Value(autoAssigned),
              createdAt: now,
            ),
          );
    }
  }

  Future<void> removeDish(String planDayDishId) {
    return (_db.delete(_db.planDayDishes)
          ..where((p) => p.id.equals(planDayDishId)))
        .go();
  }

  /// True if the week has at least one planned evening (with dishes).
  Future<bool> hasPlannedDishes(int year, int week) async {
    // Count across every week_plan row for the period: a transient cross-device
    // duplicate (see [watchWeekPlan]) must not hide planned dishes, and reading
    // all rows also avoids getSingleOrNull throwing on a duplicate.
    final plans = await _weekPlanRows(year, week);
    if (plans.isEmpty) return false;
    final count = _db.planDayDishes.id.count();
    final query = _db.selectOnly(_db.planDays).join([
      innerJoin(_db.planDayDishes,
          _db.planDayDishes.planDayId.equalsExp(_db.planDays.id)),
    ])
      ..addColumns([count])
      ..where(_db.planDays.weekPlanId.isIn(plans.map((p) => p.id).toList()));
    final row = await query.getSingle();
    return (row.read(count) ?? 0) > 0;
  }

  /// Copies dishes and guests from week `from` into week `to` (FR-19). The
  /// list is NOT copied: it is regenerated from the plan (ADR-004).
  ///
  /// When the destination week is not empty the behavior is chosen by the
  /// caller (open point §8 of the requirements): with [replace] = true the
  /// destination evenings are cleared first; otherwise the dishes are added
  /// to the existing ones without duplicates.
  Future<void> copyWeek({
    required int fromYear,
    required int fromWeek,
    required int toYear,
    required int toWeek,
    required bool replace,
  }) async {
    // Heal any cross-device duplicate week plans (see [watchWeekPlan]) on both
    // ends first, so the copy reads/writes a single canonical plan per period.
    await convergeWeek(fromYear, fromWeek);
    await convergeWeek(toYear, toWeek);
    final sourcePlans = await _weekPlanRows(fromYear, fromWeek);
    if (sourcePlans.isEmpty) return;
    final sourcePlan = sourcePlans.first;
    final sourceDays = await (_db.select(_db.planDays)
          ..where((d) => d.weekPlanId.equals(sourcePlan.id)))
        .get();
    if (sourceDays.isEmpty) return;

    // Single transaction: the multi-day copy must be all-or-nothing, and a
    // single commit-time notification avoids the UI catching an
    // intermediate (partially-copied) state on its first re-query.
    await _db.transaction(() async {
      for (final day in sourceDays) {
        final dishes = await (_db.select(_db.planDayDishes)
              ..where((p) => p.planDayId.equals(day.id))
              ..orderBy([(p) => OrderingTerm(expression: p.sortOrder)]))
            .get();
        if (dishes.isEmpty) continue;

        final target = await ensurePlanDay(toYear, toWeek, day.dayOfWeek);
        await setGuests(target.id, day.guests);
        if (replace) {
          await (_db.delete(_db.planDayDishes)
                ..where((p) => p.planDayId.equals(target.id)))
              .go();
        }
        await addDishes(target.id, dishes.map((d) => d.dishId).toList());
      }
    });
  }
  // --- Sorprendimi (FR-26/27) ------------------------------------------------

  /// Fills empty days of the week with dishes (FR-26). Returns the result
  /// with fill counts. Uses the "least recently planned" heuristic (P13).
  Future<SurpriseMeResult> surpriseMe(int year, int week) async {
    final weekPlanId = await _ensureWeekPlan(year, week);
    final allDays = await (_db.select(_db.planDays)
          ..where((d) => d.weekPlanId.equals(weekPlanId)))
        .get();
    final dayMap = {for (final d in allDays) d.dayOfWeek: d};

    final allDishes = await (_db.select(_db.planDayDishes)
          ..where((p) => p.planDayId
              .isIn(allDays.map((d) => d.id).toList())))
        .get();
    final dishesPerDay = <int, List<String>>{};
    for (final pdd in allDishes) {
      final day = allDays.firstWhere((d) => d.id == pdd.planDayId);
      (dishesPerDay[day.dayOfWeek] ??= []).add(pdd.dishId);
    }

    final emptyDays = <int>[];
    final assigned = <String>{};
    for (var dow = DateTime.monday; dow <= DateTime.sunday; dow++) {
      final dishes = dishesPerDay[dow] ?? [];
      if (dishes.isEmpty) {
        emptyDays.add(dow);
      } else {
        assigned.addAll(dishes);
      }
    }

    if (emptyDays.isEmpty) {
      return SurpriseMeResult(
          assignments: {}, requestedCount: 0, filledCount: 0);
    }

    final now = DateTime.now();
    final cy = isoWeekYear(now);
    final cw = isoWeekNumber(now);
    final catalog = await (_db.select(_db.dishes)
          ..where((d) => d.householdId.equals(_householdId)))
        .get();

    final lastPlannedRows = await _db.customSelect(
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
    ).get();
    final lastPlanned = <String, DateTime>{};
    for (final r in lastPlannedRows) {
      final yw = r.read<int>('last_yw');
      lastPlanned[r.read<String>('dish_id')] =
          dateOfIsoWeek(yw ~/ 100, yw % 100, DateTime.monday);
    }

    final candidates = catalog
        .map((d) => SurpriseMeCandidate(
              dishId: d.id,
              difficulty: d.difficulty,
              timeEstimate: d.timeEstimate,
              lastPlannedDate: lastPlanned[d.id],
            ))
        .toList();

    final result = selectSurpriseDishes(
      emptyDays: emptyDays,
      alreadyAssignedThisWeek: assigned,
      candidates: candidates,
    );

    for (final entry in result.assignments.entries) {
      final day =
          dayMap[entry.key] ?? await ensurePlanDay(year, week, entry.key);
      await addDishes(day.id, [entry.value], autoAssigned: true);
    }

    return result;
  }

  /// Removes all auto-assigned dishes from the week (FR-27 "Annulla").
  Future<void> undoSurpriseMe(int year, int week) async {
    final plans = await _weekPlanRows(year, week);
    if (plans.isEmpty) return;
    final days = await (_db.select(_db.planDays)
          ..where(
              (d) => d.weekPlanId.isIn(plans.map((p) => p.id).toList())))
        .get();
    if (days.isEmpty) return;
    await (_db.delete(_db.planDayDishes)
          ..where((p) =>
              p.planDayId.isIn(days.map((d) => d.id).toList()) &
              p.autoAssigned.equals(true)))
        .go();
  }

  /// Whether the week has auto-assigned dishes (for showing undo UI).
  ///
  /// customSelect con `readsFrom` esplicito su tutte e tre le tabelle: la
  /// versione precedente (`watchWeekPlan(...).asyncMap(...)`) ri-emetteva solo
  /// quando cambiava `week_plan` — rimuovere a mano un piatto auto-assegnato
  /// non faceva mai sparire il bottone "Annulla", perché le query interne su
  /// `plan_day`/`plan_day_dish` non erano osservate.
  Stream<bool> watchHasAutoAssigned(int year, int week) {
    return _db
        .customSelect(
          'SELECT COUNT(*) AS n '
          'FROM plan_day_dish pdd '
          'JOIN plan_day pd ON pd.id = pdd.plan_day_id '
          'JOIN week_plan wp ON wp.id = pd.week_plan_id '
          'WHERE wp.household_id = ? AND wp.year = ? AND wp.week = ? '
          'AND pdd.auto_assigned = 1',
          variables: [
            Variable.withString(_householdId),
            Variable.withInt(year),
            Variable.withInt(week),
          ],
          readsFrom: {_db.weekPlans, _db.planDays, _db.planDayDishes},
        )
        .watch()
        .map((rows) =>
            rows.isNotEmpty && (rows.first.read<int>('n')) > 0);
  }
}

class _OverviewAccum {
  _OverviewAccum({required this.planDayId, required this.guests});

  final String planDayId;
  final int guests;
  final List<DishSeedInfo> dishes = [];
}
