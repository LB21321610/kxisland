// The windows of the make-believe Mac: opening, moving, resizing, the three lights, Stage Manager.
import { t } from './i18n.js';
import { calm } from './store.js';
import { animate, spring, genie, fly } from './motion.js';

const edges = ['n', 's', 'e', 'w', 'ne', 'nw', 'se', 'sw'].map(edge => `<i class="edge is-${edge}" data-edge="${edge}"></i>`).join('');
export const lights = () => `<div class="lights">${[['close', 'menu.close'], ['minimise', 'menu.minimise'], ['zoom', 'menu.zoom']].map(([name, label]) => `<button type="button" data-window="${name}" aria-label="${t(label)}"></button>`).join('')}</div>`;

const all = [];
let depth = 1, listener = () => {};
export const onWindows = call => { listener = call; };
/** The window in front, or undefined. */
export const front = () => all.filter(one => one.isOpen && !one.isMinimised).sort((a, b) => b.depth - a.depth)[0];
let isStaged = false;
/** Stage Manager: all but the window in front wait at the left edge; `isBare` puts that one there too. */
export function stage(isOn, isBare = false) {
  isStaged = isOn;
  const first = isBare ? null : front(), waiting = all.filter(one => one.isOpen && !one.isMinimised && one !== first);
  all.forEach(one => one.element.classList.remove('is-staged'));
  if (!isOn) return;
  const step = Math.min(150, (innerHeight - 240) / waiting.length);
  waiting.forEach((one, index) => {
    const { left, top, width, height } = one.frame;
    one.element.style.setProperty('--aside', `${124 - left - width / 2}px`);
    one.element.style.setProperty('--down', `${innerHeight / 2 - 30 + (index - (waiting.length - 1) / 2) * step - top - height / 2}px`);
    one.element.classList.add('is-staged');
  });
}
addEventListener('resize', () => all.forEach(one => one.fit()));

export class Win {
  /** `app`: whose icon in the Dock it belongs to. `element`: one that is there already (Settings). */
  constructor({ app, dock, element, title = () => '', width = 760, height = 500, least = [420, 300], className = '', free = () => innerWidth }) {
    Object.assign(this, { app, dock, title, free, wanted: [width, height], smallest: least });
    this.isOpen = this.isMinimised = false;
    this.depth = 0;
    this.element = element ?? document.createElement('section');
    if (!element) {
      this.element.className = `window is-app ${className}`;
      this.element.hidden = true;
      this.element.innerHTML = `<div class="win-body"></div><div class="win-lights"></div>${edges}`;
      document.querySelector('.windows').append(this.element);
    }
    this.body = this.element.querySelector('.win-body');
    all.push(this);
    this.listen();
  }

  /** What an app shows. It draws the whole window; the lights lie on top. */
  name() {
    const holder = this.element.querySelector('.win-lights');
    if (holder) holder.innerHTML = lights();
    this.element.setAttribute('aria-label', this.title());
  }

