// What the notch shows, as HTML. Sizes are the app's own, in points.
import { t, date, clock } from './i18n.js';
import { icon } from './icons.js';
import { get, palettes, heat, tabsShown, closedHeight } from './store.js';
import { S, song, time, forecast } from './state.js';
import { face, fileName } from './files.js';

const escape = text => String(text).replace(/[&<>"]/g, sign => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[sign]);
const button = (act, label, inner, more = '') => `<button type="button" data-act="${act}" aria-label="${escape(label)}" ${more}>${inner}</button>`;
export const tabs = {
  home: ['house', 'Home'], shelf: ['trayf', 'Shelf'], claude: ['claude', 'Claude'], usage: ['gauge', 'Usage'], weather: ['cloudsunf', 'Weather'], sports: ['courtf', 'Scores'],
};
const tint = { Claude: '#d97857', Codex: '#8cc7ff', WorkBuddy: '#33d499' };
const tag = tool => `<span class="tag" style="--tint:${tint[tool]}">${tool}</span>`;

// The closed notch

const ruler = document.createElement('canvas').getContext('2d');
function measure(text, size, weight) {
  ruler.font = `${weight} ${size}px -apple-system, "SF Pro Text", system-ui, sans-serif`;
  return ruler.measureText(text).width;
}

const spark = isAttention => `<span class="pulse" style="color:${isAttention ? '#ffc747' : '#d97857'}">${icon(isAttention ? 'hand' : 'claude', '100%')}</span>`;
const dots = '<span class="dots"><i></i><i></i><i></i></span>';
export const bars = colour => `<span class="bars ${S.music.isPlaying ? '' : 'is-still'}" style="color:${get('colouredBars') ? colour : '#8e8e93'}"><i></i><i></i><i></i><i></i></span>`;

export function gauge(kind, side) {
  const used = S.quota[kind], value = get('usageValue') === 'left' ? 100 - used : used, level = heat(used), { dark, bright } = palettes[get('palette')];
  const style = `--dark:${dark[level]};--bright:${bright[level]};--part:${value}%`;
  const label = escape(`${kind === 'five' ? '5H' : '7D'} ${value}%`);
  if (get('usageStyle') === 'number') {
    return `<span class="gauge" role="img" aria-label="${label}" style="${style};width:${Math.round(side * 1.3)}px;height:${side}px;font-size:${side * 0.62}px"><b class="${used >= 75 ? 'is-hot' : ''}">${value}<small>%</small></b><i style="height:${Math.max(2, side * 0.125)}px"></i></span>`;
  }
  return `<span class="gauge-bar" role="img" aria-label="${label}" style="${style}"><small>${kind === 'five' ? '5H' : '7D'}</small><i></i></span>`;
}

const isInline = () => S.line?.kind === 'song' && get('sneakStyle') === 'inline';

/** The gauges beside the camera: { left, right, width of one side with its gap }. */
function gauges(side) {
  if (!get('usage')) return { left: '', right: '', room: 0 };
  const width = get('usageStyle') === 'number' ? Math.round(side * 1.3) : 46, choice = get('usageWindow');
  const space = `<span style="width:${width}px"></span>`;
  return choice === 'both' ? { left: gauge('five', side), right: gauge('seven', side), room: width + 8 }
    : { left: space, right: gauge(choice, side), room: width + 8 };
}

/**
 * The first row of the closed notch, in the app's order of importance.
 * { key, width, html, buddy }: whether the last place is the buddy's.
 */
export function closedRow(camera) {
  const height = closedHeight(), side = Math.max(0, height - 12), isNarrow = camera < 190;
  const row = (key, left, right, { item = side, quota = true, middle = camera, buddy = false } = {}) => {
    const q = quota ? gauges(side) : { left: '', right: '', room: 0 };
    const cell = (inner, name) => `<span class="cell ${name}" style="width:${item}px;height:${side}px">${inner}</span>`;
    return {
      key, buddy, width: 28 + 2 * item + 16 + 2 * q.room + middle,
      html: `${cell(left, 'is-left')}${q.left}<span class="camera" style="width:${middle}px"></span>${q.right}${cell(right, 'is-right')}`,
    };
  };
  const isMusic = S.music.isShown && get('musicActivity'), hasBuddy = get('buddy'), stays = hasBuddy && get('buddyStays');
  if (S.power && get('powerNotices')) return row('power', `<span class="power-word">${t('Charging')}</span>`, battery(true), { item: isNarrow ? 84 : 78, quota: false, middle: camera + 14 });
  if (S.volume && get('hud') && get('hudInline')) {
    return row('volume', `<span class="hud-word">${icon(hudIcon(), 13)}${t(S.volume === 'volume' ? 'Volume' : 'Brightness')}</span>`, volumeBar(get('hudPercent') ? 58 : 84), { item: isNarrow ? 92 : 100, quota: false });
  }
  if (S.work === 'attention' && get('indicator') && !isMusic) return row('attention', spark(true), `<span style="color:#ffc747">${icon('alertf', side * 0.8)}</span>`);
  if (S.game.isPinned && get('closedScores')) return game(row, side, isNarrow);
  const badge = S.work && get('indicator') ? `<span class="badge">${spark(S.work === 'attention')}</span>` : '';
  // The name of the song beside the camera, for a moment.
  if (isMusic && isInline() && !isNarrow) {
    const words = `<span class="song-words" style="width:380px;color:${get('colouredBars') ? song().colour : '#8e8e93'}"><span>${t(song().title)}</span><span>${t(song().by)}</span></span>`;
    const made = row('song', `<img class="cover" src="${song().art}" alt="">${badge}`, stays ? '' : bars(song().colour), { buddy: stays, middle: 380, quota: false });
    return { ...made, html: made.html.replace('<span class="camera" style="width:380px"></span>', words) };
  }
  if (isMusic) return row('music', `<img class="cover" src="${song().art}" alt="">${badge}`, stays ? '' : bars(song().colour), { buddy: stays });
  if (S.work === 'running' && get('indicator')) return row('running', spark(false), stays ? '' : dots, { buddy: stays });
  if (get('usage') && get('usageIdle')) {
    if (hasBuddy) return row('idle', `<span style="color:#d97857">${icon('claude', side * 0.8)}</span>`, '', { buddy: true });
    const q = gauges(side);
    return { key: 'quota', buddy: false, width: 28 + 2 * q.room + camera, html: `${q.left}<span class="camera" style="width:${camera}px"></span>${q.right}` };
  }
  if (hasBuddy) return row('buddy', '', '', { quota: false, buddy: true });
  return { key: 'bare', buddy: false, width: camera + 6, html: '' };
}

function game(row, side, isNarrow) {
  const { home, away, flash } = S.game;
  const half = (team, score, note, colour, isLeft) => `<span class="score ${isLeft ? '' : 'is-mirrored'} ${flash === team ? 'is-flashing' : ''}" style="--team:${colour}"><i></i><span>${team}</span><b>${score}</b>${side >= 18 ? `<small>${note}</small>` : ''}</span>`;
  const width = Math.ceil(Math.max(measure('TOR', 11, 600) + measure(String(home), 14, 700), measure('BOS', 11, 600) + measure(String(away), 14, 700)) + 18);
  return row(`game`, half('TOR', home, t('game.period'), '#ce1141', true), half('BOS', away, '7:42', '#1fa35c', false), { item: width, quota: !isNarrow });
}

const hudIcon = () => S.volume === 'volume' ? 'speakerf' : 'sun';
function volumeBar(width) {
  const level = Math.round((S.volume === 'volume' ? S.level : S.brightness) * 100);
  return `<span class="hud-bar ${get('hudGradient') ? 'is-gradient' : ''} ${get('hudGlow') ? 'is-glowing' : ''} ${get('hudAccent') ? 'is-accent' : ''}" data-drag="${S.volume === 'volume' ? 'level' : 'brightness'}" style="--part:${level}%;${width ? `width:${width}px` : ''}"><i></i></span>${get('hudPercent') ? `<small class="hud-number">${level}%</small>` : ''}`;
}

/** The row that slides out under the camera: { key, html, height } or null. */
export function lineRow(camera) {
  if (S.volume && get('hud') && !get('hudInline')) return { key: 'volume', height: 30, html: `<span class="hud-row">${icon(hudIcon(), 14)}${volumeBar()}</span>` };
  const line = S.line;
  if (!line || (isInline() && camera === 190)) return null;
  if (line.kind === 'done') {
    return { key: 'done', height: 30, html: `<button type="button" class="line" data-act="showClaude"><span style="color:#d97857">${icon('checked', 13)}</span><span class="line-text" style="color:#ffffffd9">${t('session.1')}</span><b style="color:#d97857">${t('Done')}</b></button>` };
  }
  return { key: line.kind + line.text, height: 30, html: `<span class="line" style="color:${line.tint}">${icon(line.icon, 13)}<span class="line-text">${escape(line.text)}</span></span>` };
}

// The open notch

export function battery(isNotice = false) {
  const isCharging = S.isCharging || isNotice, colour = isCharging ? '#30d158' : '#fff';
  return `<span class="battery" role="img" aria-label="${S.battery}%">${get('percentage') ? `<span>${S.battery}%</span>` : ''}<svg viewBox="0 0 30 14" width="${isNotice ? 30 : 28}" height="14" aria-hidden="true"><rect x=".6" y=".6" width="25.800" height="12.800" rx="3.800" fill="none" stroke="#fff" stroke-opacity=".45" stroke-width="1.200"/><path d="M28 4.800v4.400c1-.3 1.500-1.200 1.500-2.200S29 5.100 28 4.800z" fill="#fff" fill-opacity=".5"/><rect x="2.200" y="2.200" width="${22.6 * S.battery / 100}" height="9.600" rx="2.400" fill="${colour}"/>${isCharging ? '<path d="M14.800 1.500 10 7.700h3.200l-.9 4.800 4.900-6.300h-3.200z" fill="#fff" stroke="#000" stroke-width=".7"/>' : ''}</svg></span>`;
}

export function header() {
  const shown = tabsShown();
  const tool = (act, label, name) => button(act, t(label), icon(name, 16), 'class="tool"');
  return `<div class="tabs" role="tablist" style="--count:${shown.length};--at:${shown.indexOf(S.view)}">${shown.includes(S.view) ? '<i class="tab-marker"></i>' : ''}${shown.map(tab =>
    button('tab', t(tabs[tab][1]), icon(tabs[tab][0], 15), `role="tab" data-arg="${tab}" title="${t(tabs[tab][1])}" aria-selected="${tab === S.view}"`)).join('')}</div>
    <div class="tools">${get('showDevices') ? `<span class="device" title="AirPods Pro 86%">${icon('buds', 15)}<small>86%</small></span>` : ''}${get('mirror') ? tool('mirror', 'Mirror', 'camera') : ''}${get('gear') ? tool('settings', 'Settings', 'gear') : ''}${get('macBattery') ? battery() : ''}</div>`;
}

export const body = () => ({ home, shelf, claude, usage, weather, sports })[S.view]();

function home() {
  const now = song(), { isPlaying, isShuffled, repeats, isLoved } = S.music;
  const slots = {
    shuffle: button('shuffle', t('Shuffle'), icon('shuffle', 17), `class="key ${isShuffled ? 'is-on' : ''}" aria-pressed="${isShuffled}"`),
    previous: button('previous', t('Previous'), icon('previous', 19), 'class="key"'),
    play: button('play', t('Play/Pause'), icon(isPlaying ? 'pause' : 'play', 25), 'class="key is-large"'),
    next: button('next', t('Next'), icon('next', 19), 'class="key"'),
    repeat: button('repeat', t('Repeat'), icon('repeat', 17), `class="key ${repeats ? 'is-on' : ''}" aria-pressed="${repeats}"`),
    love: button('love', t('Favorite'), icon('heart', 17), `class="key ${isLoved ? 'is-on' : ''}" aria-pressed="${isLoved}"`),
  };
  const colour = get('slider') === 'album' ? now.colour : get('slider') === 'accent' ? 'var(--accent)' : '#fff';
  const mirror = get('mirror') && S.isMirrorShown;
  return `<div class="home"><div class="player ${isPlaying ? '' : 'is-paused'}" style="--song:${now.colour}">
      <div class="art" data-tilt>${get('glow') ? `<img class="art-glow" src="${now.art}" alt="">` : ''}<div class="art-card"><img src="${now.art}" alt=""><i class="art-glare"></i></div></div>
      <div class="controls"><div class="title">${t(now.title)}</div><div class="artist" ${get('tinting') ? 'style="color:var(--song)"' : ''}>${t(now.by)}</div>${get('lyrics') ? `<div class="lyric">${t(now.lyric)}</div>` : ''}
        <div class="seek" data-drag="seek" style="--fill:${colour}"><i></i></div><div class="times" ${get('tinting') ? 'style="color:var(--song)"' : ''}><span data-now>${time(S.music.position)}</span><span>${time(now.length)}</span></div>
        <div class="keys">${get('slots').map(slot => slots[slot] ?? '').join('')}</div></div></div>${side(mirror)}${mirror ? `<div class="mirror ${get('mirrorShape') === 'circle' ? 'is-circle' : ''}">${icon('person', 42)}</div>` : ''}</div>`;
}

function side() {
  const hasBoth = get('calendar') && get('todo');
  if (!get('calendar') && !get('todo')) return '';
  const mode = hasBoth ? get('sideMode') : get('todo') ? 'todo' : 'calendar';
  const option = (name, symbol, label) => button('side', t(label), icon(symbol, 12), `data-arg="${name}" aria-pressed="${mode === name}"`);
  const control = hasBoth ? `<div class="side-switch" style="--at:${mode === 'todo' ? 1 : 0}">${option('calendar', 'calendar', 'Calendar')}${option('todo', 'checklist', 'To-dos')}</div>` : '';
  return `<div class="side" data-mode="${mode}">${mode === 'todo' ? todos(control) : calendar(control)}</div>`;
}

function calendar(control) {
  const today = new Date();
  const days = [-1, 0, 1, 2, 3].map(offset => { const day = new Date(today); day.setDate(day.getDate() + offset); return day; });
  const event = (colour, title, from, to, more = '') => `<li style="--event:${colour}" class="${more}"><span class="${get('fullTitles') ? 'is-full' : ''}">${t(title)}</span><small>${to ? `${from}<br>${to}` : from}</small></li>`;
  return `<div class="month">${control}<div><b>${date(today, { month: 'short' })}</b> ${control ? '' : `<span>${today.getFullYear()}</span>`}</div><div class="days">${days.map((day, index) => `<span class="${index === 1 ? 'is-today' : ''}"><small>${date(day, { weekday: 'narrow' })}</small><b>${day.getDate()}</b></span>`).join('')}</div></div>
    <ul class="events">${get('hideAllDay') ? '' : event('#ff9f0a', 'stage.calendar.trip', t('stage.calendar.allDay'))}${event('#64d2ff', 'stage.calendar.review', '10:00', '11:00')}${event('#bf5af2', 'stage.todo.call', '16:30', '16:45')}${get('hideDone') ? '' : event('#30d158', 'stage.calendar.milk', '09:00', '', 'is-done')}</ul>`;
}

function todos(control) {
  const due = item => item.due === 'today' ? t('todo.today') : item.due === 'late' ? date(new Date(Date.now() - 2 * 864e5), { month: 'short', day: 'numeric' }) : item.due;
  return `<div class="todo-top">${control}<form data-form="todo"><input name="title" maxlength="60" autocomplete="off" placeholder="${t('Add a to-do…')}" aria-label="${t('Add a to-do…')}"></form></div>
    <ul class="todos">${S.todos.map(item => `<li class="${item.isDone ? 'is-done' : ''} ${item.isFresh ? 'is-fresh' : ''}" style="--list:${item.colour}">${button('tick', t(item.isDone ? 'Mark as incomplete' : 'Mark as complete'), icon('check', 10), `data-arg="${item.id}" class="tick"`)}<span>${escape(item.text ?? t(item.title))}</span>${item.due ? `<small class="${item.due === 'late' ? 'is-late' : ''}">${due(item)}</small>` : ''}</li>`).join('')}</ul>`;
}

function shelf() {
  const files = S.files.filter(file => file.isOnShelf);
  return `<div class="shelf"><div class="share">${icon('share', 24)}<span>${t('Quick Share')}</span></div><div class="shelf-panel ${S.dropping ? 'is-target' : ''}">${files.length
    ? files.map(file => `<div class="shelf-file" data-file="${file.id}"><i class="shelf-face">${face(file)}</i><span>${escape(fileName(file))}</span></div>`).join('')
    : `<div class="shelf-empty">${icon('dropin', 24)}<span>${t('Drop files here')}</span><small>${t('shelf.full')}</small></div>`}</div></div>`;
}

const phases = { running: '#d97857', waiting: '#ffc747', completed: '#30d158' };
const cardHeader = (symbol, colour, title, more = '') => `<div class="card-top"><span style="color:${colour}">${icon(symbol, 16)}</span><b>${title}</b>${tag('Claude')}<span class="card-where">${t('session.1')} · acme-app</span>${more}</div>`;

function claude() {
  const request = S.request;
  if (request && !request.isSnoozed) return request.kind === 'question' ? question(request) : permission(request);
  if (S.isCardShown) {
    return `<div class="card">${cardHeader('checked', '#30d158', t('Done'), button('closeCard', t('menu.close'), icon('closef', 16), 'class="plain"'))}<p class="reply">${t('done.reply')}</p></div>`;
  }
  if (S.chat) return chat();
  return `<ul class="sessions">${S.sessions.map(item => `<li>${button('session', t(item.title), `<i style="background:${phases[item.phase]}"></i><span class="session-top">${tag(item.tool)}<b>${t(item.title)}</b><small style="color:${phases[item.phase]}">${t(`phase.${item.phase}`)}</small><time>${item.ago < 60 ? t('%lld min ago', item.ago) : t('%lld h ago', Math.floor(item.ago / 60))}</time></span><span class="session-note">${t(item.note)}</span>`, `data-arg="${item.id}"`)}</li>`).join('')}</ul>`;
}

function permission(request) {
  if (request.isConfirming) {
    return `<div class="card">${cardHeader('hand', '#ffc747', t('request.title'))}<p>${t('Claude Code will remember all of these:')}</p><pre>• ${t('request.rule')}</pre><div class="card-keys"><span></span>${button('cancelAlways', t('Cancel'), t('Cancel'), 'class="pill"')}${button('always', t('Allow and Remember'), t('Allow and Remember'), 'class="pill is-main"')}</div></div>`;
  }
  return `<div class="card">${cardHeader('hand', '#ffc747', t('request.title'))}<p>${t('request.summary')}</p><pre>swift test --filter LoginTests</pre><div class="card-keys">${button('later', t('Later'), t('Later'), 'class="plain"')}<span></span>${button('deny', t('Deny'), t('Deny'), 'class="pill"')}${button('confirmAlways', t('Always allow %@', 'swift test'), t('Always allow %@', 'swift test'), 'class="pill is-soft"')}${button('allow', t('Allow'), t('Allow'), 'class="pill is-main"')}</div></div>`;
}

function question(request) {
  return `<div class="card">${cardHeader('question', '#ffc747', t('question.title'))}<p style="color:#fff">${t('question.text')}</p><div class="chips">${['a', 'b', 'c'].map(key => button('answer', t(`question.${key}`), t(`question.${key}`), `data-arg="${key}" class="chip" aria-pressed="${request.answer === key}"`)).join('')}</div><div class="card-keys">${button('later', t('Later'), t('Later'), 'class="plain"')}<span></span>${button('submit', t('Submit'), t('Submit'), `class="pill is-main" ${request.answer ? '' : 'disabled'}`)}</div></div>`;
}

function chat() {
  const item = S.sessions.find(session => session.id === S.chat);
  const talk = item.id === 1 ? [['me', t('chat.1')], ['it', t('chat.2')], ['it', t(item.note)]] : [['it', t(item.note)]];
  return `<div class="chat"><div class="chat-top">${button('back', t('Cancel'), icon('left', 14), 'class="plain"')}<b>${t(item.title)}</b><small style="color:${phases[item.phase]}">${t(`phase.${item.phase}`)}</small></div><div class="talk">${talk.map(([who, text]) => `<p class="is-${who}">${text}</p>`).join('')}</div></div>`;
}

const costs = [12, 31, 8, 44, 27, 0, 3, 38, 52, 19, 41, 23, 0, 6, 47, 35, 58, 22, 29, 1, 0, 33, 49, 26, 55, 37, 4, 11, 42, 39];
function usage() {
  const { five, seven } = S.quota, { bright } = palettes[get('palette')], reset = new Date(Date.now() + 134 * 6e4), out = new Date(Date.now() + 95 * 6e4), week = new Date(Date.now() + 4 * 864e5);
  const row = (label, used, detail, note) => `<div class="usage-row"><div><span>${label}</span><b>${100 - used}%</b><small>· ${detail}</small></div><i style="--part:${100 - used}%;--bar:${bright[heat(used)]}"></i>${note ? `<small>${note}</small>` : ''}</div>`;
  const cell = (label, amount, tokens) => `<div><small>${label}</small><b>≈$${amount}</b><span>${t('%@ tok', tokens)}</span></div>`;
  const firstDay = new Date(Date.now() - 29 * 864e5);
  return `<div class="usage"><div class="usage-left">${row(t('5 hours left'), five, t('Resets in %@', '2:14'), five >= 75 ? t('At this pace, runs out around %@', clock(out)) : t('At this pace, lasts until the reset'))}${row(t('This week left'), seven, t('Resets %@', `${date(week, { weekday: 'short' })} 09:00`))}</div><hr>
    <div class="usage-right"><div class="usage-top" style="--line:${bright[0]}"><b>${t('Est. cost')}</b><small>${t('Account · %@', t('%lld min ago', 2))}</small>${icon('checklist', 12)}${icon('refresh', 12)}</div>
      <div class="costs">${cell(t('Today'), '38.95', '93M')}${cell(t("This week's window"), '212.40', '512M')}${cell(t('Last 30 days'), '1,235', '2.9B')}</div>
      <div class="chart" aria-hidden="true">${costs.map((cost, index) => `<i style="height:${Math.max(3, cost / 58 * 100)}%;${index === 29 ? `background:${bright[0]}` : ''}"></i>`).join('')}</div>
      <div class="chart-foot"><span>${String(firstDay.getMonth() + 1).padStart(2, '0')}/${String(firstDay.getDate()).padStart(2, '0')}</span><span>${t('Today %@', '≈$38.95')}</span></div></div></div>`;
}

function weather() {
  const { hours, days } = forecast(), low = Math.min(...days.map(day => day.low)), high = Math.max(...days.map(day => day.high));
  const warm = Math.max(...hours.map(hour => hour.degrees)), cold = Math.min(...hours.map(hour => hour.degrees));
  const trace = hours.map((hour, index) => `${(index + 0.5) * 100 / 8},${10 - (hour.degrees - (warm + cold) / 2) / ((warm - cold) / 2) * 4}`).join(' ');
  return `<div class="weather"><div class="now"><small>${t('weather.city')}</small><div class="degrees"><b>12</b><sup>°</sup>${icon(S.isRaining ? 'rain' : 'cloudsun', 30, 'stroke-width="1.4"')}</div><span>${t(S.isRaining ? 'weather.rainy' : 'weather.cloudy')}</span>
      <small>${t('Feels like %@', '10°')} · ${t('High %@', '13°')}&ensp;${t('Low %@', '6°')}</small><small class="air">${icon('wind', 11)}14 <em>km/h</em>&ensp;${icon('drop', 11)}71<em>%</em></small></div><hr>
    <div class="later"><div class="later-top"><small>${t('Next 8 hours')}</small><small>Open-Meteo · ${t('%lld min ago', 6)}</small></div>
      <div class="hours"><svg viewBox="0 0 100 20" preserveAspectRatio="none" aria-hidden="true"><polyline points="${trace}" fill="none" stroke="#fff" stroke-opacity=".35" vector-effect="non-scaling-stroke"/></svg>${hours.map((hour, index) => `<span style="--at:${index}"><small>${index ? String(hour.at).padStart(2, '0') : t('Now')}</small>${icon(hour.icon, 18, 'stroke-width="1.5"')}<b>${hour.degrees}°</b><em>${hour.rain ? `${hour.rain}%` : ''}</em></span>`).join('')}</div>
      <div class="week">${days.map((day, index) => `<span><small>${index ? date(day.day, { weekday: 'short' }) : t('Today')}${icon(day.icon, 14, 'stroke-width="1.6"')}</small><b>${day.low}°<i></i>${day.high}°</b><u style="--from:${(day.low - low) / (high - low) * 100}%;--to:${(high - day.high) / (high - low) * 100}%"></u></span>`).join('')}</div></div></div>`;
}

function sports() {
  const { home: ours, away: theirs, isPinned } = S.game;
  const team = (name, colour, score, weight = 1) => `<div class="team" style="--team:${colour};opacity:${weight}"><i></i><span>${name}</span><b>${score ?? ''}</b></div>`;
  const card = (top, isLive, rows, league, pin = '') => `<div class="game"><small class="${isLive ? 'is-live' : ''}">${top}</small><div>${rows}</div><footer><small>${league}</small>${pin}</footer></div>`;
  const pin = button('pin', t(isPinned ? 'Showing in notch' : 'Show in notch'), icon('pin', 12), `class="pin" title="${t(isPinned ? 'Showing in notch' : 'Show in notch')}" aria-pressed="${isPinned}"`);
  return `<div class="sports"><div class="sports-top"><b>${t('Scores')}</b><small>ESPN · ${t('updated %@', t('just now'))}</small>${icon('refresh', 12)}</div><div class="games">
    ${card(`${t('game.period')} 7:42`, true, team('TOR', '#ce1141', ours) + team('BOS', '#1fa35c', theirs), 'NBA', pin)}
    ${card('19:30', false, team('MTL', '#af1e2d') + team('NYR', '#0038a8'), 'NHL')}
    ${card('FT', false, team('ARS', '#ef0107', 2) + team('CHE', '#034694', 1, 0.55), 'EPL')}
    ${card('22:00', false, team('LAL', '#fdb927') + team('GSW', '#1d428a'), 'NBA')}</div></div>`;
}
