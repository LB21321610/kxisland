// How things move here: springs instead of fixed curves, the genie into the Dock, and what rains down when there is something to celebrate.
import { calm } from './store.js';

/** SwiftUI's spring: `response` in seconds, `damping` 1 comes to rest without a bounce. */
export class Spring {
  constructor(value) { this.value = this.target = value; this.speed = 0; }
  aim(target, response, damping) { this.target = target; this.pull = (2 * Math.PI / response) ** 2; this.drag = 4 * Math.PI * damping / response; }
  /** false at rest. */
  step(seconds) {
    if (this.pull === undefined) return false;
    for (let left = seconds; left > 0; left -= 1 / 240) {
      const part = Math.min(left, 1 / 240);
      this.speed += ((this.target - this.value) * this.pull - this.speed * this.drag) * part;
      this.value += this.speed * part;
    }
    if (Math.abs(this.target - this.value) < 0.05 && Math.abs(this.speed) < 0.5) { this.value = this.target; this.speed = 0; return false; }
    return true;
  }
}

const hasLinear = CSS.supports('transition-timing-function', 'linear(0, 1)');
const made = new Map();
/** The same spring as an easing that the browser can run by itself: { duration, easing }. */
export function spring(response = 0.42, damping = 0.8) {
  const key = `${response} ${damping}`;
  if (made.has(key)) return made.get(key);
  const speed = 2 * Math.PI / response, duration = Math.min(1.6, 6.2 / (Math.min(damping, 1) * speed));
  let easing = damping < 1 ? 'cubic-bezier(.3, 1.25, .5, 1)' : 'cubic-bezier(.2, .8, .2, 1)';
  if (hasLinear) {
    const points = Array.from({ length: 41 }, (_, index) => {
      const at = index / 40 * duration, fade = Math.exp(-damping * speed * at);
      if (damping >= 1) return 1 - fade * (1 + speed * at);
      const swing = speed * Math.sqrt(1 - damping ** 2);
      return 1 - fade * (Math.cos(swing * at) + damping * speed / swing * Math.sin(swing * at));
    });
    points[40] = 1;
    easing = `linear(${points.map(point => point.toFixed(4)).join(',')})`;
  }
  const result = { duration: duration * 1000, easing };
  made.set(key, result);
  return result;
}
const style = document.documentElement.style;
for (const [name, ...values] of [['spring', 0.42, 0.74], ['glide', 0.4, 1]]) {
  const { duration, easing } = spring(...values);
  style.setProperty(`--${name}`, `${Math.round(duration)}ms ${easing}`);
}

/** element.animate, without the movement for those who asked for none. */
export const animate = (element, frames, options = spring()) => element.animate(frames, calm.matches ? { ...options, duration: 0, delay: 0 } : options);

/** Runs `change`, and lets everything in `elements` glide from its old place to its new one. */
export function glide(elements, change, options = spring(0.42, 0.86)) {
  const before = new Map([...elements()].map(element => [element.dataset.key, element.getBoundingClientRect()]));
  change();
  [...elements()].forEach((element, index) => {
    const from = before.get(element.dataset.key), to = element.getBoundingClientRect();
    if (!from) animate(element, [{ opacity: 0, transform: 'scale(.6)' }, { opacity: 1, transform: 'none' }], { ...options, delay: Math.min(index, 12) * 14, fill: 'backwards' });
    else if (to.width && (from.left !== to.left || from.top !== to.top || from.width !== to.width)) animate(element, [{ transformOrigin: '0 0', transform: `translate(${from.left - to.left}px, ${from.top - to.top}px) scale(${from.width / to.width})` }, { transformOrigin: '0 0', transform: 'none' }], options);
  });
}

/** From the rectangle `from` into the place `element` has now. */
export function fly(element, from, options = spring(0.44, 0.82), isBack = false) {
  const to = element.getBoundingClientRect();
  const away = { transformOrigin: '0 0', transform: `translate(${from.left - to.left}px, ${from.top - to.top}px) scale(${from.width / to.width}, ${from.height / to.height})` }, here = { transformOrigin: '0 0', transform: 'none' };
  return animate(element, isBack ? [here, away] : [away, here], options);
}

// The genie

/** Maps a strip (width x height) onto a trapezium: its upper edge from `left` at `top`, its lower edge from `left2` at `top2`. */
function trapezium(width, height, left, top, wide, left2, top2, wide2) {
  const far = wide / wide2, k = (far - 1) / height;
  return `matrix3d(${wide / width},0,0,0,${(left2 * far - left) / height},${(top2 * far - top) / height},0,${k},0,0,1,0,${left},${top},0,1)`;
}
const smooth = part => { const at = Math.min(1, Math.max(0, part)); return at * at * (3 - 2 * at); };

