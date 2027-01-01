// Photos: the library, Live Photos, and an album behind a lock.
import { t, say } from '../i18n.js';
import { icon } from '../icons.js';
import { calm } from '../store.js';
import { App, side, mark } from './app.js';
import { shots, shotHtml, live, when } from '../shots.js';
import { animate, spring, glide } from '../motion.js';
import { tell } from '../scenes.js';
import { found } from '../eggs.js';

const albums = [
  ['library', 'photo', one => !one.album], ['loved', 'heart', one => one.isLoved], ['live', 'wand', one => one.loop && !one.album], ['papers', 'brush', one => one.album === 'papers'], ['shots', 'camera', one => one.album === 'shots'],
  null, ['hidden', 'eye', one => one.album === 'hidden'], ['deleted', 'trash', one => one.album === 'deleted'],
];
const faceId = '<svg viewBox="0 0 80 80" width="76" height="76" fill="none" stroke="currentColor" stroke-width="4" stroke-linecap="round" aria-hidden="true"><path class="face-frame" d="M8 24V16a8 8 0 0 1 8-8h8M56 8h8a8 8 0 0 1 8 8v8M72 56v8a8 8 0 0 1-8 8h-8M24 72h-8a8 8 0 0 1-8-8v-8"/><g class="face-look"><path d="M28 29v7M52 29v7M41 29v13h-4M28 51q12 10 24 0"/></g><path class="face-tick" d="M24 42l11 11 22-25" pathLength="1"/></svg>';

export class Photos extends App {
  constructor(desk) {
    super(desk, { app: 'photos', title: () => t('app.photos'), width: 860, height: 560, least: [520, 360] });
    this.album = 'library';
    this.columns = 4;
    const { body } = this;
    body.addEventListener('click', event => {
      const at = name => event.target.closest(`[data-${name}]`)?.dataset;
      if (at('side')) return this.go(at('side').side);
      if (at('columns')) return this.zoom(Number(at('columns').columns));
      if (at('unlock')) return this.unlock();
      if (at('view')) return this.press(at('view').view);
      const cell = event.target.closest('.tile');
      if (cell) this.view(cell.dataset.key, cell);
    });
    addEventListener('keydown', event => {
      if (!this.shown || !this.win.element.classList.contains('is-front') || event.target.matches('input, [contenteditable]')) return;
      const act = { ArrowLeft: 'previous', ArrowRight: 'next', Escape: 'back', ' ': 'back' }[event.key];
      if (act) { event.preventDefault(); this.press(act); }
    });
    this.win.onClose = () => { this.isUnlocked = false; this.leave(); };
  }

  list() { return shots.filter(albums.find(album => album?.[0] === this.album)[2]).sort((a, b) => a.days - b.days); }
  cells() { return this.list().map(one => `<button type="button" class="tile ${one.size[0] < one.size[1] ? 'is-tall' : ''}" data-key="${one.id}" aria-label="${say(one.title)}">${shotHtml(one)}${one.loop ? `<i class="live-mark">${t('photos.live')}</i>` : ''}${one.isLoved ? `<i class="love-mark">${icon('heart', 15, 'style="fill:currentColor"')}</i>` : ''}</button>`).join(''); }

  draw() {
    this.leave();
    this.body.innerHTML = `${side(albums.flatMap(album => album ? [{ id: album[0], icon: icon(album[1], 15), label: t(`photos.${album[0]}`), note: album[0] === 'hidden' ? icon('lock', 12) : '' }] : [t('photos.more')]), this.album)}
      <div class="app-main"><header class="app-bar" data-move><b class="bar-title"></b><small class="bar-note"></small><span class="bar-tools"><button type="button" data-columns="1" aria-label="${t('photos.smaller')}">${icon('minus', 15)}</button><button type="button" data-columns="-1" aria-label="${t('photos.bigger')}">${icon('plus', 15)}</button></span></header>
      <div class="app-scroll"><div class="grid" style="--columns:${this.columns}"></div><div class="locked" hidden></div></div></div><div class="viewer" hidden></div>`;
    this.grid = this.find('.grid');
    this.fill();
    requestAnimationFrame(() => mark(this.body, this.album));
  }

