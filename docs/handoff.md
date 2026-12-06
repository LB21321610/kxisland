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
| 5 启动恢复与稳定性 | 完成，已合并 `main`。启动恢复、hooks fail open（模拟 + 真实 Claude）、Core 测试通过；见"阶段 5 验证记录" | merge `9394f138` |
| Claude 额度条（`docs/claude-quota-bar-plan.md`） | 完成，已装进安装版。基础部分在 `50c20135`；从账号读额度见"额度条"一节 | `50c20135` |
| 中文 / 英文界面 + 关于页（`docs/localization-plan.md`） | 完成（2026-12-05）。见"界面语言"一节 | 见 git log |
| 空闲 / Claude 运行时也显示额度 | 完成，已装进安装版并发布 `v2.7.3-kx.2`。见"额度条"下"空闲 / Claude 运行时也显示额度" | `826be585` |
| Claude 用量标签页（`docs/claude-usage-tab-plan.md`） | 完成，已提交并装进安装版（2026-12-05 21:10）。Debug 版验证，账号额度已核对；还等用户亲眼确认动画等。见"用量标签页"一节 | `c9927921` |

阶段 1–5 都已完成，并已打包安装到 `/Applications/Boring Notch.app`（见"安装版"）。用户决定**暂不做阶段 6**，两个官方 app 已移到废纸篓（2026-12-04）。下一步见"下一步"。

## 与计划不同的地方（已经处理）

1. **同步文件夹**：计划说 `boringNotch/` 是 PBXFileSystemSynchronizedRootGroup，其实只有 `private/` 是。阶段 1 为 `boringNotch/ClaudeIsland/` 新加了一个同步组（id `CA1A0000000000000000A001`），所以**新 .swift 文件放进 `boringNotch/ClaudeIsland/` 会自动加入 target**；放到别处要手改 pbxproj。
2. **Sparkle**：除删 `SUFeedURL`、设 `SUEnableAutomaticChecks = NO` 外，还把 `boringNotchApp.swift` 里 `startingUpdater` 改成 `false`（开发版和已安装的官方版 bundle id 相同，用户偏好可能覆盖 Info.plist）。
3. **关沙盒后设置位置变了**：设置从 `~/Library/Containers/theboringteam.boringnotch/...` 换到 `~/Library/Preferences/theboringteam.boringnotch.plist`。结果是 `firstLaunch = true`，`NotchHomeView` 不显示内容，展开后只剩标题栏并在 190pt 高的框里垂直居中（用户看到"位置不对"）。修复：`ClaudeIsland/SandboxPreferencesImport.swift`，首次启动从容器复制一次设置（跳过 `SU*`、不覆盖已有键，标记键 `kxisland.importedSandboxPreferences`）。已验证：导入 6 项，展开后音乐和日历正常显示在顶部。
4. **命令行 `claude` 未登录**：本机 shell 里 `claude -p` 报 "Not logged in · Please run /login"。所以真实 claude 的端到端验收需要用户先在终端 `claude` 里 `/login`，或由用户自己操作。阶段 2 的验证改用"把真实格式的 Claude hook payload 喂给 app 自带的 `OpenIslandHooks`"（见下面的工具）。
5. **zsh 的 `log` 是内建命令**：查日志必须用 `/usr/bin/log`。
6. **`defaults write theboringteam.boringnotch ...` 写的是已安装官方版的容器设置**，不是开发版。给开发版写设置用 `tools/dev/.out/wr <key> 1|0`（不带值 = 删除）。

## 做新功能的流程（用户 2026-12-05 确认）

1. 新对话先读本文件。大功能先写计划文档（参考 `docs/claude-quota-bar-plan.md`：目标、已确认的事实、步骤、验证、收尾），再按计划做。
2. 开发：新 .swift 放 `boringNotch/ClaudeIsland/`（同步组，自动进 target）；上游文件尽量少改。编 Debug（见"编译与运行"），**先退出安装版**再开 Debug 版（同一个 bundle id）。
3. 验证：Debug 版用 `tools/dev/.out/post` 的调试命令和 `snapshot:` 截图；动画、真机交互、终端操作要请用户亲眼看或亲手做。只跑 open-vibe-island 的 Core 测试（见"测试工具"）。把"代码已改 / 编译通过 / 截图验证 / 用户确认 / 真实数据"分开汇报。
4. 用户确认后安装：`bash tools/dev/install.sh`，然后提醒用户在设置里点 Refresh now 重新授权钥匙串（见"安装版"）。
5. 更新本文件，`git status` / diff 检查，**问用户再提交**。如果先装后提交，提交后 `SKIP_BUILD=1 bash tools/dev/package.sh` 打干净名字的包，删掉 `-dirty` 那个。

## 安装版（2026-12-05 更新）

