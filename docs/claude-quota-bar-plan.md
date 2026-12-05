# Claude 额度条（方案 A）实施计划

写于 2026-12-05。给新对话执行用：按顺序做，每一步做完再做下一步。

## 目标（用户可观察的结果）

刘海收起、音乐活动显示时，摄像头右侧、跳动条左侧出现一个 Claude 额度表：上面一行是小标签（`5H` 或 `7D`）加百分比数字，下面是一条短进度条。

- 用量达到不同档位时颜色变化，变色有过渡动画。
- 设置里可以选三套配色（霓虹 / 信号灯 / 极光）。
- 设置里可以选刷新间隔。
- 设置里可以选显示 5 小时还是 7 天的额度。
- 设置里可以关掉额度条。

停止条件：Debug 版在真实刘海上跑起来，下面"验证"一节的每一项都有证据，交接文档已更新。不要提交，做完问用户要不要提交。

## 已确认的事实（规划时查过）

- 数据文件：`/tmp/open-island-rl.json`。由 `~/.open-island/bin/open-island-statusline`（Claude Code 的 statusLine 脚本）写入。Claude 每回复一次，脚本就把 stdin JSON 里的 `.rate_limits` 原样写进这个文件。不要改这个脚本。
- 字段（官方文档 https://code.claude.com/docs/en/statusline 已核对）：`five_hour.used_percentage`、`five_hour.resets_at`（Unix 秒）、`seven_day.*` 同理。只有 Pro/Max/Ultra 订阅才有这些字段，而且要等会话里第一次 API 响应之后才出现。每个窗口都可能单独缺失；`resets_at` 一过，Claude Code 就会把这个窗口删掉。
- 读取器已经有了：`OpenIslandCore` 里的 `ClaudeUsageLoader.load()`，返回 `ClaudeUsageSnapshot`，包含 `fiveHour` / `sevenDay` / `cachedAt`（文件修改时间）。boringNotch target 已经链接了 `OpenIslandCore`，直接 `import OpenIslandCore` 就能用，**不用改 open-vibe-island**。
- 规划时这个文件不存在（重启后 /tmp 会被清空，或者最近没有终端里的 Claude Code 会话）。Claude 桌面 app 的 Code 标签会不会运行 statusLine **还没验证**，见验证第 7 步。
- 屏幕是带刘海的 MacBook（2560×1664）。灵动岛中间那段黑色就是物理摄像头位置，那里不能放内容。
- 收起状态下，刘海的宽度来自内容本身（`NotchLayout` 里的 HStack），窗口是水平居中的。**只在右边加宽，摄像头那段黑色就会整体左移，和物理刘海对不上。**所以左右必须对称加宽，见第 3 步。

## UI 设计（已和用户确认）

方向：精密仪表。黑底上用高亮色、渐变填充、发光的光点，数字用等宽字体，宽度固定不跳动。

### 尺寸（pt）

- 额度表总宽 46，垂直居中，两行间距 4。
- 第一行右对齐：
  - 标签 `5H` / `7D`：`.system(size: 8, weight: .bold)`，字间距约 0.8，白色 50% 透明度。
  - 数字：`.system(size: 12, weight: .bold, design: .monospaced)`，加 `.monospacedDigit()`，颜色跟随档位。
- 第二行进度条：宽 46，高 4，圆角 2。
  - 轨道：白色 12% 透明度。
  - 填充：从左到右渐变，档位的深色 → 档位的亮色。
  - 75% 和 90% 位置各有一根细刻度线：宽 1，白色 30% 透明度，显示档位阈值。
  - 填充最前端有一个光点：直径 6 的白色圆，带档位颜色的光晕（`shadow` 半径约 3）。用量为 0 时隐藏。
- 额度表和左右两边的间距跟原有 HStack 的间距一致。用一个常量 `ClaudeQuotaGaugeMetrics.slotWidth`（额度表宽度 + 间距）统一管理。

