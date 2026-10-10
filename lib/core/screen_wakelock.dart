import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Whether the shopping list should keep the screen awake (FR-45).
///
/// The lock is held **only** while the Lista tab is the one on screen and the
/// app is in the foreground. "On screen" cannot be derived by the tab itself:
/// the `IndexedStack` keeps hidden tabs fully alive and tells them nothing, so
/// it comes from `AppShell` through `isCurrentTab` — the same mechanism
/// "Cosa posso fare?" uses to leave its mode on a tab switch (FR-38.6).
///
/// `inactive` counts as foreground: on iOS it is the control centre or the app
/// switcher, on the web a window that lost focus — the list is still visible.
/// A null lifecycle (not reported yet, at first build) reads as foreground.
bool shouldHoldScreenAwake({
  required bool isCurrentTab,
  required AppLifecycleState? lifecycle,
}) {
  if (!isCurrentTab) return false;
  return switch (lifecycle) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached =>
      false,
  };
}

/// The screen wake lock, behind an interface so widget tests inject a fake
/// instead of calling the plugin.
abstract class ScreenWakeLock {
  Future<void> enable();
  Future<void> disable();

  /// The real one. On the web it is the Screen Wake Lock API (iOS Safari ≥
  /// 16.4, so the installed PWA too); where unsupported it is a no-op.
  static const ScreenWakeLock platform = _PlatformScreenWakeLock();
}

class _PlatformScreenWakeLock implements ScreenWakeLock {
  const _PlatformScreenWakeLock();

  @override
  Future<void> enable() => _toggle(true);

  @override
  Future<void> disable() => _toggle(false);

  /// Invisible behaviour: a platform failure (no API, permission revoked, the
  /// OS dropped the lock in background) is logged and never surfaces.
  Future<void> _toggle(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (e) {
      debugPrint('ScreenWakeLock.${enable ? 'enable' : 'disable'} ignorata: $e');
    }
  }
}