- **当前安装版（2026-12-05 21:30）**：`install.sh` 从 commit `bd6ea267`（审查修复）编译安装，包 `build/dist/kxisland-2.7.3-bd6ea267.dmg`，安装的二进制 sha256 前缀 `168bc371ba4c`，签名校验通过，Release 二进制里没有调试命令。启动日志：bridge 监听、observer 注册、`restore: ... sessions 0->26`、账号 `needsKeychainAccess`（要在设置里点 Refresh now 重新授权）。同一份 DMG 发布在 GitHub Release `v2.7.3-kx.4`（预发布，标签指向 `bd6ea267`，线上文件 sha256 `3a8a45d5f651…` 和本地一致；说明里写了经过代码审查、修了哪些问题、只在本机验证过）。README 中英文加了"代码审查"一节。推送前 `github-safe-push` 只报了 open-vibe-island 里上游作者公开的赞助邮箱（这次没改那些文件，之前用户确认过是误报）。下面几条是更早的安装记录。
- 用户日常用的是 `/Applications/Boring Notch.app`：Release 构建，ad-hoc 签名，**关闭 hardened runtime**。2026-12-05 晚用 `tools/dev/install.sh` 从 commit `826be585`（空闲 / Claude 运行时也显示额度）重新编译安装，安装包 `build/dist/kxisland-2.7.3-826be585.dmg` 就是这份（和安装的二进制指纹一致），同一份发布在 GitHub Release `v2.7.3-kx.2`（预发布，标签指向 `826be585`）。上一版 `kxisland-2.7.3-f1ddc7fe.dmg`（应用名加 kx version）还留在 `build/dist/`，对应 GitHub Release `v2.7.3-kx.1`（也还在）；更早的 `kxisland-2.7.3-3afcbc6b.dmg`（中文 / 英文界面 + 关于页）、`kxisland-2.7.3-54e1c3db.dmg`（额度条 + 从账号读额度）、`kxisland-2.7.3-69931b89.dmg`（阶段 1–5）都已移到废纸篓。安装包在 `build/dist/`（`build/` 不进 git）。
- 额度条安装版验证：Release 二进制里有 `kxisland.quotaBar*` 键、没有调试命令；签名校验通过；启动后日志 `quota: timer every 60s`、`quota: read 5h=13 7d=36 changed=true`，bridge 正常监听，实时 hook 事件到达。Release 版不能截图，刘海画面要用户自己看。
- **更新安装版：`bash tools/dev/install.sh`**（一条命令，约 20–40 秒）。它调用 `package.sh` 打包，然后挂载 DMG → 退出正在运行的那份（等进程真正退出）→ 先复制成 `Boring Notch.app.new` 再替换旧的 → 校验签名、核对安装的二进制和包里的一致 → 按路径打开并确认进程起来了。`SKIP_BUILD=1` 复用上次 Release 构建。代码没提交时包名带 `-dirty`，脚本会提示提交后再 `SKIP_BUILD=1 bash tools/dev/package.sh` 打一个干净名字的包。2026-12-05 实测：退出码 0，新安装版启动正常。
- **2026-12-05 21:10 用户要求安装用量标签页**：`install.sh` 从未提交的代码（基于 `71817f70`）编译安装，包 `build/dist/kxisland-2.7.3-71817f70-dirty.dmg`，安装的二进制 sha256 前缀 `699c9881f742`，签名校验通过，`/Applications` 里只剩这一份（旧版被脚本删掉，没有 `.app.new` 残留）。Release 二进制里有 `models-dev-v1.json`，没有 `cost:` 调试命令。启动后日志：价格从缓存读到 16 个模型，日志扫描复用缓存 101 ms，账号 `needsKeychainAccess`（要在设置里点 Refresh now 重新授权）。随后提交为 `c9927921`，`SKIP_BUILD=1 package.sh` 打出 `build/dist/kxisland-2.7.3-c9927921.dmg`（里面的二进制也是 `699c9881f742`，和安装的一致），`-dirty` 包已移到废纸篓。同一份 DMG 发布在 GitHub Release `v2.7.3-kx.3`（预发布，标签指向 `c9927921`，线上文件 sha256 `3b5ee29b01c3…` 和本地一致）。推送前 `github-safe-push` 检查报了 open-vibe-island README / sponsor-cta.svg 里上游作者公开的赞助邮箱，那些文件早就在远程上、这次没改，用户确认是误报。
- 只打包不安装：`bash tools/dev/package.sh`（编 Release → 检查 Helpers/OpenIslandHooks、签名、hardened runtime 已关 → `build/dist/kxisland-<版本>-<commit>.dmg`）。
- **每次换安装版都要重新授权钥匙串**：ad-hoc 签名跟着二进制变，而且**源码不变重新编译，二进制也会变**（实测 a21c… → 3d94…），所以"始终允许"每次都会失效。装完去设置 → Claude Code → Usage bar 点 Refresh now → 输入密码 →"始终允许"。不授权时额度条只用 statusLine 文件的数据（设置里 Account 显示 Needs Keychain access）。
- **为什么关 hardened runtime**：开着时 ad-hoc 签名的主程序加载内置的 `MediaRemoteAdapter.framework` 会被 Library Validation 拒绝（"different Team IDs"），app 一启动就退出。Debug 构建本来就没开 runtime，所以开发版没这个问题。只有苹果公证才需要 hardened runtime。
- **官方版已删除（移到废纸篓，2026-12-04）**：`/Applications/Open Island.app`（1.3.3）和 `/Applications/boringNotch.app`（2.7.3）都在 `~/.Trash`，可"放回原处"，清空后不可恢复。删除前确认过：Claude hooks 指向的 `~/Library/Application Support/OpenIsland/bin/OpenIslandHooks` 是独立文件（不是指向 app 包的链接），状态栏脚本 `~/.open-island/bin/open-island-statusline` 也是独立脚本，所以删 app 不影响 Claude；删后 bundle id 只解析到 `/Applications/Boring Notch.app`，实时 hook 事件照常到达。官方 app 的设置和 `~/Library/Application Support/OpenIsland/`、`open-island/` 目录都保留。
- **不能同时运行**（如果以后重装官方版）：官方 Open Island（同一个 socket）、官方 boringNotch（同一个 bundle id `theboringteam.boringnotch`，偏好设置也共用）。开发版（`build/DerivedData/...`）和安装版也是同一个 bundle id，同时只能开一个。
- **开发测试流程**：先退出安装版 → 运行开发版测试 → 测完退出开发版 → `open "/Applications/Boring Notch.app"` 恢复（或者直接 `install.sh` 装新版）。`osascript -e 'tell application id "theboringteam.boringnotch" to quit'` 会退出正在运行的那个，不管是哪份。
- "开机启动"设置会注册当时运行的那份 app，要在安装版里打开。
- **Spotlight**：用户在系统设置 → Spotlight → 搜索隐私里排除了 `~/kxisland/build`（2026-12-05，已验证 `build/` 里的文件搜不到、`docs/` 照常），所以编译产物里的 `Boring Notch.app` 副本不会出现在搜索里。不影响编译和运行。
- Release 版没有调试控制（`post approve` 等无效），`hooktest.sh` 的自动处理只对开发版有效。
- 验证：DMG 副本模拟 hook 往返（弹卡片、请求消失后收起、完成卡片、XPC 助手运行）；安装后真实 Claude（default 模式，18:27）：刘海权限卡片 → 用户点允许 → `installed-test.txt` 创建 → 完成卡片自动收起。

## 关键现状

- 官方 Open Island 已删除（见"安装版"）。它和本 app 共用 socket `~/Library/Application Support/OpenIsland/bridge.sock`，重装的话不能同时运行。
- `~/.claude/settings.json` **未改动**。里面已有 Open Island 装的 hooks，指向 `~/Library/Application Support/OpenIsland/bin/OpenIslandHooks --source claude`，同一个 socket，所以本 app 不用重新安装 hooks 也能收到事件。备份：`~/.claude/settings.json.kxisland-backup-20261204-165651`。
- 设置里"Claude Code"分区的"Install hooks"按钮**还没按过**（计划要求先问用户）。按了会用 app 自带的 helper 覆盖上面的 bin 路径并改 settings.json（会先备份）。
- 正在开发本项目的 Claude Code 会话本身也走这些 hooks，所以 app 里会一直看到它。
- **`~/Library/Application Support/open-island/` 下的 5 个注册表文件在 2026-12-04 17:42 被清空成 `[]`**（`claude-`/`cursor-`/`opencode-`/`pi-session-registry.json`、`session-terminals.json`）。原因：阶段 5 跑了 open-vibe-island 的完整 `swift test`，`OpenIslandAppTests` 里的 `AppModel()` 会写真实的默认目录。这是官方 Open Island 的最近会话缓存；Claude 那 2 条记录的转录还在，可被重新发现；其他 4 个文件原内容未知，无备份。**以后只跑 Core 测试**（见"测试工具"）。
- 开发版偏好里设了 `kxislandDebugControl = true`（开启调试控制）。
- 屏幕截图：shell 没有屏幕录制权限，computer-use 工具也看不到这个 app 的窗口（不在可授权 app 列表里）。用 app 自己的 `snapshot` 调试命令渲染窗口（见下）。

