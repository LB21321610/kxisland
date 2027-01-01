// The pages of the Settings window, row by row as in the app.
// A row with `real` needs a real Mac: it is shown, and greyed out.
import { t } from './i18n.js';
import { icon } from './icons.js';
import { get, accents, palettes } from './store.js';
import { S } from './state.js';
import { links } from './desktop.js';

const toggle = (key, label, more = {}) => ({ kind: 'toggle', key, label, ...more });
const choice = (key, label, options, more = {}) => ({ kind: 'choice', key, label, options, ...more });
const menu = (key, label, options, more = {}) => ({ kind: 'menu', key, label, options, ...more });
const slider = (key, label, min, max, step, unit, more = {}) => ({ kind: 'slider', key, label, min, max, step, unit, ...more });
const note = (label, more = {}) => ({ kind: 'note', label, ...more });
const value = (label, text, more = {}) => ({ kind: 'value', label, text, ...more });
const custom = (name, label, more = {}) => ({ kind: 'custom', name, label, ...more });
const real = (label, more = {}) => ({ kind: 'toggle', label, real: true, ...more });
const realButton = (label, button, more = {}) => ({ kind: 'button', label, button, real: true, ...more });
const part = (title, rows, more = {}) => ({ title, rows, ...more });
const allowed = (label, detail) => ({ kind: 'done', label, detail });

const usageOn = () => get('usage'), hudOn = () => get('hud');

export const groups = [
  [null, ['start']], ['The notch', ['behaviour', 'look']],
  ['What it shows', ['ai', 'music', 'calendar', 'weather', 'sports', 'shelf', 'battery', 'sound']], ['Everything else', ['phone', 'app', 'about']],
];

