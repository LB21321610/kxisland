// kxisland's Settings window: sidebar with search, a live preview of the notch, and the pages.
import { t, lang, setLanguage, onLanguage, date, clock } from './i18n.js';
import { icon } from './icons.js';
import { get, set, onSetting, accents, calm } from './store.js';
import { S, song, onChange, changed, forecast } from './state.js';
import { pages, groups, accentNames } from './pages.js';
import { gauge, bars, battery, tabs as notchTabs } from './views.js';
import { outline } from './notch.js';
import { Buddy, acts } from './buddy.js';
import { tabsShown } from './store.js';

const order = groups.flatMap(([, names]) => names);
const clean = text => text.replace(/\*\*/g, '');

export class Settings {
  constructor() { this.page = 'behaviour'; this.tab = {}; this.isOpen = false; this.query = ''; this.demo = 'rest'; }

  mount(element) {
    this.element = element;
    element.innerHTML = `<aside class="sidebar" data-move><div class="lights"><button type="button" data-window="close"></button><button type="button" data-window="minimise"></button><button type="button" data-window="zoom"></button></div>
        <label class="search">${icon('search', 13)}<input type="search" autocomplete="off" spellcheck="false"></label><div class="side-list"></div></aside>
      <div class="main"><div class="preview" data-move><div class="preview-paper"></div><div class="preview-behind"></div><div class="preview-notch"><svg aria-hidden="true"><path/></svg><div class="preview-scene"></div></div><div class="preview-front"></div><p class="preview-caption"></p></div><div class="page" tabindex="-1"></div></div>
      ${['n', 's', 'e', 'w', 'ne', 'nw', 'se', 'sw'].map(edge => `<i class="edge is-${edge}" data-edge="${edge}"></i>`).join('')}`;
    const find = name => element.querySelector(`.${name}`);
    this.list = find('side-list'); this.search = element.querySelector('.search input'); this.content = find('page'); this.scene = find('preview-scene'); this.caption = find('preview-caption'); this.stage = find('preview-notch');
    this.buddy = new Buddy({ isAlive: false });
    this.stage.append(this.buddy.element);
    this.listen();
    onSetting((key) => { if (key === 'skin') this.buddy.changeSkin(); if (key === 'height' || key === 'heightMode') this.showHeight(); if (!this.isOpen) return; this.update(); this.preview(); if (['openOnHover', 'hoverDelay'].includes(key)) this.play(); });
    onChange(() => { if (this.isOpen) { this.update(); this.preview(); } });
    onLanguage(() => { if (this.isOpen) this.render(); });
  }

  show() { this.isOpen = true; this.render(); this.play(); }
  hide() { this.isOpen = false; clearTimeout(this.playing); }

  go(page, entry) {
    const isBelow = order.indexOf(page) >= order.indexOf(this.page);
    this.page = page;
    if (entry?.tab) this.tab[page] = entry.tab;
    if (!this.isOpen) { if (entry) setTimeout(() => this.point(entry), 300); return; }
    this.query = '';
    this.search.value = '';
    this.render();
    if (!calm.matches) this.content.firstElementChild?.animate([{ opacity: 0, transform: `translateY(${isBelow ? 14 : -14}px)` }, { opacity: 1, transform: 'none' }], { duration: 280, easing: 'cubic-bezier(.2,.8,.3,1)' });
    this.content.scrollTop = 0;
    this.play();
    if (entry) this.point(entry);
  }

  /** The row a search result stands for lights up for a moment. */
  point(entry) {
    const row = [...this.content.querySelectorAll('.row')].find(one => one.dataset.label === entry.label);
    if (!row) return;
    row.scrollIntoView({ block: 'center' });
    row.classList.add('is-found');
    setTimeout(() => row.classList.remove('is-found'), 1700);
  }

  /** Every row, for the search here and for Spotlight. */
  entries() {
    return order.flatMap(name => {
      const page = pages[name], parts = page.tabs ?? [{ sections: page.sections }];
      return parts.flatMap(tab => tab.sections.flatMap(section => section.rows.filter(row => row.label && row.kind !== 'note').map(row => ({
        page: name, tab: tab.id, label: row.label, title: this.title(row), place: [t(page.title), tab.title && t(tab.title)].filter(Boolean).join(' › '), words: `${clean(row.label)} ${section.title ?? ''}`,
      }))));
    });
  }

  title(row) { return row.title ? row.title() : row.isName ? row.label : t(row.label); }

  // Drawing