## 新增文件（`upstream/boring.notch/boringNotch/ClaudeIsland/`）

- `ClaudeIslandModel.swift`：单例 `@MainActor`。启动 `BridgeServer`，`LocalBridgeClient` 以 observer 注册，2s→30s 退避重连；事件 `state.apply` 后 `bridgeServer.updateStateSnapshot`。暴露 `state`、`isBridgeReady`、`lastCompletion`（只在 Stop 时设置，SessionEnd/中断不设）、`runningSessions/runningCount`（排除 15 分钟无事件的会话）、`attentionCount`、`activeActionableSession`。方法 `approve/deny/answer/dismissCompletion`。日志 subsystem = bundle id，category `ClaudeIsland`。
- `ClaudeHookSetup.swift` + `ClaudeSettingsView.swift`：设置 → Claude Code 分区（安装/卸载 hooks、状态、阶段 3 的指示开关）。
- `ClaudeQuestionAnswerBuilder.swift`：把选择转成 `QuestionPromptResponse`（按问题文本为键，多选用 ", " 连接，和 Open Island 一致）。阶段 4 的问题卡片直接用。
- `ClaudeNotchRegistry.swift`：所有 `BoringViewModel` 的弱引用列表（在 `BoringViewModel.init` 里注册），`selectedViewModel` 返回当前选中屏幕的那个。阶段 4 弹出时用它调 `open()/close()`。
- `ClaudeIslandDebugControl.swift`（仅 DEBUG，且需 `kxislandDebugControl`）：分布式通知 `kxisland.debug.resolve`，object 字符串为 `approve` / `deny` / `answer:<文本>` / `open` / `close` / `snapshot:<目录>` / `dump` / `later`（暂缓当前弹出卡片）/ `popstate`（日志打印弹出状态）/ `tab:home|shelf|claude`。注意 `approve`/`deny` 处理的是最新的待处理会话，不一定是正在显示的那张。
- `SandboxPreferencesImport.swift`：见上面第 3 点。
- 阶段 5：`ClaudeSessionRestore.swift`（Open Island `SessionDiscoveryCoordinator` 启动恢复的 Claude 精简版）。`load()` 在后台读 `ClaudeSessionRegistry`（只读，**从不写**，因为和官方 Open Island 共用目录）和 `ClaudeTranscriptDiscovery().discoverRecentSessions()`；`normalized` 把恢复的会话一律设为 `completed` + `stale`，清掉 `permissionRequest/questionPrompt`（磁盘数据不能触发运行中指示或弹出无法回答的卡片）；`merge` 先按 id 再按 `claudeMetadata.transcriptPath` 合并，已被实时 hook 事件 attach 的会话只补元数据、不改 phase/请求。`ClaudeIslandModel.start()` 在 bridge 启动后调 `restoreRecentSessions()`（`Task.detached` 读盘，回主线程 `applyRestored` 合并当前 state 后 `commit`）。日志 `restore: registry=N transcripts=M sessions a->b in Xs`。调试控制新增 `sessions`（日志打印所有会话的 phase/attach/更新时间/标题）。
- 阶段 4：`ClaudePopoutController.swift`（单例，监听 `model.$state` / `$lastCompletion`；按 `updatedAt` 从旧到新排队；弹出时记住原标签和是否原本收起，处理完恢复；待处理期间用 `SharingStateManager.beginInteraction()` 阻止关闭，结束时 `endInteraction()`；"Later" 把该请求记入 snoozed，不再自动弹出，收起时仍显示需要处理的指示，手动打开 Claude 标签可处理；完成卡片 N 秒后收起，悬停时暂停；用户自己收起刘海时停止弹出状态）和 `ClaudeCardsView.swift`（`ClaudeNotchView`：权限卡片 / 问题卡片（含 "Other" 自由输入）/ 完成卡片 / 会话列表）。设置键 `kxisland.claudePopoutRequests`、`kxisland.claudePopoutCompletion`、`kxisland.claudeCompletionSeconds`（默认 5）。上游小改：`NotchViews.claude`、`tabs` 加 Claude 标签、`ContentView` 的 `case .claude`、AppDelegate 启动控制器。
- 拒绝后的完成卡片：本地 `deny` 已把会话置为 completed，所以 BridgeServer 随后的 `sessionCompleted` 和紧接的 Stop 都被去重，不弹完成卡片（已验证）。
- 阶段 3 分支：`ClaudeLiveActivity.swift`（指示视图、`closedActivityMode`、开关键 `kxisland.claudeLiveActivityEnabled`）和 `ContentView.swift` 的改动（`showsClaudeActivity(attention:)`，优先级：电池通知 > inline HUD > Claude 需要处理 > 音乐 > Claude 运行中 > 空闲脸；`computedChinWidth` 同步）。

上游文件的改动（都很小）：`boringNotchApp.swift`（启动/停止模型、导入设置、Sparkle）、`components/Settings/SettingsView.swift`（加 Claude 分区）、`models/BoringViewModel.swift`（注册）、`ContentView.swift`（阶段 3）、`Info.plist`、`boringNotch.entitlements`、`project.pbxproj`、`Package.resolved`。

## 额度条（2026-12-05）

计划见 `docs/claude-quota-bar-plan.md`。和计划不同的地方（都是用户当场要求的）：

- **默认左右各一个**：左边（封面和摄像头之间）5H，右边（摄像头和跳动条之间）7D，不再一边放额度表、一边放空位。窗口选项多了 `both`（默认），另有 `fiveHour` / `sevenDay` / `higher`；单表模式下左边仍是空位，摄像头保持居中。`both` 模式下缺数据的那个窗口显示空轨道和 `—`（灰色）。
- **显示已用或剩余**：新设置 `Show: Used / Remaining`。剩余模式下数字显示 100 - 已用，进度条随用量变短，刻度线移到剩余 25% 和 10%；颜色档位仍按已用量计算。
- **呼吸幅度加大**：进度条光晕不透明度 0.15–1.0、半径 2–6，数字不透明度 0.5–1（计划原为 0.25–0.8 / 0.75–1，用户看了觉得不明显）。
- **过时变灰**：`.saturation(0)` 在截图里没有完全去色，改成在 `Animatable` 的颜色插值里向灰色混合（`greyness`），和不透明度 0.4 一起 0.5 秒过渡。
- 第一行标签固定在左、数字靠右，数字位数变化时标签不动。

