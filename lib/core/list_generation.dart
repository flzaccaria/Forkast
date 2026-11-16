import 'package:flutter/foundation.dart';

import 'scaling.dart';

/// Shopping list generation from the plan: rescaling (FR-11) and
/// aggregation (FR-12). Pure, deterministic module, isolated and tested
/// (§5 ADR): no DB or state access.

/// A raw input line: an ingredient of a dish assigned to an evening,
/// with the guests for that evening.
class ListLineInput {
  ListLineInput({
    required this.ingredientId,
    required this.unit,
    required this.roundingKind,
    required this.isQb,
    required this.qtyBase4,
    required this.guests,
  });

  final String ingredientId;
  final String unit;
  final String roundingKind;
  final bool isQb;

  /// Quantity for 4 people; ignored (and typically null) for "q.b." items.
  final double? qtyBase4;
  final int guests;
}

/// An aggregated row of the generated list.
class GeneratedListRow {
  GeneratedListRow({
    required this.ingredientId,
    required this.unit,
    required this.isQb,
    required this.qty,
  });

  final String ingredientId;
  final String unit;
  final bool isQb;

  /// Final aggregated and rounded quantity; null for "q.b." items.
  final double? qty;
}

/// Aggregates rows by catalog item (FR-12). For each non-"q.b."
/// ingredient it sums the rescaled quantities (FR-11) and applies the
/// rounding rule once on the total. "q.b." items appear
/// once, without a quantity, regardless of dishes and guests.
List<GeneratedListRow> aggregateList(List<ListLineInput> lines) {
  final sums = <String, double>{};
  final units = <String, String>{};
  final roundingKinds = <String, String>{};
  final qbIds = <String>{};

  for (final l in lines) {
    final prev = units[l.ingredientId];
    if (prev != null && prev != l.unit) {
      assert(false,
          'Unit mismatch for ingredient ${l.ingredientId}: "$prev" vs "${l.unit}"');
      debugPrint('aggregateList: unit mismatch for ${l.ingredientId} '
          '("$prev" vs "${l.unit}") — using "$prev"');
      // Keep the first unit seen; the sum will be incoherent but visible.
    } else {
      units[l.ingredientId] = l.unit;
    }
    roundingKinds[l.ingredientId] = l.roundingKind;
    if (l.isQb) {
      qbIds.add(l.ingredientId);
    } else {
      sums[l.ingredientId] = (sums[l.ingredientId] ?? 0) +
          scaleQty(qtyBase4: l.qtyBase4 ?? 0, guests: l.guests);
    }
  }

  final rows = <GeneratedListRow>[];
  final ids = <String>{...qbIds, ...sums.keys};
  for (final id in ids) {
    final unit = units[id]!;
    if (qbIds.contains(id)) {
      rows.add(GeneratedListRow(
          ingredientId: id, unit: unit, isQb: true, qty: null));
    } else {
      rows.add(GeneratedListRow(
        ingredientId: id,
        unit: unit,
        isQb: false,
        qty: roundForUnit(sums[id]!, roundingKinds[id]!, unit),
      ));
    }
  }
  return rows;
}

