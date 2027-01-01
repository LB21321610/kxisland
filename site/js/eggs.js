// What is hidden in this desktop, and which of it has been found.
import { t, say } from './i18n.js';
import { animate, spring } from './motion.js';

/** id, its name, a hint for those who have not found it. */
export const eggs = [
  ['sun', ['Nightfall', '天黑了'], ['The sun on the wallpaper is not just painted', '壁纸上的太阳不只是画上去的']],
  ['live', ['It moves', '它会动'], ['Open a Live Photo, press and hold', '打开一张实况照片，按住不放']],
  ['hidden', ['You saw nothing', '你什么都没看见'], ['Photos has an album that wants to see your face', '照片里有个相簿要先认脸']],
  ['folder', ['Told you not to', '都说了别点'], ['A folder on the desktop asks you not to open it', '桌面上有个文件夹求你别点开']],
  ['bin', ['Spring cleaning', '大扫除'], ['Empty the Trash', '清空废纸篓']],
  ['root', ['Nice try', '想得美'], ['Ask the Terminal for a little too much power', '在终端里要一点不该要的权限']],
  ['train', ['Typo express', '手滑专列'], ['Mistype ls in the Terminal', '在终端里把 ls 打反']],
  ['wish', ['With effects', '满屏特效'], ['Wish the monster a happy new year in Messages', '在信息里祝小怪兽新年快乐']],
  ['nested', ['A Mac in a Mac', 'Mac 里的 Mac'], ['The Browser can open this very page', '浏览器能打开这个网页自己']],
  ['bug', ['One bug fewer', '少了一个 bug'], ['Something crawls in Code', '代码里有东西在爬']],
  ['leave', ['Please stay', '别走嘛'], ['Try to unsubscribe from a mail', '试着退订一封邮件']],
  ['fool', ['Upside down', '天旋地转'], ['Look up April 1 in the Calendar', '翻到日历的 4 月 1 日']],
  ['dizzy', ['Dizzy', '转晕了'], ['Three quick rounds of the pointer around the notch buddy', '鼠标绕着刘海小人快速转三圈']],
  ['code', ['Up up down down', '上上下下'], ['An old cheat code: ↑ ↑ ↓ ↓ ← → ← → B A', '一段老秘籍：↑ ↑ ↓ ↓ ← → ← → B A']],
];

const key = 'kxisland.eggs';
const have = new Set((() => { try { return JSON.parse(localStorage.getItem(key)) ?? []; } catch { return []; } })());
const listeners = new Set();
export const onEgg = call => { listeners.add(call); };
export const isFound = id => have.has(id);
export const count = () => eggs.filter(([id]) => have.has(id)).length;

let leaving;
/** A banner from the right, as for a message. */
export function banner(title, text) {
  const element = document.querySelector('.banner');
  clearTimeout(leaving);
  element.innerHTML = '<img src="media/icon.webp" alt=""><div><b></b><span></span></div>';
  element.querySelector('b').textContent = title;
  element.querySelector('span').textContent = text;
  const wasShown = !element.hidden;
  element.hidden = false;
  if (!wasShown) animate(element, [{ transform: 'translateX(calc(100% + 24px))' }, { transform: 'none' }], spring(0.5, 0.78));
  const go = () => { animate(element, [{ transform: 'none', opacity: 1 }, { transform: 'translateX(calc(100% + 24px))', opacity: 0.6 }], { duration: 260, easing: 'cubic-bezier(.5, 0, .9, .4)' }).onfinish = () => { element.hidden = true; }; };
  element.onclick = () => { clearTimeout(leaving); go(); };
  leaving = setTimeout(go, 4200);
}

export function found(id) {
  if (have.has(id)) return;
  have.add(id);
  try { localStorage.setItem(key, JSON.stringify([...have])); } catch { /* private window */ }
  banner(t('egg.found', count(), eggs.length), say(eggs.find(one => one[0] === id)[1]));
  listeners.forEach(call => call());
}
