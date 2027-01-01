// What is going on in the demo. Every change is followed by `changed()`.

const cover = body => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120">${body}</svg>`)}`;
export const songs = [
  { title: 'song.1', by: 'song.1.by', lyric: 'lyric.1', length: 214, bpm: 112, colour: '#ff9a62', art: cover('<rect width="120" height="120" fill="#33204f"/><circle cx="60" cy="74" r="38" fill="#ff8a4c"/><circle cx="60" cy="74" r="26" fill="#ffb37e"/><path d="M0 0h120v22H88q-8 0-8 8t-8 8H48q-8 0-8-8t-8-8H0z" fill="#120b1f"/><circle cx="60" cy="28" r="3" fill="#6b5a92"/><path d="M0 92q30-14 60 0t60 0v28H0z" fill="#1f1433"/>') },
  { title: 'song.2', by: 'song.2.by', lyric: 'lyric.2', length: 187, bpm: 126, colour: '#9be15d', art: cover('<rect width="120" height="120" fill="#b7ef4f"/><path d="M22 34h76l-8 42q-5 22-30 22T30 76z" fill="#16181c"/><circle cx="46" cy="52" r="13" fill="#fff"/><circle cx="76" cy="53" r="10" fill="#fff"/><circle cx="48" cy="54" r="5" fill="#16181c"/><circle cx="74" cy="55" r="4" fill="#16181c"/><path d="M52 78h20v24a10 10 0 0 1-20 0z" fill="#ff5f8f"/><path d="M62 80v26" stroke="#d63a6c" stroke-width="2"/>') },
  { title: 'song.3', by: 'song.3.by', lyric: 'lyric.3', length: 241, bpm: 96, colour: '#ff9fc4', art: cover('<rect width="120" height="120" fill="#ffd3e2"/><circle cx="26" cy="30" r="9" fill="#fff" opacity=".7"/><circle cx="96" cy="22" r="6" fill="#fff" opacity=".7"/><circle cx="102" cy="48" r="11" fill="#fff" opacity=".5"/><path d="M24 70c14-24 46-24 60 0-14 24-46 24-60 0z" fill="#ff7b3d"/><path d="M80 70l24-18v36z" fill="#ffa25c"/><circle cx="42" cy="66" r="5" fill="#33204f"/><path d="M50 56c10 8 10 20 0 28" stroke="#ffc08f" stroke-width="4" fill="none"/>') },
];

export const S = {
  isOpen: false, view: 'home',
  music: { isPlaying: false, isShown: false, track: 0, position: 46, isShuffled: false, repeats: false, isLoved: false },
  work: null, // 'running' or 'attention'
  sessions: [
    { id: 1, tool: 'Claude', title: 'session.1', phase: 'completed', note: 'stage.claude.reply', ago: 4 },
    { id: 2, tool: 'Codex', title: 'session.2', phase: 'completed', note: 'session.2.note', ago: 26 },
    { id: 3, tool: 'WorkBuddy', title: 'session.3', phase: 'completed', note: 'session.3.note', ago: 71 },
  ],
  request: null, // { kind: 'permission' | 'question', isSnoozed, isConfirming, answer }
  isCardShown: false, chat: null,
  quota: { five: 38, seven: 59 },
  line: null, // { kind, icon, text, tint }
  power: false, isCharging: false, battery: 82,
  volume: null, level: 0.45, brightness: 1, // `volume`: which of the two was just changed
  isMirrorShown: false,
  game: { isPinned: false, home: 98, away: 95, flash: null },
  isRaining: false,
  todos: [
    { id: 1, title: 'stage.todo.passport', colour: '#ff9f0a', due: 'late' },
    { id: 2, title: 'stage.todo.milk', colour: '#30d158', due: 'today' },
    { id: 3, title: 'stage.todo.call', colour: '#64d2ff', due: '16:30' },
  ],
  files: [], // On the desktop, in the notch's shelf or in the Trash; filled by desktop.js.
  trash: [], // What was thrown away long ago.
  dropping: false,
};

const listeners = new Set();
export const onChange = call => { listeners.add(call); };
let isPlanned = false;
/** Tells everyone, once, after this turn. */
export function changed() {
  if (isPlanned) return;
  isPlanned = true;
  queueMicrotask(() => { isPlanned = false; listeners.forEach(call => call()); });
}

export const song = () => songs[S.music.track];
export const time = seconds => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`;

/** Hours from now on, and days from today: an ordinary autumn forecast with rain on the way. */
export function forecast() {
  const now = new Date(), hour = now.getHours(), isDay = h => h >= 7 && h < 19;
  const temperatures = [12, 12, 11, 10, 9, 9, 8, 7];
  const hours = temperatures.map((degrees, index) => {
    const at = (hour + index) % 24, wet = S.isRaining ? index < 5 : index > 2 && index < 7;
    return { at, degrees, icon: wet ? 'rain' : isDay(at) ? 'cloudsun' : 'cloud', rain: wet ? [70, 80, 75, 60, 40][index % 5] : 0 };
  });
  const days = [[6, 13, 'rain'], [4, 11, 'cloud'], [5, 14, 'sun'], [8, 16, 'cloudsun'], [7, 12, 'rain']].map(([low, high, icon], index) => {
    const day = new Date(now); day.setDate(day.getDate() + index); return { day, low, high, icon };
  });
  return { hours, days };
}
