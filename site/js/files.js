// The files of the make-believe Mac: how they look, what is in them, and the folders they are in.
import { say } from './i18n.js';
import { S } from './state.js';
import { shot, shotHtml } from './shots.js';

const sheet = (inner, colour = '#fff') => `<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M14 5h25l13 13v39a3 3 0 0 1-3 3H14a3 3 0 0 1-3-3V8a3 3 0 0 1 3-3z" fill="${colour}"/><path d="M39 5l13 13H42a3 3 0 0 1-3-3z" fill="#000" opacity=".16"/>${inner}</svg>`;
const folder = mark => `<svg viewBox="0 0 64 64" aria-hidden="true"><defs><linearGradient id="fo" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#8fd3ff"/><stop offset="1" stop-color="#4aa6f0"/></linearGradient></defs><path d="M5 16a5 5 0 0 1 5-5h14l6 6h24a5 5 0 0 1 5 5v8H5z" fill="#3b93de"/><rect x="5" y="21" width="54" height="34" rx="5" fill="url(#fo)"/><path d="M6 25a4 4 0 0 1 4-3h44a4 4 0 0 1 4 3" stroke="#fff" stroke-opacity=".5" fill="none"/>${mark ? `<text x="32" y="46" text-anchor="middle" font-size="19" font-weight="800" font-family="system-ui" fill="#1c6db4" opacity=".75">${mark}</text>` : ''}</svg>`;
const lines = '<path d="M19 28h25M19 35h25M19 42h25M19 49h15" stroke="#b9bcc8" stroke-width="2.400" stroke-linecap="round"/>';
const faces = {
  text: () => sheet(lines),
  sheet: () => sheet('<path d="M18 27h28v24H18zM18 35h28M18 43h28M28 27v24" stroke="#35b56a" stroke-width="2" fill="none"/>'),
  zip: () => sheet('<path d="M30 5v4M34 9v4M30 13v4M34 17v4M30 21v4M34 25v4" stroke="#9a9dab" stroke-width="3.400"/><rect x="27" y="31" width="10" height="14" rx="3" fill="#9a9dab"/><rect x="30" y="37" width="4" height="5" rx="1" fill="#fff"/>'),
  disk: () => `<svg viewBox="0 0 64 64" aria-hidden="true"><rect x="7" y="14" width="50" height="38" rx="7" fill="#dfe3ea"/><rect x="7" y="40" width="50" height="12" rx="6" fill="#b7bdc9"/><circle cx="48" cy="46" r="2" fill="#30c552"/><image href="media/icon.webp" x="21" y="15" width="22" height="22"/></svg>`,
  folder: file => folder(file.mark),
  photo: file => `<span class="face-photo">${shotHtml(shot(file.shot))}</span>`,
  movie: file => `<span class="face-photo is-movie">${shotHtml(shot(file.shot))}</span>`,
};
export const face = file => faces[file.kind](file);
export const fileName = file => say(file.name);

// What can be opened from the desktop, too. Folders hold files; `text` is shown as paragraphs.

const assets = { id: 'assets-out', kind: 'folder', name: 'assets', files: [
  { id: 'logo', kind: 'photo', shot: 'hello', name: 'hero.png' },
  { id: 'wall-1', kind: 'photo', shot: 'paper0', name: 'dusk.png' },
  { id: 'wall-2', kind: 'photo', shot: 'paper2', name: 'bubbles.png' },
  { id: 'brief', kind: 'text', name: ['brief.txt', '需求.txt'], text: [['Make the logo bigger.', '把 logo 放大一点。'], ['Bigger.', '再大一点。'], ['Now a little smaller.', '现在稍微小一点。'], ['The first one was fine.', '还是第一版好。']] },
] };
const deep = { id: 'deep', kind: 'folder', mark: '!', name: ['Don’t open', '别点开'], files: [
  { id: 'deep-2', kind: 'folder', mark: '!!', name: ['Really, don’t', '真的别点'], files: [
    { id: 'deep-3', kind: 'folder', mark: '!!!', name: ['Last warning', '最后警告'], files: [
      { id: 'deep-4', kind: 'text', egg: 'folder', name: ['Fine.txt', '好吧.txt'], text: [
        ['You opened three folders that asked you not to.', '三个文件夹都求你别点开，你全点开了。'],
        ['There is no secret here. The monster only wanted to know who would come this far.', '这里没有秘密。小怪兽只是想知道谁会一路点到这儿。'],
        ['It is jumping off the menu bar for you right now. Look up.', '它现在正为你从菜单栏上往下跳。抬头看。'],
      ] },
    ] },
  ] },
] };
export const unzipped = assets;

