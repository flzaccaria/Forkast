// Anteprima del valore base 4 che l'import FR-36 salverà, SOLO per il report.
//
// Perché una copia e non `lib/core/scaling.dart`: quel file importa
// `package:flutter/foundation.dart` (per `debugPrint`), e uno strumento
// lanciato con `dart run` non può caricare Flutter. La regola di
// arrotondamento resta UNA: questa copia non decide nulla (il generatore
// scrive nel CSV le quantità nelle dosi d'origine, e il riscalo lo fa l'app),
// e `test/tool/rounding_preview_test.dart` la inchioda a `roundForUnit` su una
// griglia di valori — se la regola dell'app cambia, quel test diventa rosso.

import 'package:forkast/core/unit.dart';

double previewRoundForUnit(double qty, String? roundingKind, String unit) {
  final u = unit.toLowerCase().trim();
  switch (roundingKind ?? 'weight') {
    case 'whole':
      return _fuzzyCeil(qty);
    case 'weight':
      if (const {'g', 'gr', 'grammi'}.contains(u)) return _ceilTo(qty, 10);
      return _ceilTo(qty, 0.1);
    case 'volume':
      if (const {'ml', 'millilitri'}.contains(u)) return _ceilTo(qty, 10);
      return _ceilTo(qty, 0.1);
    default:
      return _fuzzyCeil(qty);
  }
}

/// `qty × (4 / servings)` e poi la regola unica, come `scaleToBase4`.
double previewBase4(double qtySource, int servings, String unit) =>
    previewRoundForUnit(
        qtySource * (4 / servings), Unit.tryParse(unit)?.roundingKind, unit);

double _fuzzyCeil(double value) {
  if (value <= 0) return 0;
  return (value - 1e-9).ceilToDouble();
}

double _ceilTo(double value, double step) {
  if (step >= 1) return _fuzzyCeil(value / step) * step;
  final factor = (1 / step).round();
  return _fuzzyCeil(value * factor) / factor;
}
