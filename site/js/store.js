// The settings of the real app, with the same defaults. Where the demo differs, it says so.
const defaults = {
  // Behaviour
  openOnHover: true, hoverDelay: 0.3, extendHover: false, rememberTab: false,
  gestures: true, closeGesture: true, sensitivity: 200,
  // Appearance
  buddy: true, buddyStays: true, buddyFollows: true, buddyReacts: true, skin: 'buddy',
  tabs: ['home', 'shelf', 'claude', 'usage', 'weather', 'sports'], hiddenTabs: [],
  showDevices: true, mirror: false, mirrorShape: 'square', gear: true, macBattery: true,
  accent: 'blue', heightMode: 'real', height: 32, shadow: true, corners: true,
  // AI
  indicator: true, popout: true, completion: 'line', completionSeconds: 6,
  usage: true, usageIdle: true, usageStyle: 'number', usageWindow: 'both', usageValue: 'used', palette: 'neon',
  lowAlert: true, criticalAlert: true,
  // Music. In the app, sneak peek starts switched off; here a change of song should show something.
  musicActivity: true, sneakPeek: true, sneakStyle: 'standard', lyrics: false,
  tinting: true, glow: true, tilt: true, slider: 'white', colouredBars: true,
  slots: ['shuffle', 'previous', 'play', 'next', 'repeat'],
  // Calendar
  calendar: true, todo: true, sideMode: 'calendar', hideDone: true, hideAllDay: false, fullTitles: false,
  // Weather and scores. Weather alerts start switched off in the app.
  weatherAlerts: true, rain: true, closedScores: true, scoreAlerts: true,
  // Shelf
  shelf: true, openShelf: true, wideDrop: false, copyOnDrag: false, removeAfterDrag: false,
  // Battery
  powerNotices: true, percentage: true, popOnConnect: true,
  // Volume. Off in the app until it is allowed to replace the system's own display.
  hud: true, hudInline: false, hudGradient: false, hudGlow: false, hudAccent: false, hudPercent: false,
  // General
  menuIcon: true,
};

const values = structuredClone(defaults);
const listeners = new Set();

export const get = key => values[key];
export function set(key, value) {
  if (values[key] === value) return;
  values[key] = value;
  listeners.forEach(call => call(key, value));
}
export const onSetting = call => { listeners.add(call); };

export const accents = {
  blue: '#007aff', purple: '#af52de', pink: '#ff2d55', red: '#ff453a', orange: '#ff9500', yellow: '#ffcc00', green: '#66d22d', graphite: '#8e8e93',
};
export const palettes = {
  neon: { dark: ['#00b4ff', '#ffb800', '#ff5a00', '#ff0a54'], bright: ['#3df5ff', '#ffe53d', '#ff9a2e', '#ff4d8d'] },
  signal: { dark: ['#1fa347', '#e0b000', '#e07800', '#d92a20'], bright: ['#30d158', '#ffd60a', '#ff9f0a', '#ff453a'] },
  aurora: { dark: ['#00e0b0', '#7b5cff', '#e040fb', '#ff1f5a'], bright: ['#3dffc8', '#a98bff', '#ff6bff', '#ff5c85'] },
};
/** 0 to 3: how hot a quota of this much used is. */
export const heat = used => used >= 90 ? 3 : used >= 75 ? 2 : used >= 50 ? 1 : 0;

export const tabsShown = () => values.tabs.filter(tab => tab === 'home' || (tab === 'shelf' ? values.shelf : !values.hiddenTabs.includes(tab)));
export const closedHeight = () => values.heightMode === 'custom' ? values.height : 32;
export const calm = matchMedia('(prefers-reduced-motion: reduce)');
