// What a visitor can set off: the events the real app reacts to.
import { t } from './i18n.js';
import { get } from './store.js';
import { S, songs, song, changed } from './state.js';

let notch;
export const connect = stage => { notch = stage; };

const timers = {};
function later(name, seconds, call) { clearTimeout(timers[name]); timers[name] = setTimeout(() => { call(); changed(); }, seconds * 1000); }
const stop = name => clearTimeout(timers[name]);

/** One line at a time slides out under the camera. */
function line(kind, icon, text, tint, seconds = 6) {
  if (S.isOpen && !S.request) notch.close();
  S.line = { kind, icon, text, tint };
  later('line', seconds, () => { S.line = null; });
}

export function tell(...what) { line(...what); changed(); }

// Claude

function work(seconds = 7) {
  S.request = null;
  S.isCardShown = false;
  S.work = 'running';
  Object.assign(S.sessions[0], { phase: 'running', note: 'session.running', ago: 0 });
  clearInterval(timers.keys);
  timers.keys = setInterval(() => notch.buddy.tap(), 620);
  later('work', seconds, finish);
}

function rest(note) {
  clearInterval(timers.keys);
  stop('work');
  S.work = null;
  S.request = null;
  Object.assign(S.sessions[0], { phase: 'completed', note, ago: 0 });
}

function finish() {
  rest('stage.claude.reply');
  const style = get('completion');
  if (style === 'line') { line('done', 'checked', '', '', get('completionSeconds')); if (get('buddy')) notch.buddy.perform('cheer'); }
  if (style === 'card') {
    S.isCardShown = true;
    notch.open('claude', true);
    later('card', get('completionSeconds'), () => { if (S.isCardShown && !notch.isHovered) { S.isCardShown = false; notch.close(); } notch.isHeld = false; });
  }
}

function ask(kind) {
  clearInterval(timers.keys);
  stop('work');
  S.line = null;
  S.isCardShown = false;
  S.chat = null;
  S.work = 'attention';
  S.request = { kind, isSnoozed: false };
  Object.assign(S.sessions[0], { phase: 'waiting', note: 'session.waiting', ago: 0 });
  // Otherwise the closed notch says so, and its Claude tab has the card.
  if (get('popout')) notch.open('claude', true);
}

export const reply = {
  allow() { work(); notch.release(); },
  deny() { rest('session.denied'); notch.release(); },
  later() { S.request.isSnoozed = true; notch.release(); },
};

// Music

export function play(isPlaying = !S.music.isPlaying) {
  S.music.isPlaying = isPlaying;
  stop('idle');
  if (isPlaying) S.music.isShown = true;
  // After a pause the song stays for a few seconds.
  else later('idle', 3, () => { S.music.isShown = false; });
  changed();
}

export function skip(step) {
  const count = songs.length;
  S.music.track = (S.music.track + step + count) % count;
  S.music.position = 0;
  const wasPlaying = S.music.isPlaying;
  play(true);
  if (!S.isOpen && get('musicActivity') && get('sneakPeek')) line('song', 'note', `${t(song().title)} – ${t(song().by)}`, get('tinting') ? song().colour : '#8e8e93', 3);
  if (wasPlaying && get('buddyStays')) notch.buddy.perform('tune_record');
}

// The Mac

/** `what`: 'volume' or 'brightness'. */
export function level(what, value) {
  S[what === 'volume' ? 'level' : 'brightness'] = Math.min(1, Math.max(0, value));
  if (S.isOpen) { changed(); return; }
  S.volume = what;
  later('volume', 1.8, () => { S.volume = null; });
  changed();
}

export function plug(isCharging = !S.isCharging) {
  S.isCharging = isCharging;
  if (isCharging && get('powerNotices') && !S.isOpen) {
    S.power = true;
    S.line = null;
    later('power', 3, () => { S.power = false; if (get('buddyReacts')) setTimeout(() => notch.buddy.perform('plug'), 600); });
  }
  changed();
}

export const scenes = [
  { group: 'panel.claude', id: 'permission', icon: 'hand', run: () => ask('permission') },
  { group: 'panel.claude', id: 'question', icon: 'question', run: () => ask('question') },
  { group: 'panel.claude', id: 'work', icon: 'terminal', isOn: () => S.work === 'running', run: () => { if (S.work === 'running') finish(); else { notch.release(); work(12); } } },
  { group: 'panel.claude', id: 'quota', icon: 'gauge', isOn: () => S.quota.five >= 80, run: () => {
    if (S.quota.five >= 80) { S.quota = { five: 38, seven: 59 }; return; }
    S.quota = { five: 80, seven: 64 };
    if (get('lowAlert')) line('quota', 'warningf', t('stage.alert.low'), '#ff9e0a');
  } },
  { group: 'panel.around', id: 'music', icon: 'note', isOn: () => S.music.isPlaying, run: () => play() },
  { group: 'panel.around', id: 'song', icon: 'next', run: () => skip(1) },
  { group: 'panel.around', id: 'rain', icon: 'rainf', isOn: () => S.isRaining, run: () => {
    S.isRaining = !S.isRaining;
    if (S.isRaining && get('weatherAlerts') && get('rain')) line('rain', 'rainf', t('stage.weather.rain'), '#64b8ff');
  } },
  { group: 'panel.around', id: 'game', icon: 'courtf', isOn: () => S.game.isPinned, run: () => {
    S.game.isPinned = !S.game.isPinned;
    clearInterval(timers.game);
    if (!S.game.isPinned) return;
    if (S.isOpen) notch.close();
    if (get('scoreAlerts')) later('goal', 1.2, () => line('goal', 'courtf', t('goal.line'), '#fff', 5));
    timers.game = setInterval(() => {
      const isOurs = Math.random() < 0.5;
      S.game[isOurs ? 'home' : 'away'] += 2;
      S.game.flash = isOurs ? 'TOR' : 'BOS';
      later('flash', 1, () => { S.game.flash = null; });
      changed();
    }, 5200);
  } },
  { group: 'panel.around', id: 'buds', icon: 'buds', run: () => buds() },
  { group: 'panel.around', id: 'power', icon: 'boltf', isOn: () => S.isCharging, run: () => { if (S.isOpen) notch.close(); plug(); } },
  { group: 'panel.around', id: 'volume', icon: 'speakerf', run: () => { if (S.isOpen) notch.close(); level('volume', S.level > 0.9 ? 0.3 : S.level + 0.15); } },
  { group: 'panel.buddy', id: 'swap', icon: 'swap', needsBuddy: true },
  { group: 'panel.buddy', id: 'act', icon: 'wand', needsBuddy: true },
];

export function buds() {
  if (!get('popOnConnect')) return;
  line('buds', 'buds', t('stage.device.connected'), '#fff', 5);
  if (get('buddyReacts')) notch.buddy.perform('music');
}

export function run(id) {
  const scene = scenes.find(one => one.id === id);
  scene.run?.();
  changed();
}
