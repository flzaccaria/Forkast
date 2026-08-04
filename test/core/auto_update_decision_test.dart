import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/auto_update_decision.dart';

void main() {
  const running = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const newer = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

  group('decideAutoUpdate', () {
    test('build identica → upToDate (pulisce il marcatore)', () {
      expect(decideAutoUpdate(running: running, served: running),
          AutoUpdateDecision.upToDate);
    });

    test('build diversa mai tentata → update', () {
      expect(decideAutoUpdate(running: running, served: newer),
          AutoUpdateDecision.update);
    });

    test('anti-loop: target già tentato → skip', () {
      // Dopo un forceAppUpdate fallito (es. cache edge incoerente), senza
      // questo l'app ricaricherebbe all'infinito.
      expect(
          decideAutoUpdate(
              running: running, served: newer, attemptedTarget: newer),
          AutoUpdateDecision.skip);
    });

    test('build locale senza APP_BUILD_ID → skip', () {
      expect(decideAutoUpdate(running: '', served: newer),
          AutoUpdateDecision.skip);
    });

    test('risposta sospetta (HTML di errore, vuoto, null) → skip', () {
      // Un Worker che risponde 200 con una pagina HTML al posto del file non
      // deve MAI innescare un update.
      for (final served in [
        null,
        '',
        '<!doctype html><html>…</html>',
        'not-a-sha!',
        'abc', // troppo corto (< 7 hex)
      ]) {
        expect(decideAutoUpdate(running: running, served: served),
            AutoUpdateDecision.skip,
            reason: 'served=$served');
      }
    });

    test('sha corto (7 hex) e maiuscolo sono accettati', () {
      expect(decideAutoUpdate(running: running, served: 'abc1234'),
          AutoUpdateDecision.update);
      expect(decideAutoUpdate(running: running, served: 'ABC1234'),
          AutoUpdateDecision.update);
    });

    test('spazi/newline attorno allo sha sono tollerati', () {
      expect(decideAutoUpdate(running: running, served: '$running\n'),
          AutoUpdateDecision.upToDate);
    });
  });
}