  fill() {
    const isLocked = this.album === 'hidden' && !this.isUnlocked, list = this.list(), lock = this.find('.locked');
    this.find('.bar-title').textContent = t(`photos.${this.album}`);
    this.find('.bar-note').textContent = isLocked ? '' : t('photos.count', list.length);
    this.grid.innerHTML = isLocked ? '' : this.cells();
    lock.hidden = !isLocked && list.length > 0;
    lock.className = 'locked';
    lock.innerHTML = isLocked ? `${faceId}<b>${t('photos.hidden.title')}</b><p>${t('photos.hidden.text')}</p><button type="button" class="push is-main" data-unlock="1">${t('photos.hidden.open')}</button>` : `<b>${t('photos.none')}</b><p>${t('photos.none.text')}</p>`;
  }

  go(album) {
    if (album === this.album) return;
    if (this.album === 'hidden') this.isUnlocked = false;
    this.album = album;
    mark(this.body, album);
    // Pictures in both albums move to their new places; the others pop in.
    glide(() => this.grid.children, () => this.fill());
    this.find('.app-scroll').scrollTop = 0;
  }

  zoom(step) {
    const next = Math.min(7, Math.max(2, this.columns + step));
    if (next === this.columns) return;
    glide(() => this.grid.children, () => { this.columns = next; this.grid.style.setProperty('--columns', next); }, spring(0.5, 0.9));
  }

  /** The notch has the camera, so it is the one that looks; and the buddy has its own way to look closely. */
  unlock() {
    const lock = this.find('.locked');
    if (lock.matches('.is-scanning')) return;
    lock.classList.add('is-scanning');
    tell('face', 'eye', t('photos.hidden.look'), '#8fd0ff', 2.4);
    this.desk.notch.buddy.perform('lick');
    setTimeout(() => { lock.classList.add('is-known'); tell('face', 'checked', t('photos.hidden.known'), '#30d158', 2.4); }, calm.matches ? 0 : 1900);
    setTimeout(() => {
      if (this.album !== 'hidden' || !this.win.isOpen) return;
      this.isUnlocked = true;
      glide(() => this.grid.children, () => this.fill());
      found('hidden');
    }, calm.matches ? 0 : 2700);
  }

  // One picture, large

  view(id, cell) {
    const viewer = this.find('.viewer'), one = shots.find(item => item.id === id);
    viewer.hidden = false;
    viewer.innerHTML = `<header class="app-bar" data-move><button type="button" data-view="back" aria-label="${t('photos.back')}">${icon('left', 17)}</button><span class="view-words"><b></b><small></small></span><span class="bar-tools"></span></header>
      <div class="view-stage"></div><button type="button" class="view-step is-previous" data-view="previous" aria-label="${t('Previous')}">${icon('left', 20)}</button><button type="button" class="view-step is-next" data-view="next" aria-label="${t('Next')}">${icon('right', 20)}</button>`;
    this.stage = this.find('.view-stage');
    this.stage.onpointerdown = event => this.hold(event);
    this.put(one);
    animate(viewer, [{ backgroundColor: 'transparent' }, {}], { duration: 260 });
    animate(viewer.firstChild, [{ opacity: 0 }, { opacity: 1 }], { duration: 260 });
    this.hero(cell, false);
  }

  put(one) {
    this.shown = one;
    this.stage.innerHTML = `<div class="view-shot" style="--ratio:${one.size[0] / one.size[1]}">${shotHtml(one)}</div>`;
    this.label();
  }

  label() {
    const one = this.shown;
    this.find('.view-words b').textContent = say(one.title);
    this.find('.view-words small').textContent = `${say(one.place)}  ·  ${when(one)}`;
    this.find('.viewer .bar-tools').innerHTML = `${one.paper === undefined ? '' : `<button type="button" class="push" data-view="paper">${t('photos.paper')}</button>`}${one.loop ? `<button type="button" class="push is-live-button" data-view="live">${t('photos.live')}</button>` : ''}<button type="button" class="love ${one.isLoved ? 'is-on' : ''}" data-view="love" aria-pressed="${!!one.isLoved}" aria-label="${t('photos.loved')}">${icon('heart', 18)}</button>`;
  }

