// Music: the same songs as in the notch, with a record that turns.
import { t } from '../i18n.js';
import { icon } from '../icons.js';
import { App } from './app.js';
import { S, songs, song, time, onChange, changed } from '../state.js';
import { play, skip } from '../scenes.js';
import { animate, spring } from '../motion.js';

export class Music extends App {
  constructor(desk) {
    super(desk, { app: 'music', title: () => t('app.music'), width: 700, height: 440, least: [520, 360], className: 'is-music' });
    this.body.addEventListener('click', event => {
      const act = event.target.closest('[data-music]')?.dataset.music, track = event.target.closest('[data-track]')?.dataset.track;
      if (act) ({ play: () => play(), next: () => skip(1), previous: () => skip(-1), love: () => { S.music.isLoved = !S.music.isLoved; changed(); } })[act]();
      if (track !== undefined) { if (Number(track) === S.music.track) play(); else skip(Number(track) - S.music.track); }
      const bar = event.target.closest('.music-seek');
      if (bar) { const box = bar.getBoundingClientRect(); S.music.position = (event.clientX - box.left) / box.width * song().length; this.clock(); }
    });
    onChange(() => { if (this.win.isOpen) this.update(); });
    setInterval(() => { if (this.win.isOpen && S.music.isPlaying) this.clock(); }, 250);
  }

  draw() {
    this.body.innerHTML = `<i class="music-light"></i><div class="app-main"><header class="app-bar is-alone" data-move><b class="bar-title">${t('app.music')}</b></header><div class="music-now"><div class="record"><div class="record-disc"><img alt=""></div><img class="record-sleeve" alt=""></div><div class="music-words"><b></b><small></small><p></p><div class="music-seek"><i></i></div><div class="music-times"><span></span><span></span></div>
      <div class="music-keys"><button type="button" data-music="previous" aria-label="${t('Previous')}">${icon('previous', 24)}</button><button type="button" data-music="play" aria-label="${t('Play/Pause')}"></button><button type="button" data-music="next" aria-label="${t('Next')}">${icon('next', 24)}</button><button type="button" class="love" data-music="love" aria-label="${t('photos.loved')}">${icon('heart', 19)}</button></div></div></div>
      <div class="music-list">${songs.map((one, index) => `<button type="button" data-track="${index}"><img src="${one.art}" alt=""><span><b>${t(one.title)}</b><small>${t(one.by)}</small></span><i class="music-bars"><u></u><u></u><u></u></i><small>${time(one.length)}</small></button>`).join('')}</div></div>`;
    this.track = null;
    this.update();
  }

  update() {
    const now = song(), { isPlaying, track, isLoved } = S.music, isNew = this.track !== track;
    if (isNew) {
      const step = this.track === null ? 0 : 1;
      this.track = track;
      this.win.element.style.setProperty('--song', now.colour);
      this.body.querySelectorAll('.record img').forEach(image => { image.src = now.art; });
      this.find('.music-words b').textContent = t(now.title); this.find('.music-words small').textContent = t(now.by); this.find('.music-words p').textContent = t(now.lyric);
      if (step) { animate(this.find('.record'), [{ transform: 'translateX(46px) rotate(5deg)', opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.5, 0.72)); animate(this.find('.music-words'), [{ transform: 'translateX(26px)', opacity: 0 }, { transform: 'none', opacity: 1 }], spring(0.45, 0.95)); }
      this.body.querySelectorAll('[data-track]').forEach(row => row.toggleAttribute('aria-current', Number(row.dataset.track) === track));
    }
    this.win.element.classList.toggle('is-playing', isPlaying);
    const key = this.find('[data-music="play"]');
    if (key.dataset.is !== String(isPlaying)) { key.dataset.is = isPlaying; key.innerHTML = icon(isPlaying ? 'pause' : 'play', 32); animate(key, [{ transform: 'scale(.7)' }, { transform: 'none' }], spring(0.34, 0.5)); }
    this.find('.love').classList.toggle('is-on', isLoved);
    this.clock();
  }

  clock() {
    const { position } = S.music, { length } = song(), [now, left] = this.body.querySelectorAll('.music-times span');
    this.find('.music-seek i').style.transform = `scaleX(${position / length})`;
    now.textContent = time(position); left.textContent = `−${time(length - position)}`;
  }
}
