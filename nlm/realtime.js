/* NLM Realtime: liten klient for Supabase Realtime Broadcast, uten supabase-js (ingen CDN).
   Brukes til online-kamper mellom to nettlesere. Meldingene går via Supabase (Irland) og lagres ikke.

     const rom = NLMRealtime.join('nlmsf-ABCD', {
       onMessage(event, payload) { ... },
       onStatus(status, info) { ... }      // 'joined' | 'error' | 'closed'
     });
     rom.send('i', { k: 120 });           // sender til de andre i rommet (ikke til seg selv)
     rom.leave();

   Gratisplanen hos Supabase har 2 millioner Realtime-meldinger i måneden. Hver melding teller én gang
   for avsenderen og én gang for hver mottaker. Vi teller begge deler her og melder inn summen
   (nlm_realtime_usage), så juryen ser forbruket under «Kapasitet» på admin/. Ingenting om hvem som spilte lagres.
*/
(function () {
  const cfg = () => window.NLM_CONFIG || {};
  const base = () => (cfg().url || '').replace(/\/$/, '');
  let usage = { messages: 0, bytes: 0, matches: 0 };

  function headers() {
    const k = cfg().key, h = { apikey: k, 'Content-Type': 'application/json' };
    if (k && k.startsWith('eyJ')) h.Authorization = 'Bearer ' + k;
    return h;
  }
  function report() {
    const u = usage;
    if (!u.messages && !u.matches) return;
    usage = { messages: 0, bytes: 0, matches: 0 };
    if (!/^https?:$/.test(location.protocol) || /^(localhost|127\.|0\.0\.0\.0|\[::1\])/.test(location.hostname)) return;
    try {
      fetch(base() + '/rest/v1/rpc/nlm_realtime_usage', { method: 'POST', keepalive: true, headers: headers(),
        body: JSON.stringify({ p_messages: u.messages, p_bytes: Math.round(u.bytes), p_matches: u.matches }) }).catch(() => {});
    } catch (e) {}
  }
  addEventListener('pagehide', report);
  addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') report(); });

  function join(name, opts) {
    opts = opts || {};
    const topic = 'realtime:' + name;
    let ref = 0, joinRef = null, joined = false, closed = false, hb = null;
    const status = (s, info) => { try { opts.onStatus && opts.onStatus(s, info); } catch (e) { console.error(e); } };
    if (!base() || !cfg().key) { setTimeout(() => status('error', 'Mangler Supabase-oppsett'), 0); return { send: () => false, leave() {}, get joined() { return false; } }; }
    const ws = new WebSocket(base().replace(/^http/, 'ws') + '/realtime/v1/websocket?apikey=' + encodeURIComponent(cfg().key) + '&vsn=1.0.0');
    const raw = m => { try { ws.send(JSON.stringify(m)); return true; } catch (e) { return false; } };
    ws.onopen = () => {
      joinRef = String(++ref);
      const payload = { config: { broadcast: { self: false, ack: false }, presence: { key: '', enabled: false }, private: false } };
      if (cfg().key.startsWith('eyJ')) payload.access_token = cfg().key;
      raw({ topic, event: 'phx_join', payload, ref: joinRef, join_ref: joinRef });
      hb = setInterval(() => raw({ topic: 'phoenix', event: 'heartbeat', payload: {}, ref: String(++ref) }), 25000);
    };
    ws.onmessage = ev => {
      let m; try { m = JSON.parse(ev.data); } catch (e) { return; }
      if (m.topic !== topic) return;
      if (m.event === 'phx_reply' && m.ref === joinRef) {
        if (m.payload && m.payload.status === 'ok') { joined = true; status('joined'); }
        else status('error', (m.payload && m.payload.response && m.payload.response.reason) || 'Kunne ikke koble til rommet');
      } else if (m.event === 'broadcast' && m.payload) {
        usage.messages++; usage.bytes += (ev.data.length || 0) + 8;
        try { opts.onMessage && opts.onMessage(m.payload.event, m.payload.payload || {}); } catch (e) { console.error(e); }
      } else if (m.event === 'phx_error' || m.event === 'phx_close') {
        if (!closed) { joined = false; status('closed'); }
      } else if (m.event === 'system' && m.payload && m.payload.status === 'error') {
        status('error', m.payload.message || 'Feil fra Realtime');
      }
    };
    ws.onerror = () => { if (!joined && !closed) status('error', 'Får ikke kontakt med serveren'); };
    ws.onclose = () => { clearInterval(hb); if (!closed) { closed = true; joined = false; status('closed'); } };
    return {
      get joined() { return joined; },
      send(event, payload) {
        if (!joined || ws.readyState !== 1) return false;
        if (!raw({ topic, event: 'broadcast', payload: { type: 'broadcast', event, payload }, ref: String(++ref), join_ref: joinRef })) return false;
        usage.messages++;
        return true;
      },
      leave() {
        if (closed) return; closed = true; joined = false; clearInterval(hb);
        try { if (ws.readyState === 1) raw({ topic, event: 'phx_leave', payload: {}, ref: String(++ref), join_ref: joinRef }); } catch (e) {}
        try { ws.close(); } catch (e) {}
        report();
      }
    };
  }
  window.NLMRealtime = { join, report, countMatch() { usage.matches++; }, usage: () => ({ ...usage }) };
})();
