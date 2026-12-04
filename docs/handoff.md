# kxisland 交接（2026-12-04）

新对话先读 `docs/integration-plan.md`（总计划），再读本文件（实际进度和与计划不同的地方）。

## 进度

| 阶段 | 状态 | 位置 |
|---|---|---|
| 0 基线 | 完成 | - |
| 1 工程接线 | 完成，已合并 `main` | merge `7bd34f7d` |
| 2 Claude 状态模型 | 完成，已合并 `main` | merge `31446068` |
| 修复：展开后刘海内容为空/位置偏下 | 完成，在 `main` | `55d594e6` |
| 3 收起状态指示 | 代码写完、编译通过，**未做视觉验证，未合并** | 分支 `feat/phase3-indicator`（`409731d6`） |
| 4 自动弹出卡片 | 未开始 | - |
| 5 启动恢复与稳定性 | 未开始 | - |

新对话从 `feat/phase3-indicator` 继续：先验证阶段 3，再合并到 `main`，然后做阶段 4。

## 与计划不同的地方（已经处理）

1. **同步文件夹**：计划说 `boringNotch/` 是 PBXFileSystemSynchronizedRootGroup，其实只有 `private/` 是。阶段 1 为 `boringNotch/ClaudeIsland/` 新加了一个同步组（id `CA1A0000000000000000A001`），所以**新 .swift 文件放进 `boringNotch/ClaudeIsland/` 会自动加入 target**；放到别处要手改 pbxproj。
2. **Sparkle**：除删 `SUFeedURL`、设 `SUEnableAutomaticChecks = NO` 外，还把 `boringNotchApp.swift` 里 `startingUpdater` 改成 `false`（开发版和已安装的官方版 bundle id 相同，用户偏好可能覆盖 Info.plist）。
3. **关沙盒后设置位置变了**：设置从 `~/Library/Containers/theboringteam.boringnotch/...` 换到 `~/Library/Preferences/theboringteam.boringnotch.plist`。结果是 `firstLaunch = true`，`NotchHomeView` 不显示内容，展开后只剩标题栏并在 190pt 高的框里垂直居中（用户看到"位置不对"）。修复：`ClaudeIsland/SandboxPreferencesImport.swift`，首次启动从容器复制一次设置（跳过 `SU*`、不覆盖已有键，标记键 `kxisland.importedSandboxPreferences`）。已验证：导入 6 项，展开后音乐和日历正常显示在顶部。
4. **命令行 `claude` 未登录**：本机 shell 里 `claude -p` 报 "Not logged in · Please run /login"。所以真实 claude 的端到端验收需要用户先在终端 `claude` 里 `/login`，或由用户自己操作。阶段 2 的验证改用"把真实格式的 Claude hook payload 喂给 app 自带的 `OpenIslandHooks`"（见下面的工具）。
5. **zsh 的 `log` 是内建命令**：查日志必须用 `/usr/bin/log`。
6. **`defaults write theboringteam.boringnotch ...` 写的是已安装官方版的容器设置**，不是开发版。给开发版写设置用 `tools/dev/.out/wr <key> 1|0`（不带值 = 删除）。

## 关键现状

- 已安装的 Open Island 已退出（`/Applications/Open Island.app`）。两者共用 socket `~/Library/Application Support/OpenIsland/bridge.sock`，不能同时运行。
- `~/.claude/settings.json` **未改动**。里面已有 Open Island 装的 hooks，指向 `~/Library/Application Support/OpenIsland/bin/OpenIslandHooks --source claude`，同一个 socket，所以本 app 不用重新安装 hooks 也能收到事件。备份：`~/.claude/settings.json.kxisland-backup-20261204-165651`。
- 设置里"Claude Code"分区的"Install hooks"按钮**还没按过**（计划要求先问用户）。按了会用 app 自带的 helper 覆盖上面的 bin 路径并改 settings.json（会先备份）。
- 当前这个 Claude Code 会话本身也走这些 hooks，所以 app 里会一直看到它（session id 以 `9ac8d52e` 开头）。
- 开发版偏好里设了 `kxislandDebugControl = true`（开启调试控制）。
- 屏幕截图：shell 没有屏幕录制权限，computer-use 工具也看不到这个 app 的窗口（不在可授权 app 列表里）。用 app 自己的 `snapshot` 调试命令渲染窗口（见下）。

## 新增文件（`upstream/boring.notch/boringNotch/ClaudeIsland/`）

