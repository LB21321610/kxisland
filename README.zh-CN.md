# kxisland（Boring Notch kx version）

[English](README.md) | **中文**

> **最新版本是 2.7.3-kx.16。** 2.7.3-kx.10 是第一个正式版本。代码经过了几次审查，找到的 bug 已经修复（[详情](#代码审查)）。它仍然只在我自己的电脑上确认过，没有在任何其他电脑上验证过。安装前请先看[免责声明](#免责声明)。之前预告的性能更新已经在 kx.16 发布：收起的刘海占用的 CPU 大幅降低，hooks 也快了很多（[详情](#版本历史)）。

kxisland 是把 [Boring Notch](https://github.com/TheBoredTeam/boring.notch) 和 [Open Island](https://github.com/Octane0411/open-vibe-island) 合并成的一个 macOS 刘海应用。合并和新功能都是用 Claude（通过 Claude Code）写的。

Boring Notch 原有的功能（音乐、日历、暂存器、HUD）都保留，另外在刘海里加了 Claude Code 和 Codex 的卡片、对话、用量和用量提醒，跟着音乐跳的音频条，天气和设备电量。完整列表见[功能](#功能)。

## 功能

最新版本：**2.7.3-kx.16**。下面列的都在这个版本里。

### 刘海里的 Claude Code 和 Codex

- **权限卡片**：Claude Code 要运行工具时，刘海会展开显示请求。点 **允许** 或 **拒绝**，或者点 **稍后** 先放着。刘海处理不了的请求会显示"请在终端里批准这个请求"。
- **问题卡片**：Claude 问你问题时，选一个选项（允许多选时可以选多个）或者自己输入答案，再点 **提交**。
- **完成卡片**：Claude 做完一件事时显示一张带摘要的小卡片。可以关掉。
- 有权限请求或问题时刘海会自己展开，处理完回到你原来的标签页。可以关掉。
- **Claude 指示**：Claude 在工作或等你时，收起的刘海里有指示；在放歌时显示在音乐旁边。
- 展开的刘海里有 **Claude 标签页**，列出正在跟踪的会话（运行中、等待中）。
- **在刘海里看对话**：在 Claude 标签页里点一个会话，可以看最近 6 条消息，Claude 回复时会跟着更新。对话打开时刘海会稍微长高一点。
- **Codex 会话**（命令行和桌面版）也显示在同一个标签页里，每个会话带一个 "Claude" 或 "Codex" 小标签，也有权限卡片和完成卡片。Codex 权限卡片上点 **在 Codex 里处理**，会把请求交回 Codex，由它在自己的窗口里问你。
- 应用启动时会找回已经在运行的会话。
- 在 设置 > AI 里 **安装 / 卸载 hooks**（kx.13 之前这一页叫 "Claude Code"）。每次修改 `~/.claude/settings.json` 前都会先存一份备份。
- 在 设置 > AI > Codex 里安装 **Codex hooks**。kxisland 只往 `~/.codex/hooks.json` 里加自己的条目，改每个文件前都会备份，并在 Codex 里把自己的 hooks 标为信任，这样运行时不用再问。别的 hooks 一律不碰。
- **实验功能，默认关闭，不建议开启**：从刘海给 Claude 桌面版的会话发消息（设置 > AI > 实验功能）。它用辅助功能在你的其他窗口后面操控桌面版窗口，桌面版或 macOS 一更新就可能失效。发送失败时文字会复制到剪贴板，不会发到别的会话。

### 用量（Claude 和 Codex）

- 收起的刘海里有 **额度条**：5 小时和本周额度还剩多少，以及各自还有多久重置。显示在音乐或 Claude 指示旁边，刘海空闲时也可以单独显示。
- 展开的刘海里有 **用量标签页**：两个额度和重置时间、超额用量（套餐有的话），以及按内置价格表估算的 Claude Code 日志费用（今天、本周窗口、本月）。没有价格的模型不计入，并会标出来。页面上写明数字来源（比如"Claude Code · 3 分钟前"）。
- **三种读取方式**，以最新的为准：
  - 你的 Claude 账号，用钥匙串里 Claude Code 的登录信息（最多每分钟一次）。登录信息通过 macOS 自带的 `security` 工具读取，钥匙串这一项本来就信任它，所以 Claude Code 续期登录（大约每 8 小时一次）后应该不会再弹钥匙串密码框。这种读法失败时会退回原来的读法；
  - Claude 运行时，Claude Code 的状态栏数据；
  - 钥匙串用不了时，读 Claude Code 自己的 `/usage` 面板：kxisland 在后台隐藏启动 Claude Code 几秒，最多 15 分钟一次，Claude 正在运行时不读。不会向模型发送任何内容。这样也会顺带续期过期的 Claude 登录。
- 额度窗口一重置就马上重新读取。
- **用完时间预测**：用量标签页里 Claude 和 Codex 的每个 5 小时用量条下面，有一行按现在的速度算出大约几点用完，或者"撑得到重置"。
- **重置提示**：用过的 5 小时窗口重置时，摄像头下面会出一行字告诉你。
- 设置 > AI > 额度条 里有 **立即刷新**。
- **Codex 用量**：收起的刘海和用量标签页可以分别选显示 Claude、Codex 或两个都显示（设置 > AI > 额度条）。Codex 的数字来自 Codex 的会话记录，或者你的 Codex 账户（默认开启，最多 5 分钟读一次，只在显示 Codex 用量时读）。

### 用量提醒

- Claude 和 Codex 的每个额度窗口都有提醒。用到 **80%** 时出一次橙色提醒，对应窗口的标签变橙色；用到 **95%** 时再出一次红色提醒（都不出声）；**用完** 时响一次提示音。
- 每条提醒都会在摄像头下面滑出一行字；收起的刘海里有对应的用量条时，用量条也会闪一下。
- 每个窗口只提醒一次，刘海展开时会等合上再提醒。
- 每种提醒和重置提示都可以在 设置 > AI > 用量提醒 里单独关掉。

### 跟着音乐跳的音频条

- 收起的刘海放歌时，右边 4 根条跟着正在放歌的 App 的声音跳（macOS 14.2 及以上）。只测音量，不录、不存。
- 第一次会弹录音权限；不给或系统太旧时还是原来的随机动画。设置 > 外观 里写着现在是哪种、为什么。

### 天气

- 展开的刘海里有 **天气标签页**：当前温度、体感温度、最高 / 最低、风速和湿度；未来 8 小时；未来 5 天。
- 数据来自 Open-Meteo，不用账号，也不用 key。
- 在 设置 > 天气 里选城市（中英文都能搜），或者打开 **使用当前位置**（默认关；定位精度约 1 公里，不会跟踪）。

### 设备电量

- 显示 **iPhone** 和 AirPods 等 **蓝牙设备** 的电量（AirPods 分左耳、右耳和充电盒）。
- 在 设置 > 设备 里添加。**添加 iPhone…** 只在这个窗口开着时搜索附近的 iPhone（最多 30 秒）；**添加设备…** 从这台 Mac 已配对的设备里选。不会读取或连接别的设备。
- 展开的刘海在标题栏旁边显示电量，iPhone 排第一。点它进入 **设备页**，可以看全部设备，还有刷新按钮。
- 设备连上或电量低于提醒值（默认 20%）时，摄像头下面会滑出一行提示，Claude 额度条不动。
- iPhone 每 10 分钟读一次；连着的蓝牙设备每 5 分钟读一次，刚连上时会多读几次。

### 界面和更新

- **中文 / 英文界面**：设置 > 通用 > 语言。默认英文。
- **从本仓库的 Releases 自动更新**（Sparkle）：每天检查一次，安装前会先问你；菜单栏图标和 设置 > 关于 里都有 **检查更新…**。每个更新都有签名并会核对。
- 关掉暂存器后标签栏仍然显示；各个标签页在不同屏幕尺寸下都放得进展开的刘海。

### Boring Notch 原有功能

Boring Notch 原有的功能都保留：

- **音乐**：专辑封面、播放控制、可视化效果，收起时也有播放动态。支持 Apple Music、Spotify、YouTube Music 和其他会报告正在播放内容的应用。kxisland 另外加了专辑封面跟着鼠标倾斜、带反光的效果（设置 > 外观 > 媒体）。
- 展开的刘海里有 **日历和提醒事项**。
- **暂存器**：把文件拖到刘海上暂存，或者分享出去（AirDrop 等）。
- **替换系统 HUD**：音量、亮度和键盘背光（需要辅助功能权限）。
- Mac **电池**和充电提示。
- **镜子**：在刘海里看摄像头画面。
- 手势、悬停和尺寸设置、多显示器、开机启动、全屏时隐藏刘海。

## 📋 路线图

- [x] Boring Notch 原有功能：音乐、日历、暂存器、HUD 🎧
- [x] 刘海里的 Claude Code 权限、问题和完成卡片 🤖
- [x] 收起的刘海里显示 Claude 指示 ✨
- [x] Claude 额度条，不放歌时也显示 📊
- [x] 中文 / 英文界面 🌐
- [x] 显示距离 Claude 额度刷新还有多久 ⏱️
- [x] 显示配对设备的电量 🔋
- [ ] 快捷应用启动台 🚀
- [x] 蓝牙设备动态：像 AirPods 连接时那样的动画 🎧
- [x] 天气界面 ⛅
- [x] 展开的刘海里新增一页，专门显示 Claude 详细额度 📈
- [x] 刘海里的 Codex 会话、卡片和用量 🧩
- [x] 额度快用完或用完时提醒 🔔
- [x] 音频条跟着音乐跳 🎵
- [x] 在刘海里看 Claude 对话 💬
- [ ] 支持更多 AI 编程工具 🧩

## 版本历史

- **kx.16**：性能优化。在我的 Mac 上，收起的刘海占用的 CPU 从大约 10-13% 降到大约 0.5%（一直在动的动画改由 Core Animation 播放，不再每帧重画整个窗口），每次 hook 事件从大约 143 毫秒降到大约 4 毫秒（查终端信息不再启动辅助进程）。更快的 hooks 要在 **设置 > AI > 重新安装 hooks**（Claude 和 Codex 各点一次）之后才会用上；不重装的话旧的 hooks 照常能用。另外有这次优化的代码审查后的 3 个修复（打开"减弱动态效果"时临界档用量条不再一直重画、用量条发光改用 AppKit 支持的方式设置、音乐暂停后音频条的音量参考值按正确速度回落）。
- **kx.15**：用量标签页里的 5 小时用完时间预测、用到 95% 的第二次提醒、5 小时窗口重置提示；每个版本都用同一张证书签名，更新后 macOS 会记住权限；两轮检查后的修复。
- **kx.14**：刘海展开时，专辑封面会跟着鼠标倾斜，并带一团反光。
- **kx.13**：Codex 会话显示在 Claude 标签页里，有权限卡片和完成卡片；收起的刘海和用量标签页显示 Codex 用量；Claude 和 Codex 的用量提醒；设置里的 "Claude Code" 页改名为 "AI"；自动在 Codex 里信任 kxisland 自己的 hooks；代码审查后的 4 个修复（不显示 Codex 用量时不在后台启动 Codex 进程、Codex 账户读取失败后不再每分钟重试、Codex 提前退出不会再让 kxisland 崩溃、以 "<" 开头的 Codex 提问在对话里也能看到）。
- **kx.12**：收起的刘海里音频条跟着音乐跳；Claude 标签页里可以看对话；实验功能：给 Claude 桌面版会话发消息（默认关闭）；问题卡片里"其他"的输入框能打字了；在会话列表里快速滚动不会再关掉刘海。
- **kx.11**：优先通过 macOS 的 `security` 工具读取 Claude Code 的登录信息，Claude Code 每次续期登录后应该不会再弹钥匙串密码框。
- **kx.10**（第一个正式版本）：账号接口被限流（429）时改为通过 Claude Code 读取用量，退避结束前不再请求这个接口；对这个后备读取审查后的 6 个修复；对这些修复做了安全审查，没有发现漏洞。
- **kx.9**：新的"关于"页：版本名称显示 kx 版本，"我新做的功能"列出这个版本新增的功能，删掉了底部的 Boring Notch 团队出品一行。
- **kx.8**：钥匙串用不了时，通过 Claude Code 的 `/usage` 面板读用量（Claude Code 每次续期登录都会改写钥匙串项，"始终允许"就失效了）。取代了 kx.5 的登录续期开关。已在我自己的 Mac 上经过一次真实的登录过期验证。
- **kx.7**：设备页加了刷新按钮。
- **kx.6**：iPhone 和蓝牙设备电量；额度窗口一重置就重新读取。
- **kx.5**：天气标签页、Claude 登录自动续期、从 GitHub Releases 自动更新、关掉暂存器后标签栏不再消失，以及对登录续期第二次审查后的 4 个修复。
- **kx.4**：对整个项目审查后的 5 个修复（见[代码审查](#代码审查)）。
- **kx.3**：用量标签页，显示额度和估算费用。
- **kx.2**：刘海空闲或 Claude 运行时也显示额度条。
- **kx.1**：把 Boring Notch 和 Open Island 合并成一个应用。

kx.5 起的更新说明在 [Releases](https://github.com/LB21321610/kxisland/releases) 页面。

**还没验证**：天气标签页的定位权限弹窗、最后一次调整时机后真 AirPods 连上时的提示、iPhone 锁屏几小时后还能不能读到、账号接口真正返回 429 的情况（目前只模拟过）、`security` 读钥匙串经过一次真实的 Claude Code 登录续期、英文界面的 Claude 桌面版上的发送功能（只在中文界面的 Claude 桌面版 18.57950.1 上测过）、付费版 Codex 账户（目前只用过免费版），以及在任何其他电脑上的表现。

## 代码审查

v2.7.3-kx.4 用 Claude Code 对整个项目做了一次代码审查。只算能从代码确定（能复现的就用小程序复现）的 bug，不靠猜。找到 5 个，都已修复：

- 用量标签页"本周窗口"的费用在额度数据里的 7 天重置时间已经过去时（比如状态栏数据太旧）会多算：从旧窗口一直算到现在。现在改为显示无数据。
- 关掉"在收起的刘海中显示 Claude 用量"后，用量标签页的额度也不再更新。现在标签页打开时照常读取。
- 中文界面下，会话摘要里 Claude 自己文本中的"$1"（比如 `awk '{print $1}'`）会被换成工具名。
- 和 Claude hooks 桥接的断线重连一直每 2 秒重试，没有逐步延长到 30 秒。
- token 数在单位边界附近显示成"1000K"，应该是"1M"。

之后的版本又做过几次审查（kx.5、kx.10、kx.13、kx.15、kx.16），修复列在[版本历史](#版本历史)里。

kx.4 修复的验证：Debug 版编译通过；改动的函数用小程序测过；用量标签页的修复在运行中的 Debug 版里实测过；Release 版已在我自己的电脑上安装并正常启动。这些修复**没有**在任何其他电脑上验证过，经过审查也不代表没有其他 bug。

## 下载

到 [Releases](https://github.com/LB21321610/kxisland/releases) 下载 `.dmg`。

## 安装

1. 打开 `.dmg`，把 **Boring Notch.app** 拖进 **Applications（应用程序）**。
   它和原版 Boring Notch 的文件名、Bundle ID 一样，所以会替换已装的 Boring Notch，并沿用同一份设置。不要两个同时运行。
2. 这个应用没有经过 Apple 公证，第一次打开会被 macOS 拦下。到 系统设置 > 隐私与安全性 点 **仍要打开**，或者在终端运行：

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Boring Notch.app"
   ```

3. 要用 Claude 功能：设置 > AI > **安装 hooks**。这会改 `~/.claude/settings.json`，改之前会在旁边存一份备份。
4. 要用额度条：设置 > AI > 额度条 > **立即刷新**，如果弹出钥匙串窗口就选 **始终允许**。不做这步、或者之后授权失效，会改为通过 Claude Code 读取用量（见[用量](#用量claude-和-codex)）。
5. 要用 Codex 功能：设置 > AI > Codex > **安装 hooks**，之后新开的 Codex 会话就会用上。
6. 要让音频条跟着音乐跳：macOS 问录音权限时允许。要用给 Claude 桌面版发消息的实验功能：允许辅助功能权限。从 2.7.3-kx.15 起，每个版本都用同一张证书签名，更新后 macOS 会记住这些权限。第一次更新到 kx.15 或更新的版本时会再问一次。
7. 要看设备电量：设置 > 设备 > **添加 iPhone…** 或 **添加设备…**，macOS 问蓝牙权限时允许。和上面的权限一样，第一次更新到 kx.15 或更新的版本时会再问一次，之后不会再问。
8. 更新：从 2.7.3-kx.5 起，应用会从本仓库的 Releases 自己更新。每天检查一次，安装前会先问你；也可以在菜单栏图标或 设置 > 关于 里点 **检查更新…**。kx.5 之前的版本做不到，要手动装一次最新版。

## 运行要求

- Apple 芯片的 Mac（只编译了 arm64）。
- 编译目标是 macOS 14 及以上，但只在 macOS 26.6 上试过。
- 音频条跟着音乐跳需要 macOS 14.2 及以上。
- Claude 功能需要已登录的 Claude Code。
- Codex 功能需要 Codex（命令行或桌面版）。
- 设备电量需要蓝牙。

## 免责声明

- kx.10 是第一个正式版本，但不保证没有 bug，之后也可能改动。做过几次代码审查，修复也只在我自己的电脑上验证过；这只是一定程度的验证，不是保证。
- **只确保在我自己的电脑上能用**（带刘海的 Apple 芯片 MacBook，macOS 26.6）。没在别的 Mac、别的 macOS 版本、别的显示器配置或别的 Claude Code 版本上试过，**不保证在其他电脑上能用**。
- 本软件**按原样提供，不附带任何担保**（见 GPL-3.0 第 15、16 条）。使用风险自负。因使用本软件造成的崩溃、数据丢失、设置被改或其他任何问题，我不负责。
- 安装 Hooks 会修改 Claude Code 的设置文件（改之前会备份）。在刘海里允许或拒绝请求，和在 Claude Code 里操作效果相同。
- 钥匙串用不了时，kxisland 会在后台启动 Claude Code 几秒（会关掉 hooks）读它的 `/usage` 面板，这也会顺带续期过期的登录。不想要的话在 设置 > AI 里关掉（"钥匙串不可用时通过 Claude Code 读取用量"）。
- 安装 Codex hooks 会在备份后修改 `~/.codex/hooks.json`（hooks 没开时也会在 `~/.codex/config.toml` 里打开），然后在 Codex 里把 kxisland 自己的 hooks 标为信任。从 Codex 账户读用量时会在后台启动 Codex 大约一秒（不开会话，不向模型发送任何内容）。不想要的话在 设置 > AI > Codex 里关掉。
- 音频条只测放歌 App 的音量，声音不录、不存。
- 给 Claude 桌面版发消息的实验功能通过辅助功能和 macOS 私有接口操控桌面版窗口。默认关闭，不建议开启。
- 设备电量只读你添加的设备。读 iPhone 时通过低功耗蓝牙短暂连接，每次大约一秒。
- 天气标签页会把所选城市（或你当前位置）的坐标发给 Open-Meteo。Open-Meteo 的免费服务只限非商业用途。
- 额度条会从钥匙串读取 Claude Code 自己的登录信息，通过一个未公开的接口向 Anthropic 查询你的用量。这个接口随时可能失效。
- 本项目不是 Boring Notch 团队、Open Island 作者或 Anthropic 做的，也没有得到他们的认可或支持。这个版本的问题请不要去找他们。

## 致谢

- **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)**（TheBoredTeam）：本应用的基础刘海应用。
- **[Open Island](https://github.com/Octane0411/open-vibe-island)**（Octane0411 及贡献者）：Claude Code 和 Codex 的 Hooks、会话跟踪和各种卡片。
- **Claude**（Anthropic）：在 Claude Code 里和我一起写了合并代码和新功能。

## 许可证

GPL-3.0，和两个原项目相同（见 [`upstream/boring.notch/LICENSE`](upstream/boring.notch/LICENSE) 和 [`upstream/open-vibe-island/LICENSE`](upstream/open-vibe-island/LICENSE)）。完整源代码就是这个仓库。

## 开发者

### 目录

- `upstream/open-vibe-island/`：Open Island（Swift package，macOS 14+，Swift 6.2）。Agent Hooks、bridge socket、会话状态，以及权限、问题、完成卡片。
- `upstream/boring.notch/`：Boring Notch（Xcode 工程，macOS 14+）。刘海窗口、音乐、日历、暂存器、HUD，kxisland 自己的代码（Claude、Codex、用量、提醒、天气、设备）在 `boringNotch/ClaudeIsland/`。
- `tools/dev/`：测试、打包和安装脚本。
- `docs/`：计划、交接文档和更新说明草稿（中文）。只在本地保留，不放进仓库。

两个上游都是用 `git subtree` 压缩导入的。远程名：`upstream-island`、`upstream-notch`。

### 编译

```bash
cd upstream/open-vibe-island && swift build
```

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

打包并安装 Release 版（用登录钥匙串里的 kxisland 证书签名；没有这张证书的电脑可以用 `KX_SIGN_ID=-` 打 ad-hoc 包，能运行，但不要拿来发布）：

```bash
bash tools/dev/install.sh
```

发布更新（先提交并推送；需要登录钥匙串里有 Sparkle 签名私钥）：

```bash
bash tools/dev/release.sh docs/release-notes/kx.<N>.md
```

### 同步上游

```bash
git subtree pull --prefix=upstream/open-vibe-island upstream-island main --squash
```

```bash
git subtree pull --prefix=upstream/boring.notch upstream-notch main --squash
```
