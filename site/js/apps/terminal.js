// Terminal: a shell that knows a dozen words.
import { t, say, clock, date } from '../i18n.js';
import { App } from './app.js';
import { calm } from '../store.js';
import { S } from '../state.js';
import { run } from '../scenes.js';
import { animate } from '../motion.js';
import { fileName } from '../files.js';
import { found } from '../eggs.js';

const monster = ['   _____________', '   \\  _     _  /', '    |(o)   (o)|', '    | \\_[]__/ |', '     \\   ||  /', '      \\__||_/', '      _|    |_'];
const train = ['      ====        ________                ___________ ', '  _D _|  |_______/        \\__I_I_____===__|_________| ', '   |(_)---  |   H\\________/ |   |        =|___ ___|   ', '   /     |  |   H  |  |     |   |         ||_| |_||   ', '  |      |  |   H  |__--------------------| [___] |   ', '  | ________|___H__/__|_____/[][]~\\_______|       |   ', '  |/ |   |-----------I_____I [][] []  D   |=======|__ ', '__/ =| o |=-~~\\  /~~\\  /~~\\  /~~\\ ____Y___________|__ ', ' |/-=|___|=   O=====O=====O=====O|_____/~\\___/        ', '  \\_/      \\__/  \\__/  \\__/  \\__/      \\_/            '];

export class Terminal extends App {
  constructor(desk) {
    super(desk, { app: 'terminal', title: () => t('app.terminal'), width: 640, height: 400, least: [380, 240], className: 'is-dark' });
    this.past = [];
    this.body.addEventListener('pointerup', () => { if (!getSelection().toString()) this.input?.focus({ preventScroll: true }); });
  }

  open(from) { super.open(from); this.input.focus({ preventScroll: true }); }

  draw() {
    const kept = this.out?.innerHTML;
    this.body.innerHTML = `<div class="app-main"><header class="app-bar is-alone" data-move><b class="bar-title">guest — zsh</b></header><div class="term"><div class="term-out"></div><label class="term-line"><span>guest@notch ~ %</span><input type="text" autocomplete="off" autocapitalize="off" spellcheck="false" aria-label="${t('app.terminal')}"></label></div></div>`;
    this.out = this.find('.term-out');
    this.input = this.find('input');
    if (kept) this.out.innerHTML = kept; else this.print(say(['Type help to see what it knows.', '输入 help 看看它会什么。']), 'is-dim');
    let at = this.past.length;
    this.input.addEventListener('keydown', event => {
      if (event.key === 'Enter' && !event.isComposing) { const line = this.input.value; this.input.value = ''; if (line.trim()) this.past.push(line); at = this.past.length; this.enter(line.trim()); }
      if (event.key === 'ArrowUp' || event.key === 'ArrowDown') { event.preventDefault(); at = Math.min(this.past.length, Math.max(0, at + (event.key === 'ArrowUp' ? -1 : 1))); this.input.value = this.past[at] ?? ''; }
      if (event.key === 'l' && event.ctrlKey) { event.preventDefault(); this.out.replaceChildren(); }
    });
  }

  print(text, kind = '') {
    const line = document.createElement('pre');
    line.className = kind;
    line.textContent = text;
    this.out.append(line);
    this.find('.term').scrollTop = 1e6;
    return line;
  }
  slowly(lines, wait = 260) { lines.forEach(([text, kind], index) => setTimeout(() => this.print(text, kind), calm.matches ? 0 : wait * (index + 1))); }