  render() {
    for (const [name, label] of [['close', 'menu.close'], ['minimise', 'menu.minimise'], ['zoom', 'menu.zoom']]) this.element.querySelector(`[data-window="${name}"]`).setAttribute('aria-label', t(label));
    this.search.placeholder = t('Search settings');
    this.search.setAttribute('aria-label', t('Search settings'));
    this.renderList();
    const page = pages[this.page], tab = page.tabs?.find(one => one.id === this.tab[this.page]) ?? page.tabs?.[0];
    this.shownTab = tab?.id;
    const sections = tab?.sections ?? page.sections;
    this.rows = [];
    this.content.innerHTML = `<div class="page-inside"><h2>${t(page.title)}</h2><p class="summary">${t(`settings.summary.${this.page}`)}</p>
      ${page.tabs ? `<div class="page-tabs" role="tablist">${page.tabs.map(one => `<button type="button" role="tab" data-tab="${one.id}" aria-selected="${one === tab}">${t(one.title)}</button>`).join('')}</div>` : ''}
      ${sections.map(section => `<section>${section.title ? `<h3>${t(section.title)}${section.badge ? `<em>${t(section.badge)}</em>` : ''}${this.info(section.info)}</h3>` : ''}${section.rows.map(row => this.row(row)).join('')}</section>`).join('')}
      <p class="real-note">${t('real.note')}</p></div>`;
    this.update();
    this.preview();
  }

  renderList() {
    const words = this.query.trim().toLowerCase();
    if (words) {
      const found = this.found = this.entries().filter(one => `${one.title} ${one.place} ${one.words}`.toLowerCase().includes(words));
      this.list.innerHTML = found.length ? found.map((one, index) => `<button type="button" class="result" data-found="${index}"><b>${one.title}</b><small>${one.place}</small></button>`).join('') : `<p>${t('No setting matches. Try a shorter word.')}</p>`;
      return;
    }
    this.list.innerHTML = groups.map(([title, names]) => `${title ? `<h4>${t(title)}</h4>` : ''}${names.map(name => `<button type="button" data-page="${name}" aria-current="${name === this.page ? 'page' : 'false'}">${icon(pages[name].icon, 16)}<span>${t(pages[name].title)}</span></button>`).join('')}`).join('');
  }

  info(text) { return text ? `<button type="button" class="info" data-info="${clean(t(text)).replace(/"/g, '&quot;')}" aria-label="${t('More about this setting')}">${icon('help', 13)}</button>` : ''; }

  row(row) {
    const index = this.rows.push(row) - 1, title = this.title(row);
    if (row.kind === 'note') return `<p class="row is-note" data-row="${index}">${title}</p>`;
    const name = `aria-label="${title.replace(/"/g, '&quot;')}"`, off = row.real ? 'disabled' : '';
    const option = ([value, label]) => `<button type="button" role="radio" data-value="${value}" ${off}>${row.swatch ? row.swatch(value) : ''}${/^[A-Z]/.test(label) ? t(label) : label}</button>`;
    const controls = {
      toggle: () => `<button type="button" class="switch" role="switch" ${name} ${off}><i></i></button>`,
      choice: () => `<div class="choice" role="radiogroup" ${name}><i class="choice-marker"></i>${row.options.map(option).join('')}</div>`,
      menu: () => `<select ${name} ${off}>${row.options.map(([value, label]) => `<option value="${value}">${t(label)}</option>`).join('')}</select>`,
      slider: () => `<div class="slider"><input type="range" min="${row.min}" max="${row.max}" step="${row.step}" ${name}><output></output></div>`,
      value: () => '<span class="value"></span>',
      link: () => `<a href="${row.url}" target="_blank" rel="noopener">${row.text}${icon('out', 11)}</a>`,
      button: () => `<button type="button" class="push" ${off}>${t(row.button)}</button>`,
      done: () => `<span class="is-done-mark">${icon('checked', 17)}</span>`,
      custom: () => this.custom(row.name),
    };
    const isWide = row.kind === 'custom' && ['skins', 'tabs', 'slots'].includes(row.name);
    return `<div class="row ${row.real ? 'is-real' : ''} ${isWide ? 'is-wide' : ''}" data-row="${index}" data-label="${row.label.replace(/"/g, '&quot;')}" ${row.real ? `title="${t('real.badge')}"` : ''}><div class="row-inside">${isWide && row.name !== 'skins' ? '' : `<div class="row-text"><span>${title}${row.badge ? `<em>${t(row.badge)}</em>` : ''}${row.name === 'skins' ? `<em>${t('Experimental')}</em>` : ''}${this.info(row.info)}${row.real ? `<em class="real">${t('real.badge')}</em>` : ''}</span>${row.detail ? `<small>${t(row.detail)}</small>` : ''}</div>`}${controls[row.kind]()}</div></div>`;
  }

