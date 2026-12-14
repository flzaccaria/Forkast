// Logic of web/captcha.html (same-origin file: the page's CSP has no
// 'unsafe-inline' for scripts). See the comment at the top of captcha.html.
(function () {
  'use strict';

  var TOKEN_PARAM = 'captcha_token';

  var TEXT = {
    it: {
      intro: 'Un attimo: controlliamo che tu non sia un robot.',
      error: 'Verifica non riuscita. Controlla la connessione e riprova.',
      expired: 'La verifica è scaduta. Riprova.',
      missing: 'Configurazione mancante: riapri l\'app.',
      retry: 'Riprova',
    },
    en: {
      intro: 'One moment: checking that you are not a robot.',
      error: 'The check failed. Check your connection and try again.',
      expired: 'The check expired. Try again.',
      missing: 'Missing configuration: open the app again.',
      retry: 'Try again',
    },
    da: {
      intro: 'Et øjeblik: vi tjekker, at du ikke er en robot.',
      error: 'Tjekket mislykkedes. Tjek forbindelsen, og prøv igen.',
      expired: 'Tjekket er udløbet. Prøv igen.',
      missing: 'Konfiguration mangler: åbn appen igen.',
      retry: 'Prøv igen',
    },
  };

  function language() {
    var langs = navigator.languages || [navigator.language || 'it'];
    for (var i = 0; i < langs.length; i++) {
      var l = String(langs[i]).slice(0, 2).toLowerCase();
      if (TEXT[l]) return l;
    }
    return 'it';
  }

  var lang = language();
  var t = TEXT[lang];
  var params = new URLSearchParams(window.location.search);
  var siteKey = params.get('sitekey') || '';
  // Only a QUERY STRING comes back, always appended to "/": this page can
  // never redirect off-origin, whatever ?return= says.
  var back = new URLSearchParams(params.get('return') || '');
  back.delete(TOKEN_PARAM);
  var widgetId = null;

  function el(id) {
    return document.getElementById(id);
  }

  function showError(message) {
    el('error').textContent = message;
    el('error').style.display = 'block';
    el('retry').style.display = 'inline-block';
  }

  function hideError() {
    el('error').style.display = 'none';
    el('retry').style.display = 'none';
  }

  function onToken(token) {
    var q = new URLSearchParams(back.toString());
    q.set(TOKEN_PARAM, token);
    // replace, not assign: Back must not return to a spent challenge.
    window.location.replace('/?' + q.toString());
  }

  window.forkastTurnstileReady = function () {
    if (!/^[0-9A-Za-z_-]{8,}$/.test(siteKey)) {
      showError(t.missing);
      return;
    }
    widgetId = window.turnstile.render('#widget', {
      sitekey: siteKey,
      language: lang,
      callback: onToken,
      'error-callback': function () {
        showError(t.error);
        return true; // handled: no console noise from Turnstile
      },
      'expired-callback': function () {
        showError(t.expired);
      },
      'timeout-callback': function () {
        showError(t.expired);
      },
    });
  };

  document.addEventListener('DOMContentLoaded', function () {
    document.documentElement.lang = lang;
    el('intro').textContent = t.intro;
    el('retry').textContent = t.retry;
    el('retry').addEventListener('click', function () {
      hideError();
      if (window.turnstile && widgetId !== null) {
        window.turnstile.reset(widgetId);
      } else {
        window.location.reload();
      }
    });
    // api.js never loaded (offline, blocked): say so instead of a blank page.
    window.setTimeout(function () {
      if (!window.turnstile) showError(t.error);
    }, 15000);
  });
})();
