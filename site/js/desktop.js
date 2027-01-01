// The make-believe Mac around the notch: menus, Control Centre, Spotlight, the files on the desktop, and what opens what.
import { t, lang, setLanguage, onLanguage, date, clock } from './i18n.js';
import { icon } from './icons.js';
import { get, set, onSetting, calm } from './store.js';
import { S, song, changed, onChange } from './state.js';
import { scenes, run, play, skip, level, plug, buds } from './scenes.js';
import { battery } from './views.js';
import { wallpapers, Paper } from './wallpapers.js';
import { Dock, appName } from './dock.js';
import { Win, front, stage, onWindows } from './windows.js';
import { animate, spring, glide, fly, celebrate } from './motion.js';
import { desktopFiles, unzipped, rubbish, face, fileName } from './files.js';
import { shots, shotHtml } from './shots.js';
import { eggs, found, count, onEgg } from './eggs.js';
import { escape } from './apps/app.js';
import { Photos } from './apps/photos.js';
import { Finder, Look } from './apps/finder.js';
import { Notes } from './apps/notes.js';
import { Terminal } from './apps/terminal.js';
import { Music } from './apps/music.js';
import { Calendar } from './apps/calendar.js';
import { Mail } from './apps/mail.js';
import { Chat } from './apps/chat.js';
import { Browser } from './apps/browser.js';
import { Code } from './apps/code.js';

const $ = (selector, root = document) => root.querySelector(selector);
export const links = { github: 'https://github.com/LB21321610/kxisland', download: 'https://github.com/LB21321610/kxisland/releases/latest', report: 'https://github.com/LB21321610/kxisland/issues' };
const visit = url => window.open(url, '_blank', 'noopener');

/** Changes `element` into what `html` says, and leaves alone what is the same: so switches slide instead of being drawn anew. */
function patch(element, html) {
  const goal = element.cloneNode(false);
  goal.innerHTML = html;
  const go = (old, fresh) => {
    if (old.nodeName !== fresh.nodeName || old.childNodes.length !== fresh.childNodes.length) { old.replaceWith(fresh); return; }
    if (old.nodeType === 3) { if (old.data !== fresh.data) old.data = fresh.data; return; }
    if (old.nodeType === 1) {
      for (const { name, value } of [...fresh.attributes]) if (old.getAttribute(name) !== value) old.setAttribute(name, value);
      for (const { name } of [...old.attributes]) if (!fresh.hasAttribute(name)) old.removeAttribute(name);
      if (old.matches('input')) old.value = fresh.value;
    }
    const pairs = [...fresh.childNodes];
    [...old.childNodes].forEach((child, index) => go(child, pairs[index]));
  };
  if (element.childNodes.length !== goal.childNodes.length) element.innerHTML = html; else { const pairs = [...goal.childNodes]; [...element.childNodes].forEach((child, index) => go(child, pairs[index])); }
}

/** Takes `element` away at once, and lets a copy of it fade. */
function fade(element, frames = [{ opacity: 1 }, { opacity: 0 }], duration = 150) {
  if (element.hidden) return;
  if (!calm.matches) {
    const copy = element.cloneNode(true);
    copy.inert = true;
    copy.classList.add('is-leaving');
    element.after(copy);
    animate(copy, frames, { duration, easing: 'ease-out', fill: 'forwards' }).onfinish = () => copy.remove();
  }
  element.hidden = true;
}

const cheat = ['ArrowUp', 'ArrowUp', 'ArrowDown', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'ArrowLeft', 'ArrowRight', 'b', 'a'];

export class Desktop {
  constructor({ notch, settings }) {
    Object.assign(this, { notch, settings });
    this.control = { wifi: true, bluetooth: true, airdrop: true, focus: false, stage: false, mirroring: false };
    this.isDark = matchMedia('(prefers-color-scheme: dark)').matches;
    this.paper = 0;
    this.links = links;
    this.wall = new Paper($('.desk'), isNight => { this.isDark = isNight; this.paint(); });
    this.wall.show(0);
    this.paint();
    S.files = [...desktopFiles];
    S.trash = rubbish();
    this.dock = new Dock($('.dock'), name => this.launch(name));
    this.buildWindow();
    this.apps = {
      files: new Finder(this, 'files', 'desktop'), browser: new Browser(this), mail: new Mail(this), chat: new Chat(this), photos: new Photos(this), calendar: new Calendar(this),
      notes: new Notes(this), music: new Music(this), terminal: new Terminal(this), code: new Code(this), trash: new Finder(this, 'trash', 'trash'),
    };
    this.look = new Look(this);
    this.buildFiles();
    this.menus();
    this.desk();
    this.renderAll();
    onLanguage(() => this.renderAll());
    onChange(() => this.renderLive());
    onSetting(() => this.renderLive());
    onWindows(() => this.renderLive());
    onEgg(() => this.renderEggs());
    setInterval(() => this.renderLive(), 15000);
    notch.wantsSettings = () => this.openSettings();
    notch.takesFile = (id, event, element) => this.dragFile(id, event, element);
    notch.buddy.onDizzy = () => found('dizzy');
    this.arrive();
  }

