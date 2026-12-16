import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/l10n_enums.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';

void main() {
  AppLocalizations l(String code) => lookupAppLocalizations(Locale(code));

  test('the piece abbreviation follows the language', () {
    expect(localizedUnitSymbol('pz', l('it')), 'pz');
    expect(localizedUnitSymbol('pz', l('en')), 'pc');
    expect(localizedUnitSymbol('pz', l('da')), 'stk');
  });

  test('metric symbols are the same in every language', () {
    for (final code in ['it', 'en', 'da']) {
      for (final u in ['g', 'kg', 'ml', 'l']) {
        expect(localizedUnitSymbol(u, l(code)), u);
      }
    }
  });

  test('null and unknown units are shown as they are', () {
    expect(localizedUnitSymbol(null, l('en')), '');
    expect(localizedUnitSymbol('mazzo', l('en')), 'mazzo');
  });
}
