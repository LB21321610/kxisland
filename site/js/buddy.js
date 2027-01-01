// The notch buddy: the app's own pictures and clips, in the app's own places.
// Between two clips it is a picture with live eyes; in headphones and at its
// laptop it moves by reels (sheets of frames). See NotchBuddyView.swift.
import { get, calm } from './store.js';

const canvas = { width: 140, height: 100 }, feet = { x: 50, y: 31 }, size = 0.94;
const film = { x: 24, y: 0, width: 54, height: 34, columns: 8 };
const sockets = { standing: [[45.106, 10.889], [53.920, 11.306]], umbrella: [[43.600, 12.702], [52.397, 12.953]] };
const ball = { radius: [4.370, 3.407], spread: [0.40, 0.42] };
const first = { listening: 'tune_groove', working: 'tapL', jamming: 'jam_nodL' };
const looks = { listening: 'tune', working: 'work', jamming: 'jam' };

const enter = { standing: [], umbrella: ['rain_in'], listening: ['tune_in'], working: ['work_in'], jamming: ['tune_in', 'jam_open'] };
const leave = { standing: [], umbrella: ['rain_out'], listening: ['tune_out'], working: ['work_out'], jamming: ['jam_close', 'tune_out'] };
const short = { 'working>jamming': ['jam_on'], 'jamming>working': ['jam_off'], 'listening>jamming': ['jam_open'], 'jamming>listening': ['jam_close'] };
const way = (from, to) => from === to ? [] : short[`${from}>${to}`] ?? [...leave[from], ...enter[to]];
const ends = {
  rain_in: 'umbrella', rain_drink: 'umbrella', tune_in: 'listening', tune_guitar: 'listening', tune_dj: 'listening', tune_record: 'listening', jam_close: 'listening',
  work_in: 'working', work_spark: 'working', work_idea: 'working', jam_off: 'working', jam_on: 'jamming', jam_open: 'jamming',
};
export const acts = {
  buddy: ['yoyo', 'gum', 'fish', 'lick', 'bungee', 'dangle', 'wave'],
  gem: ['goldfish', 'highnote', 'mictoss', 'gum', 'wave'],
};
const pastimes = { listening: ['tune_guitar', 'tune_dj'], working: ['work_spark', 'work_idea'], umbrella: ['rain_drink'] };

const data = fetch('media/reels.json').then(answer => answer.json());
// Only Safari shows the transparency of HEVC, and it shows none in VP9.
const isSafari = /^((?!chrome|android|crios|fxios).)*safari/i.test(navigator.userAgent) || /iphone|ipad/i.test(navigator.userAgent);
const clips = new Map();
/** The whole clip at once: then it plays without a stutter, also from servers that cannot send parts. */
function clip(name) {
  if (!clips.has(name)) {
    clips.set(name, fetch(`media/clips/${name}.${isSafari ? 'mov' : 'webm'}`).then(answer => {
      if (!answer.ok) throw new Error(name);
      return answer.blob();
    }).then(blob => URL.createObjectURL(blob)).catch(() => { clips.delete(name); return null; }));
  }
  return clips.get(name);
}
const pictures = new Map();
/** Kept and decoded, so that it is there in the frame it is needed. */
function picture(name) {
  if (!pictures.has(name)) {
    const image = new Image();
    image.src = `media/${name}.webp`;
    pictures.set(name, { image, isReady: image.decode().catch(() => {}) });
  }
  return pictures.get(name).isReady;
}
/** What it looks like between two clips. */
const standing = (skin, pose) => first[pose] ? `${skin}_reel_${first[pose]}` : skin === 'gem' && pose === 'standing' ? 'gem_reel_stand_idle' : `${skin}_${pose}`;

export const preload = names => names.forEach(clip);

const between = (low, high) => low + Math.random() * (high - low);
const pick = list => list[Math.floor(Math.random() * list.length)];
const now = () => performance.now() / 1000;

export class Buddy {
  /** `beat`: seconds of one beat of the music. */
  constructor({ isAlive = true, beat = () => 0.5 } = {}) {
    this.isAlive = isAlive;
    this.beat = beat;
    this.skin = get('skin');
    this.pose = 'standing';
    this.wanted = 'standing';
    this.queue = [];
    this.isPerforming = false;
    this.isShown = false;
    this.eyes = [[0, 0], [0, 0]];
    this.blinkAt = now() + between(2, 5);
    this.nextAct = now() + between(9, 14);
    this.turned = 0;
    this.element = document.createElement('div');
    this.element.className = 'buddy';
    this.element.setAttribute('aria-hidden', 'true');
    this.element.innerHTML = `<div class="buddy-body"><img class="buddy-picture" alt="" draggable="false"><div class="buddy-film"></div>
      ${[0, 1].map(eye => `<div class="buddy-eye"><div class="buddy-ball"><div class="buddy-pupil" data-eye="${eye}"></div></div><div class="buddy-lid"></div></div>`).join('')}</div><div class="buddy-air"></div>`;
    const find = name => this.element.querySelector(`.buddy-${name}`);
    this.body = find('body'); this.picture = find('picture'); this.film = find('film'); this.air = find('air');
    this.holders = [...this.element.querySelectorAll('.buddy-eye')];
    data.then(all => { this.data = all; this.dress(); });
  }

