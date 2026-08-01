import 'package:flutter/foundation.dart';

double scaleQty({required double qtyBase4, required int guests}) {
  return qtyBase4 * (guests / 4);
}

const _smallWeightUnits = {'g', 'gr', 'grammi'};
const _smallVolumeUnits = {'ml', 'millilitri'};

double roundForUnit(double qty, String? roundingKind, String unit) {
  final u = unit.toLowerCase().trim();
  switch (roundingKind ?? 'weight') {
    case 'whole':
      return _fuzzyCeil(qty);
    case 'weight':
      if (_smallWeightUnits.contains(u)) return _ceilTo(qty, 10);
      return _ceilTo(qty, 0.1); // kg
    case 'volume':
      if (_smallVolumeUnits.contains(u)) return _ceilTo(qty, 10);
      return _ceilTo(qty, 0.1); // l, cl, dl
    default:
      assert(false, 'Unknown rounding_kind: $roundingKind');
      debugPrint('roundForUnit: unknown rounding_kind "$roundingKind" '
          'for unit "$unit" — falling back to ceil');
      return _fuzzyCeil(qty);
  }
}

/// Ceil tollerante al rumore floating-point.
///
/// Il ceil "secco" amplifica il drift binario: `0.2 kg × 6 commensali` è
/// matematicamente 0,3 kg, ma in double `0.2 * 1.5 = 0.30000000000000004`,
/// e `(0.30000000000000004 × 10).ceil() = 4` → l'app chiedeva **0,4 kg**,
/// il 33% in più, per un errore alla 17ª cifra. L'epsilon assorbe solo quel
/// rumore: 1e-9 è enormemente sopra il drift reale (~1e-15 relativo, le
/// quantità sono al massimo decine di migliaia di grammi) ed enormemente
/// sotto il passo minimo di arrotondamento (0,1), quindi un eccesso VERO
/// (0,301 kg) continua a salire a 0,4.
double _fuzzyCeil(double value) {
  if (value <= 0) return 0; // niente -0.0 su quantità nulle
  return (value - 1e-9).ceilToDouble();
}

double _ceilTo(double value, double step) {
  if (step >= 1) {
    return _fuzzyCeil(value / step) * step;
  }
  // Fractional step: scale to integer space, then fuzzy-ceil — scaling alone
  // does NOT remove drift that is already in the multiplication.
  final factor = (1 / step).round(); // 0.1 → 10
  return _fuzzyCeil(value * factor) / factor;
}

double scaleAndRound({
  required double qtyBase4,
  required int guests,
  required String? roundingKind,
  required String unit,
}) {
  return roundForUnit(
      scaleQty(qtyBase4: qtyBase4, guests: guests), roundingKind, unit);
}

/// Converts a quantity expressed for [servings] people into the base-4 storage
/// convention (FR-2): `qty × (4 / servings)`, then the single centralized
/// rounding rule ([roundForUnit]).
///
/// Inverse of [scaleQty] plus rounding. Used by the CSV recipe import (FR-36),
/// where the source recipe states its own servings (`dosi_per`). Planning-time
/// scaling to the evening's guests (FR-11) is unchanged and happens later.
///
/// [servings] must be > 0 — a zero/negative value is a data error the caller
/// must reject before getting here (see `RecipeImportException`).
double scaleToBase4({
  required double qtySource,
  required int servings,
  required String? roundingKind,
  required String unit,
}) {
  assert(servings > 0, 'servings must be > 0');
  return roundForUnit(qtySource * (4 / servings), roundingKind, unit);
}