  /** The first second: everything takes its place. */
  arrive() {
    const late = (selector, from, delay, motion = spring(0.6, 0.82)) => { const element = $(selector); if (element.offsetWidth) animate(element, [{ translate: from }, { translate: '0 0' }], { ...motion, delay, fill: 'backwards' }); };
    late('.menubar', '0 -100%', 60);
    late('.dock', '0 140%', 160);
    late('.panel', '120% 0', 320);
    [...document.querySelectorAll('.file')].forEach((file, index) => animate(file, [{ opacity: 0, transform: 'scale(.5)' }, { opacity: 1, transform: 'none' }], { ...spring(0.44, 0.7), delay: 420 + index * 60, fill: 'backwards' }));
  }

  freeWidth() { return innerWidth - ($('.panel').hidden ? 32 : 322); }

  paint() {
    document.documentElement.dataset.theme = this.isDark ? 'dark' : 'light';
    document.documentElement.style.setProperty('--wallpaper', `url("${wallpapers[this.paper]}")`);
    document.documentElement.dataset.paper = this.paper;
  }

  renderAll() {
    document.title = t('demo.title');
    this.dock.rename();
    this.renderFiles();
    this.renderPanel();
    this.closeMenu();
    this.renderLive();
  }

  renderLive() {
    const first = front();
    const words = ['file', 'edit', 'view', 'window', 'help'].map(name => `<button type="button" class="word" data-menu="${name}">${t(`menu.${name}`)}</button>`).join('');
    this.write($('.menubar-left'), `<button type="button" class="word mark" data-menu="main" aria-label="kxisland"><svg viewBox="0 0 24 24" width="17" height="17" aria-hidden="true"><path d="M3 5h18v6a8 8 0 0 1-8 8h-2a8 8 0 0 1-8-8z" fill="currentColor"/><circle cx="9" cy="10" r="2.600" fill="var(--bar-hole)"/><circle cx="15.500" cy="10" r="2" fill="var(--bar-hole)"/></svg></button><button type="button" class="word is-name" data-menu="app">${first ? first === this.win ? 'kxisland' : appName(first.app) : t('menu.desktop')}</button>${words}`);
    const now = new Date(), tool = (menu, label, inner) => `<button type="button" class="word is-icon" data-menu="${menu}" aria-label="${label}" title="${label}">${inner}</button>`;
    this.write($('.menubar-right'), `${get('menuIcon') ? tool('kxisland', 'kxisland', icon('spark', 15)) : ''}${this.control.focus ? `<span class="word is-icon" title="${t('control.focus')}"><svg viewBox="0 0 24 24" width="14" height="14" fill="currentColor"><path d="M20 14.500A8.500 8.500 0 0 1 9.500 4a8.500 8.500 0 1 0 10.500 10.500z"/></svg></span>` : ''}
      <button type="button" class="word is-icon is-language" data-do="language" aria-label="${t('bar.language')}" title="${t('bar.language')}">${lang === 'zh' ? '拼' : 'EN'}</button>${tool('battery', t('bar.battery'), battery())}${tool('wifi', t('control.wifi'), `<span class="${this.control.wifi ? '' : 'is-off'}">${icon('wifi', 17)}</span>`)}${tool('spotlight', t('bar.search'), icon('search', 15))}${tool('control', t('bar.control'), '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="3" y="4" width="18" height="6.500" rx="3.250"/><rect x="3" y="13.500" width="18" height="6.500" rx="3.250"/><circle cx="6.500" cy="7.250" r="1.600" fill="currentColor"/><circle cx="17.500" cy="16.750" r="1.600" fill="currentColor"/></svg>')}
      <button type="button" class="word is-clock" data-do="calendar">${date(now, { month: 'short', day: 'numeric', weekday: 'short' })}&ensp;${clock(now)}</button>`);
    this.dock.newDay();
    this.dock.icon('kxisland').classList.add('is-running');
    for (const [name, { win }] of Object.entries({ ...this.apps, settings: this })) this.dock.icon(name).classList.toggle('is-running', win.isOpen && name !== 'trash');
    this.dock.icon('trash').classList.toggle('is-full', S.trash.length > 0 || S.files.some(file => file.isInTrash));
    $('.panel').querySelectorAll('[data-scene]').forEach(button => {
      const scene = scenes.find(one => one.id === button.dataset.scene);
      if (scene.isOn) button.setAttribute('aria-pressed', scene.isOn());
      button.disabled = !!scene.needsBuddy && !get('buddy');
    });
    $('.dim').style.opacity = (1 - S.brightness) * 0.72;
    if (this.openMenu?.name === 'control') this.renderControl();
    $('.files').querySelectorAll('.file').forEach(file => { const { isOnShelf, isInTrash, isGone } = S.files.find(one => one.id === file.dataset.id); file.hidden = !!(isOnShelf || isInTrash || isGone); });
  }

  write(element, html) { if (element.written !== html) { element.innerHTML = html; element.written = html; if (this.openMenu) $(`[data-menu="${this.openMenu.name}"]`, element)?.classList.add('is-open'); } }

  // Panel