  custom(name) {
    return {
      act: () => `<div class="act"><select data-act-pick aria-label="${t('Preview')}"></select><button type="button" class="push" data-act-next>${t('buddy.next')}</button></div>`,
      accent: () => `<div class="accents" role="radiogroup" aria-label="${t('Accent color')}">${Object.entries(accents).map(([id, colour]) => `<button type="button" role="radio" data-accent="${id}" aria-label="${t(accentNames[id])}" title="${t(accentNames[id])}" style="--colour:${colour}"></button>`).join('')}</div>`,
      language: () => `<div class="choice" role="radiogroup" aria-label="${t('Interface language')}"><i class="choice-marker"></i><button type="button" role="radio" data-language="zh">简体中文</button><button type="button" role="radio" data-language="en">English</button></div>`,
      skins: () => `<div class="skins">${[['buddy', 'Little monster'], ['gem', 'Little fish']].map(([id, label]) => `<div class="skin" data-skin="${id}"><img src="media/shop_${id}.webp" alt=""><b>${t(label)}</b><span></span></div>`).join('')}</div>`,
      tabs: () => '<div class="tab-list"></div>',
      slots: () => `<div class="slot-list">${[['shuffle', 'shuffle'], ['previous', 'previous'], ['play', 'play'], ['next', 'next'], ['repeat', 'repeat'], ['love', 'heart']].map(([id, symbol]) => `<button type="button" data-slot="${id}" aria-label="${id}">${icon(symbol, 19)}</button>`).join('')}</div>`,
    }[name]();
  }

  /** Puts what is set into the controls that are there. */
  update() {
    this.content.querySelectorAll('[data-row]').forEach(element => {
      const row = this.rows[element.dataset.row], current = row.key && get(row.key), isEnabled = !row.enabled || row.enabled();
      element.classList.toggle('is-gone', !!row.when && !row.when());
      element.inert = !!row.when && !row.when();
      element.classList.toggle('is-off', !isEnabled);
      const control = element.querySelector('.switch');
      if (control) { control.setAttribute('aria-checked', row.tab ? tabsShown().includes(row.tab) : row.real ? !!row.isOn : current); control.disabled = !!row.real || !isEnabled; }
      if (row.kind === 'choice') this.mark(element, button => row.real ? button === element.querySelector('[data-value]') : button.dataset.value === String(current), isEnabled && !row.real);
      if (row.kind === 'menu' && row.key) { const select = element.querySelector('select'); select.value = current; select.disabled = !isEnabled; }
      if (row.kind === 'slider') {
        const input = element.querySelector('input');
        input.value = current;
        input.style.setProperty('--part', `${(current - row.min) / (row.max - row.min) * 100}%`);
        element.querySelector('output').textContent = `${row.step < 1 ? current.toFixed(1) : current}${row.unit}`;
        if (row.title) element.querySelector('.row-text span').textContent = row.title();
      }
      if (row.kind === 'value') element.querySelector('.value').textContent = typeof row.text === 'function' ? row.text() : t(row.text);
      if (row.name === 'accent') element.querySelectorAll('[data-accent]').forEach(one => one.setAttribute('aria-checked', one.dataset.accent === get('accent')));
      if (row.name === 'language') this.mark(element, button => button.dataset.language === lang, true);
      if (row.name === 'slots') element.querySelectorAll('[data-slot]').forEach(one => one.setAttribute('aria-pressed', get('slots').includes(one.dataset.slot)));
      if (row.name === 'skins') element.querySelectorAll('[data-skin]').forEach(one => {
        const isWorn = one.dataset.skin === get('skin');
        one.classList.toggle('is-worn', isWorn);
        const html = isWorn ? `${icon('check', 12)}${t('Wearing')}` : `<button type="button" class="push" data-wear="${one.dataset.skin}">${t('Wear')}</button>`, place = one.querySelector('span');
        if (place.written !== html) { place.innerHTML = html; place.written = html; }
      });
      if (row.name === 'act') {
        const select = element.querySelector('select'), list = acts[get('skin')].join();
        if (select.dataset.list !== list + lang) { select.dataset.list = list + lang; select.innerHTML = `<option value="">${t('Choose an act')}</option>${acts[get('skin')].map(act => `<option value="${act}">${this.actName(act)}</option>`).join('')}`; }
      }
      if (row.name === 'tabs') this.renderTabs(element.querySelector('.tab-list'));
    });
  }

