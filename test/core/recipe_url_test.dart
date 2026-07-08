import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/recipe_url.dart';

/// P2.3: recipe_url must only ever open http/https URLs with a host.
/// Regression guard for the allowlist in lib/core/recipe_url.dart.
void main() {
  group('parseRecipeUri — accepts http(s)', () {
    test('keeps an explicit https URL', () {
      final uri = parseRecipeUri('https://example.com/recipe');
      expect(uri, isNotNull);
      expect(uri!.scheme, 'https');
      expect(uri.host, 'example.com');
    });

    test('keeps an explicit http URL', () {
      expect(parseRecipeUri('http://example.com')!.scheme, 'http');
    });

    test('prepends https when no scheme is present', () {
      final uri = parseRecipeUri('example.com/pasta');
      expect(uri, isNotNull);
      expect(uri!.scheme, 'https');
      expect(uri.host, 'example.com');
    });

    test('lowercases the scheme (HTTP -> http)', () {
      expect(parseRecipeUri('HTTP://Example.com')!.scheme, 'http');
    });

    test('trims surrounding whitespace', () {
      expect(parseRecipeUri('  https://example.com  '), isNotNull);
    });
  });

  group('parseRecipeUri — rejects dangerous / invalid input', () {
    test('rejects javascript:', () {
      expect(parseRecipeUri('javascript:alert(1)'), isNull);
    });

    test('rejects data:', () {
      expect(parseRecipeUri('data:text/html,<script>alert(1)</script>'), isNull);
    });

    test('rejects file:', () {
      expect(parseRecipeUri('file:///etc/passwd'), isNull);
    });

    test('rejects mailto:', () {
      expect(parseRecipeUri('mailto:foo@bar.com'), isNull);
    });

    test('rejects ftp:', () {
      expect(parseRecipeUri('ftp://example.com/x'), isNull);
    });

    test('rejects http(s) without a host', () {
      expect(parseRecipeUri('https://'), isNull);
    });

    test('rejects empty / whitespace', () {
      expect(parseRecipeUri(''), isNull);
      expect(parseRecipeUri('   '), isNull);
    });
  });

  test('isValidRecipeUrl mirrors parseRecipeUri', () {
    expect(isValidRecipeUrl('https://example.com'), isTrue);
    expect(isValidRecipeUrl('javascript:alert(1)'), isFalse);
  });
}