### 档位（阈值固定，写成常量）

| 档位 | 用量 | 效果 |
|---|---|---|
| plenty | 0–49 | 普通 |
| watch | 50–74 | 普通 |
| high | 75–89 | 数字加光晕（`shadow` 半径 3，档位色） |
| critical | 90–99 | 数字加光晕；整条进度条呼吸发光（光晕不透明度 0.25 和 0.8 之间来回，1.2 秒一次，循环往复）；数字不透明度 0.75 和 1 之间同步呼吸 |
| exhausted | ≥100 | critical 档的颜色和呼吸效果，数字改为离重置的剩余时间：不到 1 天显示 `h:mm`，1 天以上显示 `Nd` |

### 三套配色（深色 → 亮色，hex）

| 档位 | 1 霓虹 Neon（默认） | 2 信号灯 Signal | 3 极光 Aurora |
|---|---|---|---|
| plenty | `#00B4FF` → `#3DF5FF` | `#1FA347` → `#30D158` | `#00E0B0` → `#3DFFC8` |
| watch | `#FFB800` → `#FFE53D` | `#E0B000` → `#FFD60A` | `#7B5CFF` → `#A98BFF` |
| high | `#FF5A00` → `#FF9A2E` | `#E07800` → `#FF9F0A` | `#E040FB` → `#FF6BFF` |
| critical / exhausted | `#FF0A54` → `#FF4D8D` | `#D92A20` → `#FF453A` | `#FF1F5A` → `#FF5C85` |

### 动画

- 进度条宽度和光点位置：`.spring(response: 0.6, dampingFraction: 0.85)`。
- 数字变化：`.contentTransition(.numericText(value:))`，配合 `.animation(.snappy, value:)`。
- 变色（重点，用户明确要求要有动画）：最低支持 macOS 14，没有 `Color.mix`。做法：
  - 写一个遵守 `Animatable` 的 `ViewModifier` 或 `Shape`，`animatableData` 是一个 `Double` 类型的 heat 值（档位序号 0…3，可以是小数）。
  - 每一帧按 heat 在相邻两档的 RGB 之间线性插值，算出深色和亮色。
  - 档位变化时用 `withAnimation(.easeInOut(duration: 0.6))` 改 heat。
  - 用户在设置里切换配色时也走同一套插值（可以对整套配色做一次 0→1 的 crossfade），不要突然跳变。
- 升档扫光：只在档位往上升时触发。一段占进度条 40% 宽的白色渐变（透明 → 白色 95% → 透明）从左扫到右，0.9 秒 easeOut，只扫一次，裁剪在轨道范围内。降档（比如额度重置了）不扫光，只做颜色过渡。
- 出现和消失：`.transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))`，0.35 秒。刘海宽度变化跟随原有的 `animationSpring`。
- 数据过时：额度表整体不透明度降到 0.4、饱和度降到 0，过渡 0.5 秒。过时的定义：`cachedAt` 早于 30 分钟前。
- 系统开了"减少动态效果"（`@Environment(\.accessibilityReduceMotion)`）时：不扫光、不呼吸（critical 档用固定光晕 0.5），宽度和颜色改成 0.2 秒线性过渡。

### 数据状态

- 选中的窗口没有数据（文件不存在、该窗口缺失、或者从没读到过）：整个额度表不显示，刘海宽度和现在完全一样。
- 选中窗口的 `resetsAt` 已经过了：数字显示 `—`，进度条为空，按过时样式显示，直到下次读到新数据。
- 窗口选项"取较高者"：显示两个窗口里用量更高的那个，标签跟着变成 `5H` 或 `7D`。

## 实施步骤

### 1. 新建 `upstream/boring.notch/boringNotch/ClaudeIsland/ClaudeQuotaModel.swift`