/** Pours a window into the Dock, or out of it again. The window is cut into strips, and each is bent a little further than the one above. */
export function genie(element, icon, isBack = false) {
  if (calm.matches) return Promise.resolve();
  const box = element.getBoundingClientRect(), to = icon.getBoundingClientRect();
  // A page full of settings is copied into fewer strips than an empty window.
  const count = Math.max(8, Math.min(26, Math.round(9000 / element.querySelectorAll('*').length))), height = box.height / count;
  const holder = document.createElement('div');
  holder.className = 'genie';
  const scrolled = [...element.querySelectorAll('*')].flatMap((one, index) => one.scrollTop ? [[index, one.scrollTop]] : []);
  const model = element.cloneNode(true);
  // A page or a film inside would load again in every strip.
  model.querySelectorAll('iframe, video').forEach(one => one.replaceWith(document.createElement('div')));
  const strips = Array.from({ length: count }, (_, index) => {
    const strip = document.createElement('div'), copy = model.cloneNode(true);
    strip.style.cssText = `width:${box.width}px;height:${height + 4}px`;
    copy.hidden = false;
    copy.inert = true;
    copy.style.cssText = `position:absolute;left:0;top:${-index * height}px;width:${box.width}px;height:${box.height}px;translate:none;transform:none;transition:none;visibility:visible`;
    strip.append(copy);
    holder.append(strip);
    return strip;
  });
  document.body.append(holder);
  for (const strip of strips) { const all = strip.firstChild.querySelectorAll('*'); for (const [index, top] of scrolled) all[index].scrollTop = top; }
  const bend = at => {
    // First the lower edge reaches down and the sides close in; then everything slides through.
    const reach = smooth(at / 0.5), slide = smooth((at - 0.22) / 0.78), goal = to.top + to.height * 0.3;
    const top = box.top + (goal - box.top) * slide, bottom = box.bottom + (goal + 4 - box.bottom) * reach;
    const edge = y => { const near = smooth((y - box.top) / (goal - box.top)) * reach; return [box.left + (to.left + to.width * 0.1 - box.left) * near, box.width + (to.width * 0.8 - box.width) * near]; };
    strips.forEach((strip, index) => {
      const y = top + (bottom - top) * index / count, y2 = top + (bottom - top) * (index + 1) / count, [left, wide] = edge(y), [left2, wide2] = edge(y2);
      strip.style.transform = trapezium(box.width, height, left, y, wide, left2, Math.max(y + 0.05, y2), wide2);
    });
    holder.style.opacity = Math.min(1, (1 - at) * 9);
  };
  bend(isBack ? 1 : 0);
  element.style.visibility = 'hidden';
  return new Promise(done => {
    const length = 520;
    let start;
    const step = now => {
      start ??= now;
      const part = Math.min(1, (now - start) / length);
      bend(isBack ? 1 - part : part);
      if (part < 1) requestAnimationFrame(step); else { element.style.visibility = ''; holder.remove(); done(); }
    };
    requestAnimationFrame(step);
  });
}

// Celebrations

const colours = ['#ff5f7e', '#ffb02e', '#6fd24a', '#38b6ff', '#a06bff', '#ff8a4c'];
const between = (low, high) => low + Math.random() * (high - low);
const pick = list => list[Math.floor(Math.random() * list.length)];

