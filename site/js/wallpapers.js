// Three pictures of our own, made of a few waves each: whole, for a window or a thumbnail, and in layers, for the desktop itself.
import { animate } from './motion.js';
import { calm } from './store.js';
import { found } from './eggs.js';

const wave = (top, height, length, shift) => {
  let path = `M-80 1060V${top}`;
  for (let x = -80; x <= 1680; x += 40) path += `L${x} ${(top + Math.sin((x + shift) / length) * height + Math.sin((x + shift) / length * 2.3) * height * 0.28).toFixed(1)}`;
  return `${path}V1060Z`;
};
const picture = (body, box = '0 0 1600 1000', fit = 'xMidYMid slice') => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${box}" preserveAspectRatio="${fit}">${body}</svg>`)}`;
const sky = stops => `<defs><linearGradient id="s" x1="0" y1="0" x2="0" y2="1">${stops.map(([at, colour]) => `<stop offset="${at}" stop-color="${colour}"/>`).join('')}</linearGradient></defs><rect width="1600" height="1000" fill="url(#s)"/>`;

const papers = [
  { sky: [[0, '#1b1838'], [0.38, '#4a2a5e'], [0.62, '#c4566a'], [0.78, '#ff9a62']], sun: [1120, 640, 150, '#ffd9a0'],
    hills: [['#a8446a', 700, 46, 210, 0], ['#6f2f62', 770, 40, 170, 420], ['#452354', 845, 34, 230, 90], ['#241639', 915, 26, 190, 640]] },
  { sky: [[0, '#c9f26a'], [0.55, '#eafbd0'], [0.8, '#fdf3e3']], sun: [420, 380, 170, '#ff7fa6'],
    hills: [['#8edc4f', 590, 60, 260, 300], ['#4fb96a', 690, 48, 200, 40], ['#21876a', 800, 42, 240, 700], ['#124b4a', 905, 30, 180, 200]] },
  { sky: [[0, '#ffb7d0'], [0.5, '#ffd9dc'], [1, '#fff0e2']], bubbles: [[260, 300, 130], [520, 720, 210], [1250, 260, 190], [1020, 620, 90], [1430, 700, 120], [780, 260, 60], [140, 800, 80]],
    hills: [['#ff9e6b', 880, 34, 230, 120], ['#f2703f', 940, 22, 180, 500]] },
];
const ball = ([x, y, r]) => `<circle cx="${x}" cy="${y}" r="${r}" fill="#fff" fill-opacity=".34"/><circle cx="${x - r * 0.3}" cy="${y - r * 0.35}" r="${r * 0.14}" fill="#fff" fill-opacity=".8"/>`;
export const wallpapers = papers.map(({ sky: stops, sun, bubbles = [], hills }) => picture(sky(stops) + (sun ? `<circle cx="${sun[0]}" cy="${sun[1]}" r="${sun[2]}" fill="${sun[3]}"/>` : '') + bubbles.map(ball).join('') + hills.map(([colour, ...rest]) => `<path d="${wave(...rest)}" fill="${colour}"/>`).join('')));

const place = ([x, y, r]) => `left:${(x - r) / 16}%;top:${(y - r) / 10}%;width:${r / 8}%`;
const night = picture(`${Array.from({ length: 130 }, (_, index) => `<circle cx="${(index * 397.3) % 1600}" cy="${(index * 211.7) % 620}" r="${0.8 + index % 4 * 0.45}" fill="#fff" opacity="${0.35 + index % 5 * 0.13}"/>`).join('')}`);

/** The wallpaper behind everything. Nothing in it moves by itself: whatever does would have to be blurred again behind each piece of glass. */
export class Paper {
  /** `onNight`: told when the sun has gone, or come back. */
  constructor(desk, onNight) {
    this.desk = desk;
    this.isNight = false;
    desk.addEventListener('click', event => {
      if (event.target.closest('.sun')) { this.isNight = !this.isNight; desk.classList.toggle('is-night', this.isNight); onNight(this.isNight); if (this.isNight) found('sun'); }
      const bubble = event.target.closest('.bubble-ball');
      if (bubble) this.pop(bubble);
    });
  }

  show(index) {
    const { sky: stops, sun, bubbles = [], hills } = papers[index], old = this.desk.querySelector('.paper'), paper = document.createElement('div');
    paper.className = 'paper';
    paper.innerHTML = `<img src="${picture(sky(stops))}" alt="" draggable="false"><img class="stars" src="${night}" alt="" draggable="false"><i class="falling"></i>${sun ? `<i class="sun" style="${place(sun)};--sun:${sun[3]}"><u></u></i>` : ''}${bubbles.map(one => `<i class="bubble-ball" style="${place(one)}"></i>`).join('')}${hills.map(([colour, top, height, ...rest]) => {
      const from = top - height * 1.3;
      return `<img src="${picture(`<path d="${wave(top, height, ...rest)}" fill="${colour}"/>`, `-60 ${from} 1720 ${1040 - from}`, 'none')}" alt="" draggable="false" style="left:-3.75%;top:${from / 10}%;width:107.5%;height:${(1040 - from) / 10}%">`;
    }).join('')}<i class="dusk"></i>`;
    this.desk.append(paper);
    if (!old) return;
    animate(paper, [{ opacity: 0, transform: 'scale(1.06)' }, { opacity: 1, transform: 'none' }], { duration: 620, easing: 'cubic-bezier(.3, .7, .2, 1)' }).onfinish = () => old.remove();
  }

  pop(bubble) {
    if (calm.matches || bubble.getAnimations().length) return;
    bubble.animate([{ transform: 'none', opacity: 1 }, { transform: 'scale(1.16)', opacity: 0, offset: 0.06, easing: 'step-end' }, { transform: 'scale(0)', opacity: 0, offset: 0.6, easing: 'cubic-bezier(.3, 1.5, .5, 1)' }, { transform: 'none', opacity: 1 }], { duration: 2200, easing: 'ease-out' });
  }
}
