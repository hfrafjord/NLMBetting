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
  let apiBytes = 0, noStamp = false, noTop = false;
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
    apiBytes += txt.length + 600; // omtrentlig trafikk fra Supabase (svar + headere), til kapasitetsoversikten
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
    /* Topp N per spill, regnet ut i databasen (supabase/optimalisering.sql). Faller tilbake til
       å hente hele highscores-visningen hvis funksjonen ikke finnes ennå. */
    async topScores(limit) {
      limit = limit || 5;
      if (!noTop) try { return await rpc('nlm_top_scores', { p_limit: limit }); } catch (e) { noTop = true; }
      const rows = await select('highscores', 'select=game,player_id,username,score&order=score.desc'), n = {};
      return rows.filter(r => (n[r.game] = (n[r.game] || 0) + 1) <= limit);
    },
    /* Kaller onChange(endret) når noe i databasen er endret. endret er et Set med deler fra nlm_stamp
       (t handler, m markeder, a tildelinger, c krav, p spillere, j jury, s highscore), eller null når
       vi ikke vet (da må alt hentes på nytt). Spør bare mens siden vises. */
    watch(onChange, opts) {
      opts = opts || {};
      const every = opts.every || 8000, slow = opts.fallback || 30000;
      let last = null, lastFull = Date.now(), running = false;
      async function tick() {
        if (document.hidden || running) return;
        running = true;
        try {
          let s = null;
          if (!noStamp) try { s = await rpc('nlm_stamp'); } catch (e) { noStamp = true; }
          if (!s) { if (Date.now() - lastFull >= slow) { lastFull = Date.now(); await onChange(null); } return; }
          if (last) { const ch = new Set(Object.keys(s).filter(k => s[k] !== last[k])); if (ch.size) await onChange(ch); }
          last = s;
        } catch (e) {} finally { running = false; }
      }
      const id = setInterval(tick, every);
      const vis = () => { if (!document.hidden) tick(); };
      document.addEventListener('visibilitychange', vis);
      tick();
      return { now: tick, stop() { clearInterval(id); document.removeEventListener('visibilitychange', vis); } };
    },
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

  /* Besøksstatistikk: én sidevisning per sidelasting. Ingenting lagres i nettleseren (ingen
     informasjonskapsel), så det trengs ikke samtykke. Serveren teller unike besøkende med en hash
     som byttes hver dag. Sidevisninger kobles aldri til brukere. Juryen ser tallene på admin/.
     Vi måler også hvor mye som lastes fra GitHub Pages og Supabase, så juryen ser om vi nærmer
     oss grensene der. Se personvern/. */
  (function track() {
    try {
      try { localStorage.removeItem('nlm-visitor'); } catch (e) {} // rester fra første versjon
      if (!/^https?:$/.test(location.protocol) || /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(location.hostname)) return;
      const src = (document.currentScript && document.currentScript.src) || '';
      const root = src ? new URL('../', src).pathname : '/';
      let path = location.pathname;
      path = path.startsWith(root) ? path.slice(root.length) : path;
      path = path.replace(/index\.html$/, '') || '/';
      if (path.startsWith('admin/')) return;
      let ref = null;
      try { const r = document.referrer && new URL(document.referrer); if (r && r.host !== location.host) ref = r.hostname; } catch (e) {}
      try { performance.setResourceTimingBufferSize(5000); } catch (e) {}
      // bytes hentet fra denne nettsiden (GitHub Pages). Hurtigbufret innhold teller 0, akkurat som hos GitHub.
      const pageBytes = () => {
        let n = 0;
        try {
          for (const e of performance.getEntriesByType('navigation').concat(performance.getEntriesByType('resource')))
            if (e.name.startsWith(location.origin)) n += e.transferSize || 0;
        } catch (e) {}
        return Math.round(n);
      };
      let id = null, sent = '';
      const start = () => rpc('nlm_track', { p_path: path, p_ref: ref, p_bytes: pageBytes(), p_api_bytes: apiBytes })
        .then(v => { id = v; sent = pageBytes() + '/' + apiBytes; }).catch(() => {});
      const flush = () => {
        if (!id) return;
        const b = pageBytes(), key = b + '/' + apiBytes;
        if (key === sent) return; sent = key;
        try {
          fetch(cfg().url.replace(/\/$/, '') + '/rest/v1/rpc/nlm_visit_bytes', { method: 'POST', keepalive: true, headers: headers(),
            body: JSON.stringify({ p_id: id, p_bytes: b, p_api_bytes: apiBytes }) }).catch(() => {});
        } catch (e) {}
      };
      if (document.readyState === 'complete') setTimeout(start, 0); else addEventListener('load', () => setTimeout(start, 0));
      addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') flush(); });
      addEventListener('pagehide', flush);
    } catch (e) {}
  })();

  /* Lyd skal bare høres mens siden vises. Når fanen skjules eller man går til en annen side, settes all
     Web Audio-lyd på pause; den starter igjen når man kommer tilbake. Gjelder alle spill som laster nlm.js. */
  (function quietWhenHidden() {
    const AC = window.AudioContext || window.webkitAudioContext;
    if (!AC || AC.__nlmQuiet) return;
    const all = new Set(), paused = new Set();
    const Wrapped = function (...a) { const c = new AC(...a); all.add(c); return c; };
    Wrapped.prototype = AC.prototype; Wrapped.__nlmQuiet = true;
    try { Object.setPrototypeOf(Wrapped, AC); } catch (e) {}
    window.AudioContext = Wrapped; if (window.webkitAudioContext) window.webkitAudioContext = Wrapped;
    const hide = () => all.forEach(c => { if (c.state === 'running') { paused.add(c); c.suspend().catch(() => {}); } });
    const show = () => { paused.forEach(c => { if (c.state === 'suspended') c.resume().catch(() => {}); }); paused.clear(); };
    document.addEventListener('visibilitychange', () => document.hidden ? hide() : show());
    addEventListener('pagehide', hide);
    addEventListener('pageshow', e => { if (e.persisted && !document.hidden) show(); });
  })();
})();