/// Ingredienti la cui **spunta / rimozione manuale non descrive più il
/// fabbisogno corrente**, e che quindi va azzerata alla rigenerazione (FR-21,
/// rivisto 08/08/2026).
///
/// Serve perché dalla v0.7.1 la lista generata è **globale e scorrevole**: le
/// righe entrano ed escono da sole man mano che l'orizzonte (`date ≥ today`)
/// avanza. `list_check` e `list_override`, invece, sono chiavi permanenti su
/// `(lista, ingrediente)` — nate quando la lista era per settimana, dove una
/// spunta non poteva sopravvivere alla propria settimana. Oggi sopravvive per
/// sempre, e il sintomo è muto: pianifichi di nuovo la pizza, il fabbisogno di
/// farina raddoppia correttamente, ma la riga resta spuntata e l'imbuto
/// "nascondi spuntati" (default) la fa **sparire e basta**.
///
/// Una riga è "nuova" per l'utente — e va quindi ricomprata — quando:
/// - **compare** ora e prima non c'era (rientro dopo che la cena era passata);
/// - il fabbisogno **cresce** rispetto allo snapshot precedente;
/// - **esce** dalla lista (qui la spunta diventa orfana: si pulisce subito,
///   così un eventuale rientro non la ritrova).
///
/// Non è stale quando la quantità resta uguale o cala, né quando l'ingrediente
/// diventa q.b. (nessun fabbisogno numerico da ricomprare): lì FR-21 vale
/// ancora e la spunta persiste tra le rigenerazioni.
///
/// [previousQty]: ingrediente → quantità dello snapshot precedente (null = q.b.).
Set<String> staleManualIngredientIds({
  required Map<String, double?> previousQty,
  required List<GeneratedListRow> current,
}) {
  final currentById = {for (final r in current) r.ingredientId: r};
  final stale = <String>{};

  for (final id in previousQty.keys) {
    if (!currentById.containsKey(id)) stale.add(id); // uscita dall'orizzonte
  }

  for (final row in current) {
    if (!previousQty.containsKey(row.ingredientId)) {
      stale.add(row.ingredientId); // comparsa (o rientro)
      continue;
    }
    final before = previousQty[row.ingredientId];
    final now = row.qty;
    if (now == null) continue; // diventato q.b.: nessun fabbisogno in più
    // Confronto con tolleranza: le quantità passano da roundForUnit, ma il
    // drift binario resta possibile e un falso "è cresciuto" azzererebbe una
    // spunta valida a ogni rigenerazione (stesso motivo del ceil fuzzy).
    if (before == null || now > before + 1e-9) stale.add(row.ingredientId);
  }

  return stale;
}

/// Identità minima di una voce manuale per [boughtManualItemIds].
/// [ingredientId] null = voce legacy a testo libero.
typedef ManualItemRef = ({String id, String? ingredientId, DateTime createdAt});

/// Voci manuali **già comprate**, che quindi escono dalla lista (FR-13/21,
/// rivisto 17/10/2026).
///
/// Serve per la stessa ragione di [staleManualIngredientIds]: la lista globale
/// (v0.7.1) ha ereditato dal modello per settimana un livello manuale
/// permanente. Prima una voce aggiunta a mano moriva con la sua settimana; oggi
/// nessuno la toglie più — la ✕ esiste solo sulle voci a testo libero e "Reset
/// spesa" le conservava. Una voce comprata e spuntata restava lì, nascosta
/// dall'imbuto, e si **sommava** a ogni piatto futuro con lo stesso
/// ingrediente: 500 g di carote aggiunti a mano lunedì e comprati, più 200 g
/// di polenta e brasato pianificata sabato per la settimana dopo, facevano
/// "Carote 700 g" — e la spunta, azzerata perché il fabbisogno cresceva,
/// riportava a galla anche i 500 g già in dispensa (segnalato 17/10/2026).
///
/// Una voce è comprata quando la spunta la copre:
/// - **da catalogo**: il suo ingrediente è spuntato e la voce **esisteva già**
///   al momento della spunta ([ingredientCheckedAt], istante della spunta).
///   Una voce aggiunta dopo la spunta è un fabbisogno nuovo, non ancora
///   comprato, e resta;
/// - **a testo libero**: la voce stessa è spuntata ([checkedItemIds]).
///
/// Il chiamante decide *quando* applicarla: alla rigenerazione solo per gli
/// ingredienti il cui fabbisogno è cambiato (la spunta sta per essere
/// azzerata, e la parte comprata non deve tornare a galla con lei); a "Reset
/// spesa" per tutte le spunte.
Set<String> boughtManualItemIds({
  required Iterable<ManualItemRef> items,
  required Map<String, DateTime> ingredientCheckedAt,
  Set<String> checkedItemIds = const {},
}) {
  final bought = <String>{};
  for (final m in items) {
    if (checkedItemIds.contains(m.id)) {
      bought.add(m.id);
      continue;
    }
    final checkedAt =
        m.ingredientId == null ? null : ingredientCheckedAt[m.ingredientId];
    if (checkedAt != null && !m.createdAt.isAfter(checkedAt)) bought.add(m.id);
  }
  return bought;
}

