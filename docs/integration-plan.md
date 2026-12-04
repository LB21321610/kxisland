# kxisland 整合计划：Boring Notch 外壳 + Open Island 的 Claude 能力

状态：计划，未执行。写于 2026-12-04。新对话按本文件分阶段执行，每阶段完成并验证后再进入下一阶段。

## 1. 目标（用户可观察的结果）

- Claude 没在跑：刘海表现和原版 Boring Notch 一样（音乐、日历、文件架、HUD、电池等）。
- Claude 正在跑：Boring Notch 功能照常可用；刘海收起状态下多一个小的"Claude 运行中"指示。
- Claude 需要你（请求权限 / 提问）或任务完成：刘海自动展开，显示对应卡片；在卡片上点"允许 / 拒绝 / 回答"，终端里的 Claude 真的继续执行。处理完后刘海回到原来的状态。

最终验收：在终端运行真实的 `claude`，让它执行一个需要权限的命令，从刘海上批准，Claude 继续执行；完成后弹出完成卡片并自动收起。

## 2. 现状（已在本仓库准备好）

- 仓库：本仓库根目录，分支 `main`。
- `upstream/boring.notch/`：Xcode 工程 `boringNotch.xcodeproj`，scheme `boringNotch`，macOS 14+，Swift 语言模式 5.0，Xcode 工程用文件夹同步组（PBXFileSystemSynchronizedRootGroup），往 `boringNotch/` 下放新 .swift 文件会自动加入 target。
- `upstream/open-vibe-island/`：Swift Package `OpenIsland`，swift-tools 6.2，macOS 14+。
- 两个都是 GPL-3.0，整合后的 app 也必须 GPL-3.0。
- 两边都已单独编译通过（未运行、未跑测试）。编译命令见根目录 `README.md`。
- 环境：Xcode 26.3，Swift 6.2.4，macOS 26.6.2，arm64。

## 3. 架构决定

用 Boring Notch 当唯一的刘海窗口和 app 外壳；把 `OpenIslandCore`（纯逻辑库，不 import AppKit/SwiftUI）作为本地 Swift 包依赖引入。不引入 `OpenIslandApp` target（2.2 万行，和它自己的 overlay 窗口强耦合）。

Claude 数据流（复用 Open Island 现成管线）：

```
claude hook -> OpenIslandHooks 可执行文件 (stdin) -> Unix socket
  -> BridgeServer（在本 app 进程内）-> LocalBridgeClient（observer）
  -> AsyncThrowingStream<AgentEvent> -> SessionState.apply(_:) -> SwiftUI
用户点击 -> LocalBridgeClient.send(.resolvePermission / .answerQuestion) -> BridgeServer -> hook 返回给 claude
```

关键 API（都在 `upstream/open-vibe-island/Sources/OpenIslandCore/`）：

- `BridgeServer(socketURL:)`、`start()`、`stop()`、`updateStateSnapshot(_:)` — `BridgeServer.swift`
- `LocalBridgeClient()`、`connect() -> AsyncThrowingStream<AgentEvent, Error>`、`send(_ command: BridgeCommand)` — `LocalBridgeClient.swift`
- `BridgeCommand`：`.registerClient(role: .observer)`、`.resolvePermission(sessionID:resolution:)`、`.answerQuestion(sessionID:response:)` — `BridgeTransport.swift`
- `BridgeSocketLocation.defaultURL` = `~/Library/Application Support/OpenIsland/bridge.sock` — `BridgeTransport.swift`
- `AgentEvent`：`sessionStarted`、`activityUpdated`、`permissionRequested`、`questionAsked`、`sessionCompleted`、`actionableStateResolved` 等 — `AgentEvent.swift`
- `SessionState`：`apply(_:)`、`sessions`、`activeActionableSession`、`runningCount`、`attentionCount`、`resolvePermission`、`answerQuestion` — `SessionState.swift`
- `PermissionResolution`：`.allowOnce(...)`、`.deny(message:interrupt:)` — `AgentSession.swift`
- Hook 安装：`ClaudeHookInstallationManager`、`ClaudeHookInstaller.installSettingsJSON/uninstallSettingsJSON`、`HooksBinaryLocator`（会在 app 包的 `Contents/Helpers/OpenIslandHooks` 找可执行文件）
- 参考实现：`upstream/open-vibe-island/Sources/OpenIslandApp/AppModel.swift` 的 `connectBridgeObserver()`（约 1199 行起）和 bridge 启动部分（约 570 行 `bridgeServer`）；卡片 UI 参考 `Views/IslandPanelView.swift`（问题卡片 `StructuredQuestionPromptView` 约 2124 行，完成卡片约 1785 行）。

