/* NLM: felles innlogging og highscore for alle spillene.
   Bruk i et spill:
     <script src="/nlm/config.js"></script>   (juster stien)
     <script src="/nlm/nlm.js"></script>
     NLM.loginBox(document.getElementById('konto'));      // viser logg inn / registrer
     await NLM.submitScore('snake', 120);                  // lagrer resultat for innlogget bruker
     const top = await NLM.highscores('snake', 10);        // [{username, score, created_at}, ...]
*/
(function () {
  const KEY = 'nlm-session';
  const cfg = () => window.NLM_CONFIG || {};
  let session = null;
  try { session = JSON.parse(localStorage.getItem(KEY) || 'null'); } catch (e) {}
  const subs = new Set();
  const emit = () => subs.forEach(f => { try { f(session); } catch (e) {} });
  const save = s => { session = s; try { s ? localStorage.setItem(KEY, JSON.stringify(s)) : localStorage.removeItem(KEY); } catch (e) {} emit(); };

  function headers() {
    const k = cfg().key, h = { apikey: k, 'Content-Type': 'application/json' };
    if (k && k.startsWith('eyJ')) h.Authorization = 'Bearer ' + k;
    return h;
  }
  async function call(path, opts) {
    if (!cfg().url || cfg().url.includes('DITT-PROSJEKT')) throw new Error('NLM er ikke satt opp ennå (config.js mangler Supabase-adresse).');
    let r;
    try { r = await fetch(cfg().url.replace(/\/$/, '') + '/rest/v1/' + path, { ...opts, headers: { ...headers(), ...(opts && opts.headers) } }); }
    catch (e) { throw new Error('Får ikke kontakt med serveren. Sjekk nettet.'); }
    const txt = await r.text(); let body = null;
    try { body = txt ? JSON.parse(txt) : null; } catch (e) { body = txt; }
    if (!r.ok) {
      const msg = (body && body.message) || 'Noe gikk galt (' + r.status + ')';
      if (body && body.code === '28000') save(null);
      throw new Error(msg);
    }
    return body;
  }
  const rpc = (name, args) => call('rpc/' + name, { method: 'POST', body: JSON.stringify(args || {}) });
  const authed = (name, args) => { if (!session) return Promise.reject(new Error('Du må logge inn først.')); return rpc(name, { p_token: session.token, ...args }); };
  const select = (table, query) => call(table + '?' + (query || 'select=*'), { method: 'GET' });

  const NLM = {
    user: () => session && { id: session.id, username: session.username, jury: !!session.jury },
    onChange(cb) { subs.add(cb); return () => subs.delete(cb); },
    async register(username, password) { save(await rpc('nlm_register', { p_username: username, p_password: password })); return NLM.user(); },
    async login(username, password) { save(await rpc('nlm_login', { p_username: username, p_password: password })); return NLM.user(); },
    async logout() { const t = session && session.token; save(null); if (t) try { await rpc('nlm_logout', { p_token: t }); } catch (e) {} },
    async refresh() {
      if (!session) return null;
      try { const me = await authed('nlm_me'); save({ ...session, ...me }); } catch (e) { if (!session) return null; }
      return NLM.user();
    },
    changePassword: (oldPw, newPw) => authed('nlm_change_password', { p_old: oldPw, p_new: newPw }),
    rpc: authed,
    select,
    submitScore: (game, score) => authed('nlm_submit_score', { p_game: game, p_score: score }),
    highscores: (game, limit) => select('highscores', 'select=username,score,created_at&game=eq.' + encodeURIComponent(game) + '&order=score.desc&limit=' + (limit || 10)),

    /* Liten innloggingsboks. el = et tomt element. */
    loginBox(el, opts) {
      opts = opts || {};
      const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
      let mode = 'login', err = '';
      function draw() {
        const u = NLM.user();
        if (u) {
          el.innerHTML = `<div class="nlm-box nlm-in"><span>Logget inn som <b>${esc(u.username)}</b>${u.jury ? ' · jury' : ''}</span><button type="button" class="nlm-out">Logg ut</button></div>`;
          el.querySelector('.nlm-out').onclick = () => NLM.logout();
          return;
        }
        el.innerHTML = `<form class="nlm-box nlm-form"><b>${mode === 'login' ? 'Logg inn' : 'Ny bruker'}</b>
          <input name="u" autocomplete="username" required maxlength="24" placeholder="Brukernavn" aria-label="Brukernavn">
          <input name="p" type="password" autocomplete="${mode === 'login' ? 'current-password' : 'new-password'}" required minlength="4" placeholder="Passord" aria-label="Passord">
          <button>${mode === 'login' ? 'Logg inn' : 'Lag bruker'}</button>
          <button type="button" class="nlm-sw">${mode === 'login' ? 'Ny bruker?' : 'Har bruker?'}</button>
          ${err ? `<span class="nlm-err" role="alert">${esc(err)}</span>` : ''}</form>`;
        const f = el.querySelector('form');
        f.querySelector('.nlm-sw').onclick = () => { mode = mode === 'login' ? 'reg' : 'login'; err = ''; draw(); };
        f.onsubmit = async e => {
          e.preventDefault(); const b = f.querySelector('button'); b.disabled = true;
          try { mode === 'login' ? await NLM.login(f.u.value, f.p.value) : await NLM.register(f.u.value, f.p.value); err = ''; }
          catch (x) { err = x.message; draw(); }
        };
      }
      draw(); NLM.onChange(() => { draw(); opts.onChange && opts.onChange(NLM.user()); });
    }
  };
  window.NLM = NLM;
  if (session) NLM.refresh();

  /* Besøksstatistikk: én sidevisning per sidelasting. Bare en tilfeldig id per nettleser, ingen IP.
     Juryen ser tallene på admin/. */
  (function track() {
    try {
      if (!/^https?:$/.test(location.protocol) || /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(location.hostname)) return;
      const src = (document.currentScript && document.currentScript.src) || '';
      const root = src ? new URL('../', src).pathname : '/';
      let path = location.pathname;
      path = path.startsWith(root) ? path.slice(root.length) : path;
      path = path.replace(/index\.html$/, '') || '/';
      if (path.startsWith('admin/')) return;
      let v = localStorage.getItem('nlm-visitor');
      if (!v || !/^[a-z0-9]{8,40}$/.test(v)) { v = Array.from(crypto.getRandomValues(new Uint8Array(12)), b => b.toString(36).padStart(2, '0')).join('').slice(0, 20); localStorage.setItem('nlm-visitor', v); }
      let ref = null;
      try { const r = document.referrer && new URL(document.referrer); if (r && r.host !== location.host) ref = r.hostname; } catch (e) {}
      rpc('nlm_track', { p_path: path, p_visitor: v, p_token: session ? session.token : null, p_ref: ref }).catch(() => {});
    } catch (e) {}
  })();
})();
