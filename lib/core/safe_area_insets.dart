/// Safe-area per Flutter **web** (iOS PWA/Safari).
///
/// L'engine Flutter web non legge `env(safe-area-inset-*)`: in
/// flutter_web_sdk 3.44 `viewPadding` è **hardcoded a zero**, quindi su web
/// `SafeArea` e `MediaQuery.padding` non proteggono niente — con
/// `viewport-fit=cover` il contenuto finisce sotto notch e home indicator.
///
/// `web/viewport_fix.js` misura gli inset veri con un probe CSS; qui si
/// leggono e si espongono come [ChangeNotifier], e `main.dart` li inietta in
/// `MediaQuery` con un builder — così AppBar, NavigationBar, FAB e SafeArea
/// tornano a comportarsi come su nativo, full-bleed compreso.
///
/// Su **nativo** questo modulo è un no-op ([EdgeInsets.zero], mai notifiche):
/// lì MediaQuery è già corretto e non va toccato.
library;

export 'safe_area_insets_stub.dart'
    if (dart.library.js_interop) 'safe_area_insets_web.dart';
