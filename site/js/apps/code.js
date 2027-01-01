// Code: one file, one Run button, and a bug.
import { t } from '../i18n.js';
import { icon } from '../icons.js';
import { App, escape } from './app.js';
import { animate, spring } from '../motion.js';
import { calm } from '../store.js';
import { found } from '../eggs.js';

const files = {
  'Monster.swift': `import Notch

/// Lives beside the camera. Pays no rent.
final class Monster {
    var tongue = Tongue(length: .tooLong)
    var mood = Mood.hungry

    func lookBusy(while claude: Claude) async {
        while claude.isWorking {
            keyboard.tap(.random)
            await pause(0.62)
        }
        cheer()
    }

    func eat(_ popsicle: Popsicle) {
        guard popsicle.colour == .blueAndPink else { return }
        mood = .happy
    }
}`,
  'Camera.swift': `struct Camera {
    let neighbour: Monster
    private(set) var isSmudged = true   // always

    mutating func wipe() {
        isSmudged = false
        neighbour.lick(self)
        isSmudged = true
    }
}`,
};
const words = /(\/\/.*)|\b(import|final|class|struct|let|var|func|while|await|async|guard|else|return|private|set|mutating|true|false)\b|(\b[A-Z]\w*)|(\b\d[\d.]*)/g;
const paint = text => escape(text).replace(words, (all, note, word, type) => `<i class="is-${note ? 'note' : word ? 'word' : type ? 'type' : 'number'}">${all}</i>`);
const beetle = '<svg viewBox="0 0 30 24" width="30" height="24" aria-hidden="true"><path d="M7 5 4 1M15 4V0M23 5l3-4M7 19l-3 4M15 20v4M23 19l3 4" stroke="#222" stroke-width="1.800" stroke-linecap="round"/><ellipse cx="14" cy="12" rx="11" ry="8" fill="#ff5147"/><path d="M3 12h22" stroke="#222" stroke-width="1.500"/><circle cx="26" cy="12" r="4" fill="#222"/><circle cx="10" cy="8" r="1.900" fill="#222"/><circle cx="17" cy="8" r="1.900" fill="#222"/><circle cx="10" cy="16" r="1.900" fill="#222"/><circle cx="17" cy="16" r="1.900" fill="#222"/></svg>';

export class Code extends App {
  constructor(desk) {
    super(desk, { app: 'code', title: () => t('app.code'), width: 740, height: 470, least: [480, 300], className: 'is-dark' });
    this.at = 'Monster.swift';
    this.win.onClose = () => clearTimeout(this.walking);
    this.body.addEventListener('click', event => {
      const file = event.target.closest('[data-tab]')?.dataset.tab;
      if (file && file !== this.at) { this.at = file; this.draw(); }
      if (event.target.closest('.run-code')) this.run();
      if (event.target.closest('.beetle')) this.squash(event.target.closest('.beetle'));
    });
  }

  draw() {
    clearTimeout(this.walking);
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone code-bar" data-move>${Object.keys(files).map(name => `<button type="button" data-tab="${name}" ${name === this.at ? 'aria-current="true"' : ''}>${name}</button>`).join('')}<span class="bar-tools"><button type="button" class="run-code" aria-label="${t('code.run')}">${icon('play', 15)}</button></span></header>
      <div class="app-scroll code"><pre>${files[this.at].split('\n').map(line => `<span>${paint(line) || ' '}</span>`).join('')}</pre><button type="button" class="beetle" aria-label="bug">${beetle}</button></div><footer class="files-foot">${t('code.bugs', 1)}</footer></div>`;
    this.place = { x: 340, y: 120, turn: 0 };
    this.walk();
  }

  /** A few steps, a pause, another way. */
  walk() {
    const bug = this.find('.beetle'), { x, y, turn } = this.place, room = this.find('.code');
    if (!bug) return;
    const goal = { x: 60 + Math.random() * Math.max(80, room.clientWidth - 130), y: 20 + Math.random() * Math.max(80, room.clientHeight - 70) };
    const way = Math.atan2(goal.y - y, goal.x - x), near = turn + Math.atan2(Math.sin(way - turn), Math.cos(way - turn)), far = Math.hypot(goal.x - x, goal.y - y), time = calm.matches ? 0 : far * 16;
    bug.style.transform = `translate(${goal.x}px, ${goal.y}px) rotate(${near}rad)`;
    if (time) bug.animate([{ transform: `translate(${x}px, ${y}px) rotate(${turn}rad)` }, { transform: `translate(${x}px, ${y}px) rotate(${near}rad)`, offset: Math.min(0.3, 240 / time) }, { transform: `translate(${goal.x}px, ${goal.y}px) rotate(${near}rad)` }], { duration: time });
    this.place = { ...goal, turn: near };
    this.walking = setTimeout(() => this.walk(), time + 500 + Math.random() * 1400);
  }

  squash(bug) {
    clearTimeout(this.walking);
    const now = getComputedStyle(bug).transform;
    bug.disabled = true;
    bug.getAnimations().forEach(one => one.cancel());
    bug.style.transform = now;
    animate(bug.firstChild, [{ transform: 'none' }, { transform: 'scale(1.5, .2)', offset: 0.3 }, { transform: 'scale(1.5, .2)', opacity: 1, offset: 0.7 }, { transform: 'scale(1.5, .2)', opacity: 0 }], { duration: 900 }).onfinish = () => bug.remove();
    this.find('.files-foot').textContent = t('code.fixed');
    found('bug');
    // As it always goes.
    setTimeout(() => { if (this.win.isOpen && this.find('.files-foot')) this.find('.files-foot').textContent = t('code.bugs', 2); }, 3200);
  }

  run() {
    const button = this.find('.run-code');
    animate(button, [{ transform: 'scale(.7)' }, { transform: 'none' }], spring(0.34, 0.5));
    this.find('.hud-built')?.remove();
    this.find('.app-main').insertAdjacentHTML('beforeend', `<div class="hud-built"><svg viewBox="0 0 48 48" width="62" height="62" fill="none" stroke="currentColor" stroke-width="3.500" stroke-linecap="round" aria-hidden="true"><path d="M12 25l9 9 16-20" pathLength="1"/></svg><b>${t('code.built')}</b></div>`);
    const hud = this.find('.hud-built');
    animate(hud, [{ opacity: 0, transform: 'translate(-50%, -50%) scale(.7)' }, { opacity: 1, transform: 'translate(-50%, -50%)' }], spring(0.4, 0.7));
    setTimeout(() => { animate(hud, [{ opacity: 1 }, { opacity: 0 }], { duration: 300 }).onfinish = () => hud.remove(); }, 1500);
    this.desk.notch.showAct();
  }
}
