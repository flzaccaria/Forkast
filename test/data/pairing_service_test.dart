import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/pairing_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The pairing logic lives in the Postgres functions (testable on the DB),
/// but the normalization of the code input is pure and must be covered here.
void main() {
  group('PairingService.normalizeCode', () {
    test('removes spaces and hyphens', () {
      expect(PairingService.normalizeCode(' 12 34-56 '), '123456');
      expect(PairingService.normalizeCode('123-456'), '123456');
    });

    test('leaves an already clean code unchanged', () {
      expect(PairingService.normalizeCode('123456'), '123456');
    });
  });

  // Regression: P1.1 pairing throttle (migration 00017). The redeem RPC now
  // raises `too_many_attempts` when a device is locked out; the UI must show a
  // dedicated message, not the generic "retry" fallback.
  group('PairingException.fromPostgrest', () {
    test('maps too_many_attempts to a throttle message', () {
      final ex = PairingException.fromPostgrest(
        const PostgrestException(message: 'too_many_attempts'),
      );
      expect(ex.message, contains('Troppi tentativi'));
    });

    test('maps invalid_or_expired_code (legacy raise path)', () {
      final ex = PairingException.fromPostgrest(
        const PostgrestException(message: 'invalid_or_expired_code'),
      );
      expect(ex.message, contains('non valido'));
    });

    test('maps device_has_data', () {
      final ex = PairingException.fromPostgrest(
        const PostgrestException(message: 'device_has_data'),
      );
      expect(ex.message, contains('dati propri'));
    });
  });

  // Migration 00031 (11/10/2026): device_has_data is no longer a dead end. It
  // carries what the device would lose in the error DETAIL, which the UI
  // shows before offering "Elimina e unisciti".
  group('DeviceHasDataException', () {
    test('reads the counts from the DETAIL string PostgREST returns', () {
      final ex = PairingException.fromPostgrest(const PostgrestException(
        message: 'device_has_data',
        code: 'P0001',
        // Verbatim shape seen on the local stack: json_build_object's text
        // (note the " : " spacing), as a string.
        details:
            '{"user_dishes" : 1, "planned_dinners" : 3, "other_members" : 0}',
      ));
      expect(ex, isA<DeviceHasDataException>());
      final data = ex as DeviceHasDataException;
      expect(data.userDishes, 1);
      expect(data.plannedDinners, 3);
      expect(data.otherMembers, 0);
      expect(data.isShared, isFalse);
    });

    test('accepts details already decoded as a map', () {
      final ex = DeviceHasDataException.fromDetails(const {
        'user_dishes': 0,
        'planned_dinners': 5,
        'other_members': 2,
      });
      expect(ex.plannedDinners, 5);
      expect(ex.isShared, isTrue);
    });

    test('missing or unreadable details give null counts, not a crash', () {
      for (final details in [null, 'not json', '[1, 2]', '{"user_dishes": "x"}']) {
        final ex = DeviceHasDataException.fromDetails(details);
        expect(ex.userDishes, isNull, reason: '$details');
        expect(ex.plannedDinners, isNull, reason: '$details');
        expect(ex.isShared, isFalse, reason: '$details');
      }
    });
  });
}