新文件（`boringNotch/ClaudeIsland/`）：

- `ClaudeQuotaModel.swift`：设置（`ClaudeQuotaSettings`）和单例 `ClaudeQuotaModel`。定时读 `ClaudeUsageLoader.load()`（`Task.detached`），值变了才赋值；监听 `UserDefaults.didChangeNotification`（间隔或开关变了就重建定时器）和 `NSWorkspace.didWakeNotification`；读失败保留上次的值。`readings` 返回 `(left, right)`。日志：`quota: read ...`、`quota: timer every Ns`、`quota: reload requested (<来源>)`。
- `ClaudeQuotaGauge.swift`：档位、三套配色、`ClaudeQuotaGauge`（`Animatable` 的颜色插值、升档扫光、critical 呼吸、过时、减少动态效果、`h:mm` / `Nd` 倒计时、无障碍文字）、`#Preview`。

设置键：`kxisland.quotaBarEnabled`（默认 true）、`kxisland.quotaBarWindow`（`both`）、`kxisland.quotaBarPalette`（`neon`）、`kxisland.quotaBarValue`（`used`）、`kxisland.quotaRefreshSeconds`（60，可选 15/30/60/120/300/600）。

上游小改：`ContentView.swift`（`MusicLiveActivity` 里插入两个额度表或空位，`computedChinWidth` 音乐分支加 `2 * slotWidth`，`mainLayout` 加 `.animation(animationSpring, value: quotaModel.isGaugeVisible)`）、`boringNotchApp.swift`（启动模型）、`ClaudeSettingsView.swift`（"Usage bar" 分区）。

调试命令（仅 DEBUG）：`quota:reload`；`quota:set:<key>=<value>`，只接受上面 5 个键，值 `true`/`false`/数字/字符串，不带值即删除。在进程内写设置，和设置页一样会触发 `didChangeNotification`；外部 `defaults write` 不会通知正在运行的 app。

测试数据：写 `/tmp/open-island-rl.json`（格式 `{"five_hour":{"used_percentage":42,"resets_at":<Unix 秒>},"seven_day":{...}}`），再 `post quota:reload`。

### 验证结果（Debug 版，内建屏，2026-12-05）

- 编译：Debug `xcodebuild` 成功，pbxproj 未改。
- 截图（`post snapshot:`）：12/62/82/95/100 各档位颜色、刻度、光点、光晕正确，100% 且重置剩 1:42 时显示 `1:42`；82% 下三套配色正确；剩余模式 42→58%、82→18%。
- 对齐：没有额度表时刘海 250pt 宽，有额度表时 358pt（每边加 54pt = `slotWidth`），三种情况刘海中心都在窗口中心；窗口 640pt 宽、x=415，在 1470pt 宽屏幕上居中（`.out/wins`）。`both` 模式下摄像头那段黑色两边的额度表边缘相对窗口中心对称（偏差在半个物理像素内，是抗锯齿造成的）。
- 状态：文件不存在时额度表隐藏，宽度和改动前一样；`touch -t` 改到 40 分钟前，两个表都变灰；`resets_at` 已过显示 `—`、进度条空。
- 设置：开关关掉后隐藏；5H / 7D / 取较高者的标签和数字正确；15 秒间隔下改写文件不发 reload，14.5 秒后更新；改成 600 秒后，50 秒内除了设置变化那一次没有再读。
- 动画：用户亲眼确认变色平滑、升档扫光、95% 呼吸（加大幅度后确认）、数字滚动、降档无扫光。
- **未验证**：音乐 inline sneak peek（中间展开 380 宽）时有没有重叠；系统开"减少动态效果"时的表现；外接显示器。

### 真实数据

- **Claude 桌面 app 的 Code 标签不运行 statusLine**：桌面 app 会话（entrypoint `claude-desktop`）回复后 `/tmp/open-island-rl.json` 没有生成。所以只用桌面 app 时额度表不会更新，数据超过 30 分钟就变灰，文件不存在时直接隐藏。数据只有在终端 `claude`（订阅登录）回复时才会刷新。
- **原来终端 `claude` 拿不到数据的原因**：`~/.claude/settings.json` 的 `env` 把它接到了 `api.deepseek.com`（`ANTHROPIC_AUTH_TOKEN` / `ANTHROPIC_BASE_URL` 加模型名映射），启动画面显示 "API Usage Billing"。statusLine 照常运行，但输入里没有 `rate_limits`（用 `claude --settings <临时文件>` 转储确认过，v2.1.337）。
- **已改（用户要求"走官方的"，2026-12-05 17:35）**：把 `env` 里 10 个 `ANTHROPIC_*` 键移到 `~/.claude/deepseek-settings.json`（权限 600）；`settings.json` 去掉 `env`，其他键不变（已比对）。备份：`~/.claude/settings.json.deepseek-backup-20261205-173553`。还想用 DeepSeek 时：`claude --settings ~/.claude/deepseek-settings.json`。用户随后在终端里 `/login`，启动画面变成 "Claude Pro"。
- **端到端验证（17:38）**：终端 `claude` 回复后 statusLine 写出 `/tmp/open-island-rl.json`（five_hour 13%、seven_day 36%），`post quota:reload` 后读到 `5h=13 7d=36 changed=true`，截图里左 5H 13%、右 7D 36%。没发 reload 时，按默认 60 秒间隔也会读到。
- 注意：第一次回复时终端上弹着 Autocompact 设置对话框，那次没写文件；关掉对话框后再回复一次就写了。可能是对话框挡住状态栏时 statusLine 不运行（没深究）。

### 从 Claude 账号读额度（2026-12-05 晚，用户要求"像 CodexBar 那样不用终端"）

