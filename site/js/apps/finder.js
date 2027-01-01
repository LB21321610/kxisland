// Files, and the Trash: folders in folders. And Quick Look, which shows one file.
import { t, say } from '../i18n.js';
import { icon } from '../icons.js';
import { App, side, mark, escape } from './app.js';
import { face, fileName, places } from '../files.js';
import { S, onChange, changed } from '../state.js';
import { shot, shotHtml, live } from '../shots.js';
import { animate, spring } from '../motion.js';
import { found } from '../eggs.js';

export class Finder extends App {
  constructor(desk, app, root) {
    super(desk, { app, title: () => this.title(), width: 720, height: 430, least: [460, 280] });
    this.root = root;
    this.path = [root];
    const { body } = this;
    body.addEventListener('click', event => {
      const place = event.target.closest('[data-side]')?.dataset.side, act = event.target.closest('[data-finder]')?.dataset.finder;
      if (place) return this.go([place], 0);
      if (act === 'back') return this.go(this.path.slice(0, -1), -1);
      if (act === 'empty') return this.empty();
      if (act === 'restore') return this.restore();
      if (event.target.closest('.files-list')) this.choose(event.target.closest('.item'));
    });
    body.addEventListener('dblclick', event => { const item = event.target.closest('.item'); if (item) this.openItem(item); });
    body.addEventListener('keydown', event => {
      const item = event.target.closest('.item');
      if (!item) return;
      if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); this.openItem(item); }
      const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key], next = step > 0 ? item.nextElementSibling : item.previousElementSibling;
      if (step && next) { next.focus(); this.choose(next); }
    });
    onChange(() => { if (this.win.isOpen && this.path.length === 1 && this.written !== this.key()) this.fill(); });
  }

  files() { const last = this.path.at(-1); return typeof last === 'string' ? places.find(([id]) => id === last)[3]() : last.files; }
  title() { const last = this.path.at(-1); return typeof last === 'string' ? t(places.find(([id]) => id === last)[2]) : fileName(last); }
  key() { return this.files().map(file => file.id).join(); }

  draw() {
    const rows = places.filter(([id]) => this.root !== 'trash' || id === 'trash').map(([id, symbol, label]) => ({ id, icon: icon(symbol, 15), label: t(label) }));
    this.body.innerHTML = `${side([t('files.places'), ...rows], this.path[0])}<div class="app-main"><header class="app-bar" data-move><button type="button" data-finder="back" aria-label="${t('photos.back')}">${icon('left', 17)}</button><b class="bar-title"></b><span class="bar-tools"></span></header><div class="app-scroll files-list"></div><footer class="files-foot"></footer></div>`;
    this.fill();
    requestAnimationFrame(() => mark(this.body, this.path[0]));
  }

  fill(way = 0) {
    const list = this.find('.files-list'), files = this.files(), isTrash = this.path[0] === 'trash';
    this.written = this.key();
    this.chosen = null;
    this.win.name();
    this.find('.bar-title').textContent = this.title();
    this.find('[data-finder="back"]').disabled = this.path.length < 2;
    this.find('.bar-tools').innerHTML = isTrash ? `<button type="button" class="push" data-finder="restore" hidden>${t('files.restore')}</button><button type="button" class="push" data-finder="empty" ${files.length ? '' : 'disabled'}>${t('files.empty')}</button>` : '';
    list.innerHTML = files.length ? files.map(file => `<div class="item" tabindex="0" data-id="${file.id}"><span>${face(file)}</span><b>${escape(fileName(file))}</b></div>`).join('') : `<p class="files-none">${t(isTrash ? 'files.none.trash' : 'files.none')}</p>`;
    this.find('.files-foot').textContent = t('files.count', files.length);
    if (way) animate(list, [{ transform: `translateX(${way * 60}px)`, opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.36, 1));
    else [...list.children].forEach((item, index) => animate(item, [{ opacity: 0, transform: 'scale(.82)' }, { opacity: 1, transform: 'none' }], { ...spring(0.36, 0.8), delay: index * 22, fill: 'backwards' }));
  }

  go(path, way) { this.path = path; this.fill(way); mark(this.body, path[0]); }
  openFolder(folder, from) {
    const isOpen = this.win.isOpen;
    this.path = folder ? [this.path[0], folder] : [this.root];
    if (isOpen) { this.fill(1); mark(this.body, this.path[0]); }
    this.open(from);
  }

  choose(item) {
    this.body.querySelectorAll('.item').forEach(one => one.classList.toggle('is-selected', one === item));
    this.chosen = item && this.files().find(file => file.id === item.dataset.id);
    const button = this.find('[data-finder="restore"]');
    if (button) button.hidden = !this.chosen?.isInTrash;
  }

  openItem(item) {
    const file = this.files().find(one => one.id === item.dataset.id);
    if (file.kind === 'folder') this.go([...this.path, file], 1); else this.desk.openFile(file, item.querySelector('span'));
  }

  restore() { this.chosen.isInTrash = false; changed(); }

  empty() {
    const items = [...this.body.querySelectorAll('.item')];
    this.find('[data-finder="empty"]').disabled = true;
    // Each is crumpled and gone, one after the other.
    items.forEach((item, index) => animate(item, [
      { transform: 'none', opacity: 1, filter: 'none' }, { transform: `scale(.62, .5) rotate(${index % 2 ? 14 : -12}deg) skewX(8deg)`, opacity: 1, offset: 0.45 }, { transform: `translateY(46px) scale(.1) rotate(${index % 2 ? 90 : -90}deg)`, opacity: 0, filter: 'blur(3px)' },
    ], { duration: 480, delay: index * 80, easing: 'cubic-bezier(.5, 0, .7, .6)', fill: 'forwards' }));
    setTimeout(() => {
      S.trash = [];
      S.files.forEach(file => { if (file.isInTrash) { file.isInTrash = false; file.isGone = true; } });
      changed();
      this.desk.dock.gulp('trash');
      found('bin');
    }, 480 + items.length * 80);
  }
}

