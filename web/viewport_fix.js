// Fix viewport iOS per la PWA Forkast — DEVE caricare prima di
// flutter_bootstrap.js (vedi index.html). Same-origin: coperto da
// `script-src 'self'` della CSP (P2.2), nessuna origine nuova.
//
// Risolve due problemi distinti, entrambi solo-iOS:
//
// 1) SAFE AREA. L'engine Flutter web NON legge env(safe-area-inset-*):
//    in flutter_web_sdk 3.44 `viewPadding` è hardcoded a zero, quindi
//    il widget SafeArea su web è un no-op. Con viewport-fit=cover il
//    contenuto finisce sotto notch/home indicator. Qui si misura env()
//    con un probe CSS e lo si espone a Dart (window.__forkastSafeArea),
//    che lo inietta in MediaQuery — vedi lib/core/safe_area_insets_web.dart.
//
// 2) SHIFT INTERMITTENTE. Quando un input DOM riceve focus, iOS Safari
//    scrolla il layout viewport per portarlo in vista; al blur NON sempre
//    torna a 0. Il canvas resta traslato e "i campi finiscono sotto le
//    barre" — non sempre, dipende da quanto iOS ha scrollato: ecco
//    l'intermittenza. Il recovery qui sotto riporta lo scroll a 0 appena
//    la tastiera si chiude. (Il CSS `position:fixed` su body in index.html
//    previene la maggior parte dei casi; questo copre il resto.)
(function () {
  'use strict';

  var DEBUG = /[?&]debugInsets=1/.test(location.search);
  function dlog() {
    if (DEBUG) console.log.apply(console, ['[viewport_fix]'].concat([].slice.call(arguments)));
  }

  // --- 1) Probe safe-area ---------------------------------------------------
  // getComputedStyle su un elemento con padding: env(...) è l'unico modo
  // portabile di leggere gli inset da JS. Il probe è fixed e invisibile.
  var probe = document.createElement('div');
  probe.style.cssText =
    'position:fixed;top:0;left:0;width:0;height:0;visibility:hidden;' +
    'pointer-events:none;' +
    'padding-top:env(safe-area-inset-top);' +
    'padding-right:env(safe-area-inset-right);' +
    'padding-bottom:env(safe-area-inset-bottom);' +
    'padding-left:env(safe-area-inset-left);';
  // <body> può non esserci ancora (siamo in <head>): si aggancia al
  // documentElement, che per il probe è equivalente.
  document.documentElement.appendChild(probe);

  function readInsets() {
    var s = getComputedStyle(probe);
    return {
      top: parseFloat(s.paddingTop) || 0,
      right: parseFloat(s.paddingRight) || 0,
      bottom: parseFloat(s.paddingBottom) || 0,
      left: parseFloat(s.paddingLeft) || 0,
    };
  }

  // API letta dal lato Dart (conditional import web).
  window.__forkastSafeArea = readInsets;

  var last = JSON.stringify(readInsets());
  function notifyIfChanged(why) {
    var now = JSON.stringify(readInsets());
    if (now !== last) {
      last = now;
      dlog('safe-area changed (' + why + '):', now);
      window.dispatchEvent(new Event('forkast-safearea-changed'));
    }
  }

  // Gli inset cambiano su rotazione e quando Safari mostra/nasconde le barre.
  window.addEventListener('resize', function () { notifyIfChanged('resize'); });
  window.addEventListener('orientationchange', function () {
    // iOS aggiorna env() un frame DOPO l'evento: si rilegge al giro dopo.
    setTimeout(function () { notifyIfChanged('orientationchange'); }, 100);
  });

  // --- 2) Recovery dello scroll residuo ------------------------------------
  var vv = window.visualViewport;

  function keyboardLikelyOpen() {
    // Con la tastiera su, il visual viewport è nettamente più basso del
    // layout viewport. 150px è ben sotto qualsiasi tastiera reale e ben
    // sopra il delta della barra di Safari (~60-90px).
    return vv ? (window.innerHeight - vv.height) > 150 : false;
  }

  function recoverScroll(why) {
    if (keyboardLikelyOpen()) return; // mai combattere con la tastiera aperta
    var drifted =
      window.scrollY !== 0 ||
      window.scrollX !== 0 ||
      (vv && (vv.offsetTop > 0 || vv.pageTop > 0));
    if (drifted) {
      dlog('scroll drift (' + why + '): y=' + window.scrollY +
        (vv ? ' vv.offsetTop=' + vv.offsetTop + ' vv.pageTop=' + vv.pageTop : ''));
      window.scrollTo(0, 0);
    }
  }

  if (vv) {
    vv.addEventListener('resize', function () {
      if (DEBUG) dlog('vv.resize h=' + vv.height + ' offsetTop=' + vv.offsetTop);
      // La chiusura tastiera arriva come vv.resize: il recovery al frame dopo
      // lascia a iOS il tempo di finire la sua animazione di scroll.
      setTimeout(function () { recoverScroll('vv.resize'); }, 50);
      notifyIfChanged('vv.resize');
    });
    vv.addEventListener('scroll', function () {
      if (DEBUG) dlog('vv.scroll offsetTop=' + vv.offsetTop + ' pageTop=' + vv.pageTop);
    });
  }
  // Blur di un campo di testo: l'altro momento in cui lo shift resta appeso.
  document.addEventListener('focusout', function () {
    setTimeout(function () { recoverScroll('focusout'); }, 250);
  });
  // Ritorno dal background: iOS a volte ripristina uno scroll stantio.
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden) setTimeout(function () { recoverScroll('visible'); }, 100);
  });

  dlog('attivo. insets iniziali:', last,
    'standalone:', !!(navigator.standalone || matchMedia('(display-mode: standalone)').matches));
})();
