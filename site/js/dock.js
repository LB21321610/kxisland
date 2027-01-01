// The Dock. Everything in it moves by transforms alone: no layout and no redrawing while the pointer sweeps over it.
import { t } from './i18n.js';
import { icon } from './icons.js';
import { calm } from './store.js';
import { Spring, animate, spring } from './motion.js';

export const glyph = (from, to, inner) => `<svg viewBox="0 0 64 64" aria-hidden="true"><defs><linearGradient id="g${from.slice(1)}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${from}"/><stop offset="1" stop-color="${to}"/></linearGradient></defs><rect x="2" y="2" width="60" height="60" rx="15" fill="url(#g${from.slice(1)})"/>${inner}</svg>`;
const paper = '<g class="rubbish"><path d="M21 21l3-7 6 2 4-4 5 4 5-1 1 6z" fill="#fff"/><path d="M24 14l4 7M34 12l-1 9M39 16l-2 5" stroke="#b9c0cb" stroke-width="1.2" fill="none"/></g>';
const apps = [
  ['files', glyph('#7cc6ff', '#2f7de0', '<path d="M14 22a3 3 0 0 1 3-3h10l4 5h16a3 3 0 0 1 3 3v17a3 3 0 0 1-3 3H17a3 3 0 0 1-3-3z" fill="#fff"/><path d="M14 30h36" stroke="#2f7de0" stroke-width="2" opacity=".35"/>')],
  ['browser', glyph('#f8fafc', '#d3dbe6', '<circle cx="32" cy="32" r="19" fill="#2b8cff"/><path d="M13 32h38M32 13c9 8 9 30 0 38M32 13c-9 8-9 30 0 38" stroke="#fff" stroke-width="2.400" fill="none"/>')],
  ['mail', glyph('#5ec8ff', '#1569e6', '<rect x="13" y="19" width="38" height="27" rx="5" fill="#fff"/><path d="M15 22l17 14 17-14" stroke="#1569e6" stroke-width="2.600" fill="none"/>')],
  ['chat', glyph('#7df28a', '#16b33c', '<path d="M32 15c11 0 19 7 19 16s-8 16-19 16c-2 0-4-.3-6-.8L17 50l2.500-7.500C15.500 39.500 13 35.500 13 31c0-9 8-16 19-16z" fill="#fff"/>')],
  ['photos', glyph('#ffffff', '#e9e9ef', '<g opacity=".9"><circle cx="32" cy="21" r="9" fill="#ff9f2e"/><circle cx="42.500" cy="29" r="9" fill="#ff5f7e"/><circle cx="38.500" cy="41.500" r="9" fill="#a06bff"/><circle cx="25.500" cy="41.500" r="9" fill="#38b6ff"/><circle cx="21.500" cy="29" r="9" fill="#6fd24a"/></g>')],
  ['calendar', null],
  ['notes', glyph('#ffe27a', '#ffc928', '<rect x="15" y="21" width="34" height="30" rx="3" fill="#fff"/><path d="M20 29h24M20 36h24M20 43h15" stroke="#b9b9c0" stroke-width="2.400"/>')],
  ['music', glyph('#ff8aa8', '#f0285a', '<path d="M26 20l20-4v22a5.500 5.500 0 1 1-4-5.300V24l-12 2.400V42a5.500 5.500 0 1 1-4-5.300z" fill="#fff"/>')],
  ['terminal', glyph('#4a4d57', '#17181d', '<path d="M17 22l9 9-9 9M31 41h15" stroke="#7df28a" stroke-width="3.600" fill="none" stroke-linecap="round" stroke-linejoin="round"/>')],
  ['code', glyph('#8f7bff', '#4b35d6', '<path d="M25 21 14 32l11 11M39 21l11 11-11 11M35 17l-6 30" stroke="#fff" stroke-width="3.400" fill="none" stroke-linecap="round" stroke-linejoin="round"/>')],
  null,
  ['kxisland', '<img src="media/icon.webp" alt="" draggable="false">'],
  ['settings', glyph('#aeb4bf', '#666c78', `<g transform="translate(11 11) scale(1.750)" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round">${icon('gear').replace(/^<svg[^>]*>|<\/svg>$/g, '')}</g>`)],
  null,
  ['trash', glyph('#f3f5f8', '#c6ccd6', `${paper}<path d="M18 21h28l-3 29H21z" fill="#8c95a3"/><path class="lid" d="M16 21h32M27 17h10" stroke="#5f6877" stroke-width="3" stroke-linecap="round"/><path d="M27 28l1 15M37 28l-1 15" stroke="#fff" stroke-width="2" opacity=".7"/>`)],
];
const today = () => glyph('#fefefe', '#ececf0', `<path d="M2 17A15 15 0 0 1 17 2h30a15 15 0 0 1 15 15v3H2z" fill="#ff5147"/><text x="32" y="49" text-anchor="middle" font-size="27" font-weight="300" fill="#222" font-family="system-ui,sans-serif">${new Date().getDate()}</text>`);
export const appName = name => name === 'kxisland' ? name : t(`app.${name}`);

const most = 0.55, reach = 130; // How much an icon grows under the pointer, and how far that is felt.