export class Look extends App {
  constructor(desk) {
    super(desk, { app: 'files', title: () => this.file ? fileName(this.file) : '', width: 620, height: 470, least: [320, 240], className: 'is-look' });
    this.win.onClose = () => this.stop?.();
    this.body.addEventListener('click', event => { if (event.target.closest('[data-look]')) this.toggle(); });
  }

  show(file, from) {
    this.file = file;
    const box = from?.getBoundingClientRect();
    if (this.win.isOpen) { this.win.name(); this.draw(); this.win.raise(); return; }
    // The window takes the shape of what is in it.
    const one = (file.kind === 'photo' || file.kind === 'movie') && shot(file.shot), ratio = one ? one.size[0] / one.size[1] : null, height = one ? Math.min(innerHeight - 190, ratio > 1 ? 440 : 560) : 420, width = one ? height * ratio : 520;
    this.win.wanted = [width, height + 44];
    this.win.frame = null;
    this.open(box);
  }

  draw() {
    this.stop?.();
    this.stop = null;
    const { file } = this, isMovie = file.kind === 'movie';
    const inside = file.shot ? `<div class="look-picture" style="--ratio:${shot(file.shot).size[0] / shot(file.shot).size[1]}">${shotHtml(shot(file.shot))}</div>${isMovie ? `<div class="look-player"><button type="button" data-look="play" aria-label="${t('Play/Pause')}">${icon('pause', 18)}</button><i><u></u></i></div>` : ''}`
      : file.kind === 'disk' ? `<div class="look-disk"><span>${face(file)}</span><b>${t('look.disk')}</b><p>${t('look.disk.text')}</p><a class="push is-main" href="${this.desk.links.download}" target="_blank" rel="noopener">${t('panel.download')}</a></div>`
      : `<article class="look-text ${file.kind === 'sheet' ? 'is-sheet' : ''}">${file.text.map(line => { const text = escape(say(line)); return text.startsWith('# ') ? `<h2>${text.slice(2)}</h2>` : `<p>${text}</p>`; }).join('')}</article>`;
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone" data-move><b class="bar-title">${escape(fileName(file))}</b></header><div class="look-inside">${inside}</div></div>`;
    if (isMovie) this.toggle();
  }

  toggle() {
    const isOn = !this.stop;
    if (isOn) this.stop = live(this.body, shot(this.file.shot)); else { this.stop(); this.stop = null; }
    this.find('[data-look]').innerHTML = icon(isOn ? 'pause' : 'play', 18);
    this.find('.look-player').classList.toggle('is-playing', isOn);
  }
}