/// Ingredienti la cui spunta è stale perché una voce manuale da catalogo è
/// stata aggiunta **dopo** di essa: un fabbisogno nuovo che il confronto di
/// quantità non può vedere.
///
/// [staleManualIngredientIds] si basa sulla quantità, ma un ingrediente
/// **q.b.** non ne ha (`qty == null`), quindi un suo rientro in lista non
/// viene mai rilevato lì: la vecchia spunta non viene ripulita e la riga,
/// fusa nel layer generato, resta nascosta dall'imbuto "nascondi spuntati"
/// (default FR-32). Il segnale giusto per i q.b. è temporale: la voce manuale
/// è più recente della spunta che la coprirebbe → l'utente lo rivuole, la
/// spunta va azzerata. Un ricorrente q.b. spuntato e **non** ri-aggiunto non
/// compare qui e resta correttamente nascosto fino a "Reset spesa".
///
/// È il complemento di [boughtManualItemIds]: lì una voce che **precede** la
/// spunta è comprata (esce); qui una voce che la **segue** è un bisogno nuovo
/// (la spunta esce). Entrambe usano lo stesso confronto `createdAt` vs
/// `ingredientCheckedAt`, con il verso opposto.
Set<String> reAddedManualIngredientIds({
  required Iterable<ManualItemRef> items,
  required Map<String, DateTime> ingredientCheckedAt,
}) {
  final result = <String>{};
  for (final m in items) {
    final id = m.ingredientId;
    if (id == null) continue;
    final checkedAt = ingredientCheckedAt[id];
    if (checkedAt != null && m.createdAt.isAfter(checkedAt)) result.add(id);
  }
  return result;
}

/// Deterministic fingerprint of the source plan (CLAUDE.md, FR-21). Reflects
/// everything that affects the generated list — evenings, guests and dish
/// content — so that the list is considered "divergent" when, and only when,
/// the result would change. Independent of row order.
String planHash(List<ListLineInput> lines) {
  final canon = lines
      .map((l) =>
          '${l.ingredientId}|${l.isQb}|${_canonQty(l.qtyBase4)}|${l.unit}|${l.roundingKind}|${l.guests}')
      .toList()
    ..sort();
  return _fnv1a64(canon.join(';'));
}

/// Forma canonica di una quantità nella stringa dell'hash.
///
/// NON interpolare il double direttamente: `toString()` di `300.0` è "300.0"
/// sulla VM nativa ma "300" su web (dart2js), quindi lo stesso piano produceva
/// hash diversi su piattaforme diverse — un telefono nativo e la PWA si
/// sarebbero rigenerati la lista a vicenda a ogni sync, all'infinito.
/// `toStringAsFixed(6)` è identico ovunque; 6 decimali coprono qualunque
/// quantità reale senza collassare valori distinti.
String _canonQty(double? qty) => qty == null ? 'null' : qty.toStringAsFixed(6);

/// FNV-1a 64-bit over a string: deterministic on every platform (unlike
/// String.hashCode), suitable for cross-device comparison.
String _fnv1a64(String s) {
  // 64-bit arithmetic via BigInt to avoid differences between VM and web.
  final mask = (BigInt.one << 64) - BigInt.one;
  var hash = BigInt.parse('14695981039346656037');
  final prime = BigInt.parse('1099511628211');
  for (final unit in s.codeUnits) {
    hash = (hash ^ BigInt.from(unit)) & mask;
    hash = (hash * prime) & mask;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}