export class Dock {
  constructor(element, launch) {
    this.element = element;
    element.innerHTML = `<div class="dock-pane"></div>${apps.map(app => app ? `<button type="button" class="app" data-app="${app[0]}"><span class="face"><span class="hop">${app[1] ?? today()}</span></span></button>` : '<i class="dock-line"></i>').join('')}<span class="label" aria-hidden="true"></span>`;
    this.pane = element.querySelector('.dock-pane');
    this.label = element.querySelector('.label');
    this.items = [...element.children].filter(one => one.matches('.app, .dock-line'));
    this.faces = this.items.map(item => item.querySelector('.face'));
    this.amount = new Spring(0); // In percent: a spring rests within 0.05 of its goal.
    element.addEventListener('pointermove', event => {
      if (event.pointerType === 'touch') return;
      // The place of the Dock does not change while it is swept over, so it is read once.
      this.left ??= (innerWidth - element.offsetWidth) / 2;
      this.goal = event.clientX - this.left;
      if (!this.isNear) { this.isNear = true; if (this.amount.value < 5) this.at = this.goal; this.amount.aim(100, 0.26, 1); }
      this.run();
    });
    const leave = () => { this.isNear = false; this.amount.aim(0, 0.34, 0.9); this.run(); };
    element.addEventListener('pointerleave', leave);
    element.addEventListener('focusin', event => { if (event.target.matches(':focus-visible')) { this.focused = this.items.indexOf(event.target); this.run(); } });
    element.addEventListener('focusout', () => { this.focused = null; this.run(); });
    addEventListener('resize', () => { this.left = this.places = null; leave(); });
    element.addEventListener('click', event => { const app = event.target.closest('.app'); if (app) launch(app.dataset.app); });
    this.rename();
  }

  icon(name) { return this.element.querySelector(`[data-app="${name}"]`); }
  face(name) { return this.icon(name).querySelector('.face'); }
  rename() { this.element.querySelectorAll('.app').forEach(app => app.setAttribute('aria-label', appName(app.dataset.app))); this.named = null; }
  newDay() { const hop = this.icon('calendar').querySelector('.hop'), html = today(); if (hop.written !== html) { hop.innerHTML = html; hop.written = html; } }

  measure() {
    this.places = this.items.map(item => ({ left: item.offsetLeft, width: item.offsetWidth, grows: item.matches('.app') }));
    this.size = this.items[0].offsetWidth;
  }

  run() {
    if (this.isRunning) return;
    this.isRunning = true;
    let last = performance.now();
    const step = now => {
      const seconds = Math.min(0.05, Math.max(0, now - last) / 1000);
      last = now;
      const isMoving = this.amount.step(seconds), far = this.goal - this.at;
      // Takes the edge off a pointer that reports less often than the screen draws.
      this.at = Math.abs(far) < 0.1 ? this.goal : this.at + far * (1 - Math.exp(-seconds / 0.007));
      this.draw();
      if (isMoving || this.at !== this.goal) requestAnimationFrame(step); else this.isRunning = false;
    };
    requestAnimationFrame(step);
  }

  draw() {
    if (!this.places) this.measure();
    const at = this.at ?? 0, amount = calm.matches ? 0 : Math.max(0, this.amount.value / 100);
    const extra = this.places.map(({ left, width, grows }) => {
      const far = Math.abs(at - left - width / 2);
      return grows && far < reach ? most * amount * Math.cos(far / reach * Math.PI / 2) ** 2 : 0;
    });
    // What is under the pointer stays under it: the rest makes room to both sides.
    let before = 0;
    this.places.forEach(({ left, width }, index) => { before += extra[index] * width * Math.min(1, Math.max(0, (at - left) / width)); });
    let shift = -before, nearest = -1;
    const spread = { left: -shift, right: 0 };
    this.places.forEach(({ left, width, grows }, index) => {
      const more = extra[index] * width, x = shift + more / 2;
      shift += more;
      this.items[index].style.transform = `translate3d(${x.toFixed(2)}px, 0, 0)`;
      if (grows) this.faces[index].style.transform = `scale(${((1 + extra[index]) / (1 + most)).toFixed(4)})`;
      if (grows && at >= left - 1 && at <= left + width + 1) nearest = index;
      if (index === nearest) this.over = { x: left + width / 2 + x, up: extra[index] * width };
    });
    spread.right = shift;
    this.pane.style.left = `${-spread.left.toFixed(1)}px`;
    this.pane.style.right = `${-spread.right.toFixed(1)}px`;
    this.point(this.isNear ? nearest : -1);
  }

  /** One label for all of them; it goes along with the icon it names. */
  point(index) {
    if (index < 0 && this.focused >= 0 && this.focused !== null) { index = this.focused; this.over = { x: this.places[index].left + this.places[index].width / 2, up: 0 }; }
    this.label.classList.toggle('is-shown', index >= 0);
    if (index < 0) return;
    if (this.named !== index) { this.named = index; this.label.textContent = appName(this.items[index].dataset.app); }
    this.label.style.transform = `translate3d(${this.over.x.toFixed(1)}px, ${(-this.over.up).toFixed(1)}px, 0) translateX(-50%)`;
  }

  bounce(name, times = 1) {
    if (calm.matches) return;
    const frames = [];
    // Every jump is lower than the one before, as if it ran out of breath.
    for (let jump = 0; jump < times; jump++) frames.push({ transform: 'translateY(0)', easing: 'cubic-bezier(.2,.7,.4,1)' }, { transform: `translateY(${-58 * 0.72 ** jump}%)`, easing: 'cubic-bezier(.6,0,.8,.3)' });
    this.icon(name).querySelector('.hop').animate([...frames, { transform: 'translateY(0)' }], { duration: 470 * times });
  }

  /** Something fell in: the icon gives a little. */
  gulp(name) { animate(this.icon(name).querySelector('.hop'), [{ transform: 'scale(1.22, .8)' }, { transform: 'none' }], spring(0.4, 0.45)); }
}