Boring Notch 侧的接入点（都在 `upstream/boring.notch/boringNotch/`）：

- `models/BoringViewModel.swift`：每个屏幕一个实例，`notchState`、`open()`、`close()`。
- `BoringViewCoordinator.swift`：单例，`currentView: NotchViews`、`sneakPeek`、`expandingView`。
- `enums/generic.swift`：`enum NotchViews { case home, shelf }`。
- `ContentView.swift`：`NotchLayout()`（收起状态的 live activity 选择，约 246-345 行）、展开后按 `coordinator.currentView` 切换（约 345 行）、鼠标离开自动关闭（约 150-180、552 行，受 `SharingStateManager.shared.preventNotchClose` 控制）。
- `boringNotchApp.swift`：AppDelegate，窗口创建和启动逻辑。
- `components/Tabs/`：标签切换。

## 4. 已知风险（执行前必须处理）

1. **App Sandbox**：`boringNotch/boringNotch.entitlements` 开着 `com.apple.security.app-sandbox`。沙盒会挡住：在 `~/Library/Application Support/OpenIsland/` 建 socket、写 `~/.claude/settings.json`、读 `~/.claude/projects` 转录、装 hooks 可执行文件。必须关掉沙盒。关掉后要回归测：日历权限、音乐控制、XPC helper（亮度/键盘背光 HUD）、文件架、摄像头。
2. **Sparkle 自动更新**：`Info.plist` 的 `SUFeedURL` 指向上游 Boring Notch 的 appcast，会把我们的构建"更新"成官方版。必须移除或禁用自动更新。
3. **和已安装的 Boring Notch / Open Island 冲突**：开发测试时退出已安装的这两个 app。MVP 阶段和 Open Island 共用同一个 socket 路径和 hooks 识别规则（`openislandhooks` + `--source claude`），所以两个不能同时运行。改名留到第 6 阶段。
4. **用户脚本沙盒**：Xcode 工程里 `ENABLE_USER_SCRIPT_SANDBOXING = YES`，打包 hooks 可执行文件的 Run Script 需要对 boringNotch target 设为 `NO`。
5. **修改 `~/.claude/settings.json`**：安装 hooks 会改用户的 Claude Code 配置。安装前先备份到 `~/.claude/settings.json.kxisland-backup-<时间>`；只在用户点设置里的按钮时安装，不在启动时自动安装。执行到这一步时先问用户。
6. **Swift 语言模式**：app 是 Swift 5 模式，`OpenIslandCore` 是 Swift 6。作为独立包编译没问题，但跨模块的 `Sendable` / `@MainActor` 可能有警告，新代码放在 `@MainActor` 的模型类里。
7. **subtree 合并冲突**：直接在 `upstream/boring.notch/` 和 `upstream/open-vibe-island/` 里改代码。为了以后 `git subtree pull` 好合并，新代码尽量放新文件（`boringNotch/ClaudeIsland/` 目录），对上游文件只做小改动。

## 5. 分阶段执行

工作方式：每阶段一个分支（例如 `feat/phase1-plumbing`），完成验证后合并回 `main`。每阶段结束检查 `git status` 和 diff。编译、运行、真实行为分开汇报。

### 阶段 0：基线

- 退出已安装的 Boring Notch / Open Island（如有）。
- 备份 `~/.claude/settings.json`，记录现有 hooks。
- 运行未改动的 Boring Notch Debug 构建，确认刘海功能正常，作为对比基线。