- 新文件 `ClaudeIsland/ClaudeQuotaAccountFetcher.swift`：读钥匙串 `Claude Code-credentials` 里的 `claudeAiOauth.accessToken`，请求**未公开接口** `GET https://api.anthropic.com/api/oauth/usage`（头 `Authorization: Bearer …`、`anthropic-beta: oauth-2025-04-20`）。返回 `five_hour` / `seven_day` 的 `utilization`（0–100）和 ISO 时间 `resets_at`（带 6 位小数秒，解析前去掉小数）。和 `/usage`、claude.ai 用量页同一份数据，桌面 app 的用量也算在内。做法参考 CodexBar 的文档。用户同意了推翻原计划"不调用未公开 API"那一条。
- token 只发给 api.anthropic.com，不写日志、不落盘、**从不自己刷新**（Claude Code 下次运行时会刷新）。缓存在内存里，过期（提前 60 秒）或收到 401/403 时重新读钥匙串，并重试一次。
- **钥匙串弹窗**：后台读取用 `SecKeychainSetUserInteractionAllowed(false)`（已弃用但能用，有编译警告），需要授权时静默失败，状态记为 `needsKeychainAccess`；只有设置里点 "Refresh now" 才允许 macOS 弹窗。已验证：后台读取不弹窗；点 Refresh 并选"始终允许"后，重启同一份 app 能静默读到。**ad-hoc 签名每次编译都会变，所以每次重新编译、更新安装版后都要再点一次 Refresh 授权**。Claude Code 重写这个钥匙串项（刷新 token）时可能也会让授权失效（CodexBar 文档说的，没有实测）。
- 频率：账号接口后台最多 60 秒一次（`minAccountInterval`），手动刷新 5 秒内只请求一次（`minManualAccountInterval`，已验证连点只发一次）；429 退避 5 分钟起，最多翻倍到 30 分钟。
- 合并：账号数据和 statusLine 文件哪个 `cachedAt` 新就用哪个（`snapshotSource` = `account` / `status line`）。
- 设置：新开关 "Read usage from your Claude account"（键 `kxisland.quotaUseAccount`，默认开），"Account" 行显示状态（Connected · checked N min ago / Needs Keychain access… / Login expired… 等），"Current" 行带来源。`quota:set` 也接受这个键。日志：`quota: account 5h=… 7d=…`、`quota: account failed <原因>`、`quota: read source=…`。
- 验证（Debug 版）：探测脚本请求成功（HTTP 200，token 剩 7.9 小时，scope 含 `user:profile`）；用户授权后 `source=account 5h=24 7d=38`，比 statusLine 文件（18/37）新；后台定时器用缓存的 token 静默请求成功；截图显示正确（用户选了"剩余"，所以显示 75% / 62%）。安装版启动时是 `needsKeychainAccess`，需要用户在安装版里点一次 Refresh 授权。

### 空闲 / Claude 运行时也显示额度（2026-12-05 晚）

- 以前额度表只在 `MusicLiveActivity` 里，不放歌就看不到。现在：
  - Claude 运行中或等你处理（`ClaudeLiveActivity`）时，左右两个额度表插在 Claude 图标和指示点旁边，布局和音乐一样（不受新开关控制，只受总开关控制）。
  - 刘海空闲（没音乐、没 Claude 指示）时显示 `ClaudeQuotaIdleActivity`：只有两个额度表；开了"不是人类的脸"就保留脸。优先级在 Claude 运行中之后、空闲脸之前。
- 新设置"Also show usage when the notch is idle / 刘海空闲时也显示用量"，键 `kxisland.quotaShowWhenIdle`（默认开），`quota:set` 也接受。总开关文字改成"Show Claude usage in the closed notch / 在收起的刘海中显示 Claude 用量"。
- 新的共用视图 `ClaudeQuotaGaugeSlot`、`ClaudeQuotaMirrorSpacer`、`ClaudeQuotaIdleMetrics`（在 `ClaudeLiveActivity.swift`）。`ContentView` 小改：`showsIdleQuota`、两个 Claude 分支和空闲分支的 `computedChinWidth`、`showWhenIdle` 的动画。
- 验证（Debug 版截图）：Claude 运行 + 没音乐 → 星标 / 5H / 摄像头 / 7D / 指示点，居中；空闲（临时关 Claude 指示并重启 app）开关开 → 两个额度表居中，开关关 → 原来的空刘海；开脸 → 额度表 + 脸，居中；设置页中文正确。注意外部 `wr` 写的偏好正在运行的 app 读不到，要重启。**没测**：Claude 等你处理 + 额度表的截图、音乐播放时的回归截图、动画过渡。
- 安装版（`826be585`）：`install.sh` 成功，二进制里有 `kxisland.quotaShowWhenIdle`；用户点了 Refresh now 授权钥匙串后日志 `quota: read source=account 5h=71 7d=44`。安装版刘海画面用户还没反馈。

## 用量标签页（2026-12-05）

计划见 `docs/claude-usage-tab-plan.md`。刘海展开后第 4 个标签（仪表盘图标）：左列 5 小时 / 本周剩余（和超额用量），右列"费用（估算）"三格 + 30 天柱状图，右上角"账号 / 状态栏 · N 分钟前"和刷新按钮。

新文件（`boringNotch/ClaudeIsland/`）：

- `ClaudeModelPricing.swift`：`ClaudeModelRates`（美元 / 百万 token，`tiers` 按 size 排序）、`ClaudeModelPricing.cost/rates(for:)/modelIDCandidates`、内置价格表 `ClaudeBuiltInPricing`（从 Anthropic 官方价格页 `platform.claude.com/docs/en/about-claude/pricing` 抄，2026-12-05 核对；Opus 4–5.5、Sonnet 4–5.5、Haiku 4.5/5.5、Fable 5–5.2；**没放 Mythos**，模型 ID 不确定）、`ModelsDevCatalogCache`（缓存 `~/Library/Caches/kxisland/model-pricing/models-dev-v1.json`，只存 anthropic 的模型；24 小时过期、失败 15 分钟内不重试、同一时刻一个请求、合并保留旧模型、`.atomic` 写盘；变化时发 `kxisland.modelPricingDidChange`）。
- `ClaudeCostScanner.swift`：扫 `~/.claude/projects`（和 `~/.config/claude/projects`）下所有 `*.jsonl`（含 `subagents/`）。4 MB 分块读、`memchr` 切行、`memmem` 字节预筛，**行长不设上限**，最后一行没换行不解析。增量缓存 `~/Library/Caches/kxisland/cost-usage/claude-v1.json`（按文件存 inode / mtime / size / parsedBytes / rows，只留 31 天内的行）。金额不存，汇总时按当前价格算。`summarize` 出今日 / 本周窗口（`sevenDay.resetsAt - 7 天` 起）/ 近 30 天 / 30 天每日。
- `ClaudeCostModel.swift`：`@MainActor` 单例。启动 10 秒后扫一次；标签页可见时立即扫、之后每 60 秒；一个串行后台队列，同一时刻一个扫描（扫描中再请求就排一次）；价格变化或 7 天重置时间变化时只重新汇总。日志 `cost: scanned N files (M changed, B new bytes) in X ms, R rows [原因]`。
- `ClaudeUsageTabView.swift`：`ClaudeUsageTabView`（观察两个模型，`TimelineView` 30 秒刷新）和纯数据的 `ClaudeUsageTabContent`（3 个 `#Preview`：有超额用量 / 没有超额 + 未定价 / 正在扫描）。另有 `ClaudeRelativeTime`、`ClaudePricingStatusText`（设置页和费用标题悬停提示共用）。

