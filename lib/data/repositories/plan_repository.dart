import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/dish_scope.dart';
import '../../core/surprise_me.dart';
import '../../core/week.dart';
import '../database.dart';

/// Seed-translatable dish name carried by plan DTOs.
class DishSeedInfo {
  const DishSeedInfo({
    required this.dishId,
    required this.name,
    this.seedKey,
    this.nameModified = false,
  });

  /// The catalog dish: the "Stasera" card opens its detail (FR-46).
  final String dishId;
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

/// Chiave di un giorno pianificato nel modello dati: coordinate ISO complete.
/// La vista del Piano è una FINESTRA di 7 date consecutive (FR-20) che con
/// inizio settimana ≠ lunedì attraversa due settimane ISO — il solo
/// `dayOfWeek` non basta a indicizzare un giorno.
typedef PlanDayKey = ({int year, int week, int dayOfWeek});

/// Weekly planning (FR-7/8/9). All filtered by household (ADR-005),
/// client-side UUIDs (ADR-003), local-first writes.
///
/// `week_plan` and `plan_day` are created lazily: an empty week or evening
/// does not generate rows until the user assigns guests or dishes.
///
/// Le primitive di lettura/scrittura di gruppo lavorano su una finestra di
/// [PlanWindowDay] (vedi `planWindow` in core/week.dart); le varianti
/// per settimana ISO (`copyWeek`, `surpriseMe`, …) delegano alla finestra
/// lun→dom di quella settimana.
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
          'd.id AS dish_id, d.name AS dish_name, d.seed_key AS dish_seed_key, '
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
            dishId: row.read<String>('dish_id'),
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

  /// Finestra lun→dom della settimana ISO (year, week): il caso particolare
  /// su cui delegano le API per-settimana.
  List<PlanWindowDay> _isoWeekWindow(int year, int week) => [
        for (var dow = DateTime.monday; dow <= DateTime.sunday; dow++)
          PlanWindowDay(
            date: dateOfIsoWeek(year, week, dow),
            year: year,
            week: week,
            dayOfWeek: dow,
          ),
      ];

  /// Predicato SQL che seleziona ESATTAMENTE i giorni della finestra:
  /// per ogni settimana ISO coinvolta, solo i suoi weekday. Non basta filtrare
  /// per (year, week): della settimana a cavallo la finestra contiene solo
  /// alcuni giorni, e un filtro largo farebbe reagire "Annulla"/"vuota" a
  /// cene fuori finestra. Interpolazione diretta: sono tutti interi.
  String _windowPredicate(List<PlanWindowDay> days) {
    assert(days.isNotEmpty);
    final byWeek = <(int, int), List<int>>{};
    for (final d in days) {
      byWeek.putIfAbsent((d.year, d.week), () => []).add(d.dayOfWeek);
    }
    return byWeek.entries
        .map((e) => '(wp.year = ${e.key.$1} AND wp.week = ${e.key.$2} '
            'AND pd.day_of_week IN (${e.value.join(',')}))')
        .join(' OR ');
  }

