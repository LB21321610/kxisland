// Calendar: months that slide, and days on which something happens.
import { t, say, date } from '../i18n.js';
import { icon } from '../icons.js';
import { App } from './app.js';
import { animate, spring, celebrate } from '../motion.js';
import { found } from '../eggs.js';

/** month-day: colour, what it is, a line about it, what it sets off. */
const days = {
  '1-1': ['#ff5f7e', ['New Year’s Day', '元旦'], ['The notch is one year older and has not grown.', '刘海又老了一岁，一点没长大。'], 'fireworks'],
  '2-14': ['#ff5f7e', ['Valentine’s Day', '情人节'], ['Dinner with the camera. It blinked first.', '和摄像头吃晚饭，它先眨的眼。'], 'confetti'],
  '3-14': ['#a06bff', ['Pi Day', '圆周率日'], ['3.14159265… the corner radius is 14, though.', '3.14159265……不过圆角半径是 14。']],
  '4-1': ['#ffb02e', ['April Fools’ Day', '愚人节'], ['Nothing unusual planned.', '没有安排任何特别的事。'], 'flip'],
  '7-1': ['#ff5147', ['Canada Day', '加拿大国庆日'], ['Fireworks from the rooftop.', '在天台上看烟花。'], 'fireworks'],
  '10-31': ['#ff8a4c', ['Halloween', '万圣节'], ['Costume: a hole-punch.', '今年扮成挖孔屏。'], 'eyes'],
  '12-25': ['#35b56a', ['Christmas', '圣诞节'], ['The present was a smaller notch.', '拆开礼物，是个更小的刘海。'], 'confetti'],
  '12-31': ['#a06bff', ['New Year’s Eve', '跨年夜'], ['Fix one last bug, then go up to the roof.', '修完最后一个 bug 就上天台。']],
};
const weekly = { 1: ['#38b6ff', ['Stand-up', '站会'], ['Everyone stands. The monster hangs.', '大家站着，小怪兽挂着。']], 4: ['#6fd24a', ['Yo-yo practice', '溜溜球练习'], ['Second trick still pending.', '第二个动作还没学会。']] };

export class Calendar extends App {
  constructor(desk) {
    super(desk, { app: 'calendar', title: () => t('app.calendar'), width: 740, height: 500, least: [560, 400] });
    this.reset();
    this.win.onClose = () => this.reset();
    this.body.addEventListener('click', event => {
      const step = event.target.closest('[data-month]')?.dataset.month, day = event.target.closest('[data-day]')?.dataset.day;
      if (step === '0') { const now = new Date(), way = Math.sign(now.getFullYear() * 12 + now.getMonth() - this.year * 12 - this.month); this.reset(); this.turn(0, way); } else if (step) this.turn(Number(step));
      if (day) this.choose(Number(day));
    });
    this.body.addEventListener('wheel', event => {
      if (Math.abs(event.deltaY) + Math.abs(event.deltaX) < 12 || this.isTurning) return;
      this.isTurning = true;
      setTimeout(() => { this.isTurning = false; }, 420);
      this.turn(Math.sign(event.deltaY || event.deltaX));
    }, { passive: true });
  }

  reset() { const now = new Date(); Object.assign(this, { year: now.getFullYear(), month: now.getMonth(), day: now.getDate() }); }
  event(month, day, weekday) { return days[`${month + 1}-${day}`] ?? weekly[weekday]; }

  draw() {
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone" data-move><b class="bar-title"></b><span class="bar-tools"><button type="button" data-month="-1" aria-label="${t('Previous')}">${icon('left', 16)}</button><button type="button" class="push" data-month="0">${t('calendar.today')}</button><button type="button" data-month="1" aria-label="${t('Next')}">${icon('right', 16)}</button></span></header>
      <div class="month-names">${Array.from({ length: 7 }, (_, index) => `<span>${date(new Date(2023, 0, 1 + index), { weekday: 'short' })}</span>`).join('')}</div><div class="month-holder"></div><footer class="day-card"></footer></div>`;
    this.find('.month-holder').append(this.sheet());
    this.card();
  }

  sheet() {
    const first = new Date(this.year, this.month, 1).getDay(), count = new Date(this.year, this.month + 1, 0).getDate(), now = new Date(), sheet = document.createElement('div');
    sheet.className = 'month-sheet';
    sheet.innerHTML = Array.from({ length: 42 }, (_, index) => {
      const day = index - first + 1;
      if (day < 1 || day > count) return '<span></span>';
      const event = this.event(this.month, day, index % 7), isToday = day === now.getDate() && this.month === now.getMonth() && this.year === now.getFullYear();
      return `<button type="button" class="day ${isToday ? 'is-today' : ''} ${day === this.day ? 'is-chosen' : ''}" data-day="${day}"><b>${day}</b>${event ? `<i style="--event:${event[0]}">${say(event[1])}</i>` : ''}</button>`;
    }).join('');
    this.find('.bar-title').textContent = date(new Date(this.year, this.month, 1), { year: 'numeric', month: 'long' });
    return sheet;
  }

  turn(step, way = step) {
    if (step) { const next = new Date(this.year, this.month + step, 1); this.year = next.getFullYear(); this.month = next.getMonth(); this.day = 0; }
    const holder = this.find('.month-holder'), old = holder.lastChild, fresh = this.sheet();
    holder.append(fresh);
    if (!way) { old.remove(); this.card(); return; }
    animate(old, [{ transform: 'none', opacity: 1 }, { transform: `translateY(${-way * 100}%)`, opacity: 0 }], spring(0.45, 1)).onfinish = () => old.remove();
    animate(fresh, [{ transform: `translateY(${way * 100}%)`, opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.45, 1));
    this.card();
  }

  choose(day) {
    this.day = day;
    this.body.querySelectorAll('.day').forEach(one => one.classList.toggle('is-chosen', Number(one.dataset.day) === day));
    this.card();
    animate(this.find('.day-card'), [{ transform: 'translateY(10px)', opacity: 0.3 }, { transform: 'none', opacity: 1 }], spring(0.36, 0.8));
    const party = days[`${this.month + 1}-${day}`]?.[3];
    if (party === 'flip') { found('fool'); animate(this.win.element, [{ transform: 'none' }, { transform: 'rotate(180deg)', offset: 0.28, easing: 'linear' }, { transform: 'rotate(180deg)', offset: 0.72, easing: 'cubic-bezier(.4, 0, .2, 1)' }, { transform: 'rotate(360deg)' }], { duration: 3000, easing: 'cubic-bezier(.4, 0, .2, 1)' }); } else if (party) celebrate(party);
  }

  card() {
    const when = this.day && new Date(this.year, this.month, this.day), event = when && this.event(this.month, this.day, when.getDay());
    this.find('.day-card').innerHTML = when ? `<b>${date(when, { month: 'long', day: 'numeric', weekday: 'long' })}</b><span>${event ? `<i style="--event:${event[0]}"></i>${say(event[1])}<small>${say(event[2])}</small>` : `<small>${t('calendar.free')}</small>`}</span>` : `<small>${t('calendar.choose')}</small>`;
  }
}
