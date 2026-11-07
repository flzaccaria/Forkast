import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/pairing_service.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/settings/pairing_screen.dart';
import 'package:forkast/ui/theme.dart';

/// The join gate (migration 00034): with household creation closed, a device
/// with no household lands on `PairingScreen.joinGate` as the app's home.
///
/// Pumped WITHOUT an AppScope on purpose: the gate is rendered before the
/// bootstrap has a database or a household to put in one. The Settings flow's
/// `AppScope.of` + SnackBar + pop would assert or pop the app's only route.
void main() {
  Future<_FakePairingService> openGate(
    WidgetTester tester, {
    String? initialCode,
    required ValueChanged<String> onJoined,
    String? Function(String code)? answer,
  }) async {
    final fake = _FakePairingService(answer ?? (_) => 'hh-family');
    await tester.pumpWidget(MaterialApp(
      theme: forkastLightTheme,
      locale: const Locale('it'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PairingScreen.joinGate(
        initialCode: initialCode,
        service: fake,
        onJoined: onJoined,
      ),
    ));
    await tester.pumpAndSettle();
    return fake;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('explains why it is there; only the "enter code" half',
      (tester) async {
    await openGate(tester, onJoined: (_) {});

    expect(find.text('Unisciti alla famiglia'), findsOneWidget);
    expect(find.textContaining('già configurata per una famiglia'),
        findsOneWidget);
    expect(find.textContaining('Abbina un dispositivo → Genera codice'),
        findsOneWidget);
    // A device with no household has no code to show.
    expect(find.text('Mostra codice'), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    // The startup error screen's wording never appears.
    expect(find.text('Errore di avvio'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the ?code= deep link pre-fills it; Unisciti hands the household '
      'to onJoined and pops nothing', (tester) async {
    final joined = <String>[];
    final fake = await openGate(
      tester,
      initialCode: '123456',
      onJoined: joined.add,
    );

    expect(find.widgetWithText(TextField, '123456'), findsOneWidget);
    await tester.tap(find.text('Unisciti'));
    // Not pumpAndSettle: after a successful join the spinner stays on until
    // the startup replaces this screen, so nothing ever settles here.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(fake.codes, ['123456']);
    expect(joined, ['hh-family']);
    // Still the home: the startup replaces it, the screen does not pop itself.
    expect(find.byType(PairingScreen), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Dispositivo abbinato. Sincronizzazione in corso…'),
        findsNothing);
    await unmount(tester);
  });

  testWidgets('a typed code works the same way', (tester) async {
    final joined = <String>[];
    await openGate(tester, onJoined: joined.add);

    await tester.enterText(find.byType(TextField), '654321');
    await tester.tap(find.text('Unisciti'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(joined, ['hh-family']);
    await unmount(tester);
  });

  testWidgets('an invalid code shows the error and stays on the gate',
      (tester) async {
    final joined = <String>[];
    await openGate(
      tester,
      initialCode: '000000',
      onJoined: joined.add,
      answer: (_) => null,
    );

    await tester.tap(find.text('Unisciti'));
    await tester.pumpAndSettle();

    expect(joined, isEmpty);
    expect(find.text('Codice non valido o scaduto.'), findsOneWidget);
    // The button is usable again for the next attempt.
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await unmount(tester);
  });
}

class _FakePairingService implements PairingService {
  _FakePairingService(this.answer);

  /// Household for a code, or null for an invalid one.
  final String? Function(String code) answer;

  final codes = <String>[];

  @override
  Future<String> redeemCode(String code, {bool discardOwnData = false}) async {
    codes.add(code);
    final household = answer(code);
    if (household == null) {
      throw PairingException('Codice non valido o scaduto.');
    }
    return household;
  }

  @override
  Future<PairingCode> createCode() => throw UnimplementedError();
}