- `ClaudeIslandModel.swift`：单例 `@MainActor`。启动 `BridgeServer`，`LocalBridgeClient` 以 observer 注册，2s→30s 退避重连；事件 `state.apply` 后 `bridgeServer.updateStateSnapshot`。暴露 `state`、`isBridgeReady`、`lastCompletion`（只在 Stop 时设置，SessionEnd/中断不设）、`runningSessions/runningCount`（排除 15 分钟无事件的会话）、`attentionCount`、`activeActionableSession`。方法 `approve/deny/answer/dismissCompletion`。日志 subsystem = bundle id，category `ClaudeIsland`。
- `ClaudeHookSetup.swift` + `ClaudeSettingsView.swift`：设置 → Claude Code 分区（安装/卸载 hooks、状态、阶段 3 的指示开关）。
- `ClaudeQuestionAnswerBuilder.swift`：把选择转成 `QuestionPromptResponse`（按问题文本为键，多选用 ", " 连接，和 Open Island 一致）。阶段 4 的问题卡片直接用。
- `ClaudeNotchRegistry.swift`：所有 `BoringViewModel` 的弱引用列表（在 `BoringViewModel.init` 里注册），`selectedViewModel` 返回当前选中屏幕的那个。阶段 4 弹出时用它调 `open()/close()`。
- `ClaudeIslandDebugControl.swift`（仅 DEBUG，且需 `kxislandDebugControl`）：分布式通知 `kxisland.debug.resolve`，object 字符串为 `approve` / `deny` / `answer:<文本>` / `open` / `close` / `snapshot:<目录>` / `dump`。
- `SandboxPreferencesImport.swift`：见上面第 3 点。
- 阶段 3 分支：`ClaudeLiveActivity.swift`（指示视图、`closedActivityMode`、开关键 `kxisland.claudeLiveActivityEnabled`）和 `ContentView.swift` 的改动（`showsClaudeActivity(attention:)`，优先级：电池通知 > inline HUD > Claude 需要处理 > 音乐 > Claude 运行中 > 空闲脸；`computedChinWidth` 同步）。

上游文件的改动（都很小）：`boringNotchApp.swift`（启动/停止模型、导入设置、Sparkle）、`components/Settings/SettingsView.swift`（加 Claude 分区）、`models/BoringViewModel.swift`（注册）、`ContentView.swift`（阶段 3）、`Info.plist`、`boringNotch.entitlements`、`project.pbxproj`、`Package.resolved`。

## 测试工具（`tools/dev/`）

```bash
bash tools/dev/build-tools.sh        # 编译到 tools/dev/.out/
```

- `.out/post <命令>`：发调试命令，例如 `post open`、`post "snapshot:/某目录"`、`post approve`。
- `hooktest.sh approve|deny|answer`：模拟一个 Claude 会话（SessionStart → UserPromptSubmit → PermissionRequest），2 秒后通过调试控制处理，打印 hook 返回给 Claude 的 JSON，最后发 Stop。`HOLD=10` 改等待秒数；`NOPOST=1` 不自动处理（用于在刘海上手动点按钮测试，hook 会一直等）；`STOP=0` 不发 Stop。
- `.out/wins`：列出 "Boring Notch" 的窗口位置（不需要屏幕录制权限）。
- `.out/wr <key> [1|0]`：读写开发版自己的偏好。
- 日志：`/usr/bin/log show --last 2m --predicate 'category == "ClaudeIsland"' --info --style compact`

已验证的往返（阶段 2）：允许 → `{"behavior":"allow",...}`；拒绝 → `{"behavior":"deny","message":"Permission denied in the notch."}`；问题 → `updatedInput.answers = {"Which colour?":"Blue"}`。

## 编译与运行

```bash
cd upstream/boring.notch && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Debug -destination 'platform=macOS' -derivedDataPath ../../build/DerivedData CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" build
```

```bash
osascript -e 'tell application id "theboringteam.boringnotch" to quit'; open "build/DerivedData/Build/Products/Debug/Boring Notch.app"
```

注意：`pkill -x "Boring Notch"` 杀不掉，用上面的 osascript。`build/` 已在 `.gitignore`。

## 下一步

1. **阶段 3 验证**（分支 `feat/phase3-indicator`）：编译运行；让 Claude 运行（当前会话就在跑；或 `STOP=0 tools/dev/hooktest.sh approve`），暂停音乐后用 `post "snapshot:..."` 看收起状态是否出现 Claude 指示；播放音乐时应显示音乐（运行中优先级低于音乐）；`NOPOST=1 HOLD=30 tools/dev/hooktest.sh approve` 期间应显示"需要处理"指示且优先于音乐。音量 HUD 需要用户按键测试。通过后合并到 `main`。
   - 已知小问题：`runningCount` 的 15 分钟过期只在界面重绘时重新计算，没有定时刷新。
2. **阶段 4**：按计划。可直接复用 `ClaudeNotchRegistry.shared.selectedViewModel`、`ClaudeQuestionAnswerBuilder`、`model.lastCompletion`。注意：拒绝权限后 BridgeServer 会立刻发一次 `sessionCompleted`（然后 Stop 再发一次），所以拒绝后可能弹出完成卡片，阶段 4 要决定是否过滤。
3. **最终验收要用户参与**：用户在终端 `claude` 里先 `/login`；点刘海按钮必须用户自己点（工具看不到这个窗口）。
4. 安装 hooks 按钮：按之前先问用户。
5. 阶段 1 要求的沙盒回归（日历权限、音乐控制、XPC helper 亮度/键盘背光 HUD、文件架、摄像头）只确认了进程都起来了（XPC helper、mediaremote-adapter）、展开后音乐和日历能显示；HUD、文件架、摄像头未测，需要用户手动试。
