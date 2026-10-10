import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The app's two haptic voices (touch ergonomics, 10/10/2026).
///
/// - [selection]: a light click on a choice — a list check, a guest-stepper
///   tap, a filter chip, "Sorprendimi", a week swipe.
/// - [destructive]: a firmer impact on a confirmed destructive action — dish
///   delete, "Reset spesa".
///
/// Honest platform note: web vibration is unavailable on iOS Safari/PWA (a
/// silent no-op) and available on Android Chrome, so haptics are a cheap
/// Android win and the *visual* response (ink ripple) is what must carry
/// iOS. Both calls are fire-and-forget and swallow platform failures: a
/// missing vibrator must never reach the user as an error.
class Haptics {
  Haptics._();

  static void selection() => _fire(HapticFeedback.selectionClick);

  static void destructive() => _fire(HapticFeedback.mediumImpact);

  static void _fire(Future<void> Function() feedback) {
    unawaited(feedback().catchError((Object e) {
      debugPrint('Haptics ignorata: $e');
    }));
  }
}
