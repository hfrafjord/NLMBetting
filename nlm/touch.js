/* Felles berøringskontroller for spillene på mobil.
   Knappene sender vanlige tastetrykk (keydown/keyup) til window, så spillene
   trenger ingen egen kode for mobil: de tror bare at noen trykker på tastaturet. */
(function () {
  const mq = matchMedia('(hover:none) and (pointer:coarse)');
  const isTouch = () => mq.matches;

  const css = `
.nlmt{position:fixed;z-index:2147482000;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;touch-action:none;font:700 15px/1 system-ui,sans-serif}
.nlmt button{font:inherit;color:#fff;background:#11151cb3;border:2px solid #ffffff55;border-radius:99px;min-width:56px;min-height:56px;padding:0 12px;touch-action:none;-webkit-tap-highlight-color:transparent;box-shadow:none}
.nlmt button.on{background:#ffffffcc;color:#11151c}
.nlmt-pause{top:max(8px,env(safe-area-inset-top));right:max(8px,env(safe-area-inset-right))}
.nlmt-pause button{min-width:48px;min-height:48px;font-size:18px;padding:0}
.nlmt-stick{left:max(14px,env(safe-area-inset-left));bottom:max(14px,env(safe-area-inset-bottom));width:132px;height:132px;border-radius:50%;background:#11151c66;border:2px solid #ffffff44}
.nlmt-stick i{position:absolute;left:50%;top:50%;width:56px;height:56px;margin:-28px 0 0 -28px;border-radius:50%;background:#ffffffaa;pointer-events:none}
.nlmt-btns{right:max(14px,env(safe-area-inset-right));bottom:max(14px,env(safe-area-inset-bottom));display:grid;grid-template-columns:repeat(2,auto);gap:10px;justify-items:end}
.nlmt-extra{right:max(64px,calc(env(safe-area-inset-right) + 64px));top:max(8px,env(safe-area-inset-top));display:flex;gap:8px}
.nlmt-extra button{min-width:44px;min-height:44px;font-size:13px}
.nlmt-rot{position:fixed;inset:0;z-index:2147483100;display:none;place-items:center;background:#0d0f14f2;color:#fff;text-align:center;padding:24px;font:500 18px/1.4 system-ui,sans-serif}
.nlmt-rot.show{display:grid}
.nlmt-rot b{display:block;font-size:44px;margin-bottom:10px}
.nlmt-rot button{margin-top:18px;font:600 16px system-ui,sans-serif;min-height:46px;padding:0 20px;border-radius:99px;border:2px solid #ffffff66;background:none;color:#fff;box-shadow:none}
.nlmt[hidden],.nlmt [hidden]{display:none!important}`;
  function style() { if (document.getElementById('nlmt-css')) return; const s = document.createElement('style'); s.id = 'nlmt-css'; s.textContent = css; document.head.appendChild(s); }

  function send(type, code, key) {
    const ev = new KeyboardEvent(type, { code, key: key ?? codeToKey(code), bubbles: true, cancelable: true });
    window.dispatchEvent(ev);
  }
  function codeToKey(code) {
    if (/^Key[A-Z]$/.test(code)) return code.slice(3).toLowerCase();
    if (/^Digit\d$/.test(code)) return code.slice(5);
    if (code === 'Space') return ' ';
    if (/^Shift/.test(code)) return 'Shift';
    return code; // ArrowUp, Escape, Enter ...
  }
  const tap = (code, key) => { send('keydown', code, key); setTimeout(() => send('keyup', code, key), 60); };

  // Knapp som holder en tast nede så lenge fingeren ligger på den. toggle: trykk av/på.
  function holdButton(b, code, key, toggle) {
    let down = false;
    const on = e => { e.preventDefault(); if (toggle) { down = !down; send(down ? 'keydown' : 'keyup', code, key); b.classList.toggle('on', down); return; } if (down) return; down = true; b.classList.add('on'); send('keydown', code, key); };
    const off = e => { if (toggle || !down) return; down = false; b.classList.remove('on'); send('keyup', code, key); };
    b.addEventListener('pointerdown', on);
    ['pointerup', 'pointercancel', 'pointerleave'].forEach(n => b.addEventListener(n, off));
    b.addEventListener('contextmenu', e => e.preventDefault());
    b.release = () => { if (down) { down = false; b.classList.remove('on'); send('keyup', code, key); } };
  }

  function el(cls, html) { style(); const d = document.createElement('div'); d.className = 'nlmt ' + cls; if (html) d.innerHTML = html; document.body.appendChild(d); return d; }

  // Pauseknapp oppe til høyre. Sender Esc, som spillene allerede bruker for pause.
  function pauseButton(opts = {}) {
    if (!isTouch()) return null;
    const d = el('nlmt-pause', '<button type="button" aria-label="Pause">❚❚</button>');
    d.querySelector('button').addEventListener('click', e => { e.preventDefault(); (opts.onPress || (() => tap('Escape', 'Escape')))(); });
    return d;
  }

  /* Styrespak + knapper.
     stick: {up,down,left,right} med tastekoder, f.eks. 'KeyW'
     buttons: [{label, code, key?, toggle?}] nede til høyre
     extra: [{label, code, key?}] små knapper øverst (enkelttrykk) */
  function pad(opts) {
    if (!isTouch()) return null;
    const root = { els: [], buttons: {} };
    if (opts.stick) {
      const s = el('nlmt-stick', '<i></i>'), knob = s.firstChild, st = opts.stick, held = {};
      let id = null, cx = 0, cy = 0;
      const set = (dir, v) => { if (!!held[dir] === v) return; held[dir] = v; send(v ? 'keydown' : 'keyup', st[dir]); };
      const move = (x, y) => {
        let dx = x - cx, dy = y - cy; const r = Math.hypot(dx, dy), m = 50;
        if (r > m) { dx *= m / r; dy *= m / r; }
        knob.style.transform = `translate(${dx}px,${dy}px)`;
        const t = 16; set('left', dx < -t); set('right', dx > t); set('up', dy < -t); set('down', dy > t);
      };
      const end = () => { id = null; knob.style.transform = ''; ['up', 'down', 'left', 'right'].forEach(d => set(d, false)); };
      s.addEventListener('pointerdown', e => { e.preventDefault(); id = e.pointerId; s.setPointerCapture(id); const r = s.getBoundingClientRect(); cx = r.left + r.width / 2; cy = r.top + r.height / 2; move(e.clientX, e.clientY); });
      s.addEventListener('pointermove', e => { if (e.pointerId === id) move(e.clientX, e.clientY); });
      s.addEventListener('pointerup', e => { if (e.pointerId === id) end(); });
      s.addEventListener('pointercancel', end);
      root.stick = s; root.els.push(s); root.releaseStick = end;
    }
    if (opts.buttons) {
      const b = el('nlmt-btns');
      opts.buttons.forEach(o => { const x = document.createElement('button'); x.type = 'button'; x.textContent = o.label; if (o.title) x.setAttribute('aria-label', o.title); holdButton(x, o.code, o.key, o.toggle); b.appendChild(x); root.buttons[o.id || o.code] = x; });
      root.els.push(b);
    }
    if (opts.extra) {
      const b = el('nlmt-extra');
      opts.extra.forEach(o => { const x = document.createElement('button'); x.type = 'button'; x.textContent = o.label; if (o.title) x.setAttribute('aria-label', o.title); x.addEventListener('click', e => { e.preventDefault(); tap(o.code, o.key); }); b.appendChild(x); root.buttons[o.id || o.code] = x; });
      root.els.push(b);
    }
    root.show = v => { root.els.forEach(e => e.hidden = !v); if (!v) { root.releaseStick && root.releaseStick(); Object.values(root.buttons).forEach(x => x.release && x.release()); } };
    return root;
  }

  // Ber om at telefonen snus til liggende i spill som er laget for bred skjerm.
  function rotateHint(text) {
    if (!isTouch()) return;
    const d = document.createElement('div'); d.className = 'nlmt-rot'; d.setAttribute('role', 'dialog');
    d.innerHTML = `<div><b aria-hidden="true">⟳</b>${text || 'Snu telefonen sidelengs for å spille.'}<br><button type="button">Spill likevel</button></div>`;
    style(); document.body.appendChild(d);
    let skip = false; const pq = matchMedia('(orientation:portrait)');
    const upd = () => d.classList.toggle('show', pq.matches && !skip);
    d.querySelector('button').onclick = () => { skip = true; upd(); };
    pq.addEventListener('change', upd); upd();
  }

  window.NLMTouch = { isTouch, send, tap, pad, pauseButton, rotateHint };
})();
