/* Knapp oppe til høyre i hvert spill som går tilbake til forsiden. */
(function () {
  function draw() {
    let el = document.getElementById('nlm-bar');
    if (!el) {
      el = document.createElement('a'); el.id = 'nlm-bar'; el.href = '../../'; el.setAttribute('aria-label', 'Tilbake til hovedsiden');
      el.style.cssText = 'position:fixed;left:8px;top:8px;z-index:2147483000;font:600 13px/1 system-ui,sans-serif;background:#11151ccc;color:#fff;padding:10px 14px;min-height:36px;box-shadow:0 2px 8px #0005;border-radius:99px;text-decoration:none';
      document.body.appendChild(el);
    }
    // På mobil på tvers tar spillet hele skjermen, så knappen blir bare en pil.
    const small = matchMedia('(hover:none) and (pointer:coarse) and (orientation:landscape)').matches;
    el.textContent = small ? '←' : '← Tilbake til forsiden';
    el.style.padding = small ? '0' : '10px 14px';
    el.style.width = small ? '44px' : '';
    el.style.height = small ? '44px' : '';
    el.style.display = small ? 'grid' : '';
    el.style.placeItems = small ? 'center' : '';
    el.style.fontSize = small ? '20px' : '13px';
  }
  if (document.readyState === 'loading') addEventListener('DOMContentLoaded', draw); else draw();
  matchMedia('(orientation:landscape)').addEventListener('change', draw);
  window.NLM && NLM.onChange(draw);
})();