  actName(act) {
    const own = { gum: 'buddy.act.gem.gum', wave: 'buddy.act.gem.wave' };
    const plain = { yoyo: 'buddy.act.yoyo', gum: 'buddy.act.gum', fish: 'buddy.act.fish', lick: 'buddy.act.lick', bungee: 'buddy.act.bungee', dangle: 'buddy.act.dangle', wave: 'buddy.act.wave', goldfish: 'buddy.act.goldfish', highnote: 'buddy.act.highnote', mictoss: 'buddy.act.mictoss' };
    return t((get('skin') === 'gem' && own[act]) || plain[act]);
  }

  mark(element, isChosen, isEnabled) {
    const marker = element.querySelector('.choice-marker');
    element.querySelectorAll('[role="radio"]').forEach(button => {
      const isOn = isChosen(button);
      button.setAttribute('aria-checked', isOn);
      button.disabled = !isEnabled;
      if (isOn && button.offsetWidth) { marker.style.width = `${button.offsetWidth}px`; marker.style.transform = `translateX(${button.offsetLeft}px)`; }
    });
  }

  renderTabs(element) {
    const order = get('tabs'), html = order.map((tab, index) => `<div class="tab-row" data-tab-row="${tab}">${icon('grip', 13)}${icon(notchTabs[tab][0], 15)}<span>${t(notchTabs[tab][1])}</span>${tab === 'home' ? `<small>${t('Always shown')}</small>` : ''}<button type="button" data-move-tab="-1" aria-label="${t(notchTabs[tab][1])}, ${t('Move up')}" ${index ? '' : 'disabled'}>${icon('up', 12)}</button><button type="button" data-move-tab="1" aria-label="${t(notchTabs[tab][1])}, ${t('Move down')}" ${index < order.length - 1 ? '' : 'disabled'}>${icon('down', 12)}</button><button type="button" class="switch" role="switch" data-show-tab aria-label="${t(notchTabs[tab][1])}" aria-checked="${tabsShown().includes(tab)}" ${tab === 'home' ? 'disabled' : ''}><i></i></button></div>`).join('');
    if (element.written === html) return;
    const before = new Map([...element.children].map(row => [row.dataset.tabRow, row.offsetTop]));
    element.innerHTML = html;
    element.written = html;
    // The rows glide to their new places.
    if (!calm.matches) [...element.children].forEach(row => { const from = before.get(row.dataset.tabRow); if (from !== undefined && from !== row.offsetTop) row.animate([{ transform: `translateY(${from - row.offsetTop}px)` }, { transform: 'none' }], { duration: 260, easing: 'cubic-bezier(.2,.9,.3,1.1)' }); });
  }

  showTab(tab, isShown) {
    if (tab === 'shelf') return set('shelf', isShown);
    const hidden = get('hiddenTabs').filter(one => one !== tab);
    set('hiddenTabs', isShown ? hidden : [...hidden, tab]);
  }

