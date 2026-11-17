import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/list_generation.dart';

ListLineInput line({
  required String id,
  String unit = 'g',
  String roundingKind = 'weight',
  bool isQb = false,
  double? qtyBase4,
  int guests = 4,
}) =>
    ListLineInput(
      ingredientId: id,
      unit: unit,
      roundingKind: roundingKind,
      isQb: isQb,
      qtyBase4: qtyBase4,
      guests: guests,
    );

void main() {
  group('aggregateList', () {
    test('at 4 guests the base-4 quantity stays unchanged', () {
      final rows = aggregateList([line(id: 'a', qtyBase4: 600, guests: 4)]);
      expect(rows.single.qty, 600);
      expect(rows.single.isQb, false);
    });

    test('rescales based on guests (6 -> x1.5)', () {
      final rows = aggregateList([line(id: 'a', qtyBase4: 600, guests: 6)]);
      expect(rows.single.qty, 900);
    });

    test('aggregates the same ingredient across multiple dishes/days (FR-12)', () {
      final rows = aggregateList([
        line(id: 'a', qtyBase4: 600, guests: 4), // 600
        line(id: 'a', qtyBase4: 200, guests: 8), // 400
      ]);
      expect(rows.single.ingredientId, 'a');
      expect(rows.single.qty, 1000);
    });

    test('rounds only once on the aggregated total', () {
      final rows = aggregateList([
        line(id: 'p', unit: 'pz', roundingKind: 'whole', qtyBase4: 1, guests: 6),
        line(id: 'p', unit: 'pz', roundingKind: 'whole', qtyBase4: 1, guests: 6),
      ]);
      expect(rows.single.qty, 3);
    });

    test('"to taste" items appear once without a quantity', () {
      final rows = aggregateList([
        line(id: 'sale', isQb: true, guests: 4),
        line(id: 'sale', isQb: true, guests: 12),
      ]);
      expect(rows.single.isQb, true);
      expect(rows.single.qty, isNull);
    });

    test('empty list produces no rows', () {
      expect(aggregateList([]), isEmpty);
    });

    test('whole rounding applies via roundingKind, not unit string', () {
      final rows = aggregateList([
        line(id: 'uovo', unit: 'uovo', roundingKind: 'whole', qtyBase4: 1, guests: 6),
      ]);
      expect(rows.single.qty, 2);
    });

    test('asserts on unit mismatch for the same ingredient (§6 ADR best-effort)', () {
      expect(
        () => aggregateList([
          line(id: 'x', unit: 'g', qtyBase4: 100, guests: 4),
          line(id: 'x', unit: 'ml', qtyBase4: 200, guests: 4),
        ]),
        throwsA(isA<AssertionError>()),
      );
    });

    test('aggregates correctly with enum-canonical unit values (FR-5)', () {
      final rows = aggregateList([
        line(id: 'a', unit: 'g', roundingKind: 'weight', qtyBase4: 300, guests: 4),
        line(id: 'a', unit: 'g', roundingKind: 'weight', qtyBase4: 200, guests: 6),
      ]);
      expect(rows.single.ingredientId, 'a');
      expect(rows.single.unit, 'g');
      // 300 + 200*(6/4) = 300 + 300 = 600, rounded to nearest 10 → 600
      expect(rows.single.qty, 600);
    });

    test('enum unit "pz" aggregates with whole rounding', () {
      final rows = aggregateList([
        line(id: 'b', unit: 'pz', roundingKind: 'whole', qtyBase4: 4, guests: 6),
        line(id: 'b', unit: 'pz', roundingKind: 'whole', qtyBase4: 2, guests: 2),
      ]);
      // 4*(6/4) + 2*(2/4) = 6 + 1 = 7, ceil → 7
      expect(rows.single.qty, 7);
    });
  });

  group('planHash', () {
    test('is independent of the order of the rows', () {
      final a = planHash([
        line(id: 'a', qtyBase4: 100, guests: 4),
        line(id: 'b', qtyBase4: 200, guests: 6),
      ]);
      final b = planHash([
        line(id: 'b', qtyBase4: 200, guests: 6),
        line(id: 'a', qtyBase4: 100, guests: 4),
      ]);
      expect(a, b);
    });

    test('changes if the guests change', () {
      final a = planHash([line(id: 'a', qtyBase4: 100, guests: 4)]);
      final b = planHash([line(id: 'a', qtyBase4: 100, guests: 6)]);
      expect(a, isNot(b));
    });

    test('changes if the base quantity of a dish changes', () {
      final a = planHash([line(id: 'a', qtyBase4: 100, guests: 4)]);
      final b = planHash([line(id: 'a', qtyBase4: 150, guests: 4)]);
      expect(a, isNot(b));
    });

    test('changes if the roundingKind changes (FR-21)', () {
      final a = planHash([
        line(id: 'a', qtyBase4: 100, guests: 4, roundingKind: 'weight'),
      ]);
      final b = planHash([
        line(id: 'a', qtyBase4: 100, guests: 4, roundingKind: 'whole'),
      ]);
      expect(a, isNot(b));
    });

    test('is deterministic and 16 hexadecimal digits', () {
      final h = planHash([line(id: 'a', qtyBase4: 100, guests: 4)]);
      expect(h, planHash([line(id: 'a', qtyBase4: 100, guests: 4)]));
      expect(h, matches(RegExp(r'^[0-9a-f]{16}$')));
    });
  });

  group('staleManualIngredientIds', () {
    GeneratedListRow row(String id, double? qty, {bool isQb = false}) =>
        GeneratedListRow(
            ingredientId: id, unit: 'g', isQb: isQb, qty: qty);

    Set<String> stale(Map<String, double?> before, List<GeneratedListRow> now) =>
        staleManualIngredientIds(previousQty: before, current: now);

    test('quantità invariata: nulla da azzerare (FR-21 vale ancora)', () {
      expect(stale({'a': 500}, [row('a', 500)]), isEmpty);
    });

    test('fabbisogno cresciuto: la spunta non descrive più la spesa', () {
      expect(stale({'a': 500}, [row('a', 1000)]), {'a'});
    });

    test('fabbisogno calato: la spunta resta valida', () {
      expect(stale({'a': 1000}, [row('a', 500)]), isEmpty);
    });

    test('ingrediente comparso ora: nasce non spuntato', () {
      expect(stale({}, [row('a', 500)]), {'a'});
    });

    test('ingrediente uscito dalla lista: la spunta orfana si pulisce', () {
      expect(stale({'a': 500}, const []), {'a'});
    });

    test('diventato q.b.: nessun fabbisogno numerico in più', () {
      expect(stale({'a': 500}, [row('a', null, isQb: true)]), isEmpty);
    });

    test('era q.b. e ora ha una quantità: va ricomprato', () {
      expect(stale({'a': null}, [row('a', 300)]), {'a'});
    });

    test('resta q.b.: invariato', () {
      expect(stale({'a': null}, [row('a', null, isQb: true)]), isEmpty);
    });

    test('drift binario non conta come crescita', () {
      // Stesso motivo del ceil fuzzy di roundForUnit: senza tolleranza una
      // rigenerazione qualunque azzererebbe una spunta valida.
      expect(stale({'a': 0.3}, [row('a', 0.1 + 0.2)]), isEmpty);
    });
  });

  group('boughtManualItemIds', () {
    final t0 = DateTime.utc(2026, 10, 12, 13, 21);
    final checkAt = DateTime.utc(2026, 10, 12, 18, 0);

    ManualItemRef item(String id, String? ingredientId, DateTime createdAt) =>
        (id: id, ingredientId: ingredientId, createdAt: createdAt);

    test('voce da catalogo aggiunta prima della spunta: comprata', () {
      expect(
        boughtManualItemIds(
          items: [item('m1', 'carote', t0)],
          ingredientCheckedAt: {'carote': checkAt},
        ),
        {'m1'},
      );
    });

    test('stesso istante della spunta: comprata', () {
      expect(
        boughtManualItemIds(
          items: [item('m1', 'carote', checkAt)],
          ingredientCheckedAt: {'carote': checkAt},
        ),
        {'m1'},
      );
    });

    test('voce aggiunta DOPO la spunta: fabbisogno nuovo, resta', () {
      expect(
        boughtManualItemIds(
          items: [item('m2', 'carote', checkAt.add(const Duration(hours: 1)))],
          ingredientCheckedAt: {'carote': checkAt},
        ),
        isEmpty,
      );
    });

    test('ingrediente non spuntato: niente da togliere', () {
      expect(
        boughtManualItemIds(
          items: [item('m1', 'carote', t0)],
          ingredientCheckedAt: {'latte': checkAt},
        ),
        isEmpty,
      );
    });

    test('voce a testo libero: conta la sua spunta, non il tempo', () {
      expect(
        boughtManualItemIds(
          items: [item('f1', null, t0), item('f2', null, t0)],
          ingredientCheckedAt: const {},
          checkedItemIds: {'f1'},
        ),
        {'f1'},
      );
    });

    test('voce a testo libero ignora le spunte per ingrediente', () {
      expect(
        boughtManualItemIds(
          items: [item('f1', null, t0)],
          ingredientCheckedAt: {'carote': checkAt},
        ),
        isEmpty,
      );
    });
  });

  group('reAddedManualIngredientIds', () {
    final t0 = DateTime.utc(2026, 10, 12, 13, 21);
    final checkAt = DateTime.utc(2026, 10, 12, 18, 0);

    ManualItemRef item(String id, String? ingredientId, DateTime createdAt) =>
        (id: id, ingredientId: ingredientId, createdAt: createdAt);

    test('voce aggiunta DOPO la spunta: la spunta è stale', () {
      expect(
        reAddedManualIngredientIds(
          items: [item('m2', 'biscotti', checkAt.add(const Duration(hours: 1)))],
          ingredientCheckedAt: {'biscotti': checkAt},
        ),
        {'biscotti'},
      );
    });

    test('voce aggiunta PRIMA della spunta: non stale (è comprata)', () {
      expect(
        reAddedManualIngredientIds(
          items: [item('m1', 'biscotti', t0)],
          ingredientCheckedAt: {'biscotti': checkAt},
        ),
        isEmpty,
      );
    });

    test('stesso istante della spunta: non stale (la copre)', () {
      expect(
        reAddedManualIngredientIds(
          items: [item('m1', 'biscotti', checkAt)],
          ingredientCheckedAt: {'biscotti': checkAt},
        ),
        isEmpty,
      );
    });

    test('ingrediente non spuntato: niente da azzerare', () {
      expect(
        reAddedManualIngredientIds(
          items: [item('m1', 'biscotti', checkAt.add(const Duration(hours: 1)))],
          ingredientCheckedAt: const {},
        ),
        isEmpty,
      );
    });

    test('voce a testo libero (ingredientId null): ignorata', () {
      expect(
        reAddedManualIngredientIds(
          items: [item('f1', null, checkAt.add(const Duration(hours: 1)))],
          ingredientCheckedAt: const {},
        ),
        isEmpty,
      );
    });
  });
}
