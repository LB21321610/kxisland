import { zh, en } from './strings.js';
import { own } from './strings-own.js';

const saved = (() => { try { return localStorage.getItem('kxisland.lang'); } catch { return null; } })();
export let lang = saved ?? (navigator.language.toLowerCase().startsWith('zh') ? 'zh' : 'en');
const listeners = new Set();
export const onLanguage = call => { listeners.add(call); };

export function setLanguage(next) {
  if (next === lang) return;
  lang = next;
  try { localStorage.setItem('kxisland.lang', next); } catch { /* private window */ }
  document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en-CA';
  listeners.forEach(call => call());
}
document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en-CA';

/** A text of the app (by its key there) or of this page, with %@ and %lld filled in. */
export function t(key, ...values) {
  const text = own[key] ? own[key][lang === 'zh' ? 1 : 0] : (lang === 'zh' ? zh[key] : en[key]) ?? key;
  let next = 0;
  return text.replace(/%(?:(\d)\$)?(?:lld|@)|%%/g, (all, place) => all === '%%' ? '%' : values[place ? place - 1 : next++] ?? '');
}

const locale = () => lang === 'zh' ? 'zh-CN' : 'en-CA';
export const date = (when, options) => new Intl.DateTimeFormat(locale(), options).format(when);
export const clock = when => date(when, { hour: '2-digit', minute: '2-digit', hour12: false });

/** A text that stands beside the thing it belongs to: [English, Chinese]. */
export const say = pair => typeof pair === 'string' ? pair : pair[lang === 'zh' ? 1 : 0];
