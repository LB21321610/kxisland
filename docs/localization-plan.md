# 界面语言（中文 / English）与"关于"页面计划（2026-12-05）

## 目标

1. 设置 → 通用 最上面加"语言"选项：English / 中文。选英文界面全英文，选中文界面全中文。**默认英文**（包括第一次启动）。
2. 产品名不翻译：Claude、Claude Code、Boring Notch、Open Island、Spotify、Apple Music、YouTube Music、GitHub、Keychain 相关的 macOS 名称按系统中文叫法（钥匙串）。
3. "关于"页面写明：这个版本是用 Claude 把 Boring Notch 和 Open Island 合并起来，并加了 Claude 相关功能；GitHub 按钮分成三个，各自跳转：本项目 `LB21321610/kxisland`、`TheBoredTeam/boring.notch`、`Octane0411/open-vibe-island`。

## 已确认的事实

- 上游 `boringNotch/Localizable.xcstrings` 已有 zh-Hans（236 条），但约 70 条的中文值和英文一样（没翻），状态全是 `needs_review`。
- Claude 部分（`ClaudeIsland/`）的 43 个字面量不在目录里；另有大量拼出来的字符串（状态、按钮、菜单、提示框、电池状态、引导页、枚举 rawValue）。
- Open Island Core 生成的英文（权限卡片标题/说明、会话状态、会话摘要）是数据，不是界面字面量。
- 系统语言是 `zh-Hans-CA`，所以现在上游部分显示中文。
- `ApplicationRelauncher.restart()` 按 bundle id 找 app，开发版会重启成安装版（同一个 bundle id），不能用。
- `xcodebuild` 不会把新字符串写回 `.xcstrings`，要手动加。

## 做法

- 切换方式：把选择写进 app 自己的 `AppleLanguages`（`["en"]` 或 `["zh-Hans"]`），在 `App.init` 最开始写；换语言后自动重启本 app（按 `Bundle.main.bundleURL`，等旧进程退出再打开），重启后自动打开设置。这样 SwiftUI、`String(localized:)`、AppKit 菜单和提示框都跟着变，不用每处单独处理。设置键 `kxisland.appLanguage`（`en` / `zh-Hans`，没有 = `en`）。
- 新文件 `ClaudeIsland/AppLanguage.swift`：设置、启动时应用、重启、`L(_:)`（按键动态查目录，用于上游拼出来的字符串）、Core 英文文本的显示端翻译。
- Claude 部分：计算出来的字符串改用 `String(localized:)`。
- 上游：只在显示处包一层 `L(...)`，不改数据和逻辑（菜单项的 action 仍按英文标题分发，所以用 `representedObject` 或保留英文键）。
- 目录：用脚本给所有新键加 en + zh-Hans，补齐没翻的上游条目，状态设为 `translated`。

## 验证

- 编译 Debug。
- 比对编译生成的 `.stringsdata` 和目录：所有字面量键都有 zh-Hans。
- Debug 版：英文 / 中文各截图（`snapshot:`）刘海首页、Claude 标签、权限卡片（hooktest）、设置各页、关于页。
- 删掉 `kxisland.appLanguage` 后启动 → 英文。
- 换语言 → app 自动重启成开发版本身（不是安装版），设置重新打开。
- 关于页三个按钮的链接正确。
- 用户亲眼看后再 `install.sh`。

## 不做 / 已知限制

- Info.plist 里的权限说明（系统弹窗文字）不翻译（要往工程里加新文件）。
- Claude 自己说的话（问题、回复、命令）不翻译。
- 其他 14 种语言不管（只提供英文和中文）。