  enter(line) {
    this.print(`guest@notch ~ % ${line}`, 'is-typed');
    if (!line) return;
    const [word, ...rest] = line.split(/\s+/), name = rest.join(' ');
    const words = {
      help: () => this.print('ls   cat <file>   open <app>   claude   swift test   neofetch   monster   date   echo   clear\n' + say(['There are a few more that it will not tell you about.', '还有几个，它不打算告诉你。'])),
      ls: () => this.print(S.files.filter(file => !file.isInTrash && !file.isGone).map(fileName).join('   ')),
      cat: () => {
        const file = S.files.find(one => [fileName(one), one.id].includes(name));
        if (!file) return this.print(name ? `cat: ${name}: No such file` : say(['meow', '喵']), name ? 'is-red' : '');
        this.print(file.text ? file.text.map(say).join('\n') : say(['(A lot of bytes. Open it on the desktop.)', '（一大堆字节，还是去桌面上打开吧。）']));
      },
      open: () => { const app = { finder: 'files', safari: 'browser', messages: 'chat', vscode: 'code' }[name.toLowerCase()] ?? name.toLowerCase(); if (this.desk.dock.icon(app.replace(/[^a-z]/g, '') || '-')) this.desk.launch(app); else this.print(`open: ${name || '?'}: ${say(['no such app. Try photos, mail, music…', '没有这个应用，试试 photos、mail、music……'])}`, 'is-red'); },
      claude: () => { this.print('✻ Claude Code', 'is-orange'); this.print(say(['I would like to run the tests. Answer in the notch, up there.', '我想运行测试。在上面的刘海里回答我。'])); setTimeout(() => run('permission'), 500); },
      swift: () => this.slowly([['Building for debugging…'], ['[42/42] Linking NotchTests'], ['Test Suite “LoginTests” passed'], ['✔ 42 tests passed', 'is-green']]),
      neofetch: () => this.print(['guest@notch', '-----------', `OS: ${say(['make-believe macOS', '假的 macOS'])}`, `Host: ${say(['your browser', '你的浏览器'])}`, `Notch: 190 x 32`, `Shell: ${say(['very small', '很小一个'])}`, `Uptime: ${Math.ceil(performance.now() / 60000)} min`, `Eggs: ${say(['see Notes', '见备忘录'])}`].map((text, index) => (monster[index] ?? '').padEnd(24) + text).join('\n')),
      monster: () => { this.print(monster.join('\n')); this.desk.notch.showAct(); },
      date: () => this.print(`${date(new Date(), { dateStyle: 'full' })} ${clock(new Date())}`),
      echo: () => this.print(name), clear: () => this.out.replaceChildren(), pwd: () => this.print('/Users/guest'), whoami: () => this.print(say(['a guest with good taste', '一位有品味的访客'])),
      exit: () => this.win.close(), cd: () => this.print(say(['There is nowhere else to go.', '没有别的地方可去。'])),
      sudo: () => { this.print(say(['guest is not in the sudoers file. This incident has been reported to the monster.', 'guest 不在 sudoers 名单里。这件事已经报告给小怪兽了。']), 'is-red'); this.desk.notch.buddy.perform('wave'); found('root'); },
      rm: () => /-\w*[rf]/.test(line) ? this.wipe() : this.print(say(['Use the Trash like everybody else.', '请像大家一样用废纸篓。'])),
      sl: () => this.train(), vim: () => this.print(say(['You would never get out again.', '进去就出不来了。'])),
    };
    words.emacs = words.nano = words.vim;
    if (Object.hasOwn(words, word)) words[word](); else this.print(`zsh: command not found: ${word}`, 'is-red');
  }

  wipe() {
    this.slowly([...['/System/Notch', '/System/Library/Tongue', '/Users/guest/Popsicles', '/Applications/Everything'].map(path => [`removed ${path}`]), [say(['Just kidding. Nothing was deleted.', '开玩笑的，什么都没删。']), 'is-green']], 300);
    setTimeout(() => animate(document.body, [0, -7, 6, -4, 3, 0].map(x => ({ transform: `translateX(${x}px)` })), { duration: 420 }), calm.matches ? 0 : 1200);
    found('root');
  }

  train() {
    const line = this.print(train.join('\n'), 'is-train'), width = this.out.clientWidth;
    animate(line, [{ transform: `translateX(${width}px)` }, { transform: 'translateX(-100%)' }], { duration: 5200, easing: 'linear' }).onfinish = () => { line.remove(); this.print(say(['(You probably meant ls.)', '（你大概想打 ls。）']), 'is-dim'); };
    found('train');
  }
}