const parties = {
  confetti: () => Array.from({ length: 170 }, () => {
    const isLeft = Math.random() < 0.5;
    return { x: isLeft ? -10 : innerWidth + 10, y: innerHeight * 0.72, sx: between(260, 1150) * (isLeft ? 1 : -1), sy: between(-1250, -520), pull: 1150, air: 1.3, turn: between(0, 6), spin: between(-9, 9), size: between(6, 12), life: 4, colour: pick(colours), shape: 'paper' };
  }),
  balloons: () => Array.from({ length: 22 }, (_, index) => ({ x: between(0.04, 0.96) * innerWidth, y: innerHeight + between(50, 560), sx: 0, sy: between(-330, -210), pull: 0, air: 0, turn: between(0, 6), spin: 0, size: between(26, 46), life: 8, colour: colours[index % colours.length], shape: 'balloon' })),
  fireworks: () => Array.from({ length: 9 }, (_, index) => {
    const x = between(0.14, 0.86) * innerWidth, y = between(0.14, 0.46) * innerHeight, colour = pick(colours), wait = index * 0.34;
    return Array.from({ length: 64 }, () => { const angle = between(0, Math.PI * 2), speed = between(0.3, 1) * 400; return { x, y, sx: Math.cos(angle) * speed, sy: Math.sin(angle) * speed, pull: 190, air: 1.7, size: between(1.6, 3.2), life: between(1, 1.8), wait, colour: Math.random() < 0.2 ? '#fff' : colour, shape: 'spark' }; });
  }).flat(),
  eyes: () => Array.from({ length: 90 }, () => ({ x: innerWidth / 2 + between(-70, 70), y: 20, sx: between(-620, 620), sy: between(-120, 320), pull: 900, air: 0.2, turn: 0, spin: between(-8, 8), size: between(10, 26), life: 5, bounce: between(0.45, 0.75), shape: 'eye' })),
};
const shapes = {
  paper(pen, one) { pen.rotate(one.turn); pen.scale(1, Math.cos(one.turn * 1.7)); pen.fillStyle = one.colour; pen.fillRect(-one.size / 2, -one.size / 3, one.size, one.size / 1.5); },
  spark(pen, one) { pen.globalAlpha = Math.max(0, one.left / one.life); pen.strokeStyle = one.colour; pen.lineWidth = one.size; pen.lineCap = 'round'; pen.beginPath(); pen.moveTo(0, 0); pen.lineTo(-one.sx * 0.035, -one.sy * 0.035); pen.stroke(); },
  balloon(pen, one) {
    pen.rotate(Math.sin(one.turn + one.left * 1.6) * 0.09);
    pen.strokeStyle = '#ffffff90'; pen.lineWidth = 1.2; pen.beginPath(); pen.moveTo(0, one.size * 1.2); pen.quadraticCurveTo(8, one.size * 2, 0, one.size * 3); pen.stroke();
    pen.fillStyle = one.colour; pen.beginPath(); pen.ellipse(0, 0, one.size * 0.86, one.size * 1.08, 0, 0, 7); pen.fill();
    pen.beginPath(); pen.moveTo(-6, one.size * 1.2); pen.lineTo(6, one.size * 1.2); pen.lineTo(0, one.size); pen.fill();
    pen.fillStyle = '#ffffff70'; pen.beginPath(); pen.ellipse(-one.size * 0.34, -one.size * 0.42, one.size * 0.15, one.size * 0.28, 0.5, 0, 7); pen.fill();
  },
  eye(pen, one) { pen.rotate(one.turn); pen.fillStyle = '#fff'; pen.beginPath(); pen.arc(0, 0, one.size, 0, 7); pen.fill(); pen.fillStyle = '#111'; pen.beginPath(); pen.arc(one.size * 0.28, one.size * 0.1, one.size * 0.5, 0, 7); pen.fill(); pen.fillStyle = '#fff'; pen.beginPath(); pen.arc(one.size * 0.42, -one.size * 0.08, one.size * 0.15, 0, 7); pen.fill(); },
};

let flying = [], canvas = null;
/** 'confetti', 'balloons', 'fireworks' or 'eyes', over everything. */
export function celebrate(kind) {
  if (calm.matches) return;
  flying.push(...parties[kind]().map(one => ({ ...one, left: one.life })));
  if (canvas) return;
  canvas = document.createElement('canvas');
  canvas.className = 'party';
  const sharp = Math.min(2, devicePixelRatio);
  canvas.width = innerWidth * sharp; canvas.height = innerHeight * sharp;
  document.body.append(canvas);
  const pen = canvas.getContext('2d');
  let last = performance.now();
  const step = now => {
    const seconds = Math.min(0.04, (now - last) / 1000);
    last = now;
    pen.setTransform(1, 0, 0, 1, 0, 0);
    pen.clearRect(0, 0, canvas.width, canvas.height);
    for (const one of flying) {
      if (one.wait > 0) { one.wait -= seconds; continue; }
      one.left -= seconds;
      one.sy += one.pull * seconds;
      one.sx *= 1 - one.air * seconds; one.sy *= 1 - one.air * seconds;
      one.x += one.sx * seconds; one.y += one.sy * seconds;
      one.turn += (one.spin ?? 0) * seconds;
      if (one.bounce && one.y > innerHeight - one.size && one.sy > 0) { one.y = innerHeight - one.size; one.sy *= -one.bounce; one.sx *= 0.8; one.spin = one.sx / one.size; }
      pen.setTransform(sharp, 0, 0, sharp, one.x * sharp, one.y * sharp);
      pen.globalAlpha = Math.min(1, one.left * 2);
      if (one.left > 0) shapes[one.shape](pen, one);
    }
    flying = flying.filter(one => one.left > 0);
    if (flying.length) requestAnimationFrame(step); else { canvas.remove(); canvas = null; }
  };
  requestAnimationFrame(step);
}
