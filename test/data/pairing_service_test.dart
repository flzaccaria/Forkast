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
}
