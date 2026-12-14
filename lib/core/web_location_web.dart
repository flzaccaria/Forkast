import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Leaves the app for [url] (same origin), replacing the current history
/// entry: Back must not return to a page that redirects again.
void replaceLocation(String url) {
  final location = globalContext['location'] as JSObject;
  location.callMethodVarArgs('replace'.toJS, <JSAny?>[url.toJS]);
}

/// Shows [url] in the URL bar without reloading (history.replaceState).
void replaceUrlInBar(String url) {
  final history = globalContext['history'] as JSObject;
  history.callMethodVarArgs(
    'replaceState'.toJS,
    <JSAny?>[null, ''.toJS, url.toJS],
  );
}
