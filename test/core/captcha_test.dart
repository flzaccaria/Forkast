import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/captcha.dart';

/// P1.3: human check before the first anonymous sign-in (`core/captcha.dart`).
void main() {
  group('anonSignInStep', () {
    test('no site key in the build: plain sign-in, as before P1.3', () {
      expect(anonSignInStep(siteKey: '', isWeb: true, token: null),
          AnonSignInStep.plain);
      expect(anonSignInStep(siteKey: '', isWeb: true, token: 'tok'),
          AnonSignInStep.plain);
    });

    test('native: plain sign-in even with a site key (no captcha page there)',
        () {
      expect(anonSignInStep(siteKey: 'site-key-1', isWeb: false, token: null),
          AnonSignInStep.plain);
    });

    test('web with a site key and no token: go to the captcha page', () {
      expect(anonSignInStep(siteKey: 'site-key-1', isWeb: true, token: null),
          AnonSignInStep.goToCaptcha);
      expect(anonSignInStep(siteKey: 'site-key-1', isWeb: true, token: ''),
          AnonSignInStep.goToCaptcha);
    });

    test('back from the captcha page: sign in with the token', () {
      expect(anonSignInStep(siteKey: 'site-key-1', isWeb: true, token: 'tok'),
          AnonSignInStep.withToken);
    });
  });

  group('captchaPageUri', () {
    test('a same-origin path carrying the site key', () {
      final uri = captchaPageUri(Uri.parse('https://app.example/'), 'site-1');
      expect(uri.hasScheme, isFalse, reason: 'never another origin');
      expect(uri.path, kCaptchaPagePath);
      expect(uri.queryParameters, {'sitekey': 'site-1'});
    });

    test('keeps the pairing ?code= for the way back, drops a spent token', () {
      final uri = captchaPageUri(
        Uri.parse('https://app.example/?code=123456&captcha_token=old'),
        'site-1',
      );
      final back = Uri.splitQueryString(uri.queryParameters['return']!);
      expect(back, {'code': '123456'});
    });
  });

  group('withoutCaptchaToken', () {
    test('removes only the token', () {
      expect(
        withoutCaptchaToken(
                Uri.parse('https://app.example/?code=123456&captcha_token=t'))
            .toString(),
        'https://app.example/?code=123456',
      );
    });

    test('leaves no dangling "?"', () {
      expect(
        withoutCaptchaToken(Uri.parse('https://app.example/?captcha_token=t'))
            .toString(),
        'https://app.example/',
      );
    });
  });

  group('isCaptchaFailure', () {
    test('GoTrue error code', () {
      expect(isCaptchaFailure(code: 'captcha_failed', message: 'x'), isTrue);
    });

    test('older servers: the message only', () {
      expect(
          isCaptchaFailure(
              code: null, message: 'captcha protection: request disallowed'),
          isTrue);
    });

    test('any other refusal is not a captcha failure', () {
      expect(
          isCaptchaFailure(
              code: 'over_request_rate_limit', message: 'Rate limit'),
          isFalse);
    });
  });
}
