// What all apps share: a window, and drawing again when the language changes.
import { onLanguage } from '../i18n.js';
import { Win } from '../windows.js';

export const escape = text => String(text).replace(/[&<>"]/g, sign => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[sign]);

export class App {
  constructor(desk, options) {
    this.desk = desk;
    this.win = new Win({ dock: desk.dock, free: () => desk.freeWidth(), ...options });
    this.body = this.win.body;
    onLanguage(() => { if (this.win.isOpen) { this.win.name(); this.draw(); } });
  }
  find(selector) { return this.body.querySelector(selector); }
  open(from) { if (!this.win.isOpen) this.draw(); this.win.open(from); }
}

/** Sidebar rows; the marker glides to the chosen one. */
export const side = (rows, chosen) => `<aside class="app-side" data-move><i class="side-marker"></i>${rows.map(row => typeof row === 'string' ? `<h4>${row}</h4>` : `<button type="button" data-side="${row.id}" ${row.id === chosen ? 'aria-current="true"' : ''}>${row.icon ?? ''}<span>${row.label}</span>${row.note ? `<small>${row.note}</small>` : ''}</button>`).join('')}</aside>`;
export function mark(body, chosen) {
  const marker = body.querySelector('.side-marker');
  body.querySelectorAll('[data-side]').forEach(row => {
    const isIt = row.dataset.side === chosen;
    row.toggleAttribute('aria-current', isIt);
    if (isIt) Object.assign(marker.style, { transform: `translateY(${row.offsetTop}px)`, height: `${row.offsetHeight}px`, opacity: 1 });
  });
}
