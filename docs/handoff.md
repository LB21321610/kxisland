# kxisland 交接（2026-12-04）

新对话先读 `docs/integration-plan.md`（总计划），再读本文件（实际进度和与计划不同的地方）。

## 进度

| 阶段 | 状态 | 位置 |
|---|---|---|
| 0 基线 | 完成 | - |
| 1 工程接线 | 完成，已合并 `main` | merge `7bd34f7d` |
| 2 Claude 状态模型 | 完成，已合并 `main` | merge `31446068` |
| 修复：展开后刘海内容为空/位置偏下 | 完成，在 `main` | `55d594e6` |
| 3 收起状态指示 | 完成，已合并 `main`（音量 HUD 未测，需用户按键） | merge `6deec65d` |
| 4 自动弹出卡片 | 完成，已合并 `main`。真实 Claude（桌面 app，default 权限模式）验收通过：允许/拒绝/问题/完成卡片、鼠标移进移出卡片不关；多屏未测 | merge `716d0fe2` |
| 5 启动恢复与稳定性 | 未开始 | - |

新对话从阶段 5 继续（在 `main` 上新建 `feat/phase5-restore`；上一个对话只做了阶段 5 的调研，没有改代码，调研结果见"下一步"第 1 条）。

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
- `ClaudeIslandDebugControl.swift`（仅 DEBUG，且需 `kxislandDebugControl`）：分布式通知 `kxisland.debug.resolve`，object 字符串为 `approve` / `deny` / `answer:<文本>` / `open` / `close` / `snapshot:<目录>` / `dump` / `later`（暂缓当前弹出卡片）/ `popstate`（日志打印弹出状态）/ `tab:home|shelf|claude`。注意 `approve`/`deny` 处理的是最新的待处理会话，不一定是正在显示的那张。
- `SandboxPreferencesImport.swift`：见上面第 3 点。
- 阶段 4：`ClaudePopoutController.swift`（单例，监听 `model.$state` / `$lastCompletion`；按 `updatedAt` 从旧到新排队；弹出时记住原标签和是否原本收起，处理完恢复；待处理期间用 `SharingStateManager.beginInteraction()` 阻止关闭，结束时 `endInteraction()`；"Later" 把该请求记入 snoozed，不再自动弹出，收起时仍显示需要处理的指示，手动打开 Claude 标签可处理；完成卡片 N 秒后收起，悬停时暂停；用户自己收起刘海时停止弹出状态）和 `ClaudeCardsView.swift`（`ClaudeNotchView`：权限卡片 / 问题卡片（含 "Other" 自由输入）/ 完成卡片 / 会话列表）。设置键 `kxisland.claudePopoutRequests`、`kxisland.claudePopoutCompletion`、`kxisland.claudeCompletionSeconds`（默认 5）。上游小改：`NotchViews.claude`、`tabs` 加 Claude 标签、`ContentView` 的 `case .claude`、AppDelegate 启动控制器。
- 拒绝后的完成卡片：本地 `deny` 已把会话置为 completed，所以 BridgeServer 随后的 `sessionCompleted` 和紧接的 Stop 都被去重，不弹完成卡片（已验证）。
- 阶段 3 分支：`ClaudeLiveActivity.swift`（指示视图、`closedActivityMode`、开关键 `kxisland.claudeLiveActivityEnabled`）和 `ContentView.swift` 的改动（`showsClaudeActivity(attention:)`，优先级：电池通知 > inline HUD > Claude 需要处理 > 音乐 > Claude 运行中 > 空闲脸；`computedChinWidth` 同步）。

上游文件的改动（都很小）：`boringNotchApp.swift`（启动/停止模型、导入设置、Sparkle）、`components/Settings/SettingsView.swift`（加 Claude 分区）、`models/BoringViewModel.swift`（注册）、`ContentView.swift`（阶段 3）、`Info.plist`、`boringNotch.entitlements`、`project.pbxproj`、`Package.resolved`。

## 测试工具（`tools/dev/`）

```bash
bash tools/dev/build-tools.sh        # 编译到 tools/dev/.out/
```

- `.out/post <命令>`：发调试命令，例如 `post open`、`post "snapshot:/某目录"`、`post approve`。
- `hooktest.sh approve|deny|answer`：模拟一个 Claude 会话（SessionStart → UserPromptSubmit → PermissionRequest），2 秒后通过调试控制处理，打印 hook 返回给 Claude 的 JSON，最后发 Stop。`HOLD=10` 改等待秒数；`NOPOST=1` 不自动处理（用于在刘海上手动点按钮测试，hook 会一直等）；`STOP=0` 不发 Stop。
- `.out/wins`：列出 "Boring Notch" 的窗口位置（不需要屏幕录制权限）。
- `.out/wr <key> [1|0]`：写开发版自己的偏好。**不带值会删除该键**（不是读取）；读取用 `defaults read ~/Library/Preferences/theboringteam.boringnotch.plist`。
- 阶段 3 验证技巧：音乐在播放时收起状态显示音乐；要看"运行中"指示可临时 `wr musicLiveActivityEnabled 0` 后重启 app，测完 `wr musicLiveActivityEnabled` 删除恢复默认。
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

## 测试真实 Claude 时要注意（阶段 4 验收时发现）

