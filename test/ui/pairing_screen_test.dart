import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/database.dart';
import 'package:forkast/data/pairing_service.dart';
import 'package:forkast/l10n/generated/app_localizations.dart';
import 'package:forkast/ui/app_scope.dart';
import 'package:forkast/ui/settings/pairing_screen.dart';
import 'package:forkast/ui/theme.dart';

/// Pairing a phone that already has its own content (migration 00031,
/// 11/10/2026): the server refuses with device_has_data, the screen shows what
/// would be lost, and only an explicit confirmation redeems again with
/// `discardOwnData`.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<_FakePairingService> openAndJoin(
    WidgetTester tester,
    DeviceHasDataException refusal, {
    required ValueChanged<String> onHouseholdChanged,
  }) async {
    final fake = _FakePairingService(refusal);
    await tester.pumpWidget(AppScope(
      database: db,
      householdId: 'hh-old',
      onHouseholdChanged: onHouseholdChanged,
      child: MaterialApp(
        theme: forkastLightTheme,
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    PairingScreen(initialCode: '123456', service: fake),
              )),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unisciti'));
    await tester.pumpAndSettle();
    return fake;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('shows what would be lost; Annulla does not discard',
      (tester) async {
    String? joined;
    final fake = await openAndJoin(
      tester,
      DeviceHasDataException(userDishes: 1, plannedDinners: 3, otherMembers: 0),
      onHouseholdChanged: (id) => joined = id,
    );

    expect(find.text('Questo telefono ha già dei dati'), findsOneWidget);
    expect(find.text('• 1 piatto creato a mano'), findsOneWidget);
    expect(find.text('• 3 cene pianificate'), findsOneWidget);
    expect(find.textContaining('eliminati definitivamente'), findsOneWidget);
    expect(find.textContaining('fai il contrario'), findsOneWidget);

    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();

    expect(fake.calls, [false], reason: 'no second redeem without a yes');
    expect(joined, isNull);
    expect(find.byType(PairingScreen), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('"Elimina e unisciti" redeems again with discard and joins',
      (tester) async {
    String? joined;
    final fake = await openAndJoin(
      tester,
      DeviceHasDataException(userDishes: 0, plannedDinners: 2, otherMembers: 0),
      onHouseholdChanged: (id) => joined = id,
    );

    // A zero count is not listed.
    expect(find.textContaining('creato a mano'), findsNothing);

    await tester.tap(find.text('Elimina e unisciti'));
    await tester.pumpAndSettle();

    expect(fake.calls, [false, true]);
    expect(joined, 'hh-new');
    expect(find.byType(PairingScreen), findsNothing);
    expect(find.text('Dispositivo abbinato. Sincronizzazione in corso…'),
        findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a shared household is left, not deleted: the dialog says so',
      (tester) async {
    final fake = await openAndJoin(
      tester,
      DeviceHasDataException(userDishes: 4, plannedDinners: 0, otherMembers: 1),
      onHouseholdChanged: (_) {},
    );

    expect(find.textContaining('non verranno eliminati'), findsOneWidget);
    expect(find.text('Elimina e unisciti'), findsNothing);

    await tester.tap(find.text('Lascia e unisciti'));
    await tester.pumpAndSettle();
    expect(fake.calls, [false, true]);
    await unmount(tester);
  });

  testWidgets('without counts (older server) it still asks, without numbers',
      (tester) async {
    await openAndJoin(
      tester,
      DeviceHasDataException(),
      onHouseholdChanged: (_) {},
    );

    expect(find.textContaining('• '), findsNothing);
    expect(find.textContaining('eliminati definitivamente'), findsOneWidget);
    expect(find.text('Elimina e unisciti'), findsOneWidget);
    await unmount(tester);
  });
}

class _FakePairingService implements PairingService {
  _FakePairingService(this.refusal);

  final DeviceHasDataException refusal;

  /// The `discardOwnData` of every redeem, in order.
  final calls = <bool>[];

  @override
  Future<String> redeemCode(String code, {bool discardOwnData = false}) async {
    calls.add(discardOwnData);
    if (!discardOwnData) throw refusal;
    return 'hh-new';
  }

  @override
  Future<PairingCode> createCode() => throw UnimplementedError();
}
