# kxisland（Boring Notch kx version）

[English](README.md) | **中文**

> **这是测试版，不是正式稳定版。** 代码经过了一次审查，找到的 bug 已经修复（[详情](#代码审查)），但仍然只在我自己的电脑上确认过，没有在任何其他电脑上验证过。它只是经过了一定验证的测试版。安装前请先看[免责声明](#免责声明)。

kxisland 是把 [Boring Notch](https://github.com/TheBoredTeam/boring.notch) 和 [Open Island](https://github.com/Octane0411/open-vibe-island) 合并成的一个 macOS 刘海应用。合并和新功能都是用 Claude（通过 Claude Code）写的。

Boring Notch 原有的功能（音乐、日历、暂存器、HUD）都保留，另外加了：

- 刘海里显示 Claude Code 的权限卡片、问题卡片和完成卡片：不用切窗口就能允许、拒绝或回答。
- Claude 在工作或等你时，收起的刘海里有指示。
- 收起的刘海里显示 Claude 额度条：在音乐旁边、Claude 指示旁边，刘海空闲时也会单独显示。
- 展开的刘海里有用量标签页：5 小时和本周额度还剩多少，以及按 API 价格估算的 Claude Code 日志费用。
- 展开的刘海里有天气标签页：当前天气、未来 8 小时和 5 天，数据来自 Open-Meteo。在 设置 > 天气 里选城市，或打开"使用当前位置"。
- Claude 登录自动续期：Claude Code 的登录过期时，kxisland 在后台启动 Claude Code 几秒，让它自己续上登录，然后重新读取额度。
- 从本仓库的 Releases 自动更新（Sparkle），安装前会核对签名。
- 中文 / 英文界面：设置 > 通用 > 语言。默认英文。

## 📋 路线图

- [x] Boring Notch 原有功能：音乐、日历、暂存器、HUD 🎧
- [x] 刘海里的 Claude Code 权限、问题和完成卡片 🤖
- [x] 收起的刘海里显示 Claude 指示 ✨
- [x] Claude 额度条，不放歌时也显示 📊
- [x] 中文 / 英文界面 🌐
- [x] 显示距离 Claude 额度刷新还有多久 ⏱️
- [ ] 显示配对设备的电量 🔋
- [ ] 快捷应用启动台 🚀
- [ ] 蓝牙设备动态：像 AirPods 连接时那样的动画 🎧
- [x] 天气界面 ⛅
- [x] 展开的刘海里新增一页，专门显示 Claude 详细额度 📈
- [ ] 支持其他 AI 🧩

## 2.7.3-kx.5 更新内容

新功能：

- **天气标签页**：展开的刘海里第五个标签页。当前温度、体感温度、最高 / 最低、风速和湿度；未来 8 小时；未来 5 天。数据来自 Open-Meteo（不用账号，也不用 key）。地点默认是你在 设置 > 天气 里选的城市；"使用当前位置"默认关，只有打开它时才会申请定位权限。这个标签页在各种屏幕尺寸下都放得进展开的刘海，切到天气时标签图标不再跳动。
- **Claude 登录自动续期**：Claude Code 的 access token 过期后，额度条和用量标签页不会再一直停在"登录已过期"。kxisland 会在后台隐藏运行 Claude Code 几秒，让它自己续上登录，等钥匙串里的条目更新后重新读取额度。kxisland 从不读取 refresh token。可以在 设置 > Claude Code 里关掉（"自动续期 Claude 登录"）。
- **远程更新**：应用会从 GitHub Releases 自己更新（见[安装](#安装)第 5 步）。

修复的 bug：

- 关掉暂存器（Shelf）后整个标签栏都被隐藏，Claude、用量和天气标签页都点不到。现在标签栏总是显示，暂存器关闭时只去掉"暂存器"按钮。顺带修了：暂存器关闭时，刘海不会再打开到或切到暂存器页。
- 2026-12-06 对登录续期做了第二次代码审查，找到并修复了：
  - 续期时不管 Claude Code 显示什么，每 0.8 秒按一次回车，可能选中登录或首次运行菜单的默认项（打开浏览器登录）。现在会先看屏幕内容：遇到登录或初始设置画面就停止，并提示"Claude Code 需要重新登录"；遇到信任文件夹的提示只按一次回车；输入框出现后才发送 `/status`。屏幕内容只在内存里读，从不写进日志。
  - 续期过程中关掉"从 Claude 账号读取用量"，续期结束后会被改回打开。
  - 关掉自动续期后，点"立即刷新"仍会启动 Claude Code。
  - 失败原因显示的是进程的原始状态值（"status 256"），而不是退出码或信号。

  这次审查中另外 4 个疑似问题无法复现，没有改动。

验证情况：Debug 版和 Release 版都能编译；Release 版已在我自己的电脑上安装并运行；续期用模拟的 `claude` 脚本和一次真实的 Claude Code 测过。**还没验证**：token 真正过期后的续期、天气标签页的定位权限弹窗，以及在任何其他电脑上的表现。

## 代码审查

v2.7.3-kx.4 用 Claude Code 对整个项目做了一次代码审查。只算能从代码确定（能复现的就用小程序复现）的 bug，不靠猜。找到 5 个，都已修复：

- 用量标签页"本周窗口"的费用在额度数据里的 7 天重置时间已经过去时（比如状态栏数据太旧）会多算：从旧窗口一直算到现在。现在改为显示无数据。
- 关掉"在收起的刘海中显示 Claude 用量"后，用量标签页的额度也不再更新。现在标签页打开时照常读取。
- 中文界面下，会话摘要里 Claude 自己文本中的"$1"（比如 `awk '{print $1}'`）会被换成工具名。
- 和 Claude hooks 桥接的断线重连一直每 2 秒重试，没有逐步延长到 30 秒。
- token 数在单位边界附近显示成"1000K"，应该是"1M"。

修复的验证：Debug 版编译通过；改动的函数用小程序测过；用量标签页的修复在运行中的 Debug 版里实测过；Release 版已在我自己的电脑上安装并正常启动。这些修复**没有**在任何其他电脑上验证过，经过审查也不代表没有其他 bug。

## 下载

到 [Releases](https://github.com/LB21321610/kxisland/releases) 下载 `.dmg`。

## 安装

1. 打开 `.dmg`，把 **Boring Notch.app** 拖进 **Applications（应用程序）**。
   它和原版 Boring Notch 的文件名、Bundle ID 一样，所以会替换已装的 Boring Notch，并沿用同一份设置。不要两个同时运行。
2. 这个应用没有经过 Apple 公证，第一次打开会被 macOS 拦下。到 系统设置 > 隐私与安全性 点 **仍要打开**，或者在终端运行：

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Boring Notch.app"
   ```

3. 要用 Claude 功能：设置 > Claude Code > **安装 hooks**。这会改 `~/.claude/settings.json`，改之前会在旁边存一份备份。
4. 要用额度条：设置 > Claude Code > 额度条 > **立即刷新**，钥匙串弹窗里选 **始终允许**。每次更新后都要再做一次。
5. 更新：从 2.7.3-kx.5 起，应用会从本仓库的 Releases 自己更新。每天检查一次，安装前会先问你；也可以在菜单栏图标或 设置 > 关于 里点 **检查更新…**。kx.5 之前的版本做不到，要手动装一次 kx.5。更新后要再做一次第 4 步。

## 运行要求

- Apple 芯片的 Mac（只编译了 arm64）。
- 编译目标是 macOS 14 及以上，但只在 macOS 26.6 上试过。
- Claude 功能需要已登录的 Claude Code。

## 免责声明

- 这是**测试版**，不是最终版，也不是稳定版，随时可能出问题或改动。做过一次代码审查，修复也只在我自己的电脑上验证过；这只是一定程度的验证，不是保证。
- **只确保在我自己的电脑上能用**（带刘海的 Apple 芯片 MacBook，macOS 26.6）。没在别的 Mac、别的 macOS 版本、别的显示器配置或别的 Claude Code 版本上试过，**不保证在其他电脑上能用**。
- 本软件**按原样提供，不附带任何担保**（见 GPL-3.0 第 15、16 条）。使用风险自负。因使用本软件造成的崩溃、数据丢失、设置被改或其他任何问题，我不负责。
- 安装 Hooks 会修改 Claude Code 的设置文件（改之前会备份）。在刘海里允许或拒绝请求，和在 Claude Code 里操作效果相同。
- Claude 登录过期时，自动续期会在后台启动 Claude Code 几秒（会关掉 hooks）。不想要的话在 设置 > Claude Code 里关掉。
- 天气标签页会把所选城市（或你当前位置）的坐标发给 Open-Meteo。Open-Meteo 的免费服务只限非商业用途。
- 额度条会从钥匙串读取 Claude Code 自己的登录信息，通过一个未公开的接口向 Anthropic 查询你的用量。这个接口随时可能失效。
- 本项目不是 Boring Notch 团队、Open Island 作者或 Anthropic 做的，也没有得到他们的认可或支持。这个版本的问题请不要去找他们。

## 致谢

- **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)**（TheBoredTeam）：本应用的基础刘海应用。
- **[Open Island](https://github.com/Octane0411/open-vibe-island)**（Octane0411 及贡献者）：Claude Code Hooks、会话跟踪和各种卡片。
- **Claude**（Anthropic）：在 Claude Code 里和我一起写了合并代码和新功能。

## 许可证

GPL-3.0，和两个原项目相同（见 [`upstream/boring.notch/LICENSE`](upstream/boring.notch/LICENSE) 和 [`upstream/open-vibe-island/LICENSE`](upstream/open-vibe-island/LICENSE)）。完整源代码就是这个仓库。

## 开发者

### 目录

- `upstream/open-vibe-island/`：Open Island（Swift package，macOS 14+，Swift 6.2）。Agent Hooks、bridge socket、会话状态，以及权限、问题、完成卡片。
- `upstream/boring.notch/`：Boring Notch（Xcode 工程，macOS 14+）。刘海窗口、音乐、日历、暂存器、HUD，kxisland 自己的代码在 `boringNotch/ClaudeIsland/`。
- `tools/dev/`：测试、打包和安装脚本。
- `docs/`：计划和交接文档（中文）。

两个上游都是用 `git subtree` 压缩导入的。远程名：`upstream-island`、`upstream-notch`。

### 编译

```bash
cd upstream/open-vibe-island && swift build
```

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

打包并安装 Release 版：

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
