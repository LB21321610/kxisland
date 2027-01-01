// The notch itself: its outline, when it opens and closes, and what is clicked in it.
import { get, set, onSetting, accents, closedHeight, tabsShown, calm } from './store.js';
import { S, song, songs, time, changed, onChange } from './state.js';
import { onLanguage } from './i18n.js';
import { closedRow, lineRow, header, body } from './views.js';
import { Buddy, acts } from './buddy.js';
import { reply, play, skip, level, run } from './scenes.js';
import { Spring } from './motion.js';

/** NotchShape.swift: the top corners run out to the sides, the bottom ones are round. */
export const outline = (w, h, top, bottom) => `M0 0Q${top} 0 ${top} ${top}V${h - bottom}Q${top} ${h} ${top + bottom} ${h}H${w - top - bottom}Q${w - top} ${h} ${w - top} ${h - bottom}V${top}Q${w - top} 0 ${w} 0Z`;

export class Notch {
  constructor(element) {
    this.element = element;
    element.innerHTML = `<svg class="notch-shape" aria-hidden="true"><path/></svg><div class="notch-inside"><div class="notch-row"></div><div class="notch-line"></div><div class="notch-open" inert><div class="notch-header"></div><div class="notch-body"></div></div></div>`;
    const find = name => element.querySelector(`.notch-${name}`);
    this.path = element.querySelector('path'); this.shape = find('shape'); this.inside = find('inside');
    this.row = find('row'); this.line = find('line'); this.opened = find('open'); this.header = find('header'); this.body = find('body');
    this.buddy = new Buddy({ beat: () => 60 / song().bpm });
    element.append(this.buddy.element);
    this.springs = { w: new Spring(196), h: new Spring(32), top: new Spring(6), bottom: new Spring(14) };
    this.isHovered = false;
    this.isHeld = false;
    this.swipe = 0;
    this.listen();
    onChange(() => this.render());
    onSetting(key => { if (key === 'skin') this.buddy.changeSkin(); this.render(); });
    onLanguage(() => this.render());
    addEventListener('resize', () => this.render());
    setInterval(() => this.tick(), 250);
    this.render();
    this.draw();
  }

  // Opening and closing

  /** `isHeld`: it stays open without the pointer, until it is released. */
  open(view, isHeld = false) {
    if (view) S.view = view;
    else if (!S.isOpen && !get('rememberTab')) S.view = S.request ? 'claude' : get('openShelf') && get('shelf') && S.files.some(file => file.isOnShelf) ? 'shelf' : 'home';
    if (!view && !tabsShown().includes(S.view)) S.view = 'home';
    this.isHeld = isHeld;
    S.isOpen = true;
    S.line = null;
    S.volume = null;
    this.hasOpened?.();
    changed();
  }

  close() {
    if (!S.isOpen) return;
    S.isOpen = false;
    S.chat = null;
    S.isCardShown = false;
    this.isHeld = false;
    if (S.request) { S.request.isSnoozed = true; S.request.isConfirming = false; }
    changed();
  }

  /** A card was answered: it closes, unless the pointer is still in it. */
  release() {
    this.isHeld = false;
    clearTimeout(this.leaving);
    this.leaving = setTimeout(() => { if (!this.isHovered || this.isTouch) this.close(); }, 350);
    changed();
  }

  contains(x, y) {
    const box = this.element.getBoundingClientRect(), w = this.springs.w.value, h = this.springs.h.value, middle = box.left;
    const more = get('extendHover') && !S.isOpen ? 30 : 0;
    return Math.abs(x - middle) <= w / 2 + more && y <= h + more && y >= 0;
  }

