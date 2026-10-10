import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/ui/widgets/qty_field.dart';

/// T5 (touch ergonomics): the shared quantity input selects its whole content
/// on focus, so a tap on "600" overwrites it instead of backspacing it.
void main() {
  Future<void> pump(WidgetTester tester, Widget field) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: field))),
      );

  testWidgets('a tap focuses and selects all', (tester) async {
    final controller = TextEditingController(text: '600');
    await pump(tester, QtyField(controller: controller, suffixText: 'g'));

    expect(controller.selection.isValid, isFalse);
    await tester.tap(find.byType(TextField));
    await tester.pump();

    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
    // Typing now replaces, it does not append.
    tester.testTextInput.enterText('9');
    await tester.pump();
    expect(controller.text, '9');
    controller.dispose();
  });

  testWidgets('autofocus selects all too (the dialogs open ready to type)',
      (tester) async {
    final controller = TextEditingController(text: '1,5');
    await pump(
        tester, QtyField(controller: controller, autofocus: true));
    await tester.pump();

    expect(
      controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
    controller.dispose();
  });

  testWidgets('decimal keyboard, label and suffix pass through', (tester) async {
    final controller = TextEditingController();
    await pump(
      tester,
      QtyField(controller: controller, labelText: 'Quantità', suffixText: 'kg'),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType,
        const TextInputType.numberWithOptions(decimal: true));
    expect(find.text('Quantità'), findsOneWidget);
    expect(find.text('kg'), findsOneWidget);
    controller.dispose();
  });
}
