import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/dishes/dish_editor_screen.dart';
import 'package:forkast/ui/theme.dart';

import '../support/powersync_shape.dart';

/// T4 (touch ergonomics): the dish editor has a sticky bottom "Salva" in the
/// thumb zone, next to the app-bar action it keeps.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await createPowerSyncShape(db);
  });

  tearDown(() async => db.close());

  testWidgets('two "Salva": app bar + bottom bar, both save', (tester) async {
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: 'hh-1',
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const DishEditorScreen(),
      ),
    ));
    await tester.pump();

    expect(find.widgetWithText(TextButton, 'Salva'), findsOneWidget);
    final bottom = find.widgetWithText(FilledButton, 'Salva');
    expect(bottom, findsOneWidget);
    // SafeArea-aware: the home indicator inset must not cover it.
    expect(find.ancestor(of: bottom, matching: find.byType(SafeArea)),
        findsOneWidget);
    // It is a button, not an input: the browser suite's positional input
    // locators (SM-7) keep their indices.
    expect(find.byType(TextField), findsNWidgets(3));

    // Pressing it runs the same validation as the app-bar action.
    await tester.tap(bottom);
    await tester.pump();
    expect(find.text('Inserisci il nome del piatto'), findsAtLeastNWidgets(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