  /** Where it stands in a notch of this size; x is from the middle of the screen. */
  place(width, height) {
    const full = height / 32, scale = full * size, inset = 14 + Math.max(0, height - 12) / 2;
    this.scale = scale;
    this.element.style.transform = `translate(${width / 2 - inset - feet.x * scale}px, ${feet.y * (full - scale)}px) scale(${scale})`;
  }

  show(isShown, delay = 0) {
    if (isShown === this.isShown) return;
    this.isShown = isShown;
    this.element.style.transition = isShown ? `opacity .15s ease-out ${delay}s` : 'opacity .1s ease-out';
    this.element.style.opacity = isShown ? 1 : 0;
    if (!isShown) { this.drop(); this.pose = this.wanted; this.stand(); } else {
      this.nextAct = now() + between(9, 14);
      this.run();
    }
  }

  // Poses and clips

  become(pose) {
    if (pose === this.wanted) return;
    this.wanted = pose;
    if (!this.isShown || calm.matches) { this.pose = pose; this.stand(); return; }
    if (!this.isPerforming) this.next();
  }

  /** Plays an act from standing, and goes back to what it was doing. */
  perform(name) {
    if (!this.isShown || calm.matches) return;
    // What had been waiting is let go: this is what was asked for now.
    this.queue = [{ act: name }];
    if (!this.isPerforming) this.next();
  }

  async next() {
    const item = this.queue[0];
    let name;
    if (item) {
      const from = { tune_record: 'listening' }[item.act] ?? 'standing', road = way(this.pose, from);
      if (road.length) name = road[0]; else { name = item.act; this.queue.shift(); }
    } else if (this.skin !== get('skin') && this.isAlive) {
      const road = leave[this.pose];
      if (road.length) name = road[0]; else return this.swap();
    } else {
      name = way(this.pose, this.wanted)[0];
    }
    if (!name) { this.isPerforming = false; this.stand(); this.nextAct = now() + between(10, 20); return; }
    this.isPerforming = true;
    const played = await this.play(name);
    if (!played) return;
    this.pose = ends[name] ?? 'standing';
    this.stand();
    this.next();
  }

  /** false when it was told to stop meanwhile. */
  async play(name, skin = this.skin, isLeaving = false) {
    const ticket = this.ticket = isLeaving ? this.ticket : {}, [source] = await Promise.all([clip(`${skin}_${name}`), picture(standing(skin, ends[name] ?? 'standing'))]);
    if (ticket !== this.ticket) return false;
    if (!source) return true;
    const video = document.createElement('video');
    Object.assign(video, { muted: true, playsInline: true, src: source, className: 'buddy-clip' });
    video.disableRemotePlayback = true;
    if (name === 'swap_in') video.classList.add('buddy-mist');
    this.element.append(video);
    await new Promise(done => { video.addEventListener('loadeddata', done, { once: true }); video.addEventListener('error', done, { once: true }); setTimeout(done, 2000); });
    if (ticket !== this.ticket) { video.remove(); return false; }
    this.reel = null;
    await new Promise(done => {
      video.addEventListener('ended', done, { once: true });
      setTimeout(done, ((video.duration || 1) + 1.5) * 1000);
      // The picture goes when the first frame is there, or it would blink.
      video.play().then(() => requestAnimationFrame(() => { video.style.opacity = 1; this.body.style.visibility = 'hidden'; }), done);
    });
    const isCurrent = ticket === this.ticket;
    if (isCurrent && !isLeaving) this.body.style.visibility = '';
    // One frame later, over the picture that takes its place.
    requestAnimationFrame(() => video.remove());
    return isCurrent;
  }

  /** The old one pulls the new one in and is flung off: both clips at once. */
  async swap() {
    this.isPerforming = true;
    const old = this.skin, fresh = get('skin');
    await Promise.all([clip(`${old}_swap_out`), clip(`${fresh}_swap_in`), ...['pupils', 'lids'].map(name => picture(`${fresh}_${name}`))]);
    if (!this.isShown) return;
    const ticket = this.ticket = {};
    const arrival = this.play('swap_in', fresh, true);
    this.play('swap_out', old, true);
    await arrival;
    if (ticket !== this.ticket) return;
    this.body.style.visibility = '';
    this.pose = 'standing';
    this.skin = fresh;
    this.dress();
    this.next();
  }

