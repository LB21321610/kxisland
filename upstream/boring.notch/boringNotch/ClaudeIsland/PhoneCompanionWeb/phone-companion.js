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
    expired: '配对码不对，或者已失效、已用过。请检查，或在 Mac 上重新点"添加手机"。', removed: '这台手机已在 Mac 上移除。请重新配对。',
    unknown: 'Mac 不认识这台手机：可能已移除，或超过 30 天没用。还在继续重试；要重新配对，请在 Mac 上点"添加手机"。',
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
    expired: 'The pairing code is wrong, expired or already used. Check it, or click Add Phone on the Mac again.', removed: 'This phone was removed on the Mac. Pair again.',
    unknown: 'The Mac does not know this phone: it was removed there, or not used for 30 days. Still trying; to pair again, click Add Phone on the Mac.',
    locked: 'Too many failed attempts. Try again in 5 minutes.', notMac: 'The other side could not prove it is your Mac. Disconnected.', failed: 'Cannot reach the Mac. Check that both are on the same Wi-Fi and the phone screen is on in the Mac settings.',
    offline: 'Not connected', ago: (m) => m < 1 ? 'just now' : m < 60 ? `${m} min ago` : `${Math.floor(m / 60)} h ago`,
    hint: 'Web pages cannot keep the screen on: Settings > Display & Brightness > Auto-Lock > Never, or use Guided Access (its Display Auto-Lock set to Never).',
    usage: 'Usage', refresh: 'Refresh', refreshWait: (s) => `Refresh again in ${s} s`, noQuota: 'No usage data yet. Turn on the usage gauges or the Usage tab on the Mac.',
    resetIn: (t) => `resets in ${t}`, runsOut: (t) => `runs out at ${t} at this pace`, lasts: 'lasts until the reset at this pace', idle: 'not used lately',
    weather: 'Weather', noWeather: 'No weather yet. Pick a city or turn on location in the Mac settings.', noMusic: 'Nothing playing',
    used: 'used', left: 'left', today: 'Today', now: 'Now', d: 'd', h: 'h', m: 'm', paired: 'Paired', wasReset: 'reset',
  };

  Object.assign(T, isZh ? {
    win: { 300: '5 小时', 10080: '7 天' }, winUsed: (w) => `${w} 已用`, winLeft: (w) => `${w} 剩余`,
    hilo: (h, l) => `最高 ${h}  最低 ${l}`,
    cond: ['晴', '大致晴朗', '局部多云', '阴', '雾', '毛毛雨', '雨', '雪', '阵雨', '阵雪', '雷暴'],
  } : {
    win: { 300: '5-hour', 10080: 'Weekly' }, winUsed: (w) => `${w} used`, winLeft: (w) => `${w} left`,
    hilo: (h, l) => `H ${h}  L ${l}`,
    cond: ['Clear', 'Mostly clear', 'Partly cloudy', 'Cloudy', 'Fog', 'Drizzle', 'Rain', 'Snow', 'Showers', 'Snow showers', 'Thunderstorms'],
  });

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

  /* The Mac sends its time every 30 s. Silent for longer than this, it is gone (asleep,
     another network): the browser itself may not notice for hours. */
  const SILENCE_LIMIT = 90000;
  function isSilent() {
    return !!session && session.params.mode === 'resume' && !!ws && ws.readyState <= 1
      && Date.now() - session.heardAt > SILENCE_LIMIT;
  }
  setInterval(() => {
    if (document.visibilityState !== 'visible' || !isSilent()) return;
    setConnected(false);
    resume();
  }, 10000);

  function pairWithSecret(secret) {
    const id = P.b64urlEncode(P.randomBytes(16));
    connect({ mode: 'pair', id, key: secret });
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
    const s = { params, nc, ns: null, rx: null, tx: null, open: false, ended: false, heardAt: Date.now() };
    session = s;
    let socket;
    try { socket = new WebSocket(`ws://${location.host}/ws`); } catch (e) { scheduleReconnect(); return; }
    ws = socket;
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => socket.send(JSON.stringify({ t: 'hello', v: 1, mode: params.mode, id: params.id, name: deviceName(), nc: P.b64urlEncode(nc) }));
    socket.onmessage = (ev) => { if (session === s) { s.heardAt = Date.now(); handleMessage(s, socket, ev.data); } };
    socket.onclose = () => {
      if (session !== s) return;
      s.open = false;
      setConnected(false);
      if (s.ended) return;
      // s.params, not params: a phone paired on this connection is in resume mode now.
      if (s.params.mode === 'resume') scheduleReconnect();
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
        if (s.params.mode === 'resume') {
          // Not encrypted, so anything on the Wi-Fi posing as the Mac can send it: never
          // forget the key for it (only 'removed' below does). Offer to pair again, keep trying.
          // 'locked' and 'unavailable' (Keychain locked) pass by themselves.
          if (m.e !== 'locked' && m.e !== 'unavailable') offerPairing();
          s.ended = false;
          scheduleReconnect();
        } else showSetup('pair', m.e === 'bad-proof' ? T.expired : m.e === 'locked' ? T.locked : T.failed);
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
        // The Mac's new random key for this phone (not derived from the pairing code).
        const deviceKey = P.b64urlDecode(m.k || '');
        if (!deviceKey || deviceKey.length !== 32) { end(s, socket); return showSetup('pair', T.failed); }
        store.set({ id: s.params.id, key: P.b64urlEncode(deviceKey) });
        s.params = { mode: 'resume', id: s.params.id, key: deviceKey };
        if (location.hash) history.replaceState(null, '', location.pathname);
        opened(s);
      } else if (m.t === 'denied') {
        end(s, socket); showSetup('denied');
      } else if (m.t === 'removed') {
        end(s, socket); store.clear(); setConnected(false); showSetup('pair', T.removed);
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

  /* The Mac says it does not know us. Leaves a pairing screen already shown alone
     (a code may be half typed). A page opened from a new QR code offers that code. */
  function offerPairing() {
    if (!$('setup').hidden) return;
    if (pendingSecret && !standalone) showSetup('add'); else showSetup('pair', T.unknown);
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
    const live = ws && ws.readyState <= 1;
    // An old key is kept while pairing again: do not cut that pairing off.
    const busy = live && !isSilent() && session && (session.open || session.params.mode === 'pair');
    if (store.get() && !busy) { backoff = 1000; resume(); }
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
  /* Home Screen app: always full screen, so size the root from the screen itself rather than
     the viewport, which iOS 26 can report too short (see the CSS). screen.width/height do not
     swap on rotation, so take the shorter side in landscape. */
  function fitScreen() {
    if (!standalone || !screen.width || !screen.height) return;
    const landscape = window.matchMedia && matchMedia('(orientation: landscape)').matches;
    const h = landscape ? Math.min(screen.width, screen.height) : Math.max(screen.width, screen.height);
    document.documentElement.style.setProperty('--app-h', h + 'px');
  }
  fitScreen();
  addEventListener('resize', () => { fitScreen(); goTo(current, false, true); });
  addEventListener('orientationchange', () => setTimeout(() => { fitScreen(); goTo(current, false, true); }, 300));

  function setupPage(name, el) {
    if (name === 'quota') {
      const button = el.querySelector('.refresh');
      button.querySelector('.refresh-label').textContent = T.refresh;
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
    renderQuota(); renderSide(); renderWeather(); renderMusic(); tick();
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
  const timeFmt = new Intl.DateTimeFormat(lang, isZh ? { hour: 'numeric', minute: '2-digit', hourCycle: 'h23' } : { hour: 'numeric', minute: '2-digit' });
  const mdFmt = new Intl.DateTimeFormat(lang, { month: 'long', day: 'numeric' });
  const wdFmt = new Intl.DateTimeFormat(lang, { weekday: 'long' });
  const dateText = (d) => isZh ? `${mdFmt.format(d)} ${wdFmt.format(d)}` : `${wdFmt.format(d)}, ${mdFmt.format(d)}`;
  /* "19:13", or "7:13" and "PM" set smaller beside it. */
  function timeParts(d) {
    let main = '', period = '';
    for (const p of timeFmt.formatToParts(d)) { if (p.type === 'dayPeriod') period = p.value; else main += p.value; }
    return [main.trim(), period];
  }
  /* Weather hours and days in the place's time zone, as the notch shows them. */
  const zoneFormats = new Map();
  function zoneFmt(tz) {
    const key = tz || '';
    if (!zoneFormats.has(key)) {
      const opts = {};
      try { if (tz) { new Intl.DateTimeFormat(lang, { timeZone: tz }); opts.timeZone = tz; } } catch (e) { /* unknown zone: phone's own */ }
      zoneFormats.set(key, {
        hour: new Intl.DateTimeFormat(lang, isZh ? { ...opts, hour: 'numeric', hourCycle: 'h23' } : { ...opts, hour: 'numeric' }),
        day: new Intl.DateTimeFormat(lang, { ...opts, weekday: 'short' }),
      });
    }
    return zoneFormats.get(key);
  }

  function duration(ms) {
    const minutes = Math.max(0, Math.round(ms / 60000));
    const d = Math.floor(minutes / 1440), h = Math.floor((minutes % 1440) / 60), m = minutes % 60;
    const sp = isZh ? '' : ' ';
    if (d > 0) return `${d}${T.d}${sp}${h}${T.h}`;
    if (h > 0) return `${h}${T.h}${sp}${m}${T.m}`;
    return `${m}${T.m}`;
  }
  function mmss(s) { s = Math.max(0, Math.floor(s || 0)); return `${Math.floor(s / 60)}:${two(s % 60)}`; }
  const showsRemaining = () => !!(snap && snap.cfg && snap.cfg.value === 'remaining');
  const shownPct = (used) => Math.round(showsRemaining() ? Math.max(0, 100 - used) : used);
  function level(used) { return used >= 90 ? 'bad' : used >= 70 ? 'warn' : ''; }
  function el(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
  const winName = (w) => T.win[w.minutes] || w.label;
  const winCaption = (w) => (showsRemaining() ? T.winLeft : T.winUsed)(winName(w));
  const deg = (t) => `${Math.round(t)}°`;

  // ---------- drawn icons (fixed strings, no data from the Mac) ----------
  const SVGNS = 'http://www.w3.org/2000/svg';
  function svgIcon(cls, viewBox, inner) {
    const svg = document.createElementNS(SVGNS, 'svg');
    svg.setAttribute('class', cls); svg.setAttribute('viewBox', viewBox); svg.setAttribute('aria-hidden', 'true');
    svg.innerHTML = inner;
    return svg;
  }
  const cloudShapes = (fill, stroke) => `<g fill="${fill}"${stroke ? ` stroke="${stroke}" stroke-width="2.6"` : ''}><circle cx="12" cy="11.5" r="5.5"/><circle cx="17" cy="14.8" r="4.2"/><circle cx="7" cy="15" r="4"/><rect x="7" y="14" width="10" height="5"/></g>`;
  const cloud = (t) => `<g transform="${t || ''}">${cloudShapes('#000', '#000')}${cloudShapes('#ebebf0')}</g>`;
  const rays = [0, 45, 90, 135, 180, 225, 270, 315].map((a) => {
    const r = a * Math.PI / 180, c = Math.cos(r), s = Math.sin(r);
    return `<line x1="${(12 + c * 6.9).toFixed(2)}" y1="${(12 + s * 6.9).toFixed(2)}" x2="${(12 + c * 9.1).toFixed(2)}" y2="${(12 + s * 9.1).toFixed(2)}"/>`;
  }).join('');
  const sun = (t) => `<g transform="${t || ''}"><circle cx="12" cy="12" r="4.5" fill="#ffd60a"/><g stroke="#ffd60a" stroke-width="1.9" stroke-linecap="round">${rays}</g></g>`;
  const moon = (t) => `<g transform="${t || ''}"><path d="M20.6 14.3A8.7 8.7 0 1 1 9.7 3.4a7 7 0 0 0 10.9 10.9z" fill="#ebebf0"/></g>`;
  const up = 'translate(0 -3.5)';
  const drops = (len) => `<g stroke="#64d2ff" stroke-width="1.9" stroke-linecap="round">${[8.5, 12.5, 16.5].map((x) => `<line x1="${x}" y1="18" x2="${x - len * .35}" y2="${18 + len}"/>`).join('')}</g>`;
  const WX = {
    clearDay: sun(), clearNight: moon(),
    partDay: sun('translate(-1.6 -1.6) scale(.72)') + cloud('translate(3.2 3.4) scale(.82)'),
    partNight: moon('translate(-.5 -1) scale(.66)') + cloud('translate(3.2 3.4) scale(.82)'),
    cloud: cloud('translate(0 -.5)'),
    fog: cloud(up) + '<g stroke="#8e8e93" stroke-width="1.9" stroke-linecap="round"><line x1="5" y1="18.6" x2="19" y2="18.6"/><line x1="7.5" y1="21.8" x2="16.5" y2="21.8"/></g>',
    drizzle: cloud(up) + drops(1.6), rain: cloud(up) + drops(3.6),
    snow: cloud(up) + '<g fill="#f2f2f7">' + [[8, 18.6], [12, 18.6], [16, 18.6], [10, 22], [14, 22]].map(([x, y]) => `<circle cx="${x}" cy="${y}" r="1.2"/>`).join('') + '</g>',
    storm: cloud(up) + '<path d="M13.2 15.4l-3.7 5h2.8l-1.2 3.6 4.4-5.5h-2.9l1.7-3.1z" fill="#ffd60a"/>',
  };
  function condIndex(code) {
    if (code === 0 || code === 1 || code === 2 || code === 3) return code;
    if (code === 45 || code === 48) return 4;
    if (code >= 51 && code <= 57) return 5;
    if (code >= 61 && code <= 67) return 6;
    if (code >= 71 && code <= 77) return 7;
    if (code >= 80 && code <= 82) return 8;
    if (code === 85 || code === 86) return 9;
    if (code >= 95) return 10;
    return 3;
  }
  function wxIcon(code, isDay) {
    const kind = ['', '', 'part', 'cloud', 'fog', 'drizzle', 'rain', 'snow', 'rain', 'snow', 'storm'][condIndex(code)];
    const key = kind === '' ? (isDay ? 'clearDay' : 'clearNight') : kind === 'part' ? (isDay ? 'partDay' : 'partNight') : kind;
    return svgIcon('wx', '0 0 24 24', WX[key]);
  }
  function batteryIcon(b) {
    const pct = Math.max(0, Math.min(100, Number(b.percent) || 0));
    const color = b.charging ? '#30d158' : pct <= 20 ? '#ff453a' : 'rgba(235,235,245,.62)';
    return svgIcon('batt', '0 0 27 13', `<rect x=".75" y=".75" width="22.5" height="11.5" rx="3.4" fill="none" stroke="rgba(235,235,245,.32)" stroke-width="1"/><rect x="2.5" y="2.5" width="${(19 * pct / 100).toFixed(1)}" height="8" rx="1.8" fill="${color}"/><path d="M24.6 4.6v3.8a2 2 0 0 0 0-3.8z" fill="rgba(235,235,245,.32)"/>`);
  }
  function gauge(w) {
    const g = el('div', 'gauge'), f = el('div', 'gauge-fill');
    if (level(w.used)) f.classList.add('lvl-' + level(w.used));
    f.style.width = Math.min(100, Math.max(0, shownPct(w.used))) + '%';
    g.appendChild(f);
    return g;
  }
  function resetEl(cls, w) { const r = el('span', cls + ' window-reset'); r.dataset.reset = w.resetsAt || ''; return r; }

  // ---------- usage ----------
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
      const head = el('div', 'prov-head');
      const age = el('span', 'sub provider-age');
      age.dataset.at = p.at || '';
      head.append(el('span', 'prov-name', name), age);
      box.appendChild(head);
      p.windows.forEach((w, i) => {
        const lvl = level(w.used), passed = w.resetsAt && w.resetsAt <= macNow();
        if (i === 0) {
          const hero = el('div', 'prov-hero');
          const pct = el('span', 'prov-pct', String(shownPct(w.used)));
          pct.appendChild(el('small', '', '%'));
          if (lvl) pct.classList.add('lvl-' + lvl);
          if (passed) pct.classList.add('passed');
          const cap = el('div', 'prov-cap');
          cap.append(el('div', 'label', winCaption(w)), resetEl('sub', w));
          hero.append(pct, cap);
          box.append(hero, gauge(w));
        } else {
          const row = el('div', 'prov-row');
          const right = el('span', 'prov-row-pct', `${shownPct(w.used)}%`);
          if (lvl) right.classList.add('lvl-' + lvl);
          if (passed) right.classList.add('passed');
          row.append(el('span', 'label', winCaption(w)), right);
          box.append(row, gauge(w), resetEl('sub', w));
        }
      });
      const forecast = el('div', 'forecast');
      if (p.runOutAt) forecast.textContent = T.runsOut(timeFmt.format(new Date(p.runOutAt)));
      else if (p.lastsUntilReset) forecast.textContent = T.lasts;
      if (forecast.textContent) box.appendChild(forecast);
      if (p.samples && p.samples.length > 1) box.appendChild(sparkline(p.samples));
      body.appendChild(box);
    }
  }

  let sparkId = 0;
  function sparkline(samples) {
    const t0 = Number(samples[0][0]), t1 = Number(samples[samples.length - 1][0]);
    const span = Math.max(1, t1 - t0);
    const pts = samples.map((s) => [((Number(s[0]) - t0) / span * 100).toFixed(2), (100 - Math.min(100, Math.max(0, Number(s[1]) || 0))).toFixed(2)]);
    const line = pts.map((p, i) => `${i ? 'L' : 'M'}${p[0]},${p[1]}`).join(' ');
    const id = 'spark' + (++sparkId);
    const svg = svgIcon('spark', '0 0 100 100',
      `<defs><linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".18"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient></defs>` +
      `<line class="mark" x1="0" x2="100" y1="20" y2="20"/><path d="${line} L${pts[pts.length - 1][0]},100 L${pts[0][0]},100 Z" fill="url(#${id})"/><path class="line" d="${line}"/>`);
    svg.setAttribute('preserveAspectRatio', 'none');
    return svg;
  }

  // ---------- clock page: the side column ----------
  function renderSide() {
    const page = pageEls.clock; if (!page) return;
    const side = page.querySelector('.clock-side'), rows = side.querySelector('.side-rows');
    rows.replaceChildren();
    const w = snap.weather;
    if (w) {
      const row = el('div', 'side-row'), top = el('div', 'side-top');
      const label = el('span', 'label');
      label.append(wxIcon(w.now.code, w.now.isDay), el('span', '', w.place || T.weather));
      top.append(label, el('span', 'side-value', deg(w.now.temp)));
      const d0 = w.days && w.days[0];
      row.append(top, el('div', 'sub', T.cond[condIndex(w.now.code)] + (d0 ? '  ' + T.hilo(deg(d0.hi), deg(d0.lo)) : '')));
      rows.appendChild(row);
    }
    const q = snap.quota;
    for (const [name, p] of q ? [['Claude', q.claude], ['Codex', q.codex]] : []) {
      if (!p || !p.windows.length) continue;
      const win = p.windows[0];
      const row = el('div', 'side-row'), top = el('div', 'side-top');
      if (p.stale) row.classList.add('stale');
      const value = el('span', 'side-value', `${shownPct(win.used)}%`);
      if (level(win.used)) value.classList.add('lvl-' + level(win.used));
      top.append(el('span', 'label', name), value);
      const sub = el('div', 'sub', winCaption(win));
      if (win.resetsAt) { sub.append(' · '); sub.appendChild(resetEl('', win)); }
      row.append(top, gauge(win), sub);
      rows.appendChild(row);
    }
    const foot = side.querySelector('.side-foot'), b = snap.battery || [];
    foot.hidden = !b.length;
    foot.replaceChildren(...b.slice(0, 3).map((x) => {
      const s = el('span');
      s.append(batteryIcon(x), el('span', '', `${x.name} ${x.percent == null ? '–' : x.percent + '%'}`));
      return s;
    }));
    const any = rows.children.length > 0 || b.length > 0;
    side.hidden = !any;
    page.classList.toggle('solo', !any);
  }

  // ---------- weather ----------
  function renderWeather() {
    const page = pageEls.weather; if (!page) return;
    const w = snap.weather;
    page.querySelector('.weather-body').hidden = !w;
    const empty = page.querySelector('.empty');
    empty.hidden = !!w;
    empty.textContent = T.noWeather;
    if (!w) return;
    page.querySelector('.weather-place').textContent = w.place || T.weather;
    page.querySelector('.weather-temp').textContent = deg(w.now.temp);
    page.querySelector('.weather-icon').replaceChildren(wxIcon(w.now.code, w.now.isDay));
    page.querySelector('.weather-cond-text').textContent = T.cond[condIndex(w.now.code)];
    const d0 = w.days[0];
    page.querySelector('.weather-hilo').textContent = d0 ? T.hilo(deg(d0.hi), deg(d0.lo)) : '';
    const fmt = zoneFmt(w.tz);
    page.querySelector('.weather-hours').replaceChildren(...w.hours.slice(0, 6).map((h, i) => {
      const c = el('div', 'hour');
      c.append(el('span', 't', i === 0 ? T.now : fmt.hour.format(new Date(h.time))), wxIcon(h.code, h.isDay), el('span', '', deg(h.temp)), el('span', 'p', h.pop ? `${h.pop}%` : ''));
      return c;
    }));
    const days = w.days.slice(0, 5);
    const lo = Math.min(...days.map((d) => d.lo)), hi = Math.max(...days.map((d) => d.hi));
    const span = Math.max(1, hi - lo);
    page.querySelector('.weather-days').replaceChildren(...days.map((d, i) => {
      const c = el('div', 'day');
      const range = el('div', 'range'), fill = el('i');
      const a = (d.lo - lo) / span * 100, width = Math.max(4, (d.hi - d.lo) / span * 100);
      fill.style.left = a + '%';
      fill.style.width = width + '%';
      fill.style.backgroundSize = `${(100 / width * 100).toFixed(1)}% 100%`;
      fill.style.backgroundPosition = `${width >= 100 ? 0 : (a / (100 - width) * 100).toFixed(1)}% 0`;
      range.appendChild(fill);
      if (i === 0) { const dot = el('b'); dot.style.left = Math.min(100, Math.max(0, (w.now.temp - lo) / span * 100)) + '%'; range.appendChild(dot); }
      c.append(el('span', 't', i === 0 ? T.today : fmt.day.format(new Date(d.date + 12 * 3600000))), wxIcon(d.code, true),
        el('span', 'p', d.pop ? `${d.pop}%` : ''), el('span', 'lo', deg(d.lo)), range, el('span', 'hi', deg(d.hi)));
      return c;
    }));
  }

  // ---------- music ----------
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
    page.classList.toggle('paused', !m.playing);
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
      const [hm, period] = timeParts(now);
      clock.querySelector('.clock-hm').textContent = hm;
      clock.querySelector('.clock-ampm').textContent = period;
      clock.querySelector('.clock-date').textContent = dateText(now);
      const m = snap && snap.music, line = clock.querySelector('.clock-now');
      line.hidden = !(m && m.playing);
      if (m) line.querySelector('.now-text').textContent = m.title + (m.artist ? ' — ' + m.artist : '');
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
          a.textContent = at ? T.ago(Math.floor((mac - at) / 60000)) : '';
        });
        const wait = Math.ceil((refreshUntil - now.getTime()) / 1000);
        quota.querySelector('.refresh-label').textContent = wait > 0 ? T.refreshWait(wait) : T.refresh;
        quota.querySelector('.refresh').classList.toggle('waiting', wait > 0);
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