验收：基线 app 能启动，刘海展开/收起、音乐卡片正常。

### 阶段 1：工程接线

1. 在 `boringNotch.xcodeproj` 给 boringNotch target 加本地包依赖 `../open-vibe-island`，产品 `OpenIslandCore`（XCLocalSwiftPackageReference）。优先用 Xcode 的包管理界面；如果手改 `project.pbxproj`，改完用 `xcodebuild -list` 和一次编译验证。
2. 关闭 App Sandbox（entitlements 里删掉 `com.apple.security.app-sandbox` 或设为 false；同时检查 target build settings 里的 `ENABLE_APP_SANDBOX`）。
3. 禁用 Sparkle 自动更新（删 `SUFeedURL` 或设置 `SUEnableAutomaticChecks = NO`，并确认代码里没有强制检查更新）。
4. 加 Run Script 构建阶段：
   - `cd "$SRCROOT/../open-vibe-island" && swift build -c release --product OpenIslandHooks`
   - 复制产物到 `"$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/OpenIslandHooks"`
   - `codesign --force -s - <该文件>`（ad-hoc 签名）
   - 该 target 设置 `ENABLE_USER_SCRIPT_SANDBOXING = NO`
5. 在 `boringNotch/ClaudeIsland/` 放一个最小文件 `import OpenIslandCore`，证明能链接。

验收：Debug 编译成功；app 能启动且基线功能不变；`Boring Notch.app/Contents/Helpers/OpenIslandHooks` 存在且可执行；第 4 节风险 1 列出的功能逐项回归。

### 阶段 2：Claude 状态模型（无 UI）

1. 新建 `boringNotch/ClaudeIsland/ClaudeIslandModel.swift`：`@MainActor final class ClaudeIslandModel: ObservableObject`，单例（所有屏幕共用）。
   - 持有 `BridgeServer`，启动时 `start()`。
   - 持有 `LocalBridgeClient`，按 `AppModel.connectBridgeObserver()` 的写法：`connect()`、发送 `.registerClient(role: .observer)`、循环消费事件、断线指数退避重连（2s 起，最多 30s）。
   - 每个事件 `state.apply(event)`，然后 `bridgeServer.updateStateSnapshot(state)`。
   - `@Published` 暴露：`sessions`、`runningCount`、`activeActionableSession`、最近一次 `sessionCompleted`。
   - 方法：`approve(sessionID:)`、`deny(sessionID:)`、`answer(sessionID:response:)`，内部 `send` 对应 `BridgeCommand`，并同步更新本地 `state`。
2. 在 `boringNotchApp.swift` 的 AppDelegate 启动时创建并启动它，退出时 `stop()`。
3. 新建 `boringNotch/ClaudeIsland/ClaudeHookSetup.swift`：封装安装/卸载 Claude hooks（备份 settings.json → 安装 hooks 可执行文件到管理目录 → 写 settings.json）。在 Boring Notch 设置里加一个"Claude Code"分区，提供安装、卸载、状态显示（参考 `components/Settings/` 现有写法）。
4. 加调试日志（`os.Logger`，subsystem 用 app bundle id，category `ClaudeIsland`）。

验收（真实行为）：
- 设置里点安装后，`~/.claude/settings.json` 里出现指向本 app Helpers 的 hooks，备份文件存在。
- 终端运行 `claude` 发一句话：日志里看到 `sessionStarted`、`activityUpdated`、`sessionCompleted`。
- 让 Claude 执行需要权限的命令：日志里看到 `permissionRequested`；此时终端在等待。
- 可选：用 `upstream/open-vibe-island/scripts/replay-bridge-scenarios.py` 回放事件做无需真实 Claude 的测试（先读脚本确认用法）。

### 阶段 3：收起状态的"Claude 运行中"指示

