// Browser: a start page, a newspaper, and this very page inside itself.
import { t, say } from '../i18n.js';
import { icon } from '../icons.js';
import { App, escape } from './app.js';
import { animate } from '../motion.js';
import { shot, shotHtml } from '../shots.js';
import { found } from '../eggs.js';

const depth = Number(new URLSearchParams(location.search).get('inside')) || 0;
const pages = {
  'start': { },
  'notch.local': { name: ['A Mac in a Mac', 'Mac 里的 Mac'], face: '🖥' },
  'bezel.news': { name: ['The Daily Bezel', '边框日报'] },
};
const stories = [
  ['fish', ['Fish returned to lake, asks not to be named', '鱼被放回湖里，要求匿名'], ['“I was only there for the popsicle”, it says.', '“我只是为了冰棍才上钩的。”']],
  ['cold', ['Local monster frozen, still sticking its tongue out', '本地小怪兽被冻住，舌头仍在外面'], ['Experts advise waiting until April.', '专家建议等到四月。']],
  ['grand', ['Monster wins contest it organised itself', '小怪兽在自己办的比赛中夺冠'], ['The jury, also the monster, was unanimous.', '评委（也是它）一致通过。']],
];

export class Browser extends App {
  constructor(desk) {
    super(desk, { app: 'browser', title: () => t('app.browser'), width: 900, height: 580, least: [480, 340] });
    this.past = ['start'];
    // The page inside is drawn as on a whole screen, and made smaller.
    this.sizes = new ResizeObserver(([{ target, contentRect: { width, height } }]) => { const inside = target.querySelector('iframe'); if (inside && width) { const small = width / 1280; inside.style.transform = `scale(${small})`; inside.style.height = `${height / small}px`; } });
    this.win.onClose = () => { this.past = ['start']; this.body.replaceChildren(); };
    this.body.addEventListener('click', event => {
      const go = event.target.closest('[data-go]')?.dataset.go;
      if (go) this.go(go);
      if (event.target.closest('[data-back]') && this.past.length > 1) { this.past.pop(); this.page(); }
    });
    this.body.addEventListener('submit', event => { event.preventDefault(); const text = this.find('input').value.trim(); if (text) this.go(text.replace(/^https?:\/\//, '').replace(/\/$/, '').toLowerCase()); });
  }

  go(address) { this.past.push(address); this.page(); }

  draw() {
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone web-bar" data-move><button type="button" data-back="1" aria-label="${t('photos.back')}">${icon('left', 17)}</button><form><input type="text" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="${t('web.address')}" aria-label="${t('web.address')}"></form></header><i class="web-load"></i><div class="app-scroll web"></div></div>`;
    this.page();
  }

  page() {
    const address = this.past.at(-1), web = this.find('.web'), load = this.find('.web-load');
    this.find('input').value = address === 'start' ? '' : address;
    this.find('input').blur();
    this.find('[data-back]').disabled = this.past.length < 2;
    animate(load, [{ transform: 'scaleX(0)', opacity: 1 }, { transform: 'scaleX(.7)', opacity: 1, offset: 0.5 }, { transform: 'scaleX(1)', opacity: 1, offset: 0.85 }, { transform: 'scaleX(1)', opacity: 0 }], { duration: 620, easing: 'ease-out' });
    web.scrollTop = 0;
    web.className = 'app-scroll web';
    this.sizes.disconnect();
    const show = { start: () => this.start(), 'notch.local': () => this.nested(web), 'bezel.news': () => this.news() }[address];
    web.innerHTML = show ? show() : `<div class="web-lost"><div>${shotHtml(shot('dizzy'))}</div><h2>${t('web.lost')}</h2><p>${t('web.lost.text', escape(address))}</p><button type="button" class="push is-main" data-go="start">${t('web.start')}</button></div>`;
    if (web.matches('.is-nested')) this.sizes.observe(web);
    animate(web.firstElementChild, [{ opacity: 0 }, { opacity: 1 }], { duration: 300, delay: 120, fill: 'backwards' });
  }

  start() {
    const tile = (go, face, name) => `<button type="button" data-go="${go}"><i>${face}</i><span>${name}</span></button>`;
    return `<div class="web-start"><h2>${t('web.favourites')}</h2><div class="tiles">${tile('notch.local', '<svg viewBox="0 0 48 48"><rect x="5" y="9" width="38" height="25" rx="3" fill="#2b2a4a"/><rect x="18" y="9" width="12" height="4" rx="1.500" fill="#000"/><rect x="14" y="17" width="20" height="13" rx="2" fill="#ff9a62"/><rect x="21" y="17" width="6" height="2" fill="#000"/><path d="M2 36h44l-3 4H5z" fill="#9aa0ad"/></svg>', say(pages['notch.local'].name))}${tile('bezel.news', '<b style="font:800 23px Georgia,serif;color:#222">B</b>', say(pages['bezel.news'].name))}${tile('monster.cam', '<img src="media/icon.webp" alt="">', 'monster.cam')}<a href="${this.desk.links.github}" target="_blank" rel="noopener"><i style="color:#1b1f24">${icon('github', 30)}</i><span>GitHub ↗</span></a></div></div>`;
  }

  /** The page in the page. Three deep is enough for anybody's fan. */
  nested(web) {
    found('nested');
    if (depth >= 2) return `<div class="web-lost"><div>${shotHtml(shot('dizzy'))}</div><h2>${t('web.deep')}</h2><p>${t('web.deep.text')}</p></div>`;
    web.className = 'app-scroll web is-nested';
    return `<iframe src="${location.pathname}?inside=${depth + 1}" title="${say(pages['notch.local'].name)}"></iframe>`;
  }

  news() { return `<article class="news"><h1>${say(pages['bezel.news'].name)}</h1><p class="news-line">${t('web.news.line')}</p>${stories.map(([id, title, text]) => `<section><div>${shotHtml(shot(id))}</div><div><h2>${say(title)}</h2><p>${say(text)}</p></div></section>`).join('')}</article>`; }
}
