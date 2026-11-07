import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/bootstrap.dart';
import 'package:forkast/data/database.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// `ensureHousehold` and the bootstrap gate (migration 00034).
///
/// The owner can close self-service household creation. The server then
/// answers a device with no household with `bootstrap_closed`, and the app
/// must show the join screen: a distinct exception, not the generic
/// [BootstrapException] that ends on the startup error screen. A device that
/// already has a household must never reach the RPC at all.
void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // drift creates no tables (PowerSync owns the schema): only the one
    // ensureHousehold reads.
    await db.customStatement('''
      CREATE TABLE membership (
        id TEXT PRIMARY KEY,
        household_id TEXT,
        device_id TEXT,
        role TEXT,
        joined_at INTEGER,
        updated_at INTEGER
      )
    ''');
  });
  tearDown(() async => db.close());

  /// A fake RPC that records its calls and answers with [answer].
  ({Future<dynamic> Function(String) rpc, List<String> calls}) fakeRpc(
      Future<dynamic> Function() answer) {
    final calls = <String>[];
    return (
      rpc: (String fn) {
        calls.add(fn);
        return answer();
      },
      calls: calls,
    );
  }

  test('a device with a local membership gets it back without calling the RPC',
      () async {
    final now = DateTime.now().toUtc();
    await db.into(db.memberships).insert(MembershipsCompanion.insert(
          id: 'm-1',
          householdId: 'hh-family',
          deviceId: 'dev-1',
          role: const Value('member'),
          joinedAt: now,
          updatedAt: now,
        ));
    // Even a closed gate must not matter here: the RPC is never reached.
    final fake = fakeRpc(
        () async => throw const PostgrestException(message: 'bootstrap_closed'));

    expect(await ensureHousehold(db, 'dev-1', rpc: fake.rpc), 'hh-family');
    expect(fake.calls, isEmpty);
  });

  test('no local membership: returns the household the RPC creates or finds',
      () async {
    final fake = fakeRpc(() async => 'hh-new');

    expect(await ensureHousehold(db, 'dev-1', rpc: fake.rpc), 'hh-new');
    expect(fake.calls, ['bootstrap_household']);
  });

  test('closed gate: bootstrap_closed becomes BootstrapClosedException', () {
    final fake = fakeRpc(() async => throw const PostgrestException(
          message: 'bootstrap_closed',
          code: 'P0001',
          hint: 'Join an existing household with a pairing code '
              '(redeem_pairing_code).',
        ));

    expect(
      ensureHousehold(db, 'dev-1', rpc: fake.rpc),
      throwsA(isA<BootstrapClosedException>()),
    );
  });

  test('BootstrapClosedException is not a BootstrapException', () {
    // The startup error screen shows BootstrapException; a catch written for
    // it must not swallow the closed gate.
    expect(const BootstrapClosedException(), isNot(isA<BootstrapException>()));
  });

  test('other server errors stay BootstrapException', () async {
    for (final message in ['not_authenticated', 'something else']) {
      final fake =
          fakeRpc(() async => throw PostgrestException(message: message));
      await expectLater(
        ensureHousehold(db, 'dev-1', rpc: fake.rpc),
        throwsA(isA<BootstrapException>()),
        reason: message,
      );
    }
  });

  test('a network failure stays BootstrapException', () {
    final fake = fakeRpc(() async => throw Exception('Failed to fetch'));

    expect(
      ensureHousehold(db, 'dev-1', rpc: fake.rpc),
      throwsA(isA<BootstrapException>()),
    );
  });
}