- `enum ClaudeQuotaSettings`：
  - `enabledKey = "kxisland.quotaBarEnabled"`，默认 true
  - `windowKey = "kxisland.quotaBarWindow"`，值 `fiveHour | sevenDay | higher`，默认 `fiveHour`
  - `paletteKey = "kxisland.quotaBarPalette"`，值 `neon | signal | aurora`，默认 `neon`
  - `refreshSecondsKey = "kxisland.quotaRefreshSeconds"`，可选 15 / 30 / 60 / 120 / 300 / 600，默认 60
  - 写法参考 `ClaudeLiveActivitySettings`。
- `@MainActor final class ClaudeQuotaModel: ObservableObject`，单例 `shared`：
  - `@Published private(set) var snapshot: ClaudeUsageSnapshot?`
  - `start()`：立刻读一次，然后按设置的间隔重复读。读文件放在 `Task.detached` 里，回主线程后只在值变化时才赋值，避免触发多余的动画。
  - 监听 `UserDefaults.didChangeNotification`，或者由设置页直接调用：间隔改了就重建定时器；开关关掉就停止定时器。
  - 监听 `NSWorkspace.didWakeNotification`，唤醒后立刻读一次。
  - `reloadNow()`，给设置页的"Refresh now"按钮和调试命令用。
  - 计算属性：按窗口设置选出显示的窗口（标签、百分比、`resetsAt`）、是否过时、是否已过重置时间。
- 在 `boringNotchApp.swift` 里，`ClaudeIslandModel.shared.start()` 旁边加一行 `ClaudeQuotaModel.shared.start()`。

### 2. 新建 `ClaudeIsland/ClaudeQuotaGauge.swift`

- `ClaudeQuotaPalette`（三套配色，按上表）和 `ClaudeQuotaTier`（阈值，按上表）。
- `ClaudeQuotaGauge: View`：实现上面 UI 设计里的全部内容，包括插值变色、扫光、呼吸、过时、减少动态效果、`h:mm` / `Nd` 倒计时。
  - 倒计时和"重置时间已过"的判断要随时间更新，用 `TimelineView(.periodic(from: .now, by: 30))`。
- 无障碍：用 `.accessibilityElement(children: .ignore)`，标签写成 "Claude 5-hour usage 42%"，用尽时写 "resets in 1 hour 42 minutes"。
- 加一个 `#Preview`，把各档位和三套配色并排列出来，方便看效果。

### 3. 修改 `ContentView.swift`（尽量少改）

- 加上 `@ObservedObject var quotaModel = ClaudeQuotaModel.shared`。
- `MusicLiveActivity()` 原来的结构是 HStack：专辑封面 | 黑色矩形（摄像头）| 跳动条。改成：
  - 额度表可见时：最左边加一个 `Color.clear`，宽度 `slotWidth`；黑色矩形和跳动条之间插入 `ClaudeQuotaGauge`。左右对称加宽，摄像头那段黑色保持居中。
  - 不可见时：结构和现在一模一样。
- `computedChinWidth` 的音乐分支：额度表可见时宽度再加 `2 * slotWidth`。
- 先确认一件事：刘海外形的宽度是不是确实来自内容的固有宽度。如果实际上由 `computedChinWidth` 或别的 frame 控制，就在对应的地方同步加宽。
- 不要动 `matchedGeometryEffect(id: "spectrum")` 和 `albumArt`。
- inline sneak peek（中间展开到 380 宽显示歌名）时额度表照常显示，验证时检查有没有重叠。

### 4. 修改 `ClaudeSettingsView.swift`

在 "Notch" 分区后面加一个新的 Section，标题 "Usage bar"。界面文字用英文，和现有设置一致；拼写用加拿大英语，比如 colour。