  hover(isInside) {
    if (isInside === this.isHovered) return;
    this.isHovered = isInside;
    clearTimeout(this.entering);
    clearTimeout(this.leaving);
    if (isInside && !S.isOpen && get('openOnHover') && !S.volume) this.entering = setTimeout(() => { if (this.isHovered && !S.isOpen) this.open(); }, get('hoverDelay') * 1000);
    if (!isInside && S.isOpen && !this.isHeld && !this.drag && !S.dropping) this.leaving = setTimeout(() => { if (!this.isHovered && !this.inside.contains(document.activeElement?.closest('input'))) this.close(); }, 100);
    this.render();
  }

  listen() {
    addEventListener('pointermove', event => {
      this.isTouch = event.pointerType === 'touch';
      if (this.isTouch) return;
      this.hover(this.contains(event.clientX, event.clientY));
      this.buddy.pointer(event.clientX, event.clientY);
      this.tilt(event);
    });
    document.documentElement.addEventListener('pointerleave', () => this.hover(false));
    addEventListener('pointerdown', event => {
      this.isTouch = event.pointerType === 'touch';
      // On a phone, a tap beside it closes it.
      if (this.isTouch && S.isOpen && !this.contains(event.clientX, event.clientY)) this.close();
    });
    this.element.addEventListener('click', event => {
      const target = event.target.closest('[data-act]');
      if (target) { this.act(target.dataset.act, target.dataset.arg); return; }
      // Not after a drag along the volume bar.
      if (!S.isOpen && !event.target.closest('[data-drag]')) this.open();
    });
    this.element.addEventListener('pointerdown', event => this.startDrag(event));
    this.element.addEventListener('submit', event => {
      event.preventDefault();
      const input = event.target.elements.title, text = input.value.trim();
      if (!text) return;
      S.todos.push({ id: Date.now(), text, colour: '#0a84ff', due: '' });
      changed();
      queueMicrotask(() => queueMicrotask(() => this.body.querySelector('input')?.focus()));
    });
    // Two fingers up on the notch close it, down open it.
    addEventListener('wheel', event => {
      if (!get('gestures') || !this.contains(event.clientX, event.clientY)) return;
      if (event.cancelable) event.preventDefault();
      const scroller = event.target.closest?.('.todos, .events, .sessions, .talk, .reply');
      if (scroller && scroller.scrollHeight > scroller.clientHeight + 1) { scroller.scrollTop += event.deltaY; return; }
      clearTimeout(this.swiping);
      this.swiping = setTimeout(() => { this.swipe = 0; this.isSwiped = false; }, 160);
      if (this.isSwiped) return;
      this.swipe += event.deltaY;
      const far = get('sensitivity') * 0.6;
      if (S.isOpen && get('closeGesture') && !S.request && this.swipe > far) { this.isSwiped = true; this.close(); }
      if (!S.isOpen && this.swipe < -far) { this.isSwiped = true; this.open(); }
    }, { passive: false });
    addEventListener('keydown', event => { if (event.key === 'Escape' && S.isOpen && !event.defaultPrevented) this.close(); });
  }

  act(name, value) {
    const buttons = {
      tab: () => { S.view = value; S.chat = null; },
      settings: () => this.wantsSettings?.(),
      mirror: () => { S.isMirrorShown = !S.isMirrorShown; S.view = 'home'; },
      play: () => play(), next: () => skip(1), previous: () => skip(-1),
      shuffle: () => { S.music.isShuffled = !S.music.isShuffled; }, repeat: () => { S.music.repeats = !S.music.repeats; }, love: () => { S.music.isLoved = !S.music.isLoved; },
      side: () => set('sideMode', value),
      tick: () => this.tickTodo(Number(value)),
      showClaude: () => { S.line = null; S.chat = 1; this.open('claude'); },
      session: () => { if (S.request?.isSnoozed && value === '1') S.request.isSnoozed = false; else S.chat = Number(value); },
      back: () => { S.chat = null; }, closeCard: () => { S.isCardShown = false; this.close(); },
      allow: reply.allow, always: reply.allow, submit: reply.allow, deny: reply.deny, later: reply.later,
      confirmAlways: () => { S.request.isConfirming = true; }, cancelAlways: () => { S.request.isConfirming = false; },
      answer: () => { S.request.answer = value; },
      pin: () => { const wasOpen = S.isOpen; S.isOpen = false; run('game'); S.isOpen = wasOpen; },
    };
    buttons[name]?.();
    changed();
  }

