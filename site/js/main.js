import { Notch } from './notch.js';
import { Settings } from './settings.js';
import { Desktop } from './desktop.js';
import { connect } from './scenes.js';
import { preload } from './buddy.js';
import { t, onLanguage } from './i18n.js';
import { icon } from './icons.js';
import { get } from './store.js';

const notch = new Notch(document.querySelector('.notch'));
connect(notch);
const settings = new Settings();
new Desktop({ notch, settings });

const hint = document.querySelector('.hint');
const showHint = () => { hint.innerHTML = `${icon('up', 16)}<span>${t(matchMedia('(hover: hover)').matches ? 'hint.hover' : 'hint.tap')}</span>`; };
showHint();
onLanguage(showHint);
hint.hidden = false;
notch.hint = hint;
notch.hasOpened = () => { hint.hidden = true; notch.hint = null; notch.hasOpened = null; };

// What is asked for first, while nothing else loads.
const ready = () => preload(['cheer', 'tune_in', 'work_in', 'swap_out'].map(name => `${get('skin')}_${name}`));
if (document.readyState === 'complete') setTimeout(ready, 1500); else addEventListener('load', () => setTimeout(ready, 1500));