改动：`ClaudeQuotaAccountFetcher`（解析 `extra_usage`，分 → 美元，新类型 `ClaudeExtraUsage` / `ClaudeQuotaAccountUsage`，`ClaudeUsageSnapshot` 没动）、`ClaudeQuotaModel`（`extraUsage`，只在账号读取成功时更新，关账号读取时清掉）、`ClaudeSettingsView`（"Usage bar" 分区加只读 "Prices" 行）、`ClaudeIslandDebugControl`（`tab:usage` 和 `cost:` 命令）、上游小改：`enums/generic.swift`（`case usage`）、`TabSelectionView.swift`（第 4 个 `TabModel`）、`ContentView.swift`（`case .usage`）、`boringNotchApp.swift`（`ClaudeCostModel.shared.start()`）。`Localizable.xcstrings` 加了 27 条中文（"Usage" 标 manual，标签栏只显示图标）。`CREDITS.md` 加了 CodexBar 致谢和 MIT 许可全文。

和计划不同 / 计划没写的：

- 账号行"账号 / 状态栏 · N 分钟前"显示的是额度数据的时间（`snapshot.cachedAt`）和来源，不是账号检查时间。
- 未完成的行连 token 也不算（和 CodexBar 一样），不只是不计价。
- `context_over_200k` 存成一个 size 200,000 的 tier；有 `tiers` 时忽略 `context_over_200k`（models.dev 自己就是从 tiers 生成它的）。
- 价格来源文字多了一种"models.dev 缓存，N 前更新"（拉取失败或超过 24 小时）。
- 刷新按钮同时触发额度刷新（允许钥匙串弹窗）和日志重扫。
- "本周窗口"标题在英文下会缩小（`minimumScaleFactor 0.75`）才放得下。

**`tiers` 核实结论**：models.dev 仓库 `packages/core/src/schema.ts` 里 `CostTier = Cost + tier{type: "context", size}`；`generate-v2.ts` 把每个 tier 转成 `when = { context = { gt = size } }` 的价格覆盖；`providers/anthropic/models/claude-haiku-5-5.toml` 的注释写明 "Pricing is by prompt length: prompts over 100,000 tokens use the higher tier"。Anthropic 官方价格页 Long context pricing 一节："A request's prompt length counts all of its input tokens, including cache reads and cache writes. Each request is priced on its own"。所以：**prompt（input + cache read + cache write）超过 `tier.size` 时，整条请求的价格换成这一档**；档里没写的价格沿用基础价。`context_over_200k` 是兼容字段，models.dev 只在有 size ≥ 200,000 的 tier 时生成它（所以 Haiku 5.5 只有 `tiers` 没有 `context_over_200k`）。

调试命令（仅 DEBUG）：`tab:usage`；`cost:root:<目录>`（改扫这个目录，用单独的缓存 `debug-claude-v1.json` 并先清空；`cost:root:` 恢复）、`cost:scan`、`cost:dump`（日志打汇总、按模型的 token 和金额，行数 ≤ 50 时逐行打出）、`cost:priceurl:<url>`（models.dev 地址，设置键 `kxisland.debugModelsDevURL`；空值恢复）、`cost:pricerefresh`（立即拉一次价格，不管有没有过期）、`cost:priceload`（重新读价格缓存文件）。

### 验证结果（Debug 版，2026-12-05 晚）

- 编译：Debug `xcodebuild` 成功；新文件没有新警告（只有原有的 `SecKeychainSetUserInteractionAllowed` 弃用警告）。pbxproj 没改（同步组）。
- 截图（`post snapshot:`）：中文、英文各一张，两列不重叠、文字不截断（英文"This week's window"缩小后放下）；第一次扫描时三格显示转圈；空目录显示"没有找到 Claude Code 日志"。真实数据下左列是状态栏数据（2 小时前，所以整列变暗 0.4），因为 Debug 版还没授权钥匙串。
- 构造日志（`cost:root` 指向 scratchpad 里的假目录，`opus-5-5` 用 models.dev 价 4/20/0.2/5）：同一 `message.id + requestId` 出现 3 次只算最后一次（out=100，$0.006）；1 小时缓存写入 1,000,000 → $8.000000；未完成行 `inc=true` 不计；`claude-foo-9` 计 2000 token、金额不计、`unpriced=true`；1.5 MB 的长行（usage 在行尾）计入；subagent 文件和主会话文件里同一条只算一次（留下主会话那行）；没换行的最后一行第一次不解析，补换行后计入一次（这次读了 245 字节 = 那一行 + 换行）；追加一行只读了 244 字节。合计 $8.136 / 1,009,600 token，和手算一致。
- 价格兜底：`cost:priceurl` 指向 `127.0.0.1:9` + `cost:pricerefresh` → 拉取失败，设置页显示"models.dev cache, updated 4 min ago"，金额照旧（source=modelsDev）；删掉缓存文件 + `cost:priceload` → 设置页"Built-in price table"，金额同样 $8.136（source=builtIn）；恢复地址 + `cost:pricerefresh` → "models.dev ok, 16 anthropic models"，缓存重写。
- 隐私：把地址指向本机 `nc -l` 抓到的请求只有 `GET /api.json` 和系统默认头（Host、Accept、Accept-Language、Accept-Encoding、`User-Agent: Boring%20Notch/271 CFNetwork/… Darwin/25.6.0`），没有模型名、路径或用户信息；URLSession 用 ephemeral 配置，不带 cookie。
- 性能：删掉扫描缓存后启动，第一次全量扫描 623 个文件、436.8 MB，**1.55–1.63 秒**；之后没有新数据的扫描 52–88 ms。内存：第一版扫描期间 RSS 从约 345 MB 涨到 736 MB 且不回落（整次扫描在一个队列任务里，自动释放的缓冲区堆到最后）；每个文件、每个读块加 `autoreleasepool` 后，扫描只让 RSS 从 333 MB 涨到 377 MB。models.dev 6.7 MB 的解析也包了 `autoreleasepool`。**扫描时刘海动画卡不卡还没请用户看**。
- 和 CodexBar 对比（`codexbar cost --provider claude --format json --refresh --days 30`，CodexBar 0.77.0，和我们的 `cost:dump` 相隔几秒，期间这个对话还在写日志）：近 30 天 我们 $273.2898 / 586,725,251 token，CodexBar $273.3193 / 586,810,211（差 0.01%）；今日 我们 $48.3401 / 114,032,078，CodexBar（`sessionCostUSD`）$48.4088 / 114,291,087（差 0.14%，是两次之间新写的日志）。本周窗口 CLI 不输出；我们 $106.66，CodexBar 12-02 到 12-05 四天的日合计 $106.73（我们从周三 07:00 起算，所以略少）。近 30 天里只有 Claude 模型（opus-5-5 / fable-5-2 / opus-4-8），没有未定价的。注意 CodexBar 会用 models.dev 里其他 provider 给 DeepSeek / MiMo 这类模型定价，我们只用 anthropic，所以如果 30 天内有这类日志，两边会不一样。
- 弹出卡片：停在用量标签页时 `hooktest.sh approve` → 弹卡片时切到 Claude 标签、批准成功。处理完刘海自己收起，标签回到 Home。从暂存器标签做同样的测试结果一样：没有鼠标停在刘海上时，处理完刘海收起，`close()` 会把标签重置成 Home，这是原来就有的行为。**"回到用量标签页"要用户把鼠标放在刘海上亲手试**（`NOPOST=1` 后在刘海上点允许）。
- 语言：测试时用 `lang:en` 截了英文，最后 `lang:zh-Hans` 切回中文（用户原来的设置）。