  listen() {
    const { element } = this;
    element.addEventListener('pointerdown', () => this.raise(), true);
    element.addEventListener('click', event => {
      const light = event.target.closest('[data-window]')?.dataset.window;
      if (light === 'close') this.close(); else if (light === 'minimise') this.minimise(); else if (light === 'zoom') this.zoom();
    });
    element.addEventListener('pointerdown', event => {
      if (event.button || element.classList.contains('is-staged')) return;
      const edge = event.target.dataset.edge, isBar = event.target.closest('[data-move]') && !event.target.closest('button, input, select, a, [contenteditable]');
      if (!edge && !isBar) return;
      event.preventDefault();
      document.activeElement?.blur?.();
      const start = { x: event.clientX, y: event.clientY, ...this.frame }, least = this.least();
      if (edge) this.zoomed = null;
      const move = at => {
        const x = at.clientX - start.x, y = at.clientY - start.y, frame = { ...this.frame };
        if (!edge) { frame.left = Math.min(innerWidth - 120, Math.max(120 - start.width, start.left + x)); frame.top = Math.min(innerHeight - 90, Math.max(34, start.top + y)); }
        if (edge?.includes('e')) frame.width = Math.max(least.width, start.width + x);
        if (edge?.includes('s')) frame.height = Math.max(least.height, start.height + y);
        if (edge?.includes('w')) { frame.width = Math.max(least.width, start.width - x); frame.left = start.left + start.width - frame.width; }
        if (edge?.includes('n')) { frame.height = Math.max(least.height, Math.min(start.height + start.top - 34, start.height - y)); frame.top = start.top + start.height - frame.height; }
        this.setFrame(frame);
      };
      const end = () => { removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end); document.body.classList.remove('is-dragging'); };
      document.body.classList.add('is-dragging');
      addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
    });
    element.addEventListener('dblclick', event => { if (event.target.closest('[data-move]') && !event.target.closest('button, input, a, [contenteditable]')) this.zoom(); });
  }

  least() { return { width: Math.min(this.smallest[0], innerWidth - 16), height: Math.min(this.smallest[1], innerHeight - 60) }; }

  /** Its place is a `translate`: a window that is moved is not laid out or drawn again. */
  setFrame(frame) {
    const before = this.frame ?? {};
    this.frame = frame;
    this.element.style.translate = `${Math.round(frame.left)}px ${Math.round(frame.top)}px`;
    for (const key of ['width', 'height']) if (before[key] !== frame[key]) this.element.style[key] = `${frame[key]}px`;
  }

  fit() {
    if (!this.frame) return;
    const least = this.least(), width = Math.max(least.width, Math.min(this.frame.width, innerWidth - 16)), height = Math.max(least.height, Math.min(this.frame.height, innerHeight - 50));
    this.setFrame({ width, height, left: Math.min(this.frame.left, Math.max(8, innerWidth - 160)), top: Math.min(this.frame.top, Math.max(34, innerHeight - 120)) });
  }

  place() {
    const least = this.least(), free = this.free(), width = Math.max(least.width, Math.min(this.wanted[0], free)), height = Math.max(least.height, Math.min(this.wanted[1], innerHeight - 150));
    // Each new one a little further down than the last, so that none hides another.
    const step = all.filter(one => one.isOpen).length % 5 * 24;
    this.setFrame({ width, height, left: Math.max(16, (free - width) / 2 + 16) + step, top: Math.max(44, Math.min(innerHeight - height - 92, (innerHeight - height) * 0.32)) + step });
  }

  raise() {
    if (front() === this && this.element.matches('.is-front:not(.is-staged)')) return;
    this.depth = ++depth;
    this.element.style.zIndex = depth;
    if (isStaged) stage(true);
    this.tell();
  }

  tell() {
    const first = front();
    all.forEach(one => one.element.classList.toggle('is-front', one === first));
    listener();
  }

  /** `from`: the rectangle it grows out of; without one, its icon in the Dock. */
  open(from) {
    if (this.isMinimised) return this.restore();
    if (this.isOpen) { this.raise(); return; }
    if (!this.frame) this.place();
    this.isOpen = true;
    this.origin = from ?? null;
    this.name();
    this.element.hidden = false;
    this.element.getAnimations().forEach(one => one.cancel());
    this.raise();
    const box = from ?? this.dock.icon(this.app).getBoundingClientRect(), { left, top, width, height } = this.frame;
    const x = box.left + box.width / 2 - left - width / 2, y = box.top + box.height / 2 - top - height / 2, small = Math.max(0.08, box.width / width);
    animate(this.element, [{ transform: `translate(${x}px, ${y}px) scale(${small})` }, { transform: 'none' }], spring(0.46, 0.84));
    animate(this.element, [{ opacity: 0 }, { opacity: 1 }], { duration: 170, easing: 'ease-out' });
  }

  close() {
    if (!this.isOpen) return;
    this.isOpen = this.isMinimised = false;
    this.onClose?.();
    const { left, top, width, height } = this.frame, box = this.origin;
    const gone = box ? `translate(${box.left + box.width / 2 - left - width / 2}px, ${box.top + box.height / 2 - top - height / 2}px) scale(${box.width / width})` : 'scale(.93)';
    const leaving = animate(this.element, [{ opacity: 1, transform: 'none' }, { opacity: 0, transform: gone }], box ? { duration: 260, easing: 'cubic-bezier(.4, 0, .6, 1)' } : { duration: 170, easing: 'cubic-bezier(.4, 0, 1, 1)' });
    leaving.onfinish = () => { if (!this.isOpen) this.element.hidden = true; };
    if (isStaged) stage(true);
    this.tell();
  }

  async minimise() {
    if (!this.isOpen || this.isMinimised || this.isPouring) return;
    this.isMinimised = this.isPouring = true;
    this.tell();
    await genie(this.element, this.dock.icon(this.app));
    this.isPouring = false;
    this.element.hidden = true;
    this.dock.gulp(this.app);
  }

  async restore() {
    if (this.isPouring) return;
    this.isMinimised = false;
    this.isPouring = true;
    this.element.hidden = false;
    this.raise();
    await genie(this.element, this.dock.icon(this.app), true);
    this.isPouring = false;
  }

  zoom() {
    const from = this.element.getBoundingClientRect(), before = { ...this.frame };
    if (this.zoomed) { this.setFrame(this.zoomed); this.zoomed = null; } else { this.zoomed = before; this.setFrame({ left: 8, top: 40, width: innerWidth - 16, height: innerHeight - 134 }); }
    if (!calm.matches) fly(this.element, from, spring(0.42, 0.88));
  }
}
