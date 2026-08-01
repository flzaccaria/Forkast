import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';

/// Lato web: legge gli inset misurati da `web/viewport_fix.js`
/// (`window.__forkastSafeArea`) e notifica quando cambiano (rotazione,
/// barre di Safari). Vedi safe_area_insets.dart per il contesto.
class SafeAreaInsetsNotifier extends ChangeNotifier {
  EdgeInsets _value = EdgeInsets.zero;
  EdgeInsets get value => _value;

  void start() {
    _read();
    // viewport_fix.js emette questo evento quando il probe cambia valore.
    final listener = (JSAny? _) {
      _read();
    }.toJS;
    (globalContext['window'] as JSObject?)?.callMethodVarArgs(
      'addEventListener'.toJS,
      <JSAny?>['forkast-safearea-changed'.toJS, listener],
    );
  }

  void _read() {
    final next = _readFromJs();
    if (next != _value) {
      _value = next;
      notifyListeners();
    }
  }

  EdgeInsets _readFromJs() {
    // Se viewport_fix.js non è caricato (build vecchio, test), zero: il
    // comportamento resta quello di prima del fix, mai peggio.
    if (!globalContext.hasProperty('__forkastSafeArea'.toJS).toDart) {
      return EdgeInsets.zero;
    }
    final raw = globalContext.callMethod('__forkastSafeArea'.toJS);
    if (raw == null || !raw.isA<JSObject>()) return EdgeInsets.zero;
    final obj = raw as JSObject;
    double side(String name) =>
        (obj[name] as JSNumber?)?.toDartDouble ?? 0;
    return EdgeInsets.fromLTRB(
        side('left'), side('top'), side('right'), side('bottom'));
  }
}