**没测 / 要用户做的**：

1. ~~账号数据~~ 已核对（21:07，用户在 Debug 版授权钥匙串后）：日志 `quota: account 5h=14 7d=2`；标签页显示 5 小时剩余 86%（4:41 后重置）、本周剩余 98%（周三 07:00 重置），= 100 − 已用；同一时刻 `codexbar usage --provider claude` 是 Session 14%、Weekly 2%、"Resets Dec 9 at 7am (America/Toronto)"，一致。（本周已用从状态栏 2 小时前的 37% 掉到 2%，两边都是这个数，是账号那边的数据，不是我们的问题。）超额用量那一行**没显示**，CodexBar 输出里也没有超额用量；但我们没打出 `extra_usage` 的原始内容，**分不清是账号没开超额，还是接口没返回这个字段**。超额行的真实显示（金额对 claude.ai 用量页）没测到。没有和终端 `/usage` 直接对比，用 CodexBar（同一个接口）代替。
2. 用户亲眼看：标签页样子、刷新按钮、数字和柱子的变化动画、扫描时刘海动画不卡、鼠标停在刘海上时弹卡片处理完回到用量标签页。
3. 外接显示器、"减少动态效果"。

已知限制：快速模式（日志里 `speed`）按标准价算，实际是更高的价格；地区倍率（`inference_geo` 为 us 时 1.1 倍）也没算；Batch 折扣没算（Claude Code 不用 Batch）。

## 代码审查修复（2026-12-05 晚）

全项目审查找到 5 个确定的 bug，已修，提交为 `bd6ea267`，已装进安装版（见"安装版"第一条）：

1. "本周窗口"费用：7 天重置时间已过（旧的额度数据）时不再从旧窗口一直算到现在，改为不算（显示无数据）。`ClaudeCostScanner.summarize`。
2. 关掉"在收起的刘海中显示 Claude 用量"后，用量标签页的额度也停了。现在标签页可见时照样定时读取，`isEnabled` 只管收起刘海里显示不显示。`ClaudeQuotaModel.setUsageTabVisible`（标签页 onAppear / onDisappear 调用）。
3. 中文界面下摘要里 Claude 自己文本中的 `$1` 被换成工具名（逐个 `replacingOccurrences` 会二次替换）。改成一次扫描模板 `ClaudeCoreText.fill`。
4. bridge 观察者重连没有退避（`connectObserver` 取消了调用它的重连任务，一直 2 秒）。改成 `nextReconnectDelay`：2 秒起翻倍到 30 秒，注册成功后回到 2 秒。
5. token 数在单位边界显示成 "1000K"，改成进位到 "1M"。

验证：Debug `xcodebuild` 成功，改动的文件没有新警告。`summarize`（直接编译真实文件）、`tokens`、`fill`（从文件原样抽出）用小程序测过；重连用同结构的小程序测过（间隔 0.2/0.4/0.9/1.7，注册成功后回到 0.2，时间缩小 10 倍）。Debug 版实测第 2 条：总开关关掉后日志 `quota: disabled, timer stopped`，打开用量标签页 → `quota: timer every 60s` 并读到额度，截图左列有数据，收起 → 定时器停止；测完已恢复开关并重新打开安装版。没有在真机上看第 1、3 条的界面效果。

## 界面语言（2026-12-05）

计划见 `docs/localization-plan.md`。

