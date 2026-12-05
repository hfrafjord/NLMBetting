/* Liten NLM-lapp i hjørnet av hvert spill: viser hvem som er logget inn, og lenker hjem. */
(function () {
  function draw() {
    let el = document.getElementById('nlm-bar');
    if (!el) {
      el = document.createElement('a'); el.id = 'nlm-bar'; el.href = '../../'; el.setAttribute('aria-label', 'Tilbake til hovedsiden');
      el.style.cssText = 'position:fixed;left:8px;bottom:8px;z-index:2147483000;font:600 13px/1 system-ui,sans-serif;background:#11151ccc;color:#fff;padding:10px 14px;min-height:36px;box-shadow:0 2px 8px #0005;border-radius:99px;text-decoration:none';
      document.body.appendChild(el);
    }
    const u = window.NLM && NLM.user();
    el.textContent = '← Hovedsiden' + (u ? ' · ' + u.username : '');
    el.title = u ? 'Tilbake til NLM-forsiden' : 'Tilbake til NLM-forsiden. Logg inn der for highscore.';
  }
  if (document.readyState === 'loading') addEventListener('DOMContentLoaded', draw); else draw();
  window.NLM && NLM.onChange(draw);
})();
