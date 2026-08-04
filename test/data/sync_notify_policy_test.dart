import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/sync_notify_policy.dart';

void main() {
  final now = DateTime(2026, 8, 4, 23, 30);

  group('decideFallbackNotify', () {
    test('primo sync: sempre subito (BT-187)', () {
      expect(
        decideFallbackNotify(
          isFirstSync: true,
          uploading: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 1)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('uso normale (coda ferma): notifica SUBITO, niente throttle', () {
      // È il caso che il 04/08/2026 restava invisibile: due telefoni fermi,
      // una modifica arriva dall'altro, il throttle la scartava e la UI
      // restava stantia fino al reload.
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          uploading: false,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 2)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('durante l\'upload, entro il gap: RIMANDA (non scarta)', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          uploading: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 5)),
        ),
        FallbackAction.defer,
      );
    });

    test('durante l\'upload, gap superato: notifica', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          uploading: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 31)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('durante l\'upload senza notifiche precedenti: notifica', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          uploading: true,
          now: now,
          lastNotified: null,
        ),
        FallbackAction.notifyNow,
      );
    });

    test('nessun esito è "scarta": ogni checkpoint viene notificato, prima o poi',
        () {
      // Invariante centrale del fix: le sole azioni possibili sono "ora" e
      // "più tardi". Se qualcuno reintroduce uno skip, questo test cade.
      for (final uploading in [true, false]) {
        for (final last in [
          null,
          now,
          now.subtract(const Duration(seconds: 5)),
          now.subtract(const Duration(minutes: 5)),
        ]) {
          final action = decideFallbackNotify(
            isFirstSync: false,
            uploading: uploading,
            now: now,
            lastNotified: last,
          );
          expect(
            action,
            anyOf(FallbackAction.notifyNow, FallbackAction.defer),
            reason: 'uploading=$uploading lastNotified=$last',
          );
        }
      }
    });
  });
}
