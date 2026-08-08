import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/data/sync_notify_policy.dart';

void main() {
  final now = DateTime(2026, 8, 4, 23, 30);

  group('decideFallbackNotify', () {
    test('primo sync: sempre subito (BT-187)', () {
      expect(
        decideFallbackNotify(
          isFirstSync: true,
          busy: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 1)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('uso normale (device fermo): notifica SUBITO, niente throttle', () {
      // È il caso che il 04/08/2026 restava invisibile: due telefoni fermi,
      // una modifica arriva dall'altro, il throttle la scartava e la UI
      // restava stantia fino al reload.
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: false,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 2)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('mentre è occupato, entro il gap: RIMANDA (non scarta)', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 5)),
        ),
        FallbackAction.defer,
      );
    });

    test('mentre è occupato, gap superato: notifica', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 31)),
        ),
        FallbackAction.notifyNow,
      );
    });

    test('mentre è occupato senza notifiche precedenti: notifica', () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: true,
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
      for (final busy in [true, false]) {
        for (final last in [
          null,
          now,
          now.subtract(const Duration(seconds: 5)),
          now.subtract(const Duration(minutes: 5)),
        ]) {
          final action = decideFallbackNotify(
            isFirstSync: false,
            busy: busy,
            now: now,
            lastNotified: last,
          );
          expect(
            action,
            anyOf(FallbackAction.notifyNow, FallbackAction.defer),
            reason: 'busy=$busy lastNotified=$last',
          );
        }
      }
    });
  });

  // Il bug isolato da SM-16 il 05/08/2026: su un device appena abbinato il
  // bucket bulk (priorità 3, ~27.6k righe `dish_ingredient`) scorre per
  // minuti, `uploading` è false e il sync COMPLETO non si chiude mai. Le due
  // regressioni qui sotto coprono le due metà del fix.
  group('throttle durante il download (bucket bulk)', () {
    test('in download, entro il gap: RIMANDA — niente tempesta di notifiche',
        () {
      // Senza questo, ogni checkpoint parziale rifarebbe girare OGNI .watch()
      // aperto per tutta la durata dello stream bulk: è il carico "app
      // impastata" per cui il throttle era nato.
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: true, // status.uploading == false, status.downloading == true
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 3)),
        ),
        FallbackAction.defer,
      );
    });

    test('in download, gap superato: notifica (la UI si allinea entro il gap)',
        () {
      expect(
        decideFallbackNotify(
          isFirstSync: false,
          busy: true,
          now: now,
          lastNotified: now.subtract(const Duration(seconds: 30)),
        ),
        FallbackAction.notifyNow,
      );
    });
  });

  group('newestCheckpoint', () {
    final completo = DateTime(2026, 8, 5, 9, 0);
    final parziale = DateTime(2026, 8, 5, 9, 20);

    test('un parziale più recente del completo vince', () {
      // Il cuore del bug: `lastSyncedAt` (completo) è fermo alle 9:00 perché
      // il bucket bulk non ha finito, ma i dati di priorità 1 sono arrivati
      // alle 9:20. Guardare solo il completo lascia il fallback spento.
      expect(newestCheckpoint(completo, [parziale]), parziale);
    });

    test('senza parziali resta il completo: nessuna regressione', () {
      // Se l'SDK non popola gli entry per priorità il comportamento è quello
      // di prima del fix.
      expect(newestCheckpoint(completo, const []), completo);
    });

    test('i null fra i parziali sono ignorati', () {
      expect(newestCheckpoint(completo, [null, parziale, null]), parziale);
    });

    test('un parziale più VECCHIO non fa regredire il segnale', () {
      final vecchio = DateTime(2026, 8, 5, 8, 0);
      expect(newestCheckpoint(completo, [vecchio]), completo);
    });

    test('completo null: vince il parziale (primo sync per priorità)', () {
      // Prima del primo sync completo `lastSyncedAt` è null: è esattamente lo
      // stato di un device appena abbinato mentre il bulk scorre.
      expect(newestCheckpoint(null, [parziale]), parziale);
    });

    test('tutto null: nessun checkpoint', () {
      expect(newestCheckpoint(null, const [null]), isNull);
    });

    test('prende il massimo fra più priorità, in qualunque ordine', () {
      // Agnostico rispetto al numero e all'ordine delle priorità: le sync
      // rules sono la fonte di verità e possono cambiare.
      final a = DateTime(2026, 8, 5, 9, 10);
      final b = DateTime(2026, 8, 5, 9, 25);
      expect(newestCheckpoint(null, [b, a]), b);
      expect(newestCheckpoint(null, [a, b]), b);
    });
  });
}