1. 新建 `boringNotch/ClaudeIsland/ClaudeLiveActivity.swift`：收起刘海两侧显示的小指示（例如左侧 Claude 图标 + 动画，右侧运行中会话数）。
2. 在 `ContentView.NotchLayout()` 的 live activity 判断链里加一个分支：`claudeModel.runningCount > 0 && vm.notchState == .closed` 时显示。优先级：系统 HUD（sneakPeek）> Claude 需要处理 > 音乐 > Claude 运行中 > 空闲脸。需要的话加设置开关。
3. 不改变展开后的 home / shelf 内容。

验收：Claude 运行时收起状态出现指示，结束后消失；同时播放音乐时显示符合上面的优先级；调音量时 HUD 仍正常出现。

### 阶段 4：自动弹出卡片

1. `enums/generic.swift` 的 `NotchViews` 加 `case claude`。
2. 新建 `boringNotch/ClaudeIsland/ClaudeCardsView.swift`，三种卡片：
   - 权限卡片：工具名、命令/参数摘要、会话标题和工作目录、"允许""拒绝"按钮。
   - 问题卡片：问题文本和选项（参考 `StructuredQuestionPromptView`），提交后 `answer`。
   - 完成卡片：最后一条回复摘要（可用 Markdown 渲染，参考 Open Island 的 `MarkdownUI` 用法，或先用纯文本）。
   - 样式跟 Boring Notch 统一，不搬 Open Island 的整套外观设置。
3. `ContentView` 展开后的 `switch coordinator.currentView` 加 `.claude` 分支。
4. 新建 `boringNotch/ClaudeIsland/ClaudePopoutController.swift`，监听 `ClaudeIslandModel`：
   - 出现 `activeActionableSession`（权限/提问）：记住当前 `currentView` 和是否原本展开；切到 `.claude`，对当前选中屏幕的 `BoringViewModel` 调 `open()`。
   - 待处理期间禁止鼠标离开自动关闭（复用 `SharingStateManager.shared.preventNotchClose` 的机制，或加一个同类标志并在 `ContentView` 三处自动关闭判断里检查）。
   - 处理完成（或 `actionableStateResolved`）：恢复原 `currentView`；如果是自动展开的就 `close()`。
   - `sessionCompleted`：弹出完成卡片，几秒后（例如 5 秒，可设置）自动收起；鼠标悬停时暂停计时。
   - 多个请求同时到来：按队列一个一个显示。
5. 展开状态下标签栏里加一个 Claude 标签，可以手动查看会话列表（简单列表即可）。

验收（真实行为，即第 1 节最终验收）：
- 真实 `claude` 请求权限 → 刘海自动展开显示权限卡片 → 点"允许" → 终端里命令执行 → 刘海恢复。
- 点"拒绝" → Claude 收到拒绝。
- 问题卡片能回答，Claude 收到答案。
- 完成卡片出现后自动收起。
- 弹出期间鼠标移开不会关掉卡片；处理完后音乐等原功能正常。
- 外接显示器 / 多屏时只在选中屏幕弹出。

### 阶段 5：启动恢复与稳定性

- 启动时用 `ClaudeTranscriptDiscovery` / `ClaudeSessionRegistry` 恢复已有会话（参考 `SessionDiscoveryCoordinator.swift`）。
- app 未运行时 hooks 应"放行"（Open Island hooks 本身 fail open，验证一次：退出 app 后 `claude` 照常工作）。
- 跑 `upstream/open-vibe-island` 的 `swift test`，确认 Core 没被改坏。

### 阶段 6（以后再做）

- 改名去冲突：app 名称、bundle id、socket 目录（`BridgeSocketLocation` 里的 `OpenIsland`）、hooks 可执行文件名和 `ClaudeHookInstaller` 的识别规则，使其能和官方 Open Island 共存。
- 跳回对应终端（`TerminalJumpService.swift` 等，需要辅助功能权限和稳定签名，参考 `scripts/setup-dev-signing.sh`）。
- 其他 agent（Codex、Gemini 等）。
- 正式签名、打包 DMG、自己的更新源。

## 6. 不做的事

- 不搬 Open Island 的 overlay 窗口、外观设置、harness、开发调试窗口。
- 不加遥测。
- 不在启动时自动改 `~/.claude/settings.json`。