  renderPanel() {
    const groups = [...new Set(scenes.map(scene => scene.group))];
    $('.panel').innerHTML = `<div class="panel-intro"><h1>${t('phone.title')}</h1><p>${t('phone.text')}</p></div><div class="panel-top" data-panel-move><b>${t('panel.title')}</b><button type="button" class="panel-close" data-do="hidePanel" aria-label="${t('panel.close')}" title="${t('panel.close')}">${icon('cross', 13)}</button></div>
      ${groups.map(group => `<section><h2>${t(group)}</h2><div>${scenes.filter(scene => scene.group === group).map(scene => `<button type="button" class="scene" data-scene="${scene.id}">${icon(scene.icon, 15)}<span>${t(`scene.${scene.id}`)}</span><i></i></button>`).join('')}</div></section>`).join('')}
      <button type="button" class="panel-eggs" data-do="eggs"></button><a class="panel-get" href="${links.download}" target="_blank" rel="noopener">${icon('download', 15)}${t('panel.download')}</a><p class="panel-note">${t('panel.note')} <button type="button" data-do="language">${t('bar.language')}</button></p>`;
    this.renderEggs();
  }

  renderEggs() {
    const line = $('.panel-eggs');
    line.innerHTML = `${icon('spark', 13)}<span>${t('egg.line')}</span><b>${count()}/${eggs.length}</b><i><u style="transform:scaleX(${count() / eggs.length})"></u></i>`;
  }

  runScene(id) {
    if (id === 'swap') this.notch.swapCharacter();
    else if (id === 'act') this.notch.showAct();
    else run(id);
  }

  // Apps

  launch(name) {
    if (name === 'kxisland') {
      this.dock.bounce(name);
      // It stays open long enough to get there with the pointer.
      this.notch.open(null, true);
      clearTimeout(this.opening);
      this.opening = setTimeout(() => { if (!S.request) this.notch.release(); }, 5000);
      return;
    }
    const { win } = name === 'settings' ? this : this.apps[name];
    if (!win.isOpen) this.dock.bounce(name, 2);
    if (name === 'settings') this.openSettings(); else this.apps[name].open();
  }

  // The Settings window

  buildWindow() {
    const element = $('.window');
    this.settings.mount(element);
    this.win = new Win({ app: 'settings', dock: this.dock, element, title: () => 'kxisland', width: 860, height: 700, least: [640, 420], free: () => this.freeWidth() });
    this.win.onClose = () => this.settings.hide();
  }

  openSettings(page, row) {
    if (page) this.settings.go(page, row);
    if (S.isOpen) this.notch.close();
    if (!this.win.isOpen) this.settings.show();
    this.win.open();
  }

  // Files

  buildFiles() {
    const holder = $('.files');
    holder.addEventListener('pointerdown', event => {
      const file = event.target.closest('.file');
      if (!file || event.button) return;
      file.focus({ preventScroll: true });
      if (!file.matches('.is-selected')) this.select([file]);
      this.dragFile(file.dataset.id, event, file);
    });
    const open = element => this.openFile(S.files.find(one => one.id === element.dataset.id), $('span', element));
    holder.addEventListener('dblclick', event => { const file = event.target.closest('.file'); if (file) open(file); });
    holder.addEventListener('keydown', event => { const file = event.target.closest('.file'); if (file && (event.key === 'Enter' || event.key === ' ')) { event.preventDefault(); open(file); } });
  }

  /** The place of the number-th file: down the left side, then the next column. */
  slot(number) { const rows = Math.max(1, Math.floor((innerHeight - 150) / 96)); return { left: 20 + Math.floor(number / rows) * 96, top: 52 + number % rows * 96 }; }

  renderFiles() {
    $('.files').innerHTML = S.files.map((file, index) => {
      const { left, top } = file.at ?? this.slot(index);
      return `<div class="file" data-id="${file.id}" data-key="${file.id}" tabindex="0" style="left:${left}px;top:${top}px"><span>${face(file)}</span><b>${escape(fileName(file))}</b></div>`;
    }).join('');
  }