  changeSkin() {
    if (this.isShown && this.isAlive && !calm.matches) { if (!this.isPerforming) this.next(); return; }
    this.drop();
    this.skin = get('skin');
    this.dress();
  }

  drop() {
    this.ticket = {};
    this.queue = [];
    this.isPerforming = false;
    this.element.querySelectorAll('.buddy-clip').forEach(video => video.remove());
    this.body.style.visibility = '';
    this.air.replaceChildren();
    if (this.skin !== get('skin')) { this.skin = get('skin'); this.dress(); }
  }

  // The picture between two clips

  dress() {
    this.element.dataset.skin = this.skin;
    this.stand();
  }

  stand() {
    if (!this.data) return;
    this.reel = null;
    this.reelEnd = 0;
    this.air.replaceChildren();
    const reel = first[this.pose] ?? (this.skin === 'gem' && this.pose === 'standing' ? 'stand_idle' : null);
    this.picture.hidden = !!reel;
    this.film.hidden = !reel;
    if (reel) this.frame(reel, 0);
    else {
      this.picture.src = `media/${this.skin}_${this.pose}.webp`;
      const places = this.data[this.skin].eyes?.places[this.pose];
      this.hold(places ? [[places[0], places[1]], [places[2], places[3]]] : sockets[this.pose], places?.[4] ?? 0);
    }
  }

  frame(reel, number) {
    const place = this.data[this.skin].reels[reel][number], url = `url(media/${this.skin}_reel_${reel}.webp)`;
    if (this.shownReel !== url) { this.film.style.backgroundImage = url; this.shownReel = url; }
    this.film.style.backgroundPosition = `${-(number % film.columns) * film.width}px ${-Math.floor(number / film.columns) * film.height}px`;
    this.hold([[place[0], place[1]], [place[2], place[3]]], place[4]);
  }

  hold(places, tip) {
    this.places = places;
    this.holders.forEach((holder, eye) => { holder.style.transform = `translate(${places[eye][0] - 16 / 3}px, ${places[eye][1] - 16 / 3}px) rotate(${tip}deg)`; });
  }

  // Music and work

  start(reel, length, at = now()) { this.reel = { name: reel, start: at, length }; this.reelEnd = at + length; }

  /** Claude did something: a hit on the keys, left and right in turn. */
  tap() {
    if (this.isPerforming || !this.isShown || calm.matches || !['working', 'jamming'].includes(this.pose)) return;
    this.isLeft = !this.isLeft;
    this.start((this.pose === 'jamming' ? 'jam_' : '') + (this.isLeft ? 'tapL' : 'tapR'), 1 / 3);
    this.launch(pick(['{ }', '</>', '01', '=>', ';']), { x: 50 + pick([-1, 1]) * 12, y: 18, up: 13, time: 0.9, kind: 'code' });
  }

  round(time) {
    if (this.reel && time < this.reelEnd) return;
    if (this.pose === 'listening') { this.start('tune_groove', this.beat() * 2, time); if (Math.random() < 0.5) this.note(); }
    else if (this.pose === 'jamming') { this.nod = !this.nod; this.start(this.nod ? 'jam_nodL' : 'jam_nodR', this.beat(), time); if (Math.random() < 0.15) this.note(); }
    else if (this.pose === 'standing' && this.skin === 'gem') this.start('stand_idle', 6.4, time);
    else this.reel = null;
  }

  note() { const side = pick([-1, 1]); this.launch(pick(['♪', '♫']), { x: 50 + side * 15, y: 15, up: 13, time: 1.9, kind: 'note' }); }

  rain() {
    const x = pick([between(28, 36), between(42, 49), between(66, 74)]), bottom = x > 40 && x < 60 ? 3 : 30;
    const drop = document.createElement('i');
    drop.className = 'buddy-drop';
    this.air.append(drop);
    drop.animate([{ transform: `translate(${x}px, -4px)` }, { transform: `translate(${x}px, ${bottom}px)` }], { duration: 90 + bottom * 11, easing: 'ease-in' }).onfinish = () => drop.remove();
  }

  launch(text, { x, y, up, time, kind }) {
    const sprite = document.createElement('i');
    sprite.className = `buddy-${kind}`;
    sprite.textContent = text;
    this.air.append(sprite);
    const sway = between(-2, 2);
    sprite.animate([
      { transform: `translate(${x}px, ${y}px) translate(-50%, -50%) scale(.4)`, opacity: 0 },
      { transform: `translate(${x + sway}px, ${y - up * 0.3}px) translate(-50%, -50%) scale(.8)`, opacity: 1, offset: 0.25 },
      { transform: `translate(${x - sway}px, ${y - up * 0.8}px) translate(-50%, -50%) scale(1)`, opacity: 1, offset: 0.8 },
      { transform: `translate(${x}px, ${y - up}px) translate(-50%, -50%) scale(1)`, opacity: 0 },
    ], { duration: time * 1000 }).onfinish = () => sprite.remove();
  }