  tickTodo(id) {
    const item = S.todos.find(one => one.id === id);
    item.isDone = !item.isDone;
    item.isFresh = item.isDone;
    clearTimeout(item.timer);
    // What was ticked off leaves after a moment; the samples come back later, for the next visitor at this screen.
    if (item.isDone) item.timer = setTimeout(() => { S.todos = S.todos.filter(one => one !== item); if (!S.todos.length) setTimeout(() => { S.todos.push(Object.assign(item, { isDone: false, isFresh: false })); changed(); }, 20000); changed(); }, 2600);
  }

  // Sliders, and files that leave the shelf

  startDrag(event) {
    const file = event.target.closest('[data-file]');
    if (file) { event.preventDefault(); this.takesFile?.(file.dataset.file, event, file); return; }
    const bar = event.target.closest('[data-drag]');
    if (!bar) return;
    event.preventDefault();
    const kind = bar.dataset.drag, box = bar.getBoundingClientRect();
    this.drag = kind;
    const move = at => {
      const part = Math.min(1, Math.max(0, (at.clientX - box.left) / box.width));
      if (kind === 'seek') { S.music.position = part * song().length; this.showTime(); } else level(kind === 'level' ? 'volume' : 'brightness', part);
    };
    const end = () => { this.drag = null; removeEventListener('pointermove', move); removeEventListener('pointerup', end); removeEventListener('pointercancel', end); };
    addEventListener('pointermove', move); addEventListener('pointerup', end); addEventListener('pointercancel', end);
    move(event);
  }

  tilt(event) {
    const art = S.isOpen && this.body.querySelector('[data-tilt]');
    if (!art || !get('tilt') || calm.matches) return;
    const box = art.getBoundingClientRect(), x = (event.clientX - box.left) / box.width - 0.5, y = (event.clientY - box.top) / box.height - 0.5, isOver = Math.abs(x) < 0.5 && Math.abs(y) < 0.5;
    art.classList.toggle('is-tilted', isOver);
    art.style.setProperty('--x', isOver ? x : 0);
    art.style.setProperty('--y', isOver ? y : 0);
  }

  tick() {
    if (!S.music.isPlaying) return;
    S.music.position += 0.25;
    if (S.music.position >= song().length) { S.music.position = 0; if (!S.music.repeats) { S.music.track = (S.music.track + 1) % songs.length; changed(); } }
    if (this.drag !== 'seek') this.showTime();
  }

  showTime() {
    const seek = this.body.querySelector('.seek');
    if (!seek) return;
    seek.style.setProperty('--part', `${S.music.position / song().length * 100}%`);
    this.body.querySelector('[data-now]').textContent = time(S.music.position);
  }

  // Drawing