  /** A new one on the desktop, with a little jump. */
  addFile(file) {
    const selected = [...document.querySelectorAll('.file.is-selected')].map(one => one.dataset.id);
    S.files.push(file);
    this.renderFiles();
    const element = $(`.file[data-id="${file.id}"]`);
    this.select([...document.querySelectorAll('.file')].filter(one => selected.includes(one.dataset.id)));
    animate(element, [{ transform: 'scale(.2)', opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.46, 0.55));
    changed();
  }

  openFile(file, from) {
    if (file.kind === 'folder') return this.apps.files.openFolder(file, from.getBoundingClientRect());
    if (file.kind === 'zip') return this.unzip(file, from);
    this.look.show(file, from);
    if (file.egg) { found(file.egg); if (S.isOpen) this.notch.close(); setTimeout(() => this.notch.buddy.perform('bungee'), 500); }
  }

  unzip(file, from) {
    const old = S.files.find(one => one.id === unzipped.id);
    if (file.isBusy) return;
    file.isBusy = true;
    from.classList.add('is-busy');
    animate(from, [0, -4, 4, -3, 3, -2, 2, 0].map(turn => ({ transform: `rotate(${turn}deg)` })), { duration: 900 });
    setTimeout(() => {
      from.classList.remove('is-busy');
      file.isBusy = false;
      if (!old) this.addFile(unzipped);
      else { Object.assign(old, { isGone: false, isInTrash: false, isOnShelf: false }); changed(); animate($(`.file[data-id="${old.id}"]`), [{ transform: 'scale(1.25)' }, { transform: 'none' }], spring(0.4, 0.45)); }
    }, 900);
  }

  newFolder(at) {
    this.folders = (this.folders ?? 0) + 1;
    const number = this.folders > 1 ? ` ${this.folders}` : '';
    this.addFile({ id: `folder-${this.folders}`, kind: 'folder', name: [`untitled folder${number}`, `未命名文件夹${number}`], files: [], at: at && { left: at.x - 44, top: at.y - 30 } });
  }

  select(files) { $('.files').querySelectorAll('.file').forEach(file => file.classList.toggle('is-selected', files.includes(file))); }

  /** From the desktop into the notch, or out of its shelf again. */
  dragFile(id, event, element) {
    event.preventDefault();
    const file = S.files.find(one => one.id === id), isFromShelf = file.isOnShelf, home = $(`.file[data-id="${id}"]`), box = element.getBoundingClientRect();
    const offset = isFromShelf ? { x: 44, y: 30 } : { x: event.clientX - box.left, y: event.clientY - box.top }, start = { x: event.clientX, y: event.clientY };
    let ghost = null, timer, isOverBin = false, place;
    // A little below the notch counts too: in a browser the pointer cannot be pushed against the edge of the screen.
    const overNotch = at => this.notch.contains(at.clientX, Math.max(0, at.clientY - (S.isOpen ? 0 : 26))) || (get('wideDrop') && at.clientY < 90 && Math.abs(at.clientX - innerWidth / 2) < 260);
    const bin = this.dock.icon('trash'), binBox = bin.getBoundingClientRect();
    const move = at => {
      if (!ghost) {
        if (Math.hypot(at.clientX - start.x, at.clientY - start.y) < 4) return;
        ghost = home.cloneNode(true);
        ghost.hidden = false;
        ghost.classList.add('is-ghost');
        document.body.append(ghost);
        animate(ghost.firstChild, [{ transform: 'none' }, { transform: 'scale(1.1) rotate(-2deg)' }], { ...spring(0.34, 0.6), fill: 'forwards' });
        if (!isFromShelf) home.style.opacity = 0.35;
        this.notch.drag = 'file';
      }
      place = { left: at.clientX - offset.x, top: at.clientY - offset.y };
      ghost.style.translate = `${place.left}px ${place.top}px`;
      const isBin = Math.abs(at.clientX - binBox.left - binBox.width / 2) < 40 && at.clientY > binBox.top - 20;
      if (isBin !== isOverBin) { isOverBin = isBin; bin.classList.toggle('is-target', isBin); }
      const isOver = get('shelf') && overNotch(at);
      if (isOver !== S.dropping) {
        S.dropping = isOver;
        // A file over the notch opens the shelf by itself.
        if (isOver && !isFromShelf) { clearTimeout(timer); this.notch.open('shelf', true); } else changed();
      }
    };
    const end = () => {
      removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end);
      this.notch.drag = null;
      home.style.opacity = '';
      bin.classList.remove('is-target');
      if (!ghost) return;
      const isOver = S.dropping;
      S.dropping = false;
      if (isOver || isOverBin) animate(ghost, [{ transform: 'none', opacity: 0.9 }, { transform: `translateY(${isOver ? -14 : 26}px) scale(.3)`, opacity: 0 }], { duration: 200, easing: 'ease-in' }).onfinish = () => ghost.remove(); else ghost.remove();
      if (isOver) file.isOnShelf = true;
      else if (isOverBin) { Object.assign(file, { isInTrash: true, isOnShelf: false }); this.dock.gulp('trash'); }
      else {
        if (isFromShelf && get('copyOnDrag') && !get('removeAfterDrag')) { /* the shelf keeps its own */ } else file.isOnShelf = false;
        file.at = { left: Math.min(innerWidth - 92, Math.max(4, place.left)), top: Math.min(innerHeight - 180, Math.max(36, place.top)) };
        home.style.left = `${file.at.left}px`;
        home.style.top = `${file.at.top}px`;
        animate(home.firstChild, [{ transform: 'scale(1.1) rotate(-2deg)' }, { transform: 'none' }], spring(0.36, 0.5));
      }
      if (this.notch.isHeld) { this.notch.isHovered = isOver; timer = setTimeout(() => this.notch.release(), isOver ? 1400 : 200); }
      changed();
    };
    addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
  }

  tidy() {
    glide(() => document.querySelectorAll('.files .file:not([hidden])'), () => {
      S.files.forEach(file => { Object.assign(file, { isOnShelf: false, isInTrash: false, isGone: false }); delete file.at; });
      this.renderFiles();
    }, spring(0.55, 0.72));
    changed();
  }

