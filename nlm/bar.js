/* Knapp oppe til høyre i hvert spill som går tilbake til forsiden. */
(function () {
  function draw() {
    let el = document.getElementById('nlm-bar');
    if (!el) {
      el = document.createElement('a'); el.id = 'nlm-bar'; el.href = '../../'; el.setAttribute('aria-label', 'Tilbake til hovedsiden');
      el.style.cssText = 'position:fixed;right:8px;top:8px;z-index:2147483000;font:600 13px/1 system-ui,sans-serif;background:#11151ccc;color:#fff;padding:10px 14px;min-height:36px;box-shadow:0 2px 8px #0005;border-radius:99px;text-decoration:none';
      document.body.appendChild(el);
    }
        el.textContent = '← Tilbake til forsiden';
  }
  if (document.readyState === 'loading') addEventListener('DOMContentLoaded', draw); else draw();
  window.NLM && NLM.onChange(draw);
})();
