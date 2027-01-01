// Mail: four letters, and one newsletter that does not like to be left.
import { t, say, date } from '../i18n.js';
import { App, escape } from './app.js';
import { animate, spring } from '../motion.js';
import { calm } from '../store.js';
import { found } from '../eggs.js';

const mails = [
  { id: 'claude', from: ['Claude', 'Claude'], colour: '#d97857', days: 0, title: ['Login test: done', '登录测试：修好了'], text: [['All 42 tests pass.', '42 个测试全过了。'], ['The mock server answered before the token was saved, so the test now waits for it. I also noticed somebody fishing in your notch. I left that alone.', '模拟服务器在保存 token 之前就应答了，现在测试会先等它。另外，我发现有人在你的刘海里钓鱼，这个我没动。']] },
  { id: 'bezel', from: ['The Bezels', '边框乐队'], colour: '#a06bff', days: 1, title: ['We play tonight', '今晚演出'], text: [['Doors at eight, under the camera.', '八点开门，在摄像头下面。'], ['There is no backstage. There is no stage either. Bring earphones.', '没有后台，也没有前台。请自带耳机。']] },
  { id: 'pixel', from: ['Dead pixel', '坏点'], colour: '#50525e', days: 3, title: ['Stop wiping', '别擦了'], text: [['I am not dust.', '我不是灰。']] },
  { id: 'letter', from: ['Popsicle Weekly', '冰棍周刊'], colour: '#38b6ff', days: 5, title: ['Issue 214: Is pink a flavour?', '第 214 期：粉色算不算一种口味？'], leave: true, text: [['You are receiving this because you once looked at a popsicle.', '你收到这封信，是因为你曾经看过一眼冰棍。'], ['In this issue: a popsicle stick that became a bookmark, and ten ways to eat faster than the sun.', '本期内容：一根冰棍棒如何成为书签；比太阳吃得更快的十种办法。']] },
];

export class Mail extends App {
  constructor(desk) {
    super(desk, { app: 'mail', title: () => t('app.mail'), width: 740, height: 450, least: [520, 320] });
    this.at = 'claude';
    this.read = new Set(['claude']);
    this.dodges = 0;
    this.body.addEventListener('click', event => {
      const id = event.target.closest('[data-mail]')?.dataset.mail;
      if (id && id !== this.at) { this.at = id; this.read.add(id); this.list(); this.letter(); animate(this.find('.letter').firstElementChild, [{ opacity: 0, transform: 'translateX(18px)' }, { opacity: 1, transform: 'none' }], spring(0.36, 1)); }
      if (event.target.closest('.leave')) this.leave();
    });
    this.body.addEventListener('pointerover', event => { if (event.pointerType !== 'touch' && event.target.closest('.leave')) this.dodge(event.target.closest('.leave')); });
  }

  draw() {
    this.body.innerHTML = `<div class="mail-list" data-move></div><div class="app-main"><header class="app-bar" data-move></header><div class="app-scroll letter"></div></div>`;
    this.list();
    this.letter();
  }

  list() { this.find('.mail-list').innerHTML = mails.filter(mail => !mail.isGone).map(mail => `<button type="button" data-mail="${mail.id}" class="${this.read.has(mail.id) ? '' : 'is-new'}" ${mail.id === this.at ? 'aria-current="true"' : ''}><b>${say(mail.from)}</b><small>${date(new Date(Date.now() - mail.days * 864e5), { month: 'numeric', day: 'numeric' })}</small><span>${say(mail.title)}</span><p>${say(mail.text[0])}</p></button>`).join(''); }

  letter() {
    const mail = mails.find(one => one.id === this.at), name = say(mail.from);
    this.dodges = 0;
    this.find('.letter').innerHTML = `<div><div class="letter-top"><i style="background:${mail.colour}">${escape(name[0])}</i><div><b>${name}</b><small>${t('mail.to')}</small></div></div><h2>${say(mail.title)}</h2>${mail.text.map(line => `<p>${say(line)}</p>`).join('')}${mail.leave ? `<div class="letter-leave"><button type="button" class="push leave">${t('mail.leave')}</button></div>` : ''}</div>`;
  }

  /** It jumps away from the pointer, five times. Then it gives up. */
  dodge(button) {
    if (calm.matches || this.dodges >= 5) return;
    this.dodges += 1;
    const words = [['Unsubscribe', '退订'], ['Sure?', '真的？'], ['But we have popsicles', '可是我们有冰棍'], ['One more issue!', '再看一期嘛'], ['Fine, you win', '好吧，你赢了']];
    button.textContent = say(words[this.dodges - 1]);
    const room = button.parentElement.getBoundingClientRect(), isLast = this.dodges === 5;
    const x = isLast ? 0 : (this.dodges % 2 ? 0.55 : 0.1) * (room.width - 150) + Math.random() * 40, y = isLast ? 0 : (this.dodges % 3) * 26;
    button.style.transform = `translate(${x}px, ${y}px) rotate(${isLast ? 0 : this.dodges % 2 ? 6 : -6}deg)`;
  }

  leave() {
    const mail = mails.find(one => one.leave);
    mail.isGone = true;
    found('leave');
    animate(this.find('.letter').firstElementChild, [{ opacity: 1, transform: 'none' }, { opacity: 0, transform: 'scale(.4) translateY(120px) rotate(-8deg)' }], { duration: 300, easing: 'cubic-bezier(.5, 0, .9, .5)' }).onfinish = () => { this.at = 'claude'; this.list(); this.letter(); };
  }
}