  // The bare desktop: a selection frame, and the menu of the second button

  desk() {
    const desk = $('.desk');
    desk.addEventListener('pointerdown', event => {
      if (event.target.matches('.sun, .sun *, .bubble-ball') || event.pointerType === 'touch') return;
      if (this.control.stage) stage(true, true);
      document.activeElement?.blur?.();
      this.select([]);
      if (event.button) return;
      const frame = $('.marquee'), start = { x: event.clientX, y: event.clientY };
      const move = at => {
        const left = Math.min(at.clientX, start.x), top = Math.min(at.clientY, start.y), width = Math.abs(at.clientX - start.x), height = Math.abs(at.clientY - start.y);
        frame.hidden = false;
        Object.assign(frame.style, { left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` });
        this.select([...document.querySelectorAll('.files .file')].filter(file => { const box = file.getBoundingClientRect(); return box.width && box.left < left + width && box.right > left && box.top < top + height && box.bottom > top; }));
      };
      const end = () => { frame.hidden = true; removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end); };
      addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
    });
    addEventListener('contextmenu', event => {
      if (event.target.closest('input, .talk, a')) return;
      event.preventDefault();
      if (event.target.closest('.notch')) return this.showMenu('context', [[t('Settings'), () => this.openSettings()]], { x: event.clientX, y: event.clientY });
      if (event.target.closest('.desk, .files')) this.showMenu('context', this.lists({ x: event.clientX, y: event.clientY }).desk, { x: event.clientX, y: event.clientY });
    });
    const panel = $('.panel');
    panel.addEventListener('click', event => { const scene = event.target.closest('[data-scene]'); if (scene) this.runScene(scene.dataset.scene); });
    panel.addEventListener('pointerdown', event => {
      if (!event.target.closest('[data-panel-move]') || event.target.closest('button')) return;
      event.preventDefault();
      const box = panel.getBoundingClientRect(), x = event.clientX - box.left, y = event.clientY - box.top;
      const move = at => { panel.style.right = 'auto'; panel.style.left = `${Math.min(innerWidth - 80, Math.max(80 - box.width, at.clientX - x))}px`; panel.style.top = `${Math.min(innerHeight - 80, Math.max(36, at.clientY - y))}px`; };
      const end = () => { removeEventListener('pointermove', move); removeEventListener('pointerup', end); };
      addEventListener('pointermove', move); addEventListener('pointerup', end);
    });
  }

  // Menus

  lists(at) {
    const first = front(), chosen = $('.file.is-selected'), no = label => [label, null];
    return {
      main: [[t('menu.about'), () => this.openSettings('about')], '-', [t('menu.settings'), () => this.openSettings()], [t('menu.openNotch'), () => this.notch.open(null, false)], '-', [t('menu.download'), () => visit(links.download)], [t('menu.github'), () => visit(links.github)]],
      app: [[t('menu.about'), () => this.openSettings('about')], [t('menu.settings'), () => this.openSettings()]],
      file: [[t('menu.newFolder'), () => this.newFolder()], [t('menu.open'), chosen ? () => this.openFile(S.files.find(one => one.id === chosen.dataset.id), $('span', chosen)) : null], '-', [t('menu.close'), first ? () => first.close() : null]],
      edit: [no(t('menu.undo')), '-', no(t('menu.copy')), no(t('menu.paste'))],
      view: [[t('menu.scenes'), $('.panel').hidden ? () => { $('.panel').hidden = false; } : null], [t('menu.tidy'), () => this.tidy()], [t('menu.wallpaper'), () => this.nextPaper()]],
      window: [[t('menu.minimise'), first ? () => first.minimise() : null], [t('menu.zoom'), first ? () => first.zoom() : null]],
      help: [[t('menu.github'), () => visit(links.github)], [t('menu.report'), () => visit(links.report)]],
      desk: [[t('menu.newFolder'), () => this.newFolder(at)], '-', [t('menu.wallpaper'), () => this.nextPaper()], [t('menu.tidy'), () => this.tidy()], [t('menu.scenes'), $('.panel').hidden ? () => { $('.panel').hidden = false; } : null], '-', [t('menu.settings'), () => this.openSettings()]],
      kxisland: [[t('menu.settings'), () => this.openSettings()], [t('menu.openNotch'), () => this.notch.open()]],
      battery: [`<b>${t('bar.battery')}</b><span>${S.battery}%</span>`, `<small>${t(S.isCharging ? 'bar.source.power' : 'bar.source.battery')}</small>`, '-', [t(S.isCharging ? 'bar.unplug' : 'bar.plug'), () => plug()], [t('menu.settings'), () => this.openSettings('battery')]],
      wifi: [`<b>${t('control.wifi')}</b><button type="button" class="switch" role="switch" aria-checked="${this.control.wifi}" aria-label="${t('control.wifi')}" data-control="wifi"><i></i></button>`, ...(this.control.wifi ? ['-', `<span class="network is-on">${icon('wifi', 14)}</span><span class="grow">${t('bar.network')}</span>${icon('check', 13)}`, `<small>${t('bar.other')}</small>`, ...['bar.network.2', 'bar.network.3'].map(name => `<span class="network">${icon('wifi', 14)}</span><span class="grow">${t(name)}</span>`)] : [])],
    };
  }

  menus() {
    const bar = $('.menubar');
    const open = button => {
      const name = button.dataset.menu, box = button.getBoundingClientRect();
      if (name === 'spotlight') { this.closeMenu(); this.openSpotlight(); return; }
      const isRight = !!button.closest('.menubar-right'), place = isRight ? { right: Math.max(8, innerWidth - box.right - 6), y: 36 } : { x: box.left, y: 34 };
      if (name === 'control') { this.showMenu(name, null, { right: 8, y: 38 }); this.renderControl(); } else this.showMenu(name, this.lists()[name], place);
      button.classList.add('is-open');
    };
    bar.addEventListener('pointerdown', event => {
      const button = event.target.closest('[data-menu]');
      if (!button) return;
      event.stopPropagation();
      const wasOpen = this.openMenu?.name === button.dataset.menu;
      this.closeMenu();
      if (!wasOpen) open(button);
    });
    // The keyboard has no pointerdown.
    bar.addEventListener('click', event => { const button = event.target.closest('[data-menu]'); if (button && event.detail === 0) { this.closeMenu(); open(button); $('.menu button:not(:disabled)')?.focus(); } });
    bar.addEventListener('pointerover', event => {
      const button = event.target.closest('.menubar-left [data-menu]');
      if (button && this.openMenu?.isWord && this.openMenu.name !== button.dataset.menu) { this.closeMenu(); open(button); }
    });
    addEventListener('pointerdown', event => {
      if (!event.target.closest('.menu')) this.closeMenu();
      if (!event.target.closest('.spotlight')) this.closeSpotlight();
    });
    document.addEventListener('click', event => {
      const action = event.target.closest('[data-do]')?.dataset.do;
      if (action === 'language') setLanguage(lang === 'zh' ? 'en' : 'zh');
      if (action === 'hidePanel') fade($('.panel'), [{ opacity: 1, transform: 'none' }, { opacity: 0, transform: 'translateX(60px) scale(.96)' }], 200);
      if (action === 'calendar') this.launch('calendar');
      if (action === 'eggs') { this.apps.notes.at = 'eggs'; if (this.apps.notes.win.isOpen) this.apps.notes.draw(); this.launch('notes'); }
      const control = event.target.closest('[data-control]')?.dataset.control;
      if (control) this.toggleControl(control);
    });
    let typed = 0;
    addEventListener('keydown', event => {
      typed = event.key === cheat[typed] ? typed + 1 : event.key === cheat[0] ? 1 : 0;
      if (typed === cheat.length) { typed = 0; celebrate('eyes'); this.notch.buddy.perform('dizzy'); found('code'); }
      if (event.key === 'Escape' && (this.openMenu || !$('.spotlight').hidden)) { event.preventDefault(); this.closeMenu(); this.closeSpotlight(); }
      if ((event.ctrlKey || event.metaKey) && event.code === 'Space') { event.preventDefault(); $('.spotlight').hidden ? this.openSpotlight() : this.closeSpotlight(); }
      if (this.openMenu && ['ArrowDown', 'ArrowUp'].includes(event.key)) {
        event.preventDefault();
        const items = [...document.querySelectorAll('.menu button:not(:disabled)')], at = items.indexOf(document.activeElement);
        items.at((at + (event.key === 'ArrowDown' ? 1 : -1)) % items.length)?.focus();
      }
    }, true);
  }

  showMenu(name, items, place) {
    this.closeMenu(true);
    const menu = $('.menu');
    menu.hidden = false;
    menu.className = `menu ${name === 'control' ? 'is-control' : ''}`;
    menu.style.transformOrigin = place.right === undefined ? '0 0' : '100% 0';
    if (name !== 'control') animate(menu, [{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], spring(0.24, 0.9));
    if (items) {
      menu.innerHTML = items.map((item, index) => item === '-' ? '<hr>' : typeof item === 'string' ? `<div class="menu-text">${item}</div>` : `<button type="button" data-item="${index}" ${item[1] ? '' : 'disabled'}>${item[0]}</button>`).join('');
      menu.onclick = event => {
        const button = event.target.closest('[data-item]');
        if (!button) return;
        const call = items[button.dataset.item][1];
        menu.onclick = null;
        // The chosen line blinks once before the menu goes.
        button.classList.add('is-blinking');
        setTimeout(() => { this.closeMenu(); call(); }, calm.matches ? 0 : 130);
      };
    }
    Object.assign(menu.style, { left: place.right === undefined ? `${Math.min(place.x, innerWidth - 230)}px` : 'auto', right: place.right === undefined ? 'auto' : `${place.right}px`, top: `${Math.min(place.y, innerHeight - (items ? 30 + items.length * 26 : 0))}px` });
    this.openMenu = { name, isWord: ['main', 'app', 'file', 'edit', 'view', 'window', 'help'].includes(name) };
  }

  closeMenu(isAtOnce = false) {
    if (!this.openMenu) return;
    if (isAtOnce) $('.menu').hidden = true; else fade($('.menu'));
    $('.menu').onclick = null;
    $('.menu').written = null;
    document.querySelectorAll('.menubar .is-open').forEach(button => button.classList.remove('is-open'));
    this.openMenu = null;
  }

  nextPaper(number = (this.paper + 1) % wallpapers.length) { if (number === this.paper) return; this.paper = number; this.wall.show(number); this.paint(); }

  // Control Centre

  renderControl() {
    const menu = $('.menu');
    if (this.isSliding) return;
    const { wifi, bluetooth, airdrop, focus, stage, mirroring } = this.control, { isShown, isPlaying } = S.music;
    const pill = (name, symbol, label, note, isOn) => `<button type="button" class="pill-control ${isOn ? 'is-on' : ''}" data-control="${name}" aria-pressed="${isOn}"><i>${symbol}</i><span><b>${label}</b>${note ? `<small>${note}</small>` : ''}</span></button>`;
    const round = (name, symbol, label, isOn) => `<button type="button" class="round-control ${isOn ? 'is-on' : ''}" data-control="${name}" aria-pressed="${isOn}" aria-label="${label}" title="${label}">${symbol}</button>`;
    const slider = (name, label, value, symbol) => `<div class="slide-control"><b>${label}</b><label>${symbol}<input type="range" min="0" max="100" value="${Math.round(value * 100)}" data-slide="${name}" aria-label="${label}" style="--part:${Math.round(value * 100)}%"></label></div>`;
    const draw = (inner, size = 21) => `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${inner}</svg>`;
    const html = `<div class="control">
      ${pill('wifi', icon('wifi', 21), t('control.wifi'), wifi ? t('bar.network') : t('control.off'), wifi)}
      <div class="now-control">${isShown ? `<img src="${song().art}" alt="">` : '<i class="no-art"></i>'}<b>${isShown ? t(song().title) : t('control.idle')}</b>${isShown ? `<small>${t(song().by)}</small>` : ''}<div>
        ${[['previous', t('Previous')], [isPlaying ? 'pause' : 'play', t('Play/Pause')], ['next', t('Next')]].map(([name, label]) => `<button type="button" data-control="${name}" aria-label="${label}">${icon(name, name === 'play' || name === 'pause' ? 27 : 21)}</button>`).join('')}</div></div>
      ${pill('bluetooth', draw('<path d="M7 7.500l10 9L12 21V3l5 4.500-10 9"/>'), t('control.bluetooth'), t(bluetooth ? 'control.on' : 'control.off'), bluetooth)}
      ${pill('airdrop', draw('<path d="M8 20a9 9 0 1 1 8 0M9.600 16.300a5 5 0 1 1 4.800 0"/><circle cx="12" cy="12" r="1.400" fill="currentColor"/><path d="M12 14.500 9 21h6z" fill="currentColor" stroke="none"/>'), t('control.airdrop'), t(airdrop ? 'control.contacts' : 'control.off'), airdrop)}
      <div class="rounds">${round('stage', draw('<rect x="9" y="5" width="12.500" height="14" rx="3"/><path d="M4 6.500v1M4 11.500v1M4 16.500v1" stroke-width="3"/>', 25), t('control.stage'), stage)}${round('mirroring', draw('<path d="M7 15H5.500A2.500 2.500 0 0 1 3 12.500v-6A2.500 2.500 0 0 1 5.500 4h9A2.500 2.500 0 0 1 17 6.500V8"/><rect x="7" y="8" width="14" height="11.500" rx="2.500"/>', 25), t('control.mirror'), mirroring)}</div>
      <div class="rounds">${round('dark', draw('<circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16v-4a4 4 0 0 0 0-8z" fill="currentColor"/><path d="M12 8a4 4 0 0 0 0 8z" fill="currentColor" stroke="none"/>', 25), t('control.dark'), this.isDark)}${round('shot', draw('<path d="M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2"/><path d="M7.500 10h2l1-1.500h3l1 1.500h2v6h-9z" fill="currentColor"/><circle cx="12" cy="12.800" r="1.600" fill="var(--hole)" stroke="none"/>', 25), t('control.shot'), false)}</div>
      ${pill('focus', '<svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor" aria-hidden="true"><path d="M20 14.500A8.500 8.500 0 0 1 9.500 4a8.500 8.500 0 1 0 10.500 10.500z"/></svg>', t('control.focus'), '', focus)}
      ${slider('brightness', t('control.display'), S.brightness, icon('sun', 15))}${slider('volume', t('control.sound'), S.level, icon('speakerf', 15))}</div>`;
    if (menu.written === html) return;
    const isFresh = !menu.querySelector('.control');
    if (isFresh) menu.innerHTML = html; else patch(menu, html);
    menu.written = html;
    if (isFresh) menu.querySelectorAll('[data-slide]').forEach(input => {
      input.addEventListener('input', () => { this.isSliding = true; input.style.setProperty('--part', `${input.value}%`); level(input.dataset.slide, input.value / 100); });
      input.addEventListener('change', () => { this.isSliding = false; });
    });
  }

  toggleControl(name) {
    const acts = {
      previous: () => skip(-1), next: () => skip(1), play: () => play(true), pause: () => play(false),
      dark: () => { this.isDark = !this.isDark; this.paint(); },
      shot: () => { this.closeMenu(); this.shoot(); },
    };
    if (acts[name]) acts[name]();
    else {
      this.control[name] = !this.control[name];
      if (name === 'bluetooth' && this.control.bluetooth) buds();
      if (name === 'stage') stage(this.control.stage);
      if (name === 'wifi' && this.openMenu?.name === 'wifi') { const right = parseFloat($('.menu').style.right); this.showMenu('wifi', this.lists().wifi, { right, y: 36 }); }
    }
    changed();
  }

  /** The picture shrinks into the corner, waits there to be clicked, and is then a file like any other. */
  shoot() {
    const thumb = $('.thumb'), paper = this.paper;
    setTimeout(() => {
      const now = new Date(), number = this.shotCount = (this.shotCount ?? 0) + 1, name = clock(now).replace(':', '.');
      const notch = `data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 250"><path d="M154 0h92q-3 0-3 3v2q0 5-5 5h-76q-5 0-5-5V3q0-3-3-3z"/><rect x="104" y="230" width="192" height="17" rx="6" fill="#fff" opacity=".5"/></svg>')}`;
      const one = { id: `screen-${number}`, file: name, days: 0, size: [400, 250], album: 'shots', title: ['Screenshot', '截屏'], place: [name, name], bg: wallpapers[paper], front: notch };
      shots.push(one);
      const file = { id: one.id, kind: 'photo', shot: one.id, name: [`Screenshot ${name}.png`, `截屏 ${name}.png`] };
      animate($('.flash'), [{ opacity: 0.85 }, { opacity: 0 }], { duration: 420, easing: 'ease-out' });
      thumb.innerHTML = shotHtml(one);
      thumb.hidden = false;
      fly(thumb, { left: 0, top: 0, width: innerWidth, height: innerHeight }, spring(0.55, 0.86));
      clearTimeout(this.filing);
      const go = () => { if (thumb.hidden) return; fade(thumb, [{ transform: 'none' }, { transform: 'translateX(130%)' }], 260); this.addFile(file); };
      thumb.onclick = () => { clearTimeout(this.filing); this.look.show(file, thumb); go(); };
      this.filing = setTimeout(go, 4200);
    }, 200);
  }

  // Spotlight

  openSpotlight() {
    const box = $('.spotlight');
    if (!box.hidden) return;
    box.hidden = false;
    box.innerHTML = `<label>${icon('search', 20)}<input type="text" autocomplete="off" spellcheck="false" placeholder="${t('spot.placeholder')}" aria-label="${t('spot.placeholder')}"></label><div class="spot-list"></div>`;
    const input = $('input', box), list = $('.spot-list', box);
    let hits = [], at = 0;
    const all = [
      ...Object.keys(this.apps).map(name => ({ app: name, title: appName(name), kind: t('spot.app'), words: name, run: () => this.launch(name) })),
      ...scenes.map(scene => ({ icon: scene.icon, title: t(`scene.${scene.id}`), kind: t('spot.scene'), run: () => this.runScene(scene.id) })),
      ...this.settings.entries().map(entry => ({ icon: 'gear', title: entry.title, kind: `${t('spot.setting')} › ${entry.place}`, words: entry.words, run: () => this.openSettings(entry.page, entry) })),
    ];
    const show = () => {
      const tall = list.offsetHeight, words = input.value.trim().toLowerCase();
      // The box grows and shrinks with what is found.
      queueMicrotask(() => { if (tall && tall !== list.offsetHeight) animate(list, [{ height: `${tall}px` }, { height: `${list.offsetHeight}px` }], spring(0.3, 1)); });
      hits = all.filter(one => !words || `${one.title} ${one.kind} ${one.words ?? ''}`.toLowerCase().includes(words)).slice(0, 8);
      at = Math.min(at, Math.max(0, hits.length - 1));
      list.innerHTML = hits.length ? hits.map((one, index) => `<button type="button" data-at="${index}" class="${index === at ? 'is-at' : ''}">${one.app ? `<i class="spot-face">${this.dock.icon(one.app).querySelector('.hop').innerHTML}</i>` : icon(one.icon, 16)}<span>${one.title}</span><small>${one.kind}</small></button>`).join('') : `<p>${t('spot.none')}</p>`;
    };
    const go = () => { const one = hits[at]; if (one) { this.closeSpotlight(); one.run(); } };
    input.addEventListener('input', () => { at = 0; show(); });
    input.addEventListener('keydown', event => {
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') { event.preventDefault(); at = (at + (event.key === 'ArrowDown' ? 1 : -1) + hits.length) % hits.length; show(); }
      if (event.key === 'Enter') go();
    });
    list.onclick = event => { const button = event.target.closest('[data-at]'); if (button) { at = Number(button.dataset.at); go(); } };
    show();
    input.focus();
  }
  closeSpotlight() { fade($('.spotlight'), [{ opacity: 1, transform: 'translateX(-50%)' }, { opacity: 0, transform: 'translateX(-50%) scale(.97)' }]); }
}
