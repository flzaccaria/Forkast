import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/scaling.dart';
import 'package:forkast/core/unit.dart';

import '../../tool/recipe_import/rounding_preview.dart';

/// The generator's report previews the base-4 value the FR-36 import will
/// store. It cannot import lib/core/scaling.dart (Flutter-dependent, and the
/// tool runs under `dart run`), so it carries a copy. This test pins the copy
/// to the app's single rounding rule: if the rule changes, it goes red.
void main() {
  test('previewBase4 == scaleToBase4 on a grid of values, servings and units',
      () {
    final values = <double>[
      0.01, 0.08, 0.2, 0.3, 0.33, 0.35, 1, 1.2, 1.5, 12, 24, 36, 42, 99.9,
      100, 150, 166.67, 250, 333.3, 500, 600, 900, 1234.5,
    ];
    for (final unit in Unit.values) {
      for (final servings in [1, 2, 3, 4, 5, 6, 8, 12]) {
        for (final v in values) {
          expect(
            previewBase4(v, servings, unit.dbValue),
            scaleToBase4(
                qtySource: v,
                servings: servings,
                roundingKind: unit.roundingKind,
                unit: unit.dbValue),
            reason: '$v ${unit.dbValue} for $servings',
          );
        }
      }
    }
  });
}