- 设置 → 通用 最上面"Language / 语言"：English / 中文（分段选择）。**默认英文**（没有 `kxisland.appLanguage` 键时）。选了以后写 `kxisland.appLanguage` 和 app 自己的 `AppleLanguages`，**自动重启本 app**（按 `Bundle.main.bundleURL`，不是按 bundle id，否则开发版会重启成安装版；等旧进程退出再 `open`，LaunchServices 刚退出时会报 -600，所以重试 10 次），重启后自动打开设置。`App.init` 第一行 `AppLanguage.applyAtLaunch()`。
- 新文件：`ClaudeIsland/AppLanguage.swift`（设置、重启、`L(_:)` 运行时查目录、`ClaudeCoreText` 把 Open Island Core 生成的英文——权限标题/说明、会话状态、会话摘要、按钮——在中文模式下按规则翻译，Claude 自己说的话不动）、`AppLanguageSettings.swift`（语言分区）、`KxislandAboutSection.swift`（关于页：说明这个版本由 Claude 合并两个 app 并新增的功能；三个 GitHub 按钮：`LB21321610/kxisland`、`TheBoredTeam/boring.notch`、`Octane0411/open-vibe-island`，替换了原来的单个 GitHub 按钮）。
- 翻译都在 `boringNotch/Localizable.xcstrings`（zh-Hans，状态 `translated`；运行时才查的键标 `extractionState: manual`）。产品名不翻（Claude、Claude Code、Boring Notch、Open Island、Spotify…）。上游中文里留着的"Notch"改成"刘海"，"Sneak Peek"改成"快速预览"，暂存器沿用上游叫法。**xcodebuild 不会把新字符串写回目录**：加了新界面文字要手动往目录里加中文（可以比对 `build/DerivedData/.../boringNotch.build/Objects-normal/arm64/*.stringsdata` 里的键找漏的）。
- 上游改动都很小：显示处包 `L(...)` 或 `String(localized:)`（电池状态、HUD 名称、引导页、菜单、提示框、枚举 rawValue、暂存器右键菜单等）。暂存器右键菜单的动作按英文标题分发，所以英文标题存在 `NSMenuItem.identifier` 里，`handle` 先读它。
- 没做：Info.plist 的权限说明（系统弹窗）没翻；其他 14 种语言不管。
- 验证（Debug 版，2026-12-05）：没有设置键时启动 → 英文；`lang:zh-Hans` → 重启成开发版本身（不是安装版）、设置自动重新打开、11 个设置页截图全中文（逐页翻看）；刘海首页、Claude 会话列表、权限卡片、问题卡片、完成卡片（`hooktest.sh`）中文；`lang:en` → 切回英文正常。**没有亲手点设置里的分段控件**（调试命令和控件走同一个 `AppLanguage.switchTo`）；暂存器右键菜单、相机/图片提示框没在运行时看过（只编译通过）。
- 应用名显示为 "Boring Notch kx version"：`INFOPLIST_KEY_CFBundleDisplayName`、菜单栏菜单标题、"重启"菜单项、设置窗口标题、欢迎页、关于页第一行。**文件名和 `PRODUCT_NAME` 没改**，还是 `Boring Notch.app`（`install.sh`、`pgrep` 匹配、登录项、Spotlight 排除都靠它）。`CFBundleName` 也还是 "Boring Notch"：工程里设 `INFOPLIST_KEY_CFBundleName` 不生效（Xcode 生成时用 PRODUCT_NAME），已删掉。
- 调试命令新增：`settings:<页>`（General / Appearance / Media / Calendar / HUD / Battery / Shelf / Shortcuts / Claude / Advanced / About）、`settings:close`、`settingsshot:<目录>`（设置窗口逐页截图 page-N.png）、`lang:en|zh-Hans`。`snapshot:` 现在还会用 `CGWindowListCreateImage`（动态加载，SDK 里已标不可用）截有标题栏的窗口，存成 `titled-N.png`——自己进程的窗口不需要屏幕录制权限；原来的 `cacheDisplay` 截设置窗口是白的。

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
- `failopen.sh [quit|stale|midwait]`：fail open 检查。`quit`（app 须已退出）：对 app 自带和已安装的两个 `OpenIslandHooks` 各发 8 种 hook 事件，要求 exit 0、无输出、<2s；`stale`：先在 socket 路径放一个没人监听的 socket 文件再跑 `quit`；`midwait`（app 须在运行）：PermissionRequest 等待中退出 app，要求 hook 5 秒内 exit 0 且无输出（脚本会退出 app）。
- **open-vibe-island 测试**：这台机器（Swift 6.2.4）上 `swift test` 编译失败：`Tests/OpenIslandAppTests/TerminalJumpServiceTests.swift` 79/84 行用了更新版 Swift Testing 才有的 `Test.cancel`（上游问题，我们没改过这个目录）。而且 `OpenIslandAppTests` 会写真实的 `~/Library/Application Support/open-island/`（见"关键现状"），**不要跑完整测试**。只跑 Core：把包复制到临时目录（排除 `.build`），在副本里把这两行 `try Test.cancel(...)` 换成 `return`，然后 `swift test --filter OpenIslandCoreTests`。Core 测试不引用默认路径（已 grep 确认）。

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

1. 阶段 6（计划第 5 节，用户暂不做）：改名去冲突（app 名、bundle id、socket 目录、hooks 文件名和识别规则），之后才可以考虑写自己的会话注册表、和官方 Open Island 共存。
2. 安装 hooks 按钮：按之前先问用户。
2a. 额度条：已提交（`50c20135` 加上之后的账号读取提交）。安装版换新后要在设置里点一次 Refresh now 授权钥匙串。inline sneak peek 重叠、"减少动态效果"、Claude Code 刷新 token 后授权是否失效还没测。
3. 仍需用户手动试：阶段 1 的沙盒回归（亮度/键盘背光 HUD、文件架、摄像头）、阶段 3 的音量 HUD、阶段 4 的外接显示器（本机只有内建屏）。
4. 已知小问题：
   - `runningCount` 的 15 分钟过期只在界面重绘时重新计算，没有定时刷新。
   - 处理请求后如果马上收到 Stop，刘海会先收起再弹出完成卡片（约 0.2 秒）。
   - 拒绝后不弹完成卡片：本地 `deny` 已把会话置为 completed，BridgeServer 随后的 `sessionCompleted` 和 Stop 都被去重（真实验证过）。
   - 启动恢复每次读最多 40 个转录，本机约 2.4–4.2 秒（后台线程，不卡界面）；Claude 标签列表因此会显示最近 24 小时的会话（最多 20 条，按更新时间排序）。
   - 关 app 后 `bridge.sock` 文件留在原处（没人监听）；hooks 照样 fail open，下次启动 BridgeServer 能正常重建（已验证）。

## 阶段 5 验证记录

- 编译：Debug `xcodebuild` 成功（新文件在同步组里，pbxproj 未改）。
- 启动恢复（开发版 app 实际运行）：`registry=2 transcripts=25 sessions 0->25`，全部 `completed/stale`，`running=0 attention=0`，没有弹卡片；本会话随后的 hook 事件把它变回 `running`；Claude 标签按时间显示恢复的会话（snapshot 确认）。用 `hooktest.sh approve` 回归阶段 4 往返正常。
- Fail open（模拟，`failopen.sh`）：app 退出后两个 hooks 可执行文件 × 8 种事件全部 exit 0、无输出、约 150–165ms；没人监听的 socket 文件同样通过；PermissionRequest 等待中退出 app，hook 1 秒内 exit 0、无输出。
- Fail open（真实 Claude，桌面 app Code 标签页，default 模式，会话 `e8d0a30b`，2026-12-04 17:50–17:51）：app 退出时，hooks 每次约 150ms、exit 0、stderr `bridge unavailable`；Claude 自己弹权限询问，用户点允许，`failopen-real.txt` 创建。
- 重新接管（同一会话，17:53）：app 启动时从转录恢复了该会话；随后真实 `permissionRequested` → 刘海弹权限卡片 → 用户在刘海上点允许（`resolvePermission approved=true`，非调试命令）→ `notch-real.txt` 创建 → 完成卡片 → 自动收起。
- Core 测试：在临时副本（只改那两行 `Test.cancel`）里 `swift test`：559 个测试 / 62 个套件全部通过。副作用见"关键现状"（注册表被清空）。

## 阶段 4 验证记录

- 模拟 hook：权限允许/拒绝、问题回答的 hook 返回值；自动展开、处理后收起并恢复标签；两个请求排队、"Later"、请求在终端侧消失（杀掉 hook 进程 → `actionableStateResolved`）后切到下一张；原本已展开时处理后不强制收起；完成卡片 5 秒后收起；之后音乐指示恢复。
- 真实 Claude（桌面 app，default 模式，2026-12-04 17:32–17:34）：允许 → 文件创建；拒绝 → Claude 收到 "Permission denied in the notch."、文件未创建；AskUserQuestion → Claude 收到"蓝色"；完成卡片约 5 秒后自动收起；弹出期间鼠标移进移出，卡片不关（用户确认）。