- 用户的 `~/.claude/settings.json` 里 `permissions.defaultMode = "auto"`，Claude 桌面 app 的会话也常是 auto 模式。auto 模式下 Claude 直接执行命令，**不会**发 PermissionRequest，刘海就不会弹权限卡片。测权限卡片要用 default 模式：桌面 app 里切成 default，或终端 `claude --permission-mode default`。
- Claude 桌面 app 的会话（`entrypoint = claude-desktop`）同样走 hooks，在刘海上批准/拒绝/回答都生效，阶段 4 的真实验收就是在桌面 app 里做的。
- 完成卡片对每个 Claude 会话的每一轮都会弹，包括正在开发本项目的这个 Claude 会话自己。这是现在的设计；如果嫌吵，可以在设置里关掉"Show a card when Claude finishes"。
- 实时看日志：`/usr/bin/log stream --predicate 'category == "ClaudeIsland"' --info --style compact`。读会话记录：`~/.claude/projects/<目录>/<session id>.jsonl`。

## 下一步

1. **阶段 5：启动恢复与稳定性**（计划第 5 节）。上一个对话的调研结果：
   - Open Island 的启动恢复在 `upstream/open-vibe-island/Sources/OpenIslandApp/SessionDiscoveryCoordinator.swift`（`loadStartupDiscoveryPayload()` 约 94 行、`applyStartupDiscoveryPayload` 约 138 行、`mergeDiscoveredSessions` 约 214 行、`scheduleClaudeSessionPersistence` 约 574 行）。它在 `OpenIslandApp` target 里，本 app 没有链接，需要在 `boringNotch/ClaudeIsland/` 里写一个精简版，只处理 Claude。
   - Core 里能直接用的：`ClaudeTranscriptDiscovery().discoverRecentSessions()`（扫 `~/.claude/projects` 下 24 小时内最多 40 个 `.jsonl`，逐块读，跳过 `/subagents/`；返回的会话 `phase = .completed`、`attachmentState = .stale`、标题 `"Claude · <工作区>"`，桌面 app 会话的 `jumpTarget.terminalApp = "Claude.app"`）；`ClaudeSessionRegistry`（`load()/save()`，文件 `~/Library/Application Support/open-island/claude-session-registry.json`，**和官方 Open Island 共用这个目录**；记录用 `restorableSession` 转回会话）。
   - 合并规则（要照抄）：先按会话 id 合并，再按 `claudeMetadata.transcriptPath` 合并；Open Island 的 `merge(discovered:into:)` 和 `mergeClaudeMetadata` 是 private 的，需要复制逻辑。
   - 要给 `ClaudeIslandModel` 加一个方法：在后台线程读完后，回到主线程把恢复的会话并入 `state`（`SessionState(sessions:)`），并调 `bridgeServer.updateStateSnapshot`。注意别覆盖启动后已经从 bridge 收到的实时事件（先合并已有 state）。
   - 恢复的会话都是 completed，不会影响收起指示和 `runningCount`；但会出现在 Claude 标签的会话列表里（`ClaudeSessionList` 目前只过滤 `isSessionEnded`、最多 20 条），可能需要只显示最近的几条。
   - 是否写回 registry 要决定：写会和官方 Open Island 共用文件，阶段 6 改名前建议只读，或换成本 app 自己的文件。
   - Fail open 验证：退出 app（`osascript -e 'tell application id "theboringteam.boringnotch" to quit'`），用 `tools/dev/hooktest.sh`（或直接把 PermissionRequest payload 喂给 `Helpers/OpenIslandHooks --source claude`）确认 hook 立刻退出、不输出决定；再请用户在 default 权限模式下跑一次真实 Claude 命令确认照常工作。
   - `cd upstream/open-vibe-island && swift test`，确认 Core 没被改坏。
2. 安装 hooks 按钮：按之前先问用户。
3. 仍需用户手动试：阶段 1 的沙盒回归（亮度/键盘背光 HUD、文件架、摄像头）、阶段 3 的音量 HUD、阶段 4 的外接显示器（本机只有内建屏）。
4. 已知小问题：
   - `runningCount` 的 15 分钟过期只在界面重绘时重新计算，没有定时刷新。
   - 处理请求后如果马上收到 Stop，刘海会先收起再弹出完成卡片（约 0.2 秒）。
   - 拒绝后不弹完成卡片：本地 `deny` 已把会话置为 completed，BridgeServer 随后的 `sessionCompleted` 和 Stop 都被去重（真实验证过）。

## 阶段 4 验证记录

- 模拟 hook：权限允许/拒绝、问题回答的 hook 返回值；自动展开、处理后收起并恢复标签；两个请求排队、"Later"、请求在终端侧消失（杀掉 hook 进程 → `actionableStateResolved`）后切到下一张；原本已展开时处理后不强制收起；完成卡片 5 秒后收起；之后音乐指示恢复。
- 真实 Claude（桌面 app，default 模式，2026-12-04 17:32–17:34）：允许 → 文件创建；拒绝 → Claude 收到 "Permission denied in the notch."、文件未创建；AskUserQuestion → Claude 收到"蓝色"；完成卡片约 5 秒后自动收起；弹出期间鼠标移进移出，卡片不关（用户确认）。