- Toggle "Show Claude usage next to music"
- Picker "Window"：5 hours / 7 days / Whichever is higher
- Picker "Colours"：Neon / Signal / Aurora，选项旁边带一个小色块预览（四个档位的颜色点）
- Picker "Refresh every"：15 s / 30 s / 1 min / 2 min / 5 min / 10 min
- LabeledContent "Current"：例如 `5h 42% · 7d 18% · updated 3 min ago`；没有数据时显示 "No data yet"
- Button "Refresh now"
- footer 写明：数据来自 Claude Code 状态栏，只有在 Claude Code 回复时才会更新；刷新间隔控制的是刘海多久读一次这份数据。

### 5. 修改 `ClaudeIslandDebugControl.swift`（只在 DEBUG 下生效）

加一个命令 `quota:reload`，调用 `ClaudeQuotaModel.shared.reloadNow()`，方便测试时立刻看到效果。

### 6. 编译

先跑 `bash tools/dev/build-tools.sh`，然后按 `docs/handoff.md`"编译与运行"一节编 Debug 版并启动。新文件放在同步组里，不需要改 pbxproj（阶段 5 已经确认过）。**不要跑 open-vibe-island 的完整 `swift test`**，原因见 handoff 的"测试工具"一节。

## 验证

前提：音乐在播放，或者播放器不是空闲状态，否则收起时不会显示音乐活动。截图用 `tools/dev/.out/post "snapshot:<目录>"`（shell 没有屏幕录制权限）。测试数据通过写 `/tmp/open-island-rl.json` 再 `post quota:reload` 来注入。**测试前先备份原文件，如果存在的话；测完恢复。**

1. 档位：用量分别写成 12 / 62 / 82 / 95 / 100，100 那次 `resets_at` 设为现在 + 1 小时 42 分。每一档在霓虹配色下截一张图，确认颜色、刻度线、光点、数字都对，100% 时显示 `1:42`。
2. 配色：在 82% 下把三套配色各截一张图。
3. 对齐：截图里测量摄像头那段黑色的中心，和不显示额度表时对比，偏差为 0。再用 `.out/wins` 核对窗口位置。
4. 状态：
   - 文件不存在时，额度表隐藏，刘海宽度和改动前一样（截图对比）。
   - `touch -t` 把文件修改时间改到 40 分钟前，额度表变灰。
   - `resets_at` 设为过去的时间，显示 `—`。
5. 设置：
   - 关掉开关后额度表消失。
   - 切换 5H / 7D / 取较高者，标签和数字都对。
   - 刷新间隔设为 15 秒：改写文件但不发 reload，15 秒内额度表更新；改成 10 分钟后不再频繁读取（在读取时打日志，category 用 `ClaudeIsland`，用 `log show` 确认读取间隔）。
6. 动画：截图拍不出动画，**必须请用户亲眼看**。依次写入 30 → 62 → 82 → 95，每次间隔几秒再 reload，请用户确认：变色是平滑过渡、升档有扫光、95% 在呼吸、数字是滚动变化的。再写回 20，确认降档时不扫光、颜色平滑变回去。
7. 真实数据：请用户在终端里运行 `claude`，发一条消息。确认 `/tmp/open-island-rl.json` 已生成，额度表在一个刷新间隔内显示出真实数值。再只用 Claude 桌面 app 的 Code 标签发一条消息，看这个文件的修改时间有没有更新。把结论写进 handoff，因为它决定了只用桌面 app 时有没有数据。

把"代码已改 / 编译通过 / 截图验证 / 用户肉眼确认动画 / 真实数据验证"分开汇报。哪一项没做到，写在结论最前面。

## 收尾

- 在 `docs/handoff.md` 补充：新文件、设置键、调试命令 `quota:reload`、验证结果、桌面 app 会不会写数据的结论。
- `git status` 和 diff 检查一遍，确认只改了上面列出的文件。
- 问用户要不要提交。

## 不在这次范围

- Claude 运行中指示（`ClaudeLiveActivity`）和空闲脸旁边不显示额度表。
- 不调用任何未公开的额度 API，只读 statusLine 写出的缓存文件。
- 不支持自定义阈值。
