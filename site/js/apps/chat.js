// Messages: the monster answers. Some wishes come with effects.
import { t, say } from '../i18n.js';
import { icon } from '../icons.js';
import { App, escape } from './app.js';
import { animate, spring, celebrate } from '../motion.js';
import { found } from '../eggs.js';

/** What it understands, what it says to it, and what happens. */
const answers = [
  [/新年|happy new year|2027/i, ['Happy New Year! Look up!', '新年快乐！快抬头！'], desk => { celebrate('fireworks'); desk.notch.buddy.perform('cheer'); found('wish'); }],
  [/生日|birthday/i, ['For me? I have no idea how old I am!', '给我过吗？我都不知道自己几岁！'], () => celebrate('balloons')],
  [/恭喜|祝贺|congrat|厉害|awesome/i, ['We did it! What did we do?', '我们做到了！我们做了什么？'], () => celebrate('confetti')],
  [/来一段|表演|动作|trick|dance|show/i, ['Watch the notch.', '看刘海。'], desk => desk.notch.showAct()],
  [/眼睛|看|eye|look/i, ['I am all eyes.', '我眼睛特别多。'], () => celebrate('eyes')],
  [/爱|喜欢|love|like/i, ['My tongue is blushing.', '我舌头都红了。本来就是红的。']],
  [/你好|嗨|哈喽|hello|\bhi\b|hey/i, ['Hi! Careful, I may lick the screen.', '你好！小心点，我可能会舔屏幕。']],
  [/冰棍|吃|饿|food|hungry|popsicle/i, ['Blue and pink. Always blue and pink.', '蓝粉双拼，永远是蓝粉双拼。']],
  [/claude|codex|代码|bug|code/i, ['Claude does the work. I do the looking busy.', '活是 Claude 干的，我负责装忙。']],
  [/再见|拜拜|晚安|bye|night/i, ['I live here. Where would I go? Bye!', '我就住这儿，能去哪儿？拜拜！'], desk => desk.notch.buddy.perform('wave')],
];
const shrugs = [['Hm-hm.', '嗯嗯。'], ['I nodded. You could not see it, I have no neck.', '我点头了。你没看见，因为我没脖子。'], ['Say that again, but to the camera.', '再说一遍，对着摄像头说。'], ['Interesting! Do you have a popsicle?', '有意思！你有冰棍吗？']];
const wishes = [['Happy New Year!', '新年快乐！'], ['Do a trick', '来一段'], ['Happy birthday', '生日快乐']];

export class Chat extends App {
  constructor(desk) {
    super(desk, { app: 'chat', title: () => t('app.chat'), width: 420, height: 520, least: [320, 360] });
    this.said = [{ text: ['Psst. Up here, next to the camera.', '喂，上面，摄像头旁边。'] }, { text: ['You can write to me. I am not busy. I only look busy.', '可以给我发消息，我不忙，我只是看起来忙。'] }];
    this.shrug = 0;
    this.body.addEventListener('submit', event => { event.preventDefault(); this.send(this.find('input').value.trim()); });
    this.body.addEventListener('click', event => { const wish = event.target.closest('[data-wish]'); if (wish) this.send(wish.textContent); });
  }

  draw() {
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone chat-head" data-move><span><img src="media/icon.webp" alt=""><small>${t('chat.name')}</small></span></header><div class="app-scroll bubbles" aria-live="polite">${this.said.map(one => this.bubble(one)).join('')}</div>
      <div class="wishes">${wishes.map(wish => `<button type="button" data-wish="1">${say(wish)}</button>`).join('')}</div><form class="chat-form"><input type="text" autocomplete="off" maxlength="200" placeholder="${t('chat.write')}" aria-label="${t('chat.write')}"><button type="submit" aria-label="${t('chat.send')}">${icon('up', 16)}</button></form></div>`;
    this.list = this.find('.bubbles');
    this.list.scrollTop = 1e6;
  }

  bubble({ text, isMine }) { return `<p class="bubble ${isMine ? 'is-mine' : ''}">${escape(say(text))}</p>`; }

  add(one, from) {
    const before = this.list.scrollHeight;
    this.said.push(one);
    this.list.insertAdjacentHTML('beforeend', this.bubble(one));
    const bubble = this.list.lastElementChild, move = this.list.scrollHeight - before;
    this.list.scrollTop = 1e6;
    if (this.list.scrollHeight > this.list.clientHeight) [...this.list.children].slice(-9, -1).forEach(other => animate(other, [{ transform: `translateY(${move}px)` }, { transform: 'none' }], spring(0.42, 0.9)));
    const to = bubble.getBoundingClientRect();
    animate(bubble, from ? [{ transform: `translateY(${from.top - to.top}px) scale(1.06, .9)`, opacity: 0.4 }, { transform: 'none', opacity: 1 }] : [{ transform: 'scale(.3)', opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.44, 0.7));
  }

  send(text) {
    if (!text) return;
    const input = this.find('input');
    this.add({ text, isMine: true }, input.getBoundingClientRect());
    input.value = '';
    const answer = answers.find(([words]) => words.test(text)) ?? [null, shrugs[this.shrug++ % shrugs.length]];
    setTimeout(() => {
      this.list.querySelector('.is-typing')?.remove();
      this.list.insertAdjacentHTML('beforeend', '<p class="bubble is-typing"><i></i><i></i><i></i></p>');
      this.list.scrollTop = 1e6;
      animate(this.list.lastElementChild, [{ transform: 'scale(.3)', opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.4, 0.7));
    }, 450);
    setTimeout(() => { this.list.querySelector('.is-typing')?.remove(); this.add({ text: answer[1] }); answer[2]?.(this.desk); }, 1700);
  }
}