  /** Between the small square in the grid and the whole picture. */
  hero(cell, isBack) {
    const picture = this.stage.querySelector('.view-shot'), small = cell?.querySelector('.shot');
    if (!small) return animate(picture, isBack ? [{ opacity: 1 }, { opacity: 0, transform: 'scale(.9)' }] : [{ opacity: 0, transform: 'scale(.9)' }, { opacity: 1 }], { duration: 200 });
    const from = small.getBoundingClientRect(), hole = cell.getBoundingClientRect(), to = picture.getBoundingClientRect(), held = picture.style.transform;
    picture.style.transform = '';
    const rest = picture.getBoundingClientRect(), part = (one, all) => `${Math.max(0, one / all * 100)}%`;
    const away = { transformOrigin: '0 0', transform: `translate(${from.left - rest.left}px, ${from.top - rest.top}px) scale(${from.width / rest.width})`, clipPath: `inset(${part(hole.top - from.top, from.height)} ${part(from.right - hole.right, from.width)} ${part(from.bottom - hole.bottom, from.height)} ${part(hole.left - from.left, from.width)} round 10px)` };
    const here = { transformOrigin: '0 0', transform: isBack && held ? `translate(${to.left - rest.left}px, ${to.top - rest.top}px) scale(${to.width / rest.width})` : 'none', clipPath: 'inset(0% 0% 0% 0% round 6px)' };
    cell.style.visibility = 'hidden';
    const flight = animate(picture, isBack ? [here, away] : [away, here], isBack ? spring(0.36, 0.95) : spring(0.46, 0.84));
    const land = () => { cell.style.visibility = ''; };
    flight.onfinish = land;
    flight.oncancel = land;
    return flight;
  }

  press(name) {
    const acts = {
      back: () => {
        const cell = this.grid.querySelector(`[data-key="${this.shown.id}"]`), viewer = this.find('.viewer');
        this.stop?.();
        cell?.scrollIntoView({ block: 'nearest' });
        this.shown = null;
        viewer.classList.add('is-leaving');
        this.hero(cell, true).finished.then(() => { if (!this.shown) { viewer.hidden = true; viewer.classList.remove('is-leaving'); viewer.innerHTML = ''; } }, () => {});
      },
      next: () => this.turn(1), previous: () => this.turn(-1),
      love: () => { this.shown.isLoved = !this.shown.isLoved; this.label(); animate(this.find('.love'), [{ transform: 'scale(.5)' }, { transform: 'none' }], spring(0.4, 0.42)); const cell = this.grid.querySelector(`[data-key="${this.shown.id}"]`); cell?.classList.toggle('is-loved', this.shown.isLoved); },
      live: () => { if (this.stop) this.still(); else this.move(); },
      paper: () => this.desk.nextPaper(this.shown.paper),
    };
    if (this.shown) acts[name]?.();
  }

  turn(step) {
    const list = this.list(), next = list[(list.indexOf(this.shown) + step + list.length) % list.length], old = this.stage.firstChild, width = this.stage.clientWidth;
    this.still();
    this.put(next);
    this.stage.append(old);
    animate(old, [{ transform: 'none' }, { transform: `translateX(${-step * width}px)` }], spring(0.42, 0.95)).onfinish = () => old.remove();
    animate(this.stage.firstChild, [{ transform: `translateX(${step * width}px)` }, { transform: 'none' }], spring(0.42, 0.95));
  }

  move() {
    if (!this.shown.loop || this.stop) return;
    this.stop = live(this.stage, this.shown);
    this.find('.viewer').classList.add('is-live');
    found('live');
  }
  still() { this.stop?.(); this.stop = null; this.find('.viewer')?.classList.remove('is-live'); }
  leave() { this.still(); this.shown = null; }

  /** Held still, the picture comes to life; pulled down, it goes back to the others. */
  hold(event) {
    if (event.button) return;
    event.preventDefault();
    const picture = this.stage.firstChild, start = { x: event.clientX, y: event.clientY }, wasLive = !!this.stop;
    const waiting = setTimeout(() => this.move(), 260);
    let far = 0;
    const move = at => {
      const x = at.clientX - start.x;
      far = Math.max(0, at.clientY - start.y);
      if (Math.hypot(x, far) < 6) return;
      clearTimeout(waiting);
      const small = 1 - Math.min(0.45, far / 900);
      picture.style.transform = `translate(${x * 0.8}px, ${far}px) scale(${small})`;
      this.find('.viewer').style.setProperty('--clear', Math.min(0.85, far / 320));
    };
    const end = () => {
      removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end);
      clearTimeout(waiting);
      if (!wasLive) this.still();
      if (!this.shown) return;
      if (far > 110) this.press('back');
      else if (picture.style.transform) { animate(picture, [{ transform: picture.style.transform }, { transform: 'none' }], spring(0.4, 0.75)); picture.style.transform = ''; }
      this.find('.viewer').style.removeProperty('--clear');
    };
    addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
  }
}