  // Eyes

  pointer(x, y) {
    if (!this.isShown) return;
    const box = this.element.getBoundingClientRect();
    this.seen = { x: (x - box.left) / this.scale, y: (y - box.top) / this.scale, at: now() };
    this.circle(this.seen);
  }

  /** Three quick rounds of the pointer, and it is dizzy. */
  circle({ x, y, at }) {
    const far = Math.hypot(x - 50, y - 15), angle = Math.atan2(y - 15, x - 50);
    if (far < 20 || far > 260 || at - (this.circledAt ?? 0) > 0.5) this.turned = 0;
    else {
      const step = Math.atan2(Math.sin(angle - this.angle), Math.cos(angle - this.angle));
      this.turned += step;
    }
    this.angle = angle;
    this.circledAt = at;
    if (Math.abs(this.turned) > 6 * Math.PI && this.pose === 'standing' && !this.isPerforming && get('buddyFollows')) { this.turned = 0; this.perform('dizzy'); this.onDizzy?.(); }
  }

  gaze(time) {
    const look = this.data[this.skin].poses[looks[this.pose] ?? this.pose]?.look ?? [[0, 0], [0, 0]];
    const isWatching = get('buddyFollows') && this.seen && time - this.seen.at < 4;
    this.places.forEach((place, eye) => {
      let goal = look[eye];
      if (isWatching) {
        const right = this.seen.x - place[0], up = place[1] - this.seen.y, far = Math.hypot(right, up) || 1, reach = 0.85 * Math.min(1, far / 45);
        goal = [right / far * reach, up / far * reach];
      }
      const eyes = this.eyes[eye];
      eyes[0] += (goal[0] - eyes[0]) * 0.28;
      eyes[1] += (goal[1] - eyes[1]) * 0.28;
      const pupil = this.holders[eye].querySelector('.buddy-pupil'), reach = this.data[this.skin].eyes?.reach;
      if (reach) { pupil.style.transform = `translate(${reach[0] * eyes[0]}px, ${-reach[1] * eyes[1]}px)`; return; }
      // A disc on a ball: the further it turns away, the narrower it looks.
      const out = ball.radius[eye] * Math.cos(ball.spread[eye]), turn = Math.atan2(-eyes[1], eyes[0]), narrow = Math.sqrt(Math.max(0, 1 - eyes[0] ** 2 - eyes[1] ** 2));
      pupil.style.transform = `translate(${out * eyes[0]}px, ${-out * eyes[1]}px) rotate(${turn}rad) scaleX(${narrow}) rotate(${-turn}rad)`;
    });
    const hang = this.data[this.skin].poses[looks[this.pose] ?? this.pose]?.lid ?? 0;
    const blink = Math.max(0, 1 - Math.abs(time - this.blinkAt) / 0.09), lid = Math.max(hang, blink);
    if (time > this.blinkAt + 0.1) this.blinkAt = time + between(2.2, 6);
    const step = [0.15, 0.30, 0.45, 0.60, 0.75, 0.88, 1].findLastIndex(part => lid >= part - 0.07);
    this.holders.forEach((holder, eye) => {
      const cover = holder.querySelector('.buddy-lid');
      cover.hidden = step < 0;
      if (step >= 0) cover.style.backgroundPosition = `${-step * 32 / 3}px ${-eye * 32 / 3}px`;
    });
  }

  run() {
    if (this.isRunning) return;
    this.isRunning = true;
    const tick = () => {
      if (!this.isShown) { this.isRunning = false; return; }
      requestAnimationFrame(tick);
      if (!this.data || this.isPerforming) return;
      const time = now();
      if (!calm.matches) {
        this.round(time);
        if (this.reel && this.isAlive) {
          const frames = this.data[this.skin].reels[this.reel.name].length, part = (time - this.reel.start) / this.reel.length;
          this.frame(this.reel.name, Math.min(frames - 1, Math.max(0, Math.floor(part * frames))));
        }
        if (this.pose === 'umbrella' && Math.random() < 0.06) this.rain();
        if (this.isAlive && time > this.nextAct) return this.pastime();
      }
      this.gaze(time);
    };
    requestAnimationFrame(tick);
  }

  async pastime() {
    this.nextAct = now() + between(12, 24);
    const name = pick(pastimes[this.pose] ?? (this.pose === 'standing' ? acts[this.skin] : []) ?? []);
    if (!name) return;
    this.isPerforming = true;
    if (!await this.play(name)) return;
    this.stand();
    this.next();
  }
}