export const pages = {
  start: { title: 'Get started', icon: 'checklist', sections: [
    part('Needed for Claude', [
      allowed('Claude Code hooks', 'Installed. Permission and question cards, the Claude indicator and the Claude tab work.'),
      allowed('Claude usage (Keychain)', 'Read. The closed notch and the Usage tab show your quota.'),
    ]),
    part('Recommended', [
      allowed('Accessibility', 'Lets the volume and brightness HUD replace the system one, and lets the notch send messages to the Claude app.'),
      allowed('System audio recording', 'Lets the audio bars follow the music. Only the music app\'s sound is read; nothing is recorded or saved.'),
    ]),
    part('Optional', [
      allowed('Camera', 'For the mirror in the notch. Nothing is recorded.'), allowed('Calendar', 'Shows your upcoming events in the notch.'),
      allowed('Reminders', 'Your to-do list on the Home tab, and reminders next to the events.'),
      allowed('Bluetooth', 'Reads the battery of the iPhone or AirPods you add in Devices.'),
      toggle('buddy', 'Notch buddy', { detail: 'Stands beside the camera. Now and then it does something: blows a bubble, goes fishing, hangs its tongue out of the notch.' }),
    ]),
  ] },
  behaviour: { title: 'Behaviour', icon: 'pointer', sections: [
    part('Opening the notch', [
      toggle('openOnHover', 'Open notch on hover'),
      slider('hoverDelay', 'Hover delay', 0, 1, 0.1, 's', { when: () => get('openOnHover') }),
      toggle('extendHover', 'Extend hover area'), real('Enable haptic feedback', { isOn: true }), toggle('rememberTab', 'Remember last tab'),
    ]),
    part('Gesture control', [
      toggle('gestures', 'Enable gestures'), toggle('closeGesture', 'Close gesture', { when: () => get('gestures') }),
      choice('sensitivity', 'Gesture sensitivity', [[300, 'Low'], [200, 'Medium'], [100, 'High']], { when: () => get('gestures') }),
    ], { badge: 'Beta', info: 'Two-finger swipe up on notch to close, two-finger swipe down on notch to open when **Open notch on hover** option is disabled' }),
    part('Displays', [real('Show on all displays'), real('Automatically switch displays', { isOn: true })]),
    part('When to stay out of the way', [real('Show notch on lock screen'), real('Hide from screen recording')]),
  ] },
  look: { title: 'Appearance', icon: 'brush', sections: [
    part('Notch buddy', [
      toggle('buddy', 'Show the notch buddy', { detail: 'Stands beside the camera. Now and then it does something: blows a bubble, goes fishing, hangs its tongue out of the notch.' }),
      toggle('buddyStays', 'Stays while music plays and Claude works', { when: () => get('buddy'), detail: 'Takes the place of the audio bars and the running dots. Dances in headphones, hits the keys each time Claude does something, and waits along when a command takes long.' }),
      toggle('buddyFollows', 'Eyes follow the pointer', { when: () => get('buddy'), detail: 'Up close it goes cross-eyed. Draw quick circles and it gets dizzy.' }),
      toggle('buddyReacts', 'Reacts to the weather, the time and your Mac', { when: () => get('buddy') }),
      custom('act', 'Preview'), custom('skins', 'Skin shop', { when: () => get('buddy') }),
    ]),
    part('Top row of the open notch', [
      note('Tabs on the left. Drag to reorder, or use the arrows.'), custom('tabs', 'Top row of the open notch'), note('Icons on the right.'),
      toggle('showDevices', 'Device battery'), toggle('mirror', 'Mirror'), toggle('gear', 'Settings gear'), toggle('macBattery', 'Mac battery'),
    ]),
    part('Accent color', [custom('accent', 'Accent color')]),
    part('Notch sizing', [
      menu('heightMode', 'Notch height on notch displays', [['real', 'Match real notch height'], ['custom', 'Custom height']]),
      slider('height', 'Custom height', 15, 45, 1, ' pt', { when: () => get('heightMode') === 'custom' }),
    ]),
    part('Open notch window', [toggle('gear', 'Show settings icon in notch'), toggle('shadow', 'Enable window shadow'), toggle('corners', 'Corner radius scaling')]),
    part('Mirror', [
      toggle('mirror', 'Enable boring mirror', { detail: 'Shows you through the camera in the open notch.' }),
      choice('mirrorShape', 'Mirror shape', [['circle', 'Circle'], ['square', 'Square']]),
    ]),
  ] },
  ai: { title: 'AI', icon: 'spark', tabs: [
    { id: 'connection', title: 'Connection', sections: [
      part('Status', [{ kind: 'value', label: 'Sessions', text: () => t('%lld tracked · %lld running · %lld waiting', S.sessions.length, S.sessions.filter(one => one.phase === 'running').length, S.sessions.filter(one => one.phase === 'waiting').length) }]),
      part('Claude Code hooks', [value('Hooks', 'Installed'), realButton('Claude Code hooks', 'Reinstall hooks')]),
      part('Codex hooks', [value('Hooks', 'Installed'), realButton('Codex hooks', 'Reinstall hooks')]),
      part('WorkBuddy hooks', [value('Hooks', 'Installed'), realButton('WorkBuddy hooks', 'Reinstall hooks')]),
    ] },
    { id: 'notch', title: 'In the notch', sections: [
      part('While Claude works', [toggle('indicator', 'Show Claude indicator in the closed notch'), toggle('popout', 'Open the notch when Claude asks for permission or a reply')]),
      part('When Claude finishes', [
        choice('completion', 'Show', [['line', 'Line under the camera'], ['card', 'Open the notch'], ['off', 'Off']]),
        slider('completionSeconds', 'Hide it after', 2, 30, 1, ' s', { title: () => t('Hide it after %lld s', get('completionSeconds')), when: () => get('completion') !== 'off' }),
      ], { info: 'Nothing shows while the session\'s own terminal or app is in front. Click the line to open the Claude tab.' }),
    ] },
    { id: 'usage', title: 'Usage', sections: [
      part('In the closed notch', [
        toggle('usage', 'Show usage in the closed notch'), toggle('usageIdle', 'Also show usage when the notch is idle', { enabled: usageOn }),
        choice('usageStyle', 'Style', [['number', 'Numbers'], ['bar', 'Bars']], { enabled: usageOn, info: 'Numbers are narrower, so the closed notch covers less of the menu bar. Bars also show the window (5H / 7D).' }),
        menu('usageWindow', 'Window', [['both', 'Both (5 hours left, 7 days right)'], ['five', '5 hours'], ['seven', '7 days']], { enabled: usageOn }),
        choice('usageValue', 'Number', [['used', 'Used'], ['left', 'Remaining']], { enabled: usageOn }),
        choice('palette', 'Colours', [['neon', 'Neon'], ['signal', 'Signal'], ['aurora', 'Aurora']], { enabled: usageOn, swatch: option => `<i class="swatch">${palettes[option].bright.map(colour => `<u style="background:${colour}"></u>`).join('')}</i>` }),
      ]),
      part('Where Claude\'s numbers come from', [real('Read usage from your Claude account', { isOn: true }), realButton('Refresh every', 'Refresh now')]),
    ] },
    { id: 'alerts', title: 'settings.tab.alerts', sections: [
      part('Usage alerts', [
        toggle('lowAlert', 'Alert at %lld%% used (no sound)', { title: () => t('Alert at %lld%% used (no sound)', 80) }),
        toggle('criticalAlert', 'Alert again at %lld%% used (no sound)', { title: () => t('Alert again at %lld%% used (no sound)', 95) }),
        real('Play a sound when usage runs out', { isOn: true }), real('Say when the 5-hour quota resets', { isOn: true }),
      ]),
    ] },
  ] },
  music: { title: 'Music', icon: 'note', tabs: [
    { id: 'playback', title: 'Playback', sections: [
      part('Media Source', [{ kind: 'menu', label: 'Music Source', real: true, options: [['now', 'Now Playing']] }]),
      part('In the closed notch', [
        toggle('musicActivity', 'Show music live activity'), toggle('sneakPeek', 'Show sneak peek on playback changes'),
        choice('sneakStyle', 'Sneak Peek Style', [['standard', 'Default'], ['inline', 'Inline']], { enabled: () => get('sneakPeek') }),
      ]),
    ] },
    { id: 'controls', title: 'Buttons', sections: [
      part('Media controls', [custom('slots', 'Media controls')]), part('Lyrics', [toggle('lyrics', 'Show lyrics below artist name', { badge: 'Beta' })]),
    ] },
    { id: 'look', title: 'Look', sections: [
      part('Player', [
        toggle('tinting', 'Player tinting'), toggle('glow', 'Enable blur effect behind album art'), toggle('tilt', 'Tilt album art toward the pointer, with a highlight'),
        choice('slider', 'Slider color', [['white', 'White'], ['album', 'Match album art'], ['accent', 'Accent color']]),
      ]),
      part('Audio bars and animation', [toggle('colouredBars', 'Colored spectrogram')]),
    ] },
  ] },
  calendar: { title: 'Calendar and to-dos', icon: 'calendar', sections: [
    part(null, [
      toggle('calendar', 'Show calendar'), toggle('todo', 'Show to-do list', { detail: 'Your Apple Reminders on the Home tab: add, tick off. With the calendar on too, a switch goes between them.' }),
      toggle('hideDone', 'Hide completed reminders'), toggle('hideAllDay', 'Hide all-day events'), toggle('fullTitles', 'Always show full event titles'), real('Auto-scroll to next event', { isOn: true }),
    ]),
  ] },
  weather: { title: 'Weather', icon: 'cloudsun', tabs: [
    { id: 'place', title: 'Forecast', sections: [
      part('Place', [value('City', 'weather.city'), real('Use current location')]),
      part('Updates', [realButton('Last update', 'Refresh now'), { kind: 'value', label: 'Units', text: () => '°C · km/h' }]),
      part('Data source', [{ kind: 'link', label: 'Weather data', text: 'Open-Meteo.com', url: 'https://open-meteo.com/' }]),
    ] },
    { id: 'alerts', title: 'Alerts', sections: [
      part(null, [toggle('weatherAlerts', 'Weather alerts')]),
      part('What to warn about', [
        toggle('rain', 'weather.alert.rain', { enabled: () => get('weatherAlerts') }), real('weather.alert.snow', { isOn: true }), real('Thunderstorms', { isOn: true }),
        real('Freezing rain and ice', { isOn: true }), real('Strong wind (gusts 60 km/h and up)'),
      ]),
      part('From the weather services', [real('Official alerts', { isOn: true }), real('Sound for orange and red alerts')]),
    ] },
  ] },
  sports: { title: 'Scores', icon: 'court', sections: [
    part('In the notch', [
      { kind: 'toggle', label: 'Scores tab in the open notch', detail: 'Its place among the tabs is set under Appearance.', tab: 'sports' },
      toggle('closedScores', 'Show scores while the notch is closed', { detail: 'Your teams\' games once they start, or any game you pin in the Scores tab.' }),
      toggle('scoreAlerts', 'Score alerts', { detail: 'For your teams and the pinned game: start, goals and scores, breaks and the final score.' }),
    ]),
    part('Your teams', [{ kind: 'value', label: 'NBA', text: () => 'TOR' }, { kind: 'value', label: 'NHL', text: () => 'MTL' }]),
    part('ESPN Fantasy', [realButton('ESPN Fantasy account', 'Sign in…', { detail: 'Basketball leagues only, private ones included.' })]),
    part('Data source', [{ kind: 'choice', label: 'Scores from', real: true, options: [['espn', 'ESPN'], ['tencent', '腾讯体育']], detail: 'If it does not answer, the other one takes over until it does.' }]),
  ] },
  shelf: { title: 'Shelf', icon: 'tray', sections: [
    part(null, [
      toggle('shelf', 'Enable shelf'), toggle('openShelf', 'Open shelf by default if items are present'), toggle('wideDrop', 'Expanded drag detection area'),
      toggle('copyOnDrag', 'Copy items on drag'), toggle('removeAfterDrag', 'Remove from shelf after dragging'),
    ]),
    part('Quick Share', [{ kind: 'menu', label: 'Quick Share Service', real: true, options: [['airdrop', 'AirDrop']], detail: 'Files dropped on the shelf will be shared via this service' }]),
  ] },
  battery: { title: 'Battery and devices', icon: 'battery', tabs: [
    { id: 'mac', title: 'This Mac', sections: [
      part(null, [toggle('powerNotices', 'Show power status notifications'), toggle('macBattery', 'Show battery indicator'), toggle('percentage', 'Show battery percentage')]),
    ] },
    { id: 'devices', title: 'Your devices', sections: [
      part('Your devices', [{ kind: 'value', label: 'AirPods Pro', text: () => '86%' }, realButton('Add Device', 'Add Device…')]),
      part('In the notch', [toggle('popOnConnect', 'Show when a device connects'), toggle('showDevices', 'Show battery in the open notch')]),
    ] },
  ] },
  sound: { title: 'Volume and brightness', icon: 'speaker', sections: [
    part(null, [toggle('hud', 'Replace system HUD', { detail: 'Replaces the standard macOS volume, display brightness, and keyboard brightness HUDs with a custom design.' })]),
    part('Look', [
      choice('hudInline', 'HUD style', [[false, 'Default'], [true, 'Inline']], { enabled: hudOn }), choice('hudGradient', 'Progress bar style', [[false, 'Hierarchical'], [true, 'Gradient']], { enabled: hudOn }),
      toggle('hudGlow', 'Enable glowing effect', { enabled: hudOn }), toggle('hudAccent', 'Tint progress bar with accent color', { enabled: hudOn }), toggle('hudPercent', 'Show percentage', { enabled: hudOn }),
    ]),
  ] },
  phone: { title: 'Phone', icon: 'phone', sections: [
    part(null, [real('Phone second screen', { detail: 'A phone on the same Wi-Fi shows the clock, usage, weather and music.' })]),
    part('Phones', [note('No phones yet'), realButton('Add Phone', 'Add Phone…')]),
    part('Connection', [real('Keep the phone\'s screen on')]),
  ] },
  app: { title: 'General', icon: 'gear', sections: [
    part(null, [
      custom('language', 'Interface language'), real('Launch at login', { isOn: true }),
      toggle('menuIcon', 'Show menu bar icon', { detail: 'Settings also open from the gear in the open notch.' }),
    ]),
  ] },
  about: { title: 'About', icon: 'info', sections: [
    part(null, [{ kind: 'value', label: 'Release name', text: () => 'kx.23.2' }, { kind: 'value', label: 'Version', text: () => '2.7.3-kx.23.2' }]),
    part('Software updates', [real('Automatically check for updates', { isOn: true }), realButton('Software updates', 'Check for Updates…')]),
    part('About this version', [
      note('Made with Claude. It combines Boring Notch and Open Island into one notch app: music, calendar, shelf and HUD come from Boring Notch; the Claude permission, question and finished cards come from Open Island.'),
      { kind: 'link', label: 'kxisland', isName: true, text: 'GitHub', url: links.github, detail: 'This app' },
      { kind: 'link', label: 'Boring Notch', isName: true, text: 'GitHub', url: 'https://github.com/TheBoredTeam/boring.notch', detail: 'Notch, music, calendar, shelf, HUD' },
      { kind: 'link', label: 'Open Island', isName: true, text: 'GitHub', url: 'https://github.com/Octane0411/open-vibe-island', detail: 'Claude Code hooks and cards' },
    ]),
  ] },
};
export const accentNames = { blue: 'Blue', purple: 'Purple', pink: 'Pink', red: 'Red', orange: 'Orange', yellow: 'Yellow', green: 'Green', graphite: 'Graphite' };
export { accents, icon };