  render() {
    const screen = this.element.parentElement.clientWidth, isNarrow = screen < 680, camera = isNarrow ? 118 : 190;
    const height = closedHeight(), row = closedRow(camera), line = S.isOpen ? null : lineRow(camera);
    this.element.classList.toggle('is-narrow', isNarrow);
    this.element.classList.toggle('is-open', S.isOpen);
    this.element.classList.toggle('is-hovered', this.isHovered);
    this.element.classList.toggle('has-shadow', get('shadow'));
    document.documentElement.style.setProperty('--accent', accents[get('accent')]);

    const width = Math.min(screen - 8, row.width);
    this.row.style.cssText = `width:${width}px;height:${height}px`;
    if (this.rowKey !== row.key) { this.row.classList.remove('is-new'); void this.row.offsetWidth; this.row.classList.add('is-new'); this.rowKey = row.key; }
    this.write(this.row, row.html);
    const lineWidth = Math.max(width, Math.min(screen - 8, 300));
    if (line) { this.line.style.cssText = `width:${lineWidth}px;top:${height}px`; this.write(this.line, line.html); }
    if (line && this.lineKey !== line.key) { this.line.classList.remove('is-shown'); void this.line.offsetWidth; }
    this.line.classList.toggle('is-shown', !!line);
    this.lineKey = line?.key;

    if (S.isOpen) {
      this.write(this.header, header());
      const html = body();
      if (this.write(this.body, html) && this.viewKey !== S.view) { this.body.firstElementChild?.classList.add('is-arriving'); this.viewKey = S.view; }
      this.showTime();
    }
    this.opened.inert = !S.isOpen;
    this.row.inert = S.isOpen;

    const wide = Math.min(640, screen - 12), tall = S.view === 'claude' && S.chat && !S.request ? 250 : 190;
    this.opened.style.width = `${wide}px`;
    this.opened.style.height = isNarrow ? 'auto' : `${tall}px`;
    const isOpenNow = S.isOpen, [top, bottom] = isOpenNow && get('corners') ? [19, 24] : [6, 14];
    const goal = isOpenNow ? { w: wide, h: isNarrow ? this.opened.offsetHeight : tall } : { w: line ? lineWidth : width, h: height + (line?.height ?? 0) };
    const [response, damping] = isOpenNow === this.wasOpen ? [0.5, 0.8] : isOpenNow ? [0.42, 0.8] : [0.45, 1];
    this.wasOpen = isOpenNow;
    for (const [key, value] of Object.entries({ ...goal, top, bottom })) this.springs[key].aim(value, response, damping);
    if (calm.matches) for (const spring of Object.values(this.springs)) spring.value = spring.target;

    const pose = S.work === 'running' ? (S.music.isPlaying ? 'jamming' : 'working') : S.music.isPlaying && get('musicActivity') ? 'listening' : S.isRaining && get('buddyReacts') ? 'umbrella' : 'standing';
    this.buddy.become(pose);
    this.buddy.show(row.buddy && !isOpenNow, 0.25);
    this.buddyHeight = height;
    this.run();
  }

  /** Only when something is different, so that what moves goes on moving. */
  write(element, html) {
    if (element.written === html) return false;
    element.innerHTML = html;
    element.written = html;
    return true;
  }

  run() {
    if (this.isRunning) return;
    this.isRunning = true;
    let last = performance.now();
    const step = now => {
      const seconds = Math.min(0.05, (now - last) / 1000);
      last = now;
      const isMoving = Object.values(this.springs).map(spring => spring.step(seconds)).some(Boolean);
      this.draw();
      if (isMoving) requestAnimationFrame(step); else this.isRunning = false;
    };
    requestAnimationFrame(step);
  }

  draw() {
    const { w, h, top, bottom } = Object.fromEntries(Object.entries(this.springs).map(([key, spring]) => [key, Math.max(0, spring.value)]));
    const path = outline(w, h, top, bottom);
    this.path.setAttribute('d', path);
    this.shape.style.width = this.inside.style.width = `${w}px`;
    this.shape.style.height = this.inside.style.height = `${h}px`;
    this.inside.style.clipPath = `path("${path}")`;
    this.buddy.place(w, this.buddyHeight ?? 32);
    if (this.hint) this.hint.style.top = `${h + 14}px`;
  }

  /** The buttons of the panel. */
  async swapCharacter() {
    if (S.isOpen) this.close();
    // After it has closed, or nobody sees it.
    setTimeout(() => set('skin', get('skin') === 'buddy' ? 'gem' : 'buddy'), this.buddy.isShown ? 0 : 900);
  }

  showAct() {
    const list = acts[get('skin')];
    this.actNumber = ((this.actNumber ?? -1) + 1) % list.length;
    const wasOpen = S.isOpen;
    if (wasOpen) this.close();
    setTimeout(() => this.buddy.perform(list[this.actNumber]), wasOpen ? 900 : 0);
  }
}
