import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:forkast/core/screen_wakelock.dart';

/// FR-45: the screen stays awake only while Lista is on screen AND the app is
/// in the foreground. Pure policy; the widget side is in
/// `test/ui/list_screen_touch_test.dart`.
void main() {
  group('shouldHoldScreenAwake', () {
    test('Lista on screen, foreground → hold', () {
      expect(
        shouldHoldScreenAwake(
            isCurrentTab: true, lifecycle: AppLifecycleState.resumed),
        isTrue,
      );
    });

    test('lifecycle not reported yet reads as foreground', () {
      expect(shouldHoldScreenAwake(isCurrentTab: true, lifecycle: null), isTrue);
    });

    test('inactive is still visible (control centre, window blur) → hold', () {
      expect(
        shouldHoldScreenAwake(
            isCurrentTab: true, lifecycle: AppLifecycleState.inactive),
        isTrue,
      );
    });

    test('another tab → never, whatever the lifecycle', () {
      for (final s in [null, ...AppLifecycleState.values]) {
        expect(shouldHoldScreenAwake(isCurrentTab: false, lifecycle: s),
            isFalse,
            reason: '$s');
      }
    });

    test('background (hidden/paused/detached) → release', () {
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        expect(shouldHoldScreenAwake(isCurrentTab: true, lifecycle: s),
            isFalse,
            reason: '$s');
      }
    });
  });
}