export const desktopFiles = [
  { id: 'photo', kind: 'photo', shot: 'hello', name: 'IMG_2041.heic' },
  { id: 'notes', kind: 'text', name: 'notes.md', text: [
    ['# Things people ask', '# 大家常问的'],
    ['Does the notch really do that? Yes. Move the pointer up there.', '刘海真能这样？真能，把指针移上去就行。'],
    ['Is this a real Mac? No. But the settings are the real ones, and they work.', '这是真的 Mac 吗？不是。但设置是真的那一套，拨了就有反应。'],
    ['Are there things hidden here? Look in Notes; there is a list.', '这里藏了东西吗？备忘录里有一张清单。'],
  ] },
  { id: 'assets', kind: 'zip', name: 'assets.zip' },
  { id: 'movie', kind: 'movie', shot: 'bungee', name: ['bungee.mov', '蹦极.mov'] },
  deep,
];

const documents = [
  { id: 'cv', kind: 'text', name: ['CV_monster.txt', '小怪兽简历.txt'], text: [
    ['Name: Notch Monster. Address: right beside the camera.', '姓名：小怪兽。住址：摄像头旁边。'],
    ['Experience: two years of looking busy whenever Claude is working.', '经历：Claude 干活时在旁边装忙，两年。'],
    ['Skills: yo-yo, fishing, bubble gum, holding my tongue (no).', '特长：溜溜球、钓鱼、吹泡泡糖、管住舌头（不会）。'],
    ['Salary: one popsicle a month.', '期望薪资：每月一根冰棍。'],
  ] },
  { id: 'budget', kind: 'sheet', name: ['Budget.numbers', '预算.numbers'], text: [['Popsicles: 12', '冰棍：12'], ['Foam weights: 1 set', '泡沫杠铃：1 副'], ['Camera wipes: 365', '镜头布：365 片'], ['Left over: nothing', '结余：没有']] },
  { id: 'letters', kind: 'folder', name: ['Letters', '来信'], files: [
    { id: 'pixel', kind: 'text', name: ['From a dead pixel.txt', '坏点的来信.txt'], text: [['Dear neighbour,', '邻居你好：'], ['I have been black since 2021. People think I am dust. Yesterday someone tried to wipe me off for four minutes.', '我从 2021 年黑到现在，大家都以为我是灰。昨天有人擦了我四分钟。'], ['At least you get to be a notch.', '你好歹是个刘海。']] },
  ] },
];
const downloads = [
  { id: 'dmg', kind: 'disk', name: 'kxisland.dmg', link: true },
  { id: 'movie-2', kind: 'movie', shot: 'fireworks', name: ['rooftop.mov', '天台.mov'] },
  { id: 'again', kind: 'text', name: ['notes (1) (2) final.md', 'notes (1) (2) 最终版.md'], text: [['Same as the other one.', '和另一份一样。']] },
];

/** The places in the sidebar of Files: id, icon, name, what is there. */
export const places = [
  ['desktop', 'house', 'files.desktop', () => S.files.filter(file => !file.isOnShelf && !file.isInTrash)],
  ['documents', 'doc', 'files.documents', () => documents],
  ['downloads', 'download', 'files.downloads', () => downloads],
  ['trash', 'trash', 'app.trash', () => [...S.files.filter(file => file.isInTrash), ...S.trash]],
];

export const rubbish = () => [
  { id: 'logo-1', kind: 'photo', shot: 'feet', name: ['logo_final.png', 'logo_最终版.png'] },
  { id: 'logo-2', kind: 'photo', shot: 'thumb', name: ['logo_final_final.png', 'logo_最终版_真的.png'] },
  { id: 'logo-3', kind: 'text', name: ['plan_v7_old.txt', '计划_v7_旧.txt'], text: [['Step 1: make a plan.', '第一步：做个计划。']] },
  { id: 'gym', kind: 'sheet', name: ['gym_2026.numbers', '健身_2026.numbers'], text: [['January: 2 times', '1 月：2 次'], ['February to December: –', '2 月到 12 月：–']] },
];