  listen() {
    this.search.addEventListener('input', () => { this.query = this.search.value; this.renderList(); });
    this.search.addEventListener('keydown', event => { if (event.key === 'Enter' && this.found?.[0] && this.query) this.go(this.found[0].page, this.found[0]); if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); this.query = this.search.value = ''; this.renderList(); } });
    this.element.addEventListener('click', event => {
      const target = event.target, at = selector => target.closest(selector);
      const info = at('[data-info]');
      this.element.querySelector('.info-box')?.remove();
      if (info && !info.isShown) {
        const box = document.createElement('div'), place = info.getBoundingClientRect(), frame = this.element.getBoundingClientRect();
        box.className = 'info-box';
        box.textContent = info.dataset.info;
        this.element.append(box);
        box.style.left = `${Math.min(frame.width - 320, Math.max(12, place.left - frame.left - 150))}px`;
        box.style.top = `${Math.min(frame.height - box.offsetHeight - 12, place.bottom - frame.top + 6)}px`;
        info.isShown = true;
        return;
      }
      this.element.querySelectorAll('.info').forEach(one => { one.isShown = false; });
      if (at('[data-page]')) return this.go(at('[data-page]').dataset.page);
      if (at('[data-found]')) { const entry = this.found[at('[data-found]').dataset.found]; return this.go(entry.page, entry); }
      if (at('[data-tab]')) { this.tab[this.page] = at('[data-tab]').dataset.tab; this.render(); return; }
      if (at('[data-language]')) return setLanguage(at('[data-language]').dataset.language);
      if (at('[data-accent]')) return set('accent', at('[data-accent]').dataset.accent);
      if (at('[data-wear]')) return set('skin', at('[data-wear]').dataset.wear);
      if (at('[data-replay]')) return this.play();
      if (at('[data-act-next]')) return this.act();
      const slot = at('[data-slot]')?.dataset.slot;
      if (slot) { const all = ['shuffle', 'previous', 'play', 'next', 'repeat', 'love'], now = get('slots'); const next = all.filter(one => one === slot ? !now.includes(one) : now.includes(one)); if (next.length && next.length <= 5) set('slots', next); return; }
      const tab = at('[data-tab-row]')?.dataset.tabRow;
      if (tab && at('[data-show-tab]')) return this.showTab(tab, !tabsShown().includes(tab));
      if (tab && at('[data-move-tab]')) { const list = [...get('tabs')], from = list.indexOf(tab); list.splice(from, 1); list.splice(from + Number(at('[data-move-tab]').dataset.moveTab), 0, tab); return set('tabs', list); }
      const row = this.rows[at('[data-row]')?.dataset.row];
      if (!row || row.real) return;
      if (row.kind === 'toggle' && at('.switch')) {
        if (row.tab) return this.showTab(row.tab, !tabsShown().includes(row.tab));
        set(row.key, !get(row.key));
        // Swiping down is the only other way to open it.
        if (row.key === 'openOnHover' && !get('openOnHover')) set('gestures', true);
        if (row.key === 'todo' && get('todo')) set('sideMode', 'todo');
        if (row.key === 'mirror') S.isMirrorShown = get('mirror');
      }
      if (row.kind === 'choice' && at('[data-value]')) set(row.key, row.options.find(([value]) => String(value) === at('[data-value]').dataset.value)[0]);
    });
    this.element.addEventListener('input', event => {
      const row = this.rows?.[event.target.closest('[data-row]')?.dataset.row];
      if (row?.kind === 'slider') set(row.key, Number(event.target.value));
      if (row?.kind === 'menu' && row.key) set(row.key, event.target.value);
      if (row?.name === 'act' && event.target.value) this.act(event.target.value);
    });
    // Rows of the tab list, by the handle or anywhere beside the buttons.
    this.element.addEventListener('pointerdown', event => {
      const row = event.target.closest('[data-tab-row]');
      if (!row || event.target.closest('button')) return;
      event.preventDefault();
      const list = row.parentElement, rows = [...list.children], from = rows.indexOf(row), height = row.offsetHeight;
      let to = from;
      row.classList.add('is-held');
      const move = at => {
        const far = at.clientY - event.clientY;
        to = Math.min(rows.length - 1, Math.max(0, from + Math.round(far / height)));
        row.style.transform = `translateY(${far}px)`;
        rows.forEach((one, index) => { if (one !== row) one.style.transform = index > from && index <= to ? `translateY(${-height}px)` : index < from && index >= to ? `translateY(${height}px)` : ''; });
      };
      const end = () => {
        removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end);
        rows.forEach(one => { one.style.transform = ''; });
        row.classList.remove('is-held');
        if (to === from) return;
        const next = [...get('tabs')];
        next.splice(to, 0, next.splice(from, 1)[0]);
        list.replaceChildren();
        list.written = null;
        set('tabs', next);
      };
      addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
    });
  }

  // The preview: one notch for every page, as in SettingsStage.swift

  async act(name) {
    const list = acts[get('skin')];
    this.shownAct = name ?? list[(list.indexOf(this.shownAct) + 1) % list.length];
    this.isActing = true;
    this.preview();
    this.buddy.show(true);
    this.buddy.perform(this.shownAct);
    const ticket = this.acting = {};
    while (this.buddy.isPerforming && ticket === this.acting) await new Promise(done => setTimeout(done, 120));
    if (ticket !== this.acting) return;
    this.isActing = false;
    this.buddy.show(false);
    this.preview();
  }

  showHeight() {
    clearTimeout(this.sizing);
    this.isSizing = true;
    this.sizing = setTimeout(() => { this.isSizing = false; if (this.isOpen) this.preview(); }, 1800);
  }

  /** The pointer comes up to the notch, and it opens. */
  play() {
    clearTimeout(this.playing);
    this.demo = 'rest';
    this.preview();
    if (!['start', 'behaviour'].includes(this.page) || !this.isOpen) return;
    const then = (seconds, call) => { this.playing = setTimeout(call, seconds * 1000); };
    then(calm.matches ? 0 : 0.7, () => { this.demo = 'touching'; this.preview(); then(0.55 + (get('openOnHover') ? get('hoverDelay') : 0.3), () => { this.demo = 'open'; this.preview(); }); });
  }

  preview() {
    const key = `${this.page}.${this.shownTab ?? ''}`, [width, height, html, caption, more = {}] = this.sceneOf(key);
    const isOpen = height > 70, [top, bottom] = isOpen ? (this.page === 'look' && !get('corners') ? [6, 14] : [15, 22]) : height > 50 ? [6, 16] : [6, 14];
    // The camera moves in on a closed notch, so there is always something to see.
    const zoom = isOpen ? 1 : Math.min(1.6, Math.max(1, 540 / width));
    Object.assign(this.stage.style, { width: `${width}px`, height: `${height}px`, transform: `translateX(-50%) scale(${zoom})` });
    this.stage.classList.toggle('is-open', isOpen);
    this.stage.classList.toggle('has-shadow', isOpen && get('shadow'));
    const svg = this.stage.querySelector('svg');
    svg.setAttribute('viewBox', `0 0 ${width} ${height}`);
    svg.querySelector('path').setAttribute('d', outline(width, height, top, bottom));
    if (this.sceneHtml !== html) { this.scene.innerHTML = html; this.sceneHtml = html; if (this.sceneKey !== key + isOpen) this.scene.animate([{ opacity: 0 }, { opacity: 0, offset: 0.3 }, { opacity: 1 }], { duration: 300 }); this.sceneKey = key + isOpen; }
    this.buddy.place(width, 32);
    const captionHtml = `${t(caption)}${['start', 'behaviour'].includes(this.page) ? `<button type="button" data-replay aria-label="${t('Play again and refresh the background')}">${icon('refresh', 11)}</button>` : ''}`;
    if (this.captionHtml !== captionHtml) { this.caption.innerHTML = captionHtml; this.captionHtml = captionHtml; }
    const front = this.element.querySelector('.preview-front'), frontHtml = more.front ?? '';
    if (front.written !== frontHtml) { front.innerHTML = frontHtml; front.written = frontHtml; }
    front.dataset.demo = this.demo;
  }

  /** [width, height, what is in it, caption] */
  sceneOf(key) {
    const row = (left, right) => `<div class="p-row"><span>${left}</span><span>${right}</span></div>`;
    const line = (symbol, text, tint) => `<div class="p-line" style="color:${tint}">${icon(symbol, 12)}${text}</div>`;
    const claude = `<i class="pulse" style="color:#d97857;width:18px;height:18px">${icon('claude', '100%')}</i>`, dots = '<span class="dots"><i></i><i></i><i></i></span>';
    const usage = () => { const choice = get('usageWindow'), left = choice === 'both' ? gauge('five', 20) : '', right = gauge(choice === 'seven' ? 'seven' : choice === 'five' ? 'five' : 'seven', 20); return row((get('indicator') ? claude : '') + (get('usage') ? left : ''), (get('usage') ? right : '') + (get('indicator') ? dots : '')); };
    const wide = get('usage') ? (get('usageStyle') === 'number' ? 336 : 396) : get('indicator') ? 268 : 196;
    const topRow = `<div class="p-top"><span>${tabsShown().map(tab => `<i class="${tab === 'home' ? 'is-on' : ''}">${icon(notchTabs[tab][0], 12)}</i>`).join('')}</span><span>${get('showDevices') ? icon('buds', 13) : ''}${get('mirror') ? icon('camera', 13) : ''}${get('gear') ? icon('gear', 13) : ''}${get('macBattery') ? icon('battery', 15) : ''}</span></div>`;
    const now = song(), colour = now.colour, pointer = isSwipe => isSwipe ? '<i class="p-fingers"><u></u><u></u></i>' : '<svg class="p-pointer" viewBox="0 0 24 24" width="22" height="22"><path d="M5 2.500v17l4.600-4.200 2.900 6.400 3-1.400-2.900-6.200H19z" fill="#fff" stroke="#0006" stroke-width=".8"/></svg>';
    const scenes = {
      behaviour: () => {
        const front = pointer(this.page === 'behaviour' && !get('openOnHover')) + (this.page === 'behaviour' && get('extendHover') ? '<i class="p-zone"></i>' : ''), caption = this.page === 'start' || get('openOnHover') ? 'stage.caption.hover' : 'stage.caption.swipe';
        if (this.demo !== 'open') return [this.demo === 'touching' ? 206 : 196, this.demo === 'touching' ? 36 : 32, '', caption, { front }];
        return [392, 118, `<div class="p-tabs">${tabsShown().map(tab => `<span>${icon(notchTabs[tab][0], 20)}<small>${t(notchTabs[tab][1])}</small></span>`).join('')}</div>`, caption, { front }];
      },
      look: () => {
        if (this.isActing) return [268, 32, '', 'stage.caption.buddy'];
        if (this.isSizing) return [196, get('heightMode') === 'custom' ? get('height') : 32, '', 'stage.caption.closed'];
        return [430, 122, `${topRow}<div class="p-look"><i class="p-art" style="background:var(--accent)">${icon('note', 26)}</i><span><u></u><u></u><u></u></span>${get('mirror') ? `<i class="p-mirror ${get('mirrorShape') === 'circle' ? 'is-circle' : ''}">${icon('person', 28)}</i>` : ''}</div>`, 'stage.caption.open'];
      },
      'ai.connection': () => [268, 32, row(claude, dots), 'stage.caption.running'],
      'ai.notch': () => {
        const style = get('completion'), head = row(get('indicator') ? claude : '', style === 'off' && get('indicator') ? dots : '');
        if (style === 'off') return [get('indicator') ? 268 : 196, 32, head, 'stage.caption.running'];
        if (style === 'line') return [316, 62, head + line('checked', t('stage.claude.done'), '#fff'), 'stage.caption.finished'];
        return [392, 116, `${head}<div class="p-card"><b><i style="color:#33d673">${icon('checked', 15)}</i>${t('stage.claude.done')}</b><span>${t('stage.claude.reply')}</span></div>`, 'stage.caption.finished'];
      },
      'ai.usage': () => [wide, 32, usage(), get('usage') ? 'stage.caption.usage' : 'stage.caption.usageOff'],
      'ai.alerts': () => {
        const low = get('lowAlert');
        return low || get('criticalAlert') ? [Math.max(316, wide), 62, usage() + line('warningf', t(low ? 'stage.alert.low' : 'stage.alert.critical'), low ? '#ff9e0a' : '#ff453b'), 'stage.caption.alert'] : [wide, 32, usage(), 'stage.caption.alertOff'];
      },
      'music.playback': () => {
        if (!get('musicActivity')) return [196, 32, '', 'stage.caption.musicOff'];
        const head = row(`<img src="${now.art}" alt="" class="p-cover">`, bars(colour));
        if (get('sneakPeek') && get('sneakStyle') === 'inline') return [470, 32, row(`<img src="${now.art}" alt="" class="p-cover"><b class="p-word">${t(now.title)}</b>`, `<b class="p-word">${t(now.by)}</b>${bars(colour)}`), 'stage.caption.songChange'];
        return get('sneakPeek') ? [268, 58, `${head}<div class="p-line is-song" style="color:${get('tinting') ? colour : '#8e8e93'}">${icon('note', 11)}${t(now.title)} – ${t(now.by)}</div>`, 'stage.caption.songChange'] : [268, 32, head, 'stage.caption.playing'];
      },
      'music.look': () => {
        const symbols = { shuffle: 'shuffle', previous: 'previous', play: 'pause', next: 'next', repeat: 'repeat', love: 'heart' }, track = get('slider') === 'album' ? colour : get('slider') === 'accent' ? 'var(--accent)' : '#fff';
        return [430, get('lyrics') ? 142 : 134, `<div class="p-player"><div>${get('glow') ? `<i style="background:${colour}"></i>` : ''}<img src="${now.art}" alt=""></div><div><header><span><b>${t(now.title)}</b><small style="color:${get('tinting') ? colour : '#8e8e93'}">${t(now.by)}</small>${get('lyrics') ? `<small>${t('stage.music.lyric')}</small>` : ''}</span>${bars(colour)}</header><u style="--track:${track}"></u><footer>${get('slots').map(slot => `<i>${icon(symbols[slot], slot === 'play' ? 21 : 15)}</i>`).join('')}</footer></div></div>`, 'stage.caption.player'];
      },
      calendar: () => {
        const isCalendar = get('calendar'), isTodo = get('todo'), today = new Date();
        if (!isCalendar && !isTodo) return [196, 32, '', 'stage.caption.calendarOff'];
        const event = (tint, title, note, extra = '') => `<li style="--event:${tint}" class="${extra}"><span class="${get('fullTitles') ? 'is-full' : ''}">${t(title)}</span><small>${note}</small></li>`;
        const todo = (tint, title, isDone) => `<li style="--event:${tint}" class="is-todo ${isDone ? 'is-done' : ''}"><i></i><span>${t(title)}</span></li>`;
        return [430, 134, `<div class="p-calendar">${isCalendar && isTodo ? '' : `<div class="p-day"><small>${date(today, { month: 'long' })}</small><b>${today.getDate()}</b><small>${date(today, { weekday: 'long' })}</small></div>`}${isCalendar ? `<ul>${get('hideAllDay') ? '' : event('#ff9f0a', 'stage.calendar.trip', t('stage.calendar.allDay'))}${event('#64d2ff', 'stage.calendar.review', '10:00')}${get('hideDone') ? '' : event('#30d158', 'stage.calendar.milk', '09:00', 'is-done')}</ul>` : ''}${isTodo ? `<ul><li class="p-add">${icon('plus', 9)}${t('Add a to-do…')}</li>${todo('#ff9f0a', 'stage.todo.passport')}${todo('#30d158', 'stage.todo.milk', true)}${todo('#64d2ff', 'stage.todo.call')}</ul>` : ''}</div>`, isCalendar ? 'stage.caption.calendar' : 'stage.caption.todo'];
      },
      'weather.place': () => [430, 128, `<div class="p-weather"><div>${icon('cloudsun', 34, 'stroke-width="1.5"')}<span><b>12°</b><small>${t('weather.city')}</small></span></div>${forecast().hours.slice(1, 6).map(hour => `<span><small>${hour.at}</small>${icon(hour.icon, 16)}<em>${hour.degrees}°</em></span>`).join('')}</div>`, 'stage.caption.weather'],
      'weather.alerts': () => get('weatherAlerts') ? [316, 62, `<div class="p-row"></div>${line('rainf', t('stage.weather.rain'), '#64b8ff')}`, 'stage.caption.rain'] : [196, 32, '', 'stage.caption.rainOff'],
      sports: () => get('closedScores') ? [344, 34, row('<span class="p-score"><i style="background:#ce1141"></i>TOR <b>98</b></span>', '<span class="p-score"><b>95</b> BOS<i style="background:#1fa35c"></i></span>'), 'stage.caption.sports'] : [196, 32, '', 'stage.caption.sportsOff'],
      shelf: () => get('shelf') ? [430, 128, `<div class="p-shelf"><span>${icon('share', 19)}<small>${t('Quick Share')}</small></span><div class="${get('wideDrop') ? 'is-wide' : ''}">${S.files.map(file => `<span>${icon(file.icon, 26, 'stroke-width="1.4"')}${get('copyOnDrag') ? '<u>+</u>' : ''}<small>${file.name}</small></span>`).join('')}</div></div>`, 'stage.caption.shelf'] : [196, 32, '', 'stage.caption.shelfOff'],
      'battery.mac': () => get('powerNotices') ? [408, 32, row(`<b class="p-word">${t('Charging')}</b>`, battery(true)), 'stage.caption.power'] : [196, 32, '', 'stage.caption.powerOff'],
      'battery.devices': () => get('popOnConnect') ? [316, 62, `<div class="p-row"></div>${line('buds', t('stage.device.connected'), '#fff')}`, 'stage.caption.device'] : [196, 32, '', 'stage.caption.deviceOff'],
      sound: () => {
        if (!get('hud')) return [196, 32, '', 'stage.caption.volumeOff'];
        const bar = `<span class="hud-bar ${get('hudGradient') ? 'is-gradient' : ''} ${get('hudGlow') ? 'is-glowing' : ''} ${get('hudAccent') ? 'is-accent' : ''}" style="--part:65%"><i></i></span>${get('hudPercent') ? '<small class="hud-number">65%</small>' : ''}`;
        return get('hudInline') ? [430, 32, `<div class="p-row"><span class="hud-word">${icon('speakerf', 13)}${t('Volume')}</span><span style="width:100px">${bar}</span></div>`, 'stage.caption.volume'] : [268, 62, `<div class="p-row"></div><div class="p-line is-hud">${icon('speakerf', 14)}${bar}</div>`, 'stage.caption.volume'];
      },
      phone: () => [196, 32, '', 'stage.caption.phone', { front: `<div class="p-phone"><b>${clock(new Date())}</b><span><i style="--part:66%"></i><i style="--part:39%"></i></span></div>` }],
      app: () => [196, 32, '', 'stage.caption.menuBar', { front: `<div class="p-menubar">${get('menuIcon') ? icon('spark', 16) : ''}${icon('wifi', 17)}${icon('battery', 19)}<span>${clock(new Date())}</span></div>` }],
      about: () => [392, 118, '<div class="p-about"><b>kxisland</b><small>2.7.3-kx.23.2</small></div>', 'stage.caption.about'],
    };
    return (scenes[key.endsWith('.') ? key.slice(0, -1).replace('start', 'behaviour') : key.replace('music.controls', 'music.look')])();
  }
}
