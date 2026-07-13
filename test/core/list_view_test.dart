import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/list_view.dart';

/// FR-32/33: the "hide checked" funnel is a pure view filter.
void main() {
  final items = [
    ('pasta', false),
    ('sale', true),
    ('carne', false),
    ('olio', true),
  ];
  bool isChecked((String, bool) x) => x.$2;

  test('showChecked=true returns the list unchanged', () {
    final out = applyCheckedFilter(items, showChecked: true, isChecked: isChecked);
    expect(out, items);
  });

  test('showChecked=false drops checked items (list shortens)', () {
    final out =
        applyCheckedFilter(items, showChecked: false, isChecked: isChecked);
    expect(out.map((e) => e.$1), ['pasta', 'carne']);
  });

  test('all-checked reparto collapses to empty when hidden', () {
    final allChecked = [('a', true), ('b', true)];
    final out =
        applyCheckedFilter(allChecked, showChecked: false, isChecked: isChecked);
    expect(out, isEmpty);
  });
}