  /// Per-day summary of a plan-view window, keyed by full ISO coordinates.
  ///
  /// Un'unica customSelect su tutte e quattro le tabelle (con `readsFrom`
  /// esplicito) invece di combinare `watchWeekPlan`+`watchWeekOverview` per
  /// ciascuna delle (fino a) due settimane ISO della finestra: uno stream
  /// solo, niente combineLatest a mano. L'ORDER BY su `created_at, id`
  /// replica la convenzione "vince il più vecchio" di [watchWeekPlan] per i
  /// week_plan duplicati transitori: il primo accumulatore per una chiave
  /// viene dal piano canonico, i piatti degli eventuali duplicati si
  /// accodano (come li fonderebbe [_mergeWeekPlans]).
  Stream<Map<PlanDayKey, DayOverview>> watchWindowOverview(
      List<PlanWindowDay> days) {
    return _db
        .customSelect(
          'SELECT wp.year AS year, wp.week AS week, '
          'pd.id AS id, pd.day_of_week AS day_of_week, pd.guests AS guests, '
          'd.id AS dish_id, d.name AS dish_name, d.seed_key AS dish_seed_key, '
          'd.name_modified AS dish_name_modified '
          'FROM week_plan wp '
          'JOIN plan_day pd ON pd.week_plan_id = wp.id '
          'LEFT JOIN plan_day_dish pdd ON pdd.plan_day_id = pd.id '
          'LEFT JOIN dish d ON d.id = pdd.dish_id '
          'WHERE wp.household_id = ? AND (${_windowPredicate(days)}) '
          'ORDER BY wp.created_at, wp.id, pd.day_of_week, pdd.sort_order',
          variables: [Variable.withString(_householdId)],
          readsFrom: {
            _db.weekPlans,
            _db.planDays,
            _db.planDayDishes,
            _db.dishes,
          },
        )
        .watch()
        .map((rows) {
      final map = <PlanDayKey, _OverviewAccum>{};
      for (final row in rows) {
        final key = (
          year: row.read<int>('year'),
          week: row.read<int>('week'),
          dayOfWeek: row.read<int>('day_of_week'),
        );
        final accum = map.putIfAbsent(
          key,
          () => _OverviewAccum(
            planDayId: row.read<String>('id'),
            guests: row.read<int>('guests'),
          ),
        );
        final dishName = row.readNullable<String>('dish_name');
        if (dishName != null) {
          accum.dishes.add(DishSeedInfo(
            dishId: row.read<String>('dish_id'),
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

  /// Plans one dish on one day of a window (FR-40, "Pianifica…" from the dish
  /// detail): creates the evening if needed — guests from the household
  /// default via the degrading reader, never `getSingle()` — and adds the
  /// dish. Returns false when the dish was already on that dinner (nothing is
  /// written twice, as in [addDishes]).
  Future<bool> planDish(PlanWindowDay day, String dishId) async {
    final planDay = await ensurePlanDay(day.year, day.week, day.dayOfWeek);
    final already = await (_db.select(_db.planDayDishes)
          ..where((p) =>
              p.planDayId.equals(planDay.id) & p.dishId.equals(dishId))
          ..limit(1))
        .getSingleOrNull();
    if (already != null) return false;
    await addDishes(planDay.id, [dishId]);
    return true;
  }

  Future<void> removeDish(String planDayDishId) {
    return (_db.delete(_db.planDayDishes)
          ..where((p) => p.id.equals(planDayDishId)))
        .go();
  }

  /// True if the week has at least one planned evening (with dishes).
  Future<bool> hasPlannedDishes(int year, int week) =>
      hasPlannedDishesWindow(_isoWeekWindow(year, week));

  /// True if any day of the window has at least one planned dish. The join
  /// spans every `week_plan` row of the involved periods: a transient
  /// cross-device duplicate (see [watchWeekPlan]) must not hide planned
  /// dishes.
  Future<bool> hasPlannedDishesWindow(List<PlanWindowDay> days) async {
    final rows = await _db.customSelect(
      'SELECT COUNT(*) AS n '
      'FROM plan_day_dish pdd '
      'JOIN plan_day pd ON pd.id = pdd.plan_day_id '
      'JOIN week_plan wp ON wp.id = pd.week_plan_id '
      'WHERE wp.household_id = ? AND (${_windowPredicate(days)})',
      variables: [Variable.withString(_householdId)],
    ).get();
    return rows.isNotEmpty && rows.first.read<int>('n') > 0;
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
  }) =>
      copyWindow(
        from: _isoWeekWindow(fromYear, fromWeek),
        to: _isoWeekWindow(toYear, toWeek),
        replace: replace,
      );

  /// Copies dishes and guests day-by-day from the [from] window into the [to]
  /// window, pairing the days by index (the caller passes two aligned windows,
  /// typically the visible one and the same window shifted back 7 days — same
  /// weekday order in both). Days with no dishes in the source are skipped.
  Future<void> copyWindow({
    required List<PlanWindowDay> from,
    required List<PlanWindowDay> to,
    required bool replace,
  }) async {
    assert(from.length == to.length);
    // Heal any cross-device duplicate week plans (see [watchWeekPlan]) in
    // every involved period first, so the copy reads/writes a single
    // canonical plan per period.
    final weeks = <(int, int)>{
      for (final d in from) (d.year, d.week),
      for (final d in to) (d.year, d.week),
    };
    for (final w in weeks) {
      await convergeWeek(w.$1, w.$2);
    }

    // Single transaction: the multi-day copy must be all-or-nothing, and a
    // single commit-time notification avoids the UI catching an
    // intermediate (partially-copied) state on its first re-query.
    await _db.transaction(() async {
      for (var i = 0; i < from.length; i++) {
        final src = from[i];
        final dst = to[i];
        final sourcePlans = await _weekPlanRows(src.year, src.week);
        if (sourcePlans.isEmpty) continue;
        final srcDay = await (_db.select(_db.planDays)
              ..where((d) =>
                  d.weekPlanId.equals(sourcePlans.first.id) &
                  d.dayOfWeek.equals(src.dayOfWeek))
              ..orderBy([
                (d) => OrderingTerm.asc(d.createdAt),
                (d) => OrderingTerm.asc(d.id),
              ])
              ..limit(1))
            .getSingleOrNull();
        if (srcDay == null) continue;
        final dishes = await (_db.select(_db.planDayDishes)
              ..where((p) => p.planDayId.equals(srcDay.id))
              ..orderBy([(p) => OrderingTerm(expression: p.sortOrder)]))
            .get();
        if (dishes.isEmpty) continue;

        final target = await ensurePlanDay(dst.year, dst.week, dst.dayOfWeek);
        await setGuests(target.id, srcDay.guests);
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
  Future<SurpriseMeResult> surpriseMe(int year, int week,
          {DishScope scope = DishScope.mine}) =>
      surpriseMeWindow(_isoWeekWindow(year, week), scope: scope);

  /// Fills the empty days of the window (FR-26), in window (= chronological)
  /// order, so the earliest dinners get the least-recently-planned picks
  /// first. Days outside the window are never touched. [scope] (FR-42)
  /// limits the candidates: by default the household's own dishes, not the
  /// whole imported library.
  ///
  /// [only] narrows what gets FILLED to a subset of the window ("Sorprendimi
  /// stasera", FR-46: just today), while every day of [days] still counts as
  /// context — a dish already planned elsewhere in the window is not proposed
  /// again, exactly as with the whole-window fill.
  Future<SurpriseMeResult> surpriseMeWindow(List<PlanWindowDay> days,
      {DishScope scope = DishScope.mine, List<PlanWindowDay>? only}) async {
    // Days are matched by weekday: unique within a window (7 consecutive
    // dates), the same key used for the rows below.
    final fill = only?.map((d) => d.dayOfWeek).toSet();
    assert(fill == null ||
        fill.every((dow) => days.any((d) => d.dayOfWeek == dow)));
    // Piatti già assegnati nei giorni della finestra: tutte le righe, anche
    // quelle di eventuali week_plan duplicati transitori — un duplicato non
    // deve far sembrare vuota una cena piena.
    final rows = await _db.customSelect(
      'SELECT pd.day_of_week AS day_of_week, pdd.dish_id AS dish_id '
      'FROM week_plan wp '
      'JOIN plan_day pd ON pd.week_plan_id = wp.id '
      'LEFT JOIN plan_day_dish pdd ON pdd.plan_day_id = pd.id '
      'WHERE wp.household_id = ? AND (${_windowPredicate(days)})',
      variables: [Variable.withString(_householdId)],
    ).get();
    // I weekday della finestra sono unici (7 giorni consecutivi), quindi il
    // solo day_of_week basta come chiave qui; il predicato garantisce che
    // ogni riga appartenga alla settimana ISO giusta.
    final dishesPerDow = <int, List<String>>{};
    for (final r in rows) {
      final dishId = r.readNullable<String>('dish_id');
      if (dishId != null) {
        (dishesPerDow[r.read<int>('day_of_week')] ??= []).add(dishId);
      }
    }

    final emptyDays = <int>[];
    final assigned = <String>{};
    for (final d in days) {
      final dishes = dishesPerDow[d.dayOfWeek] ?? const [];
      if (dishes.isEmpty) {
        if (fill == null || fill.contains(d.dayOfWeek)) {
          emptyDays.add(d.dayOfWeek);
        }
      } else {
        assigned.addAll(dishes);
      }
    }

    if (emptyDays.isEmpty) {
      return SurpriseMeResult(
          assignments: {}, requestedCount: 0, filledCount: 0);
    }

    final result = selectSurpriseDishes(
      emptyDays: emptyDays,
      alreadyAssignedThisWeek: assigned,
      candidates: await _surpriseCandidates(),
      scope: scope,
    );

    final byDow = {for (final d in days) d.dayOfWeek: d};
    for (final entry in result.assignments.entries) {
      final d = byDow[entry.key]!;
      final day = await ensurePlanDay(d.year, d.week, d.dayOfWeek);
      await addDishes(day.id, [entry.value], autoAssigned: true);
    }

    return result;
  }

  /// Catalog dishes as Sorprendimi candidates, with their last-planned date
  /// (past/current ISO weeks only, P13).
  Future<List<SurpriseMeCandidate>> _surpriseCandidates() async {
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

    return catalog
        .map((d) => SurpriseMeCandidate(
              dishId: d.id,
              difficulty: d.difficulty,
              timeEstimate: d.timeEstimate,
              lastPlannedDate: lastPlanned[d.id],
              seedKey: d.seedKey,
              recipeSource: d.recipeSource,
              isFavorite: d.isFavorite ?? false,
            ))
        .toList();
  }

  /// Removes all auto-assigned dishes from the week (FR-27 "Annulla").
  Future<void> undoSurpriseMe(int year, int week) =>
      undoSurpriseMeWindow(_isoWeekWindow(year, week));

  /// Removes the auto-assigned dishes of the window's days only: an
  /// auto-assigned dinner outside the visible window (e.g. an earlier day of
  /// the straddled ISO week) must survive the undo.
  Future<void> undoSurpriseMeWindow(List<PlanWindowDay> days) async {
    final rows = await _db.customSelect(
      'SELECT pd.id AS id '
      'FROM week_plan wp '
      'JOIN plan_day pd ON pd.week_plan_id = wp.id '
      'WHERE wp.household_id = ? AND (${_windowPredicate(days)})',
      variables: [Variable.withString(_householdId)],
    ).get();
    if (rows.isEmpty) return;
    await (_db.delete(_db.planDayDishes)
          ..where((p) =>
              p.planDayId.isIn(rows.map((r) => r.read<String>('id')).toList()) &
              p.autoAssigned.equals(true)))
        .go();
  }

  /// Whether the week has auto-assigned dishes (for showing undo UI).
  Stream<bool> watchHasAutoAssigned(int year, int week) =>
      watchHasAutoAssignedWindow(_isoWeekWindow(year, week));

  /// Whether any day of the window has auto-assigned dishes.
  ///
  /// customSelect con `readsFrom` esplicito su tutte e tre le tabelle: la
  /// versione precedente (`watchWeekPlan(...).asyncMap(...)`) ri-emetteva solo
  /// quando cambiava `week_plan` — rimuovere a mano un piatto auto-assegnato
  /// non faceva mai sparire il bottone "Annulla", perché le query interne su
  /// `plan_day`/`plan_day_dish` non erano osservate.
  Stream<bool> watchHasAutoAssignedWindow(List<PlanWindowDay> days) {
    return _db
        .customSelect(
          'SELECT COUNT(*) AS n '
          'FROM plan_day_dish pdd '
          'JOIN plan_day pd ON pd.id = pdd.plan_day_id '
          'JOIN week_plan wp ON wp.id = pd.week_plan_id '
          'WHERE wp.household_id = ? AND pdd.auto_assigned = 1 '
          'AND (${_windowPredicate(days)})',
          variables: [Variable.withString(_householdId)],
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
