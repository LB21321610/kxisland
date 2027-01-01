// Notes: can be written in, can be ticked off, and keeps the list of what is hidden here.
import { t, say, date } from '../i18n.js';
import { App, side, mark, escape } from './app.js';
import { animate, spring, celebrate } from '../motion.js';
import { eggs, isFound, count, onEgg } from '../eggs.js';

const notes = [
  { id: 'eggs', days: 0, title: ['Hidden in this desktop', '这个桌面里藏着的'] },
  { id: 'year', days: 0, title: ['New Year’s resolutions', '新年计划'], checks: [
    { text: ['Stop licking the camera', '不再舔摄像头'] }, { text: ['Learn a second yo-yo trick', '学会第二个溜溜球动作'] }, { text: ['Go to the gym more than twice', '健身超过两次'] }, { text: ['Be nicer to the dead pixel', '对坏点好一点'] },
  ] },
  { id: 'lens', days: 2, title: ['A letter to the camera', '给摄像头的一封信'], text: [
    ['Dear camera,', '亲爱的摄像头：'],
    ['We have lived side by side for years, and we have never talked. When your green light is on I hold my breath, in case I am in the picture.', '我们做了好几年邻居，一句话也没说过。你的绿灯一亮我就憋气，怕自己入镜。'],
    ['If I ever leave a smudge on you: that was my tongue. Sorry.', '要是哪天你身上有道印子，那是我舌头弄的，对不起。'],
  ] },
  { id: 'password', days: 11, title: ['Passwords (do not read!!)', '密码（别看！！）'], text: [
    ['Wi-Fi: it is not 123456.', 'Wi-Fi：不是 123456。'], ['It was 123456. I changed it to 1234567.', '以前是 123456，后来改成了 1234567。'], ['Bank: under the keyboard.', '银行卡：在键盘底下。'], ['Keyboard: see “Bank”.', '键盘：见“银行卡”。'],
  ] },
  { id: 'menu', days: 20, title: ['Popsicle ranking', '冰棍排行榜'], text: [['1. Blue and pink', '1. 蓝粉双拼'], ['2. Blue', '2. 蓝的'], ['3. Pink', '3. 粉的'], ['4. The one that fell on the keyboard', '4. 掉在键盘上的那根']] },
];

export class Notes extends App {
  constructor(desk) {
    super(desk, { app: 'notes', title: () => t('app.notes'), width: 700, height: 460, least: [480, 300] });
    this.at = 'eggs';
    this.mine = {}; // What a visitor wrote, by note and language.
    this.body.addEventListener('click', event => {
      const row = event.target.closest('[data-side]')?.dataset.side, check = event.target.closest('[data-check]');
      if (row) this.go(row);
      if (check) this.tick(check);
    });
    this.body.addEventListener('input', event => { const page = event.target.closest('[data-note]'); if (page) this.mine[page.dataset.note] = page.innerText; });
    onEgg(() => { if (this.win.isOpen && this.at === 'eggs') this.page(); });
  }

  draw() {
    this.body.innerHTML = `${side(notes.map(note => ({ id: note.id, label: escape(say(note.title)), note: note.id === 'eggs' ? `${count()}/${eggs.length}` : date(new Date(Date.now() - note.days * 864e5), { month: 'numeric', day: 'numeric' }) })), this.at)}<div class="app-main"><header class="app-bar" data-move><b class="bar-title">${t('app.notes')}</b></header><div class="app-scroll note-page"></div></div>`;
    this.page();
    requestAnimationFrame(() => mark(this.body, this.at));
  }

  go(id) {
    if (id === this.at) return;
    this.at = id;
    mark(this.body, id);
    this.page();
    animate(this.find('.note-page').firstElementChild, [{ opacity: 0, transform: 'translateY(12px)' }, { opacity: 1, transform: 'none' }], spring(0.38, 1));
  }

  page() {
    const note = notes.find(one => one.id === this.at), page = this.find('.note-page'), key = `${note.id} ${document.documentElement.lang}`, title = `<h2>${escape(say(note.title))}</h2>`;
    const box = '<svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><circle cx="12" cy="12" r="10"/><path d="M7 12.500l3.500 3.500L17 9" pathLength="1"/></svg>';
    if (note.id === 'eggs') {
      page.innerHTML = `<div>${title}<p>${t('egg.note', count(), eggs.length)}</p><ul class="egg-list">${eggs.map(([id, name, hint]) => `<li class="${isFound(id) ? 'is-done' : ''}">${box}<span>${say(isFound(id) ? name : hint)}</span></li>`).join('')}</ul></div>`;
      const row = this.find('[data-side="eggs"] small');
      if (row) row.textContent = `${count()}/${eggs.length}`;
    } else if (note.checks) page.innerHTML = `<div>${title}<ul class="egg-list">${note.checks.map((check, index) => `<li><button type="button" class="${check.isDone ? 'is-done' : ''}" data-check="${index}" aria-pressed="${!!check.isDone}">${box}<span>${escape(say(check.text))}</span></button></li>`).join('')}</ul></div>`;
    else page.innerHTML = `<div class="note-text" contenteditable="plaintext-only" spellcheck="false" data-note="${key}" aria-label="${escape(say(note.title))}">${this.mine[key] === undefined ? title + note.text.map(line => `<p>${escape(say(line))}</p>`).join('') : escape(this.mine[key]).replace(/\n/g, '<br>')}</div>`;
  }

  tick(button) {
    const { checks } = notes.find(one => one.id === this.at), check = checks[button.dataset.check];
    check.isDone = !check.isDone;
    button.classList.toggle('is-done', check.isDone);
    button.setAttribute('aria-pressed', check.isDone);
    if (checks.every(one => one.isDone)) { celebrate('confetti'); this.desk.notch.buddy.perform('cheer'); }
  }
}
