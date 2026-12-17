/* kxisland phone second screen: pairing, connection and the four pages
   (clock, usage, weather, music). All text from the Mac is set with
   textContent, never as HTML. */
(function () {
  'use strict';
  const P = window.KXProto;
  const $ = (id) => document.getElementById(id);
  const STORE_KEY = 'kxphone.v1';
  const FIXED_KEY = 'kxphone.fixed';
  const HINT_KEY = 'kxphone.hintClosed';
  const isZh = /^zh/i.test(navigator.language || '');
  const lang = isZh ? 'zh-CN' : (navigator.language || 'en');
  const reduceMotion = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches;
  const standalone = navigator.standalone === true || (window.matchMedia && matchMedia('(display-mode: standalone)').matches);

  const T = isZh ? {
    pairTitle: '先配对', pairText: '在 Mac 上打开 设置 → 手机副屏 → 添加手机，用相机扫码。没有相机的话，在下面输入 Mac 上显示的配对码。',
    pairSubmit: '配对', badCode: '配对码不对，请检查后再输。',
    addTitle: '添加到主屏幕', addText: '这样它会像 App 一样全屏打开，也会记住配对。',
    addSteps: ['点 Safari 的分享按钮', '选"添加到主屏幕"', '从主屏幕打开 kxisland'], useHere: '直接在 Safari 里用',
    connecting: '正在连接 Mac…', confirmTitle: '在 Mac 上点"允许"', confirmText: 'Mac 上会显示同样的校验码。不一样就点拒绝。',
    deniedTitle: 'Mac 上拒绝了', deniedText: '要再试的话，在 Mac 上重新点"添加手机"。', again: '重新配对',
    expired: '配对码已失效或已用过。请在 Mac 上重新点"添加手机"。', removed: '这台手机已在 Mac 上移除，或超过 30 天没用。请重新配对。',
    locked: '失败次数太多，请 5 分钟后再试。', notMac: '对方没能证明自己是你的 Mac，已断开。', failed: '连不上 Mac。确认在同一个 Wi-Fi 下，并且 Mac 上的"手机副屏"开着。',
    offline: '未连接', ago: (m) => m < 1 ? '刚刚' : m < 60 ? `${m} 分钟前` : `${Math.floor(m / 60)} 小时前`,
    hint: '网页没法让屏幕常亮：设置 → 显示与亮度 → 自动锁定 → 永不，或者用"引导式访问"（它的"显示自动锁定"设为永不）。',
    usage: '额度', refresh: '刷新', refreshWait: (s) => `${s} 秒后可再刷新`, noQuota: '还没有额度数据。在 Mac 上打开额度条或用量页。',
    resetIn: (t) => `${t} 后重置`, runsOut: (t) => `按现在的速度 ${t} 用完`, lasts: '按现在的速度能撑到重置', idle: '最近没在用',
    weather: '天气', noWeather: '还没有天气数据。在 Mac 的设置里选城市或打开定位。', noMusic: '没有在播放',
    used: '已用', left: '剩余', today: '今天', now: '现在', d: '天', h: '小时', m: '分', paired: '已配对', wasReset: '已重置',
  } : {
    pairTitle: 'Pair first', pairText: 'On the Mac open Settings > Phone > Add Phone and scan the code with the camera. No camera? Type the code the Mac shows.',
    pairSubmit: 'Pair', badCode: 'That code is not right. Check it and try again.',
    addTitle: 'Add to Home Screen', addText: 'It then opens full screen like an app and remembers the pairing.',
    addSteps: ['Tap the Share button in Safari', 'Choose Add to Home Screen', 'Open kxisland from the Home Screen'], useHere: 'Use it in Safari instead',
    connecting: 'Connecting to the Mac…', confirmTitle: 'Click Allow on the Mac', confirmText: 'The Mac shows the same check code. If it differs, click Deny.',
    deniedTitle: 'The Mac said no', deniedText: 'To try again, click Add Phone on the Mac again.', again: 'Pair again',
    expired: 'The pairing code expired or was already used. Click Add Phone on the Mac again.', removed: 'This phone was removed on the Mac or not used for 30 days. Pair again.',
    locked: 'Too many failed attempts. Try again in 5 minutes.', notMac: 'The other side could not prove it is your Mac. Disconnected.', failed: 'Cannot reach the Mac. Check that both are on the same Wi-Fi and the phone screen is on in the Mac settings.',
    offline: 'Not connected', ago: (m) => m < 1 ? 'just now' : m < 60 ? `${m} min ago` : `${Math.floor(m / 60)} h ago`,
    hint: 'Web pages cannot keep the screen on: Settings > Display & Brightness > Auto-Lock > Never, or use Guided Access (its Display Auto-Lock set to Never).',
    usage: 'Usage', refresh: 'Refresh', refreshWait: (s) => `Refresh again in ${s} s`, noQuota: 'No usage data yet. Turn on the usage gauges or the Usage tab on the Mac.',
    resetIn: (t) => `resets in ${t}`, runsOut: (t) => `runs out at ${t} at this pace`, lasts: 'lasts until the reset at this pace', idle: 'not used lately',
    weather: 'Weather', noWeather: 'No weather yet. Pick a city or turn on location in the Mac settings.', noMusic: 'Nothing playing',
    used: 'used', left: 'left', today: 'Today', now: 'Now', d: 'd', h: 'h', m: 'm', paired: 'Paired', wasReset: 'reset',
  };

  // ---------- storage ----------
  const store = {
    get() { try { const v = JSON.parse(localStorage.getItem(STORE_KEY)); return v && v.id && v.key ? v : null; } catch (e) { return null; } },
    set(v) { localStorage.setItem(STORE_KEY, JSON.stringify(v)); },
    clear() { localStorage.removeItem(STORE_KEY); },
  };

  function deviceName() {
    const ios = navigator.standalone !== undefined || /iPhone|iPad/.test(navigator.userAgent);
    const small = Math.min(screen.width, screen.height) < 600;
    const kind = ios ? (small ? 'iPhone' : 'iPad') : (small ? 'Phone' : 'Browser');
    return kind + (standalone ? (isZh ? '（主屏幕）' : ' (Home Screen)') : ' (Safari)');
  }

  // ---------- setup screens ----------
  function showSetup(kind, extra) {
    $('app').hidden = true;
    $('setup').hidden = false;
    const steps = $('setup-steps'), code = $('setup-code'), form = $('code-form'), action = $('setup-action');
    steps.hidden = true; code.hidden = true; form.hidden = true; action.hidden = true;
    let title = '', text = '';
    if (kind === 'pair') {
      title = T.pairTitle; text = extra || T.pairText; form.hidden = false;
    } else if (kind === 'add') {
      title = T.addTitle; text = T.addText; steps.hidden = false;
      steps.replaceChildren(...T.addSteps.map((s) => { const li = document.createElement('li'); li.textContent = s; return li; }));
      action.hidden = false; action.textContent = T.useHere; action.onclick = () => pairWithSecret(pendingSecret);
    } else if (kind === 'connecting') {
      title = T.connecting;
    } else if (kind === 'confirm') {
      title = T.confirmTitle; text = T.confirmText; code.hidden = false; code.textContent = extra;
    } else if (kind === 'denied') {
      title = T.deniedTitle; text = T.deniedText; action.hidden = false; action.textContent = T.again; action.onclick = () => showSetup('pair');
    }
    $('setup-title').textContent = title;
    $('setup-text').textContent = text;
    $('code-submit').textContent = T.pairSubmit;
  }

  $('code-form').addEventListener('submit', (e) => {
    e.preventDefault();
    const secret = P.base32Decode($('code-input').value);
    if (!secret || secret.length !== 15) { showSetup('pair', T.badCode); return; }
    pairWithSecret(secret);
  });

  // ---------- connection ----------
  let ws = null, session = null, reconnectTimer = null, backoff = 1000, pendingSecret = null;

  function pairWithSecret(secret) {
    const id = P.b64urlEncode(P.randomBytes(16));
    connect({ mode: 'pair', id, key: secret, deviceKey: P.deviceKey(secret, id) });
    showSetup('connecting');
  }

  function resume() {
    const saved = store.get();
    if (!saved) return false;
    const key = P.b64urlDecode(saved.key);
    if (!key || key.length !== 32) { store.clear(); return false; }
    connect({ mode: 'resume', id: saved.id, key });
    return true;
  }

  function connect(params) {
    clearTimeout(reconnectTimer);
    if (ws) { ws.onclose = null; try { ws.close(); } catch (e) { /* closed */ } }
    const nc = P.randomBytes(32);
    const s = { params, nc, ns: null, rx: null, tx: null, open: false, ended: false };
    session = s;
    let socket;
    try { socket = new WebSocket(`ws://${location.host}/ws`); } catch (e) { scheduleReconnect(); return; }
    ws = socket;
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(JSON.stringify({ t: 'hello', v: 1, mode: params.mode, id: params.id, name: deviceName(), nc: P.b64urlEncode(nc) }));
    socket.onmessage = (ev) => { if (session === s) handleMessage(s, socket, ev.data); };
    socket.onclose = () => {
      if (session !== s) return;
      s.open = false;
      setConnected(false);
      if (s.ended) return;
      if (params.mode === 'resume') scheduleReconnect();
      else if (!s.rx) showSetup('pair', T.failed);
    };
  }

  function scheduleReconnect() {
    clearTimeout(reconnectTimer);
    if (!store.get()) return;
    reconnectTimer = setTimeout(() => { if (document.visibilityState === 'visible') resume(); else scheduleReconnect(); }, backoff);
    backoff = Math.min(backoff * 2, 30000);
  }

  function end(s, socket) { s.ended = true; try { socket.close(); } catch (e) { /* closed */ } }

  function handleMessage(s, socket, data) {
    if (typeof data === 'string') {
      let m; try { m = JSON.parse(data); } catch (e) { return end(s, socket); }
      const key = s.params.key;
      if (m.t === 'challenge' && !s.ns) {
        s.ns = P.b64urlDecode(m.ns || '');
        if (!s.ns || s.ns.length !== 32) return end(s, socket);
        socket.send(JSON.stringify({ t: 'proof', mac: P.b64urlEncode(P.clientProof(key, s.nc, s.ns)) }));
      } else if (m.t === 'welcome' && s.ns && !s.rx) {
        const mac = P.b64urlDecode(m.mac || '');
        if (!mac || !P.equal(mac, P.serverProof(key, s.nc, s.ns))) { end(s, socket); return showSetup('pair', T.notMac); }
        const keys = P.sessionKeys(key, s.nc, s.ns);
        s.rx = new P.Cipher(keys.s2c); s.tx = new P.Cipher(keys.c2s);
        if (s.params.mode === 'pair') {
          showSetup('confirm', P.checkCode(key, s.nc, s.ns));
        } else {
          opened(s);
        }
      } else if (m.t === 'error') {
        end(s, socket);
        if (m.e === 'unknown-device' || (m.e === 'bad-proof' && s.params.mode === 'resume')) { store.clear(); showSetup('pair', T.removed); }
        else if (m.e === 'no-pairing') showSetup('pair', T.expired);
        else if (m.e === 'locked') { if (s.params.mode === 'resume') { s.ended = false; scheduleReconnect(); } else showSetup('pair', T.locked); }
        else if (m.e === 'bad-proof') showSetup('pair', T.badCode);
        else showSetup('pair', T.failed);
      } else {
        end(s, socket);
      }
      return;
    }
    if (!s.rx) return end(s, socket);
    let plain;
    try { plain = s.rx.open(new Uint8Array(data)); } catch (e) { return end(s, socket); }
    if (plain[0] === 1) {
      let m; try { m = JSON.parse(P.dec.decode(plain.subarray(1))); } catch (e) { return; }
      if (m.t === 'paired') {
        store.set({ id: s.params.id, key: P.b64urlEncode(s.params.deviceKey) });
        s.params = { mode: 'resume', id: s.params.id, key: s.params.deviceKey };
        if (location.hash) history.replaceState(null, '', location.pathname);
        opened(s);
      } else if (m.t === 'denied') {
        end(s, socket); showSetup('denied');
      } else if (m.t === 'time') {
        // Mac time = phone time - offset (the phone's clock can be off by many seconds).
        clockOffset = Date.now() - Number(m.now);
      } else if (m.t === 'snap') {
        render(m);
      }
    } else if (plain[0] === 2 && plain.length > 17) {
      const id = P.dec.decode(plain.subarray(1, 17));
      setCover(id, plain.subarray(17));
    }
  }

  function opened(s) {
    s.open = true;
    backoff = 1000;
    setConnected(true);
    showApp();
  }

  function send(command) {
    const s = session;
    if (!s || !s.open || !ws || ws.readyState !== 1) return false;
    const body = P.concat(Uint8Array.of(1), P.enc.encode(JSON.stringify({ t: 'cmd', c: command })));
    ws.send(s.tx.seal(body));
    return true;
  }

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState !== 'visible') return;
    if (store.get() && (!session || !session.open || !ws || ws.readyState > 1)) { backoff = 1000; resume(); }
    tick();
  });

  // ---------- app shell ----------
  let clockOffset = 0;
  const macNow = () => Date.now() - clockOffset;
  let snap = null, snapAt = 0, connected = false, lastTouch = 0, built = '', current = 0, tempTimer = null;
  const pageEls = {};
  const covers = new Map();

  function showApp() {
    $('setup').hidden = true;
    $('app').hidden = false;
    if (!localStorage.getItem(HINT_KEY)) { $('hint').hidden = false; $('hint-text').textContent = T.hint; }
    if (!snap) buildPages(['clock', 'quota', 'weather', 'music']);
  }
  $('hint-close').onclick = () => { localStorage.setItem(HINT_KEY, '1'); $('hint').hidden = true; };

  function setConnected(on) {
    connected = on;
    updateStatus();
  }

  function updateStatus() {
    const el = $('status');
    if (connected) { el.hidden = true; return; }
    el.hidden = false;
    el.textContent = T.offline + (snapAt ? ' · ' + T.ago(Math.floor((Date.now() - snapAt) / 60000)) : '');
  }

  function buildPages(pages) {
    const key = pages.join(',');
    if (key === built) return;
    built = key;
    const container = $('pages'), dots = $('dots');
    container.replaceChildren();
    dots.replaceChildren();
    pages.forEach((name, i) => {
      if (!pageEls[name]) {
        pageEls[name] = $('tpl-' + name).content.firstElementChild.cloneNode(true);
        setupPage(name, pageEls[name]);
      }
      container.appendChild(pageEls[name]);
      const dot = document.createElement('div');
      dot.className = 'dot';
      let press = null;
      dot.addEventListener('touchstart', () => { press = setTimeout(() => { localStorage.setItem(FIXED_KEY, name); updateDots(); }, 600); }, { passive: true });
      dot.addEventListener('touchend', () => clearTimeout(press));
      dot.addEventListener('click', () => goTo(i, false));
      dots.appendChild(dot);
    });
    current = Math.min(current, pages.length - 1);
    requestAnimationFrame(() => goTo(pages.indexOf(fixedPage()) >= 0 ? pages.indexOf(fixedPage()) : 0, false, true));
  }

  function pages() { return built.split(','); }
  function fixedPage() {
    const local = localStorage.getItem(FIXED_KEY);
    if (local && pages().includes(local)) return local;
    return (snap && snap.cfg && snap.cfg.fixed) || 'clock';
  }

  function updateDots() {
    const fixed = fixedPage();
    [...$('dots').children].forEach((d, i) => {
      d.classList.toggle('on', i === current);
      d.classList.toggle('fixed', pages()[i] === fixed);
    });
  }

  function goTo(index, auto, instant) {
    if (auto && Date.now() - lastTouch < 30000) return false;
    const container = $('pages');
    current = Math.max(0, Math.min(index, pages().length - 1));
    container.scrollTo({ left: current * container.clientWidth, behavior: instant || reduceMotion ? 'auto' : 'smooth' });
    updateDots();
    return true;
  }

  /* A short visit: back to the main page afterwards, unless touched meanwhile. */
  function visit(name, seconds) {
    const i = pages().indexOf(name);
    if (i < 0 || !goTo(i, true)) return;
    clearTimeout(tempTimer);
    const at = Date.now();
    tempTimer = setTimeout(() => { if (lastTouch < at) goTo(pages().indexOf(fixedPage()), true); }, seconds * 1000);
  }

  const pagesEl = $('pages');
  ['touchstart', 'pointerdown', 'wheel'].forEach((e) => pagesEl.addEventListener(e, () => { lastTouch = Date.now(); clearTimeout(tempTimer); }, { passive: true }));
  pagesEl.addEventListener('scroll', () => {
    const i = Math.round(pagesEl.scrollLeft / Math.max(1, pagesEl.clientWidth));
    if (i !== current) { current = i; updateDots(); }
  }, { passive: true });
  addEventListener('resize', () => goTo(current, false, true));

  function setupPage(name, el) {
    if (name === 'quota') {
      const button = el.querySelector('.refresh');
      button.textContent = T.refresh;
      button.addEventListener('click', () => {
        if (refreshUntil > Date.now()) return;
        if (send('quota.refresh')) { refreshUntil = Date.now() + 60000; tick(); }
      });
      el.querySelector('.page-title').textContent = T.usage;
    } else if (name === 'music') {
      el.querySelectorAll('.music-btn').forEach((b) => b.addEventListener('click', () => send(b.dataset.cmd)));
    }
  }
  let refreshUntil = 0;

  // ---------- rendering ----------
  function render(m) {
    const prev = snap;
    snap = m;
    snapAt = Date.now();
    updateStatus();
    const shown = (m.cfg && m.cfg.pages && m.cfg.pages.length) ? m.cfg.pages : ['clock', 'quota', 'weather', 'music'];
    buildPages(shown);
    renderQuota(); renderClockQuota(); renderWeather(); renderMusic(); tick();
    updateDots();
    // Events: song change → music 5 s; usage alert → usage 10 s.
    if (prev && prev.music && m.music && (prev.music.title !== m.music.title || prev.music.artist !== m.music.artist)) visit('music', 5);
    if (m.alert && (!prev || !prev.alert || prev.alert.at !== m.alert.at) && macNow() - m.alert.at < 120000) visit('quota', 10);
    setupRotation();
  }

  let rotateTimer = null, rotateEvery = 0;
  function setupRotation() {
    const seconds = (snap && snap.cfg && snap.cfg.rotate) || 0;
    if (seconds === rotateEvery) return;
    rotateEvery = seconds;
    clearInterval(rotateTimer);
    if (seconds > 0) rotateTimer = setInterval(() => goTo((current + 1) % pages().length, true), seconds * 1000);
  }

  const two = (n) => String(n).padStart(2, '0');
  const timeFmt = new Intl.DateTimeFormat(lang, { hour: '2-digit', minute: '2-digit', hourCycle: isZh ? 'h23' : undefined });
  const dateFmt = new Intl.DateTimeFormat(lang, { weekday: 'long', month: 'long', day: 'numeric' });
  /* Weather hours and days in the place's time zone, as the notch shows them. */
  const zoneFormats = new Map();
  function zoneFmt(tz) {
    const key = tz || '';
    if (!zoneFormats.has(key)) {
      const opts = {};
      try { if (tz) { new Intl.DateTimeFormat(lang, { timeZone: tz }); opts.timeZone = tz; } } catch (e) { /* unknown zone: phone's own */ }
      zoneFormats.set(key, {
        hour: new Intl.DateTimeFormat(lang, isZh ? { ...opts, hour: '2-digit', minute: '2-digit', hourCycle: 'h23' } : { ...opts, hour: 'numeric' }),
        day: new Intl.DateTimeFormat(lang, { ...opts, weekday: 'short' }),
      });
    }
    return zoneFormats.get(key);
  }

  function duration(ms) {
    const minutes = Math.max(0, Math.round(ms / 60000));
    const d = Math.floor(minutes / 1440), h = Math.floor((minutes % 1440) / 60), m = minutes % 60;
    if (d > 0) return `${d}${T.d} ${h}${T.h}`;
    if (h > 0) return `${h}${T.h} ${m}${T.m}`;
    return `${m}${T.m}`;
  }
  function mmss(s) { s = Math.max(0, Math.floor(s || 0)); return `${Math.floor(s / 60)}:${two(s % 60)}`; }
  const showsRemaining = () => !!(snap && snap.cfg && snap.cfg.value === 'remaining');
  const shownPct = (used) => Math.round(showsRemaining() ? Math.max(0, 100 - used) : used);
  function level(used) { return used >= 90 ? 'bad' : used >= 70 ? 'warn' : ''; }
  function el(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }

  function weatherIcon(code, isDay) {
    if (code === 0) return isDay ? '☀️' : '🌙';
    if (code === 1) return isDay ? '🌤️' : '🌙';
    if (code === 2) return isDay ? '⛅' : '☁️';
    if (code === 3) return '☁️';
    if (code === 45 || code === 48) return '🌫️';
    if (code >= 51 && code <= 57) return '🌦️';
    if (code >= 61 && code <= 67) return '🌧️';
    if (code >= 71 && code <= 77) return '🌨️';
    if (code >= 80 && code <= 82) return '🌦️';
    if (code === 85 || code === 86) return '🌨️';
    if (code >= 95) return '⛈️';
    return '🌡️';
  }
  const deg = (t) => `${Math.round(t)}°`;

  function renderQuota() {
    const page = pageEls.quota; if (!page) return;
    const body = page.querySelector('.quota-body');
    const q = snap.quota;
    body.replaceChildren();
    if (!q || (!q.claude && !q.codex)) { body.appendChild(el('div', 'empty', T.noQuota)); return; }
    for (const [name, p] of [['Claude', q.claude], ['Codex', q.codex]]) {
      if (!p) continue;
      const box = el('div', 'provider');
      if (p.stale) box.classList.add('stale');
      const title = el('div', 'provider-name', name);
      const age = el('span', 'provider-age');
      age.dataset.at = p.at || '';
      title.appendChild(age);
      box.appendChild(title);
      for (const w of p.windows) {
        const row = el('div', 'window');
        row.appendChild(el('span', 'window-label', `${w.label} ${showsRemaining() ? T.left : T.used}`));
        const pct = el('span', 'window-pct', `${shownPct(w.used)}%`);
        if (level(w.used)) pct.classList.add('lvl-' + level(w.used));
        row.appendChild(pct);
        const reset = el('span', 'window-reset');
        reset.dataset.reset = w.resetsAt || '';
        if (w.resetsAt && w.resetsAt <= macNow()) pct.classList.add('passed');
        row.appendChild(reset);
        box.appendChild(row);
        const bar = el('div', 'window-bar'), fill = el('div', 'window-fill');
        if (level(w.used)) fill.classList.add('fill-' + level(w.used));
        fill.style.width = Math.min(100, Math.max(0, shownPct(w.used))) + '%';
        bar.appendChild(fill); box.appendChild(bar);
      }
      const forecast = el('div', 'forecast');
      if (p.runOutAt) forecast.textContent = T.runsOut(timeFmt.format(new Date(p.runOutAt)));
      else if (p.lastsUntilReset) forecast.textContent = T.lasts;
      box.appendChild(forecast);
      if (p.samples && p.samples.length > 1) box.appendChild(sparkline(p.samples));
      body.appendChild(box);
    }
  }

  function sparkline(samples) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    svg.setAttribute('class', 'spark');
    svg.setAttribute('viewBox', '0 0 100 100');
    svg.setAttribute('preserveAspectRatio', 'none');
    const t0 = samples[0][0], t1 = samples[samples.length - 1][0];
    const span = Math.max(1, t1 - t0);
    const d = samples.map((s, i) => `${i ? 'L' : 'M'}${((s[0] - t0) / span * 100).toFixed(2)},${(100 - Math.min(100, Math.max(0, s[1]))).toFixed(2)}`).join(' ');
    for (const y of [20, 50]) { const l = document.createElementNS(ns, 'line'); l.setAttribute('x1', 0); l.setAttribute('x2', 100); l.setAttribute('y1', y); l.setAttribute('y2', y); svg.appendChild(l); }
    const path = document.createElementNS(ns, 'path');
    path.setAttribute('d', d);
    svg.appendChild(path);
    return svg;
  }

  /* The clock page's right side: a ring per window (Claude, then Codex). */
  function renderClockQuota() {
    const page = pageEls.clock; if (!page) return;
    const box = page.querySelector('.clock-quota');
    const q = snap.quota;
    const providers = q ? [['Claude', q.claude], ['Codex', q.codex]].filter(([, p]) => p && p.windows.length) : [];
    box.hidden = !providers.length;
    page.classList.toggle('with-quota', providers.length > 0);
    box.replaceChildren();
    const rings = providers.reduce((n, [, p]) => n + Math.min(2, p.windows.length), 0);
    const d = rings > 2 ? 'min(25vh, 15vw)' : 'min(40vh, 22vw)';
    for (const [name, p] of providers) {
      const title = el('div', 'qprov', name);
      if (p.stale) title.classList.add('stale');
      box.appendChild(title);
      for (const w of p.windows.slice(0, 2)) {
        const ring = el('div', 'qring');
        ring.style.setProperty('--d', d);
        if (p.stale) ring.classList.add('stale');
        const ns = 'http://www.w3.org/2000/svg';
        const svg = document.createElementNS(ns, 'svg');
        svg.setAttribute('viewBox', '0 0 36 36');
        for (const cls of ['ring-bg', 'ring-fg']) {
          const c = document.createElementNS(ns, 'circle');
          c.setAttribute('class', cls); c.setAttribute('cx', 18); c.setAttribute('cy', 18); c.setAttribute('r', 15);
          svg.appendChild(c);
        }
        const fg = svg.lastChild;
        fg.style.strokeDashoffset = String(94.25 * (1 - Math.min(100, Math.max(0, shownPct(w.used))) / 100));
        fg.style.stroke = w.used >= 90 ? 'var(--bad)' : w.used >= 70 ? 'var(--warn)' : 'var(--ok)';
        const text = el('div', 'qring-text');
        text.append(el('div', 'qring-pct', `${shownPct(w.used)}%`), el('div', 'qring-label', `${w.label} ${showsRemaining() ? T.left : T.used}`));
        ring.append(svg, text);
        const reset = el('div', 'qring-reset window-reset');
        reset.dataset.reset = w.resetsAt || '';
        const cell = el('div', 'qcell');
        cell.append(ring, reset);
        box.appendChild(cell);
      }
    }
  }

  function renderWeather() {
    const page = pageEls.weather; if (!page) return;
    const w = snap.weather;
    page.querySelector('.weather-body').hidden = !w;
    page.querySelector('.empty').hidden = !!w;
    page.querySelector('.empty').textContent = T.noWeather;
    page.querySelector('.weather-place').textContent = (w && w.place) || T.weather;
    if (!w) return;
    page.querySelector('.weather-icon').textContent = weatherIcon(w.now.code, w.now.isDay);
    page.querySelector('.weather-temp').textContent = deg(w.now.temp);
    const hours = page.querySelector('.weather-hours');
    hours.replaceChildren(...w.hours.map((h) => {
      const c = el('div', 'cell');
      const label = h === w.hours[0] ? T.now : zoneFmt(w.tz).hour.format(new Date(h.time));
      c.append(el('span', 't', label), el('span', '', weatherIcon(h.code, h.isDay)), el('span', '', deg(h.temp)), el('span', 'p', h.pop ? `${h.pop}%` : ''));
      return c;
    }));
    const days = page.querySelector('.weather-days');
    days.replaceChildren(...w.days.map((d, i) => {
      const c = el('div', 'cell');
      const hi = el('span', '', deg(d.hi)), lo = el('span', 'lo', ' ' + deg(d.lo));
      const temps = el('span'); temps.append(hi, lo);
      c.append(el('span', 't', i === 0 ? T.today : zoneFmt(w.tz).day.format(new Date(d.date + 12 * 3600000))), el('span', '', weatherIcon(d.code, true)), temps, el('span', 'p', d.pop ? `${d.pop}%` : ''));
      return c;
    }));
  }

  function renderMusic() {
    const page = pageEls.music; if (!page) return;
    const m = snap.music;
    page.querySelector('.music-body').hidden = !m;
    page.querySelector('.music-bg').hidden = !m;
    page.querySelector('.empty').hidden = !!m;
    page.querySelector('.empty').textContent = T.noMusic;
    if (!m) return;
    page.querySelector('.music-title').textContent = m.title;
    page.querySelector('.music-artist').textContent = [m.artist, m.album].filter(Boolean).join(' — ');
    page.querySelector('.music-play').classList.toggle('playing', !!m.playing);
    page.querySelector('.music-duration').textContent = mmss(m.duration);
    page.querySelector('.music-bg').style.backgroundColor = m.tint || '#222';
    showCover();
  }

  function setCover(id, bytes) {
    if (!covers.has(id)) {
      const url = URL.createObjectURL(new Blob([bytes], { type: 'image/jpeg' }));
      covers.set(id, url);
      // Keep the last few.
      while (covers.size > 4) { const [old, oldUrl] = covers.entries().next().value; URL.revokeObjectURL(oldUrl); covers.delete(old); }
    }
    showCover();
  }

  function showCover() {
    const page = pageEls.music; if (!page || !snap || !snap.music) return;
    const url = snap.music.coverID && covers.get(snap.music.coverID);
    const img = page.querySelector('.music-cover');
    if (url && img.src !== url) {
      img.src = url;
      page.querySelector('.music-bg').style.backgroundImage = `url("${url}")`;
    }
  }

  // ---------- once a second ----------
  function tick() {
    const now = new Date();
    const clock = pageEls.clock;
    if (clock) {
      clock.querySelector('.clock-time').textContent = timeFmt.format(now);
      clock.querySelector('.clock-date').textContent = dateFmt.format(now);
      renderCorner(clock);
    }
    if (snap) {
      const mac = macNow();
      document.querySelectorAll('.window-reset').forEach((r) => {
        const at = Number(r.dataset.reset);
        r.textContent = !at ? '' : at <= mac ? T.wasReset : T.resetIn(duration(at - mac));
      });
      const quota = pageEls.quota;
      if (quota) {
        quota.querySelectorAll('.provider-age').forEach((a) => {
          const at = Number(a.dataset.at);
          a.textContent = at ? ' · ' + T.ago(Math.floor((mac - at) / 60000)) : '';
        });
        const wait = Math.ceil((refreshUntil - now.getTime()) / 1000);
        quota.querySelector('.refresh').textContent = wait > 0 ? T.refreshWait(wait) : T.refresh;
      }
      const weather = pageEls.weather;
      if (weather && snap.weather && snap.weather.fetchedAt) weather.querySelector('.weather-age').textContent = T.ago(Math.floor((mac - snap.weather.fetchedAt) / 60000));
      const music = pageEls.music, m = snap.music;
      if (music && m) {
        let elapsed = m.elapsed + (m.playing ? (mac - m.elapsedAt) / 1000 * (m.rate || 1) : 0);
        if (m.duration > 0) elapsed = Math.min(elapsed, m.duration);
        music.querySelector('.music-elapsed').textContent = mmss(elapsed);
        music.querySelector('.music-fill').style.width = m.duration > 0 ? `${(elapsed / m.duration * 100).toFixed(2)}%` : '0';
      }
    }
    const hour = now.getHours();
    document.body.classList.toggle('night', hour >= 22 || hour < 7);
    if (!connected) updateStatus();
  }

  function renderCorner(clock) {
    const w = snap && snap.weather, mw = clock.querySelector('.mini-weather');
    mw.hidden = !w;
    if (w) mw.textContent = `${weatherIcon(w.now.code, w.now.isDay)} ${deg(w.now.temp)}`;
    const m = snap && snap.music, mm = clock.querySelector('.mini-music');
    mm.hidden = !(m && m.playing);
    if (m) mm.textContent = `♪ ${m.title}${m.artist ? ' · ' + m.artist : ''}`;
    const b = snap && snap.battery, mb = clock.querySelector('.mini-battery');
    mb.hidden = !(b && b.length);
    if (b && b.length) mb.textContent = b.slice(0, 3).map((x) => `${x.name} ${x.percent == null ? '–' : x.percent + '%'}${x.charging ? '⚡' : ''}`).join('  ');
  }

  setInterval(tick, 1000);
  // Against OLED burn-in: move everything a few pixels every minute.
  setInterval(() => {
    if (reduceMotion) return;
    const dx = Math.round(Math.random() * 8 - 4), dy = Math.round(Math.random() * 8 - 4);
    $('shift').style.transform = `translate(${dx}px, ${dy}px)`;
  }, 60000);

  // ---------- start ----------
  const hashSecret = (() => {
    const match = /(?:^#|&)p=([A-Za-z0-9_-]+)/.exec(location.hash);
    const bytes = match && P.b64urlDecode(match[1]);
    return bytes && bytes.length === 15 ? bytes : null;
  })();
  pendingSecret = hashSecret;
  if (store.get()) {
    // Already paired: a pairing link left in the Home Screen bookmark is ignored.
    showApp();
    setConnected(false);
    resume();
  } else if (hashSecret && standalone) {
    pairWithSecret(hashSecret);
  } else if (hashSecret) {
    showSetup('add');
  } else {
    showSetup('pair');
  }
  tick();
})();
