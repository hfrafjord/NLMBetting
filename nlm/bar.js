/* Liten NLM-lapp i hjørnet av hvert spill: viser hvem som er logget inn, og lenker hjem. */
(function () {
  function draw() {
    let el = document.getElementById('nlm-bar');
    if (!el) {
      el = document.createElement('a'); el.id = 'nlm-bar'; el.href = '../../';
      el.style.cssText = 'position:fixed;left:8px;bottom:8px;z-index:2147483000;font:600 13px/1 system-ui,sans-serif;background:#11151ccc;color:#fff;padding:7px 10px;border-radius:99px;text-decoration:none';
      document.body.appendChild(el);
    }
    const u = window.NLM && NLM.user();
    el.textContent = u ? 'NLM · ' + u.username : 'NLM · logg inn for highscore';
  }
  if (document.readyState === 'loading') addEventListener('DOMContentLoaded', draw); else draw();
  window.NLM && NLM.onChange(draw);
})();
