import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/sync_health.dart';

void main() {
  final now = DateTime(2026, 8, 4, 14, 30);

  group('shouldResetSync', () {
    test('connesso e senza errori → mai, anche con lastSync vecchio', () {
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: false,
          lastSyncedAt: now.subtract(const Duration(hours: 2)),
          now: now,
        ),
        isFalse,
      );
    });

    test('primo sync lungo (lastSync null, download sano) → non disturbare',
        () {
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: false,
          lastSyncedAt: null,
          now: now,
        ),
        isFalse,
      );
    });

    test('handshake lento senza errori (connecting) → non interrompere', () {
      expect(
        shouldResetSync(
          connected: false,
          connecting: true,
          hasError: false,
          lastSyncedAt: null,
          now: now,
        ),
        isFalse,
      );
    });

    test('il caso del 04/08: connesso MA in errore e senza checkpoint recenti '
        '→ reset', () {
      // "Forbundet" + Failed to fetch su /sync/stream + lastSync fermo:
      // il backoff dell'SDK teneva il client incantato per decine di minuti.
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: true,
          lastSyncedAt: now.subtract(const Duration(minutes: 27)),
          now: now,
        ),
        isTrue,
      );
    });

    test('errore transitorio con sync recente → lasciare al retry dell\'SDK',
        () {
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: true,
          lastSyncedAt: now.subtract(const Duration(seconds: 30)),
          now: now,
        ),
        isFalse,
      );
    });

    test('disconnesso e stantio → reset', () {
      expect(
        shouldResetSync(
          connected: false,
          connecting: false,
          hasError: false,
          lastSyncedAt: now.subtract(const Duration(minutes: 10)),
          now: now,
        ),
        isTrue,
      );
    });

    test('debounce: reset recente → aspettare', () {
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: true,
          lastSyncedAt: now.subtract(const Duration(minutes: 27)),
          now: now,
          lastReset: now.subtract(const Duration(seconds: 90)),
        ),
        isFalse,
      );
    });

    test('debounce scaduto → riprovare', () {
      expect(
        shouldResetSync(
          connected: true,
          connecting: false,
          hasError: true,
          lastSyncedAt: now.subtract(const Duration(minutes: 27)),
          now: now,
          lastReset: now.subtract(const Duration(minutes: 3)),
        ),
        isTrue,
      );
    });
  });
}
