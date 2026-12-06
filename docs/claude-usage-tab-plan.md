# Claude 用量标签页计划

写于 2026-12-05。给新对话执行用：先读 `docs/handoff.md`（"做新功能的流程""编译与运行""测试工具"几节），再按本文件顺序做，每一步做完再做下一步。

## 目标（用户可观察的结果）

刘海展开后，顶部标签栏在 Claude（✦）右边多一个第 4 个标签（仪表盘图标）。点开后一页显示：

- 左半边：额度条
  - 5 小时剩余：条 + 剩余百分比 + "2:14 后重置"
  - 本周剩余：条 + 剩余百分比 + "周三 15:00 重置"
  - 超额用量：条 + "$37.6 / $50 · 本月"。账户没开超额用量时这一行不显示。
- 右半边：费用（估算）
  - 三格：今日、本周窗口、近 30 天。每格一个金额（前面带 ≈）和下面一行 token 数。
  - 下面是近 30 天每天费用的柱状图，今天那根高亮。
  - 标题写"费用（估算）"。

停止条件：Debug 版在真实刘海上跑起来，下面"验证"一节每一项都有证据，交接文档已更新。不要提交，做完问用户要不要提交。

## 已和用户确认的决定

- 新开第 4 个标签，不塞进现有 Claude 标签。
- 额度条显示**剩余**：满格表示额度多。
- **不显示** Opus 周额度、Sonnet 周额度。
- 费用要做，标"估算"。
- 价格来源：先用 models.dev，取不到再用本地缓存，最后用内置价格表。
- 照 CodexBar 的思路做，但只做 Claude，按下面写的简化版。
- 这一页不放日历，内容占满展开区域。

UI 示意图（对话里画过）：标签栏 `[房子][托盘][✦][仪表盘·选中]`；左列 3 条额度；中间一根细分隔线；右列上面 3 格数字，下面 30 根柱子。

## 已确认的事实（规划时查过）

### kxisland 这边

- 刘海展开尺寸 640×190（`sizing/matters.swift` 的 `openNotchSize`），所有标签共用，不用改。
- 加标签要改三处：
  - `enums/generic.swift` 的 `NotchViews`：加 `case usage // kxisland`
  - `components/Tabs/TabSelectionView.swift` 的 `tabs` 数组：加 `TabModel(label: "Usage", icon: "gauge.with.dots.needle.67percent", view: .usage)`
  - `ContentView.swift` 约 398 行的 `switch coordinator.currentView`：加 `case .usage: ClaudeUsageTabView()`
  - 其他地方如果对 `NotchViews` 做了穷举 switch，编译会报错，到时一并补上。
- 标签栏显示的条件在 `components/Notch/BoringHeader.swift`：`(!tvm.isEmpty || coordinator.alwaysShowTabs) && Defaults[.boringShelf]`。和现有 Claude 标签一样，不改这个条件。
- 调试命令 `tab:<名字>` 在 `ClaudeIsland/ClaudeIslandDebugControl.swift`（约 80 行），要加 `case "usage"`。
- `ClaudePopoutController.swift`（约 166、217 行）弹权限卡片时会先记下当前标签、切到 `.claude`，处理完再切回去。验证时要确认停在用量标签页时弹卡片，处理完能回到用量标签页。
- 额度数据已经有了：`ClaudeQuotaModel.shared`（`ClaudeIsland/ClaudeQuotaModel.swift`）。
  - `snapshot.fiveHour` / `snapshot.sevenDay`：`usedPercentage`（0–100）和 `resetsAt`。
  - `accountStatus` / `accountCheckedAt` / `snapshotSource`，`reloadNow(reason:userInitiated:)`。
  - 账户读取在 `ClaudeQuotaAccountFetcher.swift`，接口 `GET https://api.anthropic.com/api/oauth/usage`，现在只解析 `five_hour` 和 `seven_day`。
- `ClaudeUsageSnapshot` 定义在 `upstream/open-vibe-island/Sources/OpenIslandCore/ClaudeUsage.swift`。**不要改 open-vibe-island**：超额用量单独存在 kxisland 自己的代码里。
- 配色和档位可以复用 `ClaudeQuotaGauge.swift` 里的 `ClaudeQuotaTier`（按**已用**百分比分档）、`ClaudeQuotaPalette.of(_:)`、`ClaudeQuotaRGB`，以及倒计时格式 `ClaudeQuotaGauge.countdown(until:now:)`。
- app 没有沙盒（entitlements 里 `app-sandbox = false`），有 `network.client`，可以直接读 `~/.claude/projects` 和访问网络。
- 本机日志规模：`~/.claude/projects` 共 435 MB、622 个 jsonl 文件，其中 26 个在 `subagents/` 下。`~/.config/claude/projects` 不存在。**第一次全量扫描必须在后台线程做，并且要有增量缓存。**
- Claude 桌面 app 的 Code 标签会话也写在 `~/.claude/projects` 下（日志行里有 `"entrypoint":"claude-desktop"`），每条 assistant 回复都带 `message.usage`，所以桌面 app 的会话也能算进去。本机日志里的模型 ID 例子：`claude-opus-5-5`。
- 界面文字：英文写在代码里，中文要**手动**加到 `boringNotch/Localizable.xcstrings`（zh-Hans，状态 `translated`）。xcodebuild 不会自动写回，可以拿 `.stringsdata` 比对找出漏掉的。英文用加拿大英语拼写。

### CodexBar 那边（本机源码 `~/Documents/ChatGPT/codexbar`，MIT 许可，可以参考）

- models.dev：`Sources/CodexBarCore/Vendored/CostUsage/ModelsDevPricing.swift`
  - `GET https://models.dev/api.json`，20 秒超时。返回整份公开的模型目录，请求里不带本机信息。
  - 价格单位是美元 / 百万 token。字段：`cost.input`、`output`、`cache_read`、`cache_write`、`context_over_200k{input,output,cache_read,cache_write}`。
  - 磁盘缓存 `{version, fetchedAt, catalog}`，超过 24 小时算过期。过期了照样用，同时在后台刷新。拉取失败后 15 分钟内不重试，同一时刻只有一个请求。
  - 拉到的数据要通过检查才存：必须含有能定价的 anthropic 模型（CodexBar 同时要求 openai，我们只要 anthropic）。
  - 新数据会和旧缓存合并：旧缓存里有、新数据里没有的模型，保留旧价格。
- 计价：`CostUsagePricing.swift` 的 `claudeCostUSD`
  - 查找顺序：models.dev 缓存 → 内置表 → nil（记为"未定价"）。
  - 公式：`input×输入价 + cacheRead×缓存读价 + 5分钟缓存写入×缓存写价 + 1小时缓存写入×输入价×2 + output×输出价`。其中 1 小时缓存写入 = `usage.cache_creation.ephemeral_1h_input_tokens`，5 分钟缓存写入 = 缓存写入总数减去 1 小时那部分。
  - 长上下文：`input + cacheRead + cacheCreation > 阈值` 时，整条请求都用阈值以上的价格。models.dev 有 `context_over_200k` 时阈值是 200,000。
  - 模型 ID 规范化（`normalizeClaudeModel` 和 `ModelsDevModelIDNormalizer`）：去掉 `anthropic.` 前缀；带点的 ID 取最后一段 `claude-…`；去掉 `-v1:0` 这类后缀；去掉 `-YYYYMMDD` 日期后缀；`@YYYYMMDD` 改成 `-YYYYMMDD` 再试一次。
- 日志扫描：`CostUsageScanner+Claude.swift`
  - 预筛：一行里必须同时有 `"type":"assistant"` 和 `"usage"` 才解析。
  - 读取字段：`timestamp`、`message.model`、`message.usage.{input_tokens, cache_creation_input_tokens, cache_read_input_tokens, output_tokens, cache_creation.ephemeral_1h_input_tokens}`、`message.id`、`requestId`、`sessionId`、`isSidechain`、`message.stop_reason`。
  - 四个 token 数全是 0 的行跳过。
  - "未完成"的行：`stop_reason` 是 null、`input > 0`、`output == 0`，并且没有两个缓存字段。这种行不计价。
  - 去重：键是 `message.id + requestId`；没有 `requestId` 时用 `sessionId + message.id`；两个都拿不到就不去重。同一个键保留**最后一次出现**的那行，但未完成的行不能替换已完成的行。跨文件（比如 subagent 文件和主会话文件）重复时，优先保留已完成的、不是 sidechain 的、在主会话文件里的那行。
  - 增量：每个文件记住 inode、修改时间、大小和已解析到的字节位置。完全没变就跳过；同一个 inode 且文件变大了，只读新增的部分；其他情况全部重读。
- CodexBar 的"当前窗口"（Current window）指的是**本周额度窗口**，不是 5 小时窗口。
- 超额用量 `extra_usage`：`is_enabled`、`monthly_limit`、`used_credits`、`utilization`、`currency`。**金额单位是分**，显示前要除以 100（CodexBar `ClaudeUsageFetcher.swift` 约 1181 行的注释写明了）。
- 规划时看到 CodexBar 在本机缓存的 models.dev 数据（2026-12-06T01:27Z 拉取）里有 `claude-opus-5-5`：输入 4、输出 20、缓存读 0.2、缓存写 5。还有一种 CodexBar 不认识的新字段 `tiers`，例如 `claude-haiku-5-5` 的 `"tiers":[{"input":0.5,"output":2.5,"cache_read":0.05,"cache_write":0.625,"tier":{"size":100000,"type":"context"}}]`。**`tiers` 的含义还没核实**，见第 2 步。

## UI 设计

尺寸单位都是 pt，用系统字体，数字用 `.monospacedDigit()`。刘海内容区宽 640、高约 150（顶部是标签栏）。

- 整体：`HStack`，左右两列等宽，中间一根 1pt 宽的分隔线（白色 12% 不透明度），左右内边距和其他标签页一致。
- 右上角（在本页内容区里，**不改 `BoringHeader`**）：一行小字"账户 · 2 分钟前"，旁边一个刷新按钮（`arrow.clockwise`）。点按钮会调用 `ClaudeQuotaModel.shared.reloadNow(reason: "usage tab", userInitiated: true)`，同时重新扫描一次日志。

### 左列：额度

每行分两层：上面左边是标签，右边是"**数值** · 说明"；下面是一根高 8、圆角 4 的条。

| 行 | 标签 | 条长 | 右侧文字 | 颜色 |
|---|---|---|---|---|
| 5 小时 | "5 小时剩余" | `100 - 已用%` | `62% · 2:14 后重置` | 按已用% 套 `ClaudeQuotaTier` + 当前配色的亮色 |
| 本周 | "本周剩余" | `100 - 已用%` | `41% · 周三 15:00 重置` | 同上 |
| 超额用量 | "超额用量" | `已用 / 上限` | `$37.6 / $50 · 本月` | 同上，按已用比例分档 |

- 条的轨道：白色 12% 不透明度。填充用档位的亮色，不加渐变和发光，保持简洁。宽度变化用 `.spring(response: 0.6, dampingFraction: 0.85)`。
- 5 小时窗口剩余不到 1 天，显示 `h:mm 后重置`（复用 `countdown`）。本周窗口显示 `EEE HH:mm 重置`，按当前界面语言格式化。
- 某个窗口没有数据：这一行的条为空，右侧显示 `—`。两个窗口都没有数据：左列改成一句状态说明（`accountStatus.summary`，比如"需要钥匙串授权：点刷新并允许"）。
- 超额用量：`is_enabled != true` 或者没有这个字段，整行隐藏，左列只剩两行，垂直居中。
- 数据过时（`ClaudeQuotaModel.isStale`）：整列不透明度降到 0.4。

### 右列：费用（估算）

- 列标题："费用（估算）"，小号灰字。
- 三格并排：
  - "今日"：本地日历的今天 0 点到现在。
  - "本周窗口"：`sevenDay.resetsAt - 7 天` 到现在。没有 `resetsAt` 时，金额显示 `—`，下面一行写"无额度数据"。
  - "近 30 天"：今天加前面 29 天。
  - 每格：金额 17pt 中粗，格式 `≈$38.95`；下面一行 `93M tok`（11pt 灰字）。
- token 数：`input + output + cacheRead + cacheCreation` 四项相加。显示规则：小于 1000 原样显示，否则用 K / M / B，保留 0 到 1 位小数。
- 柱状图：30 根柱子，高 40，柱子之间间隔 2，最高那天撑满高度。今天那根用当前配色 plenty 档的亮色，其余用 `#48484A`。下面一行左边是起始日期（`MM/dd`），右边是"今日 ≈$38.95"。
- 有未定价的记录时：标题旁边加一个小的 `exclamationmark.circle`，悬停提示"部分模型没有价格，未计入金额"。token 数照样算进去。
- 第一次扫描还没完成时：数字位置显示 `ProgressView` 小圈，不要显示 $0。
- 找不到日志目录或者日志为空："没有找到 Claude Code 日志"。

## 实施步骤

### 1. 超额用量：扩展账户读取

- `ClaudeQuotaAccountFetcher.parse`：另外解析 `extra_usage`，存成 kxisland 自己的类型：

  ```swift
  struct ClaudeExtraUsage: Equatable, Sendable {
      let isEnabled: Bool
      let usedDollars: Double?
      let limitDollars: Double?
      let utilization: Double?
      let currency: String?
  }
  ```

  金额是"分"，除以 100。`fetchUsage` 的返回值改成同时带上 snapshot 和 extra（可以包一个小结构），不要改 `ClaudeUsageSnapshot`。
- `ClaudeQuotaModel`：加 `@Published private(set) var extraUsage: ClaudeExtraUsage?`，账户读取成功时更新。状态栏文件里没有这个字段，读文件时不要清掉它。
- 现有调用方（收起状态的额度表）行为不能变。

### 2. 价格：`ClaudeIsland/ClaudeModelPricing.swift`

- **先核实 `tiers` 的含义**：直接看 `https://models.dev/api.json` 里 anthropic 的条目，再找 models.dev 仓库（GitHub `sst/models.dev`）里对 `tiers` 的说明。弄清楚 `tier.size` 是不是"上下文超过这个 token 数后，整条请求都改用这一档价格"。核实之前不要按猜的含义写。核实的结论写进 handoff。
- `ModelsDevCatalogCache`（actor 或者带锁的单例）：
  - 缓存文件：`~/Library/Caches/kxisland/model-pricing/models-dev-v1.json`，内容 `{version: 1, fetchedAt, models: {"claude-opus-5-5": {input, output, cacheRead, cacheWrite, tiers:[…], over200k:{…}}}}`。只存 anthropic 的模型，不存整份目录。
  - 只要用到价格就调用 `refreshIfNeeded()`：缓存超过 24 小时，并且距离上次尝试超过 15 分钟，才在后台拉一次。
  - 检查：至少有一个 anthropic 模型同时有 input 和 output 价格，才写盘。
  - 合并：旧缓存里有、新数据里没有的模型，保留旧的。
  - 写盘用 `.atomic`。
- 内置价格表 `ClaudeBuiltInPricing`：写当前在售的 Claude 模型（Opus、Sonnet、Haiku、Fable 各个版本）。**价格从 Anthropic 官方价格页抄**（`https://docs.anthropic.com/en/docs/about-claude/pricing` 或 `https://www.anthropic.com/pricing`），不要凭记忆写，也不要从 models.dev 抄。代码注释里写上核对日期和来源。
- 查找：`func rates(for rawModel: String) -> (rates: ClaudeModelRates, source: .modelsDev | .builtIn)?`。按 CodexBar 的规则规范化模型 ID，依次查 models.dev 缓存、内置表。`<synthetic>` 这类非真实模型直接返回 nil。
- 计价函数 `cost(tokens:rates:) -> Double`：公式见上面"计价"一节。长上下文阈值来自 `context_over_200k`（200,000）或 `tiers`（按核实的含义）。
- 对外提供当前价格来源和更新时间，给设置页和右列标题悬停提示用：`"models.dev · 今天更新"`、`"models.dev 缓存 · 3 天前"`、`"内置价格表"`。

### 3. 日志扫描：`ClaudeIsland/ClaudeCostScanner.swift`

- 根目录：`~/.claude/projects`，如果存在再加 `~/.config/claude/projects`。递归找 `*.jsonl`，包括 `subagents/` 下的文件。
- 读文件：用 `FileHandle` 分块读，按 `\n` 切行。**行长不设上限**，或者上限至少 4 MB：工具输出很长的行，`usage` 在行尾，CodexBar 截断超长行会漏算。最后一行没有换行符时不要解析，`parsedBytes` 只推进到最后一个 `\n`。
- 每行先做字节级预筛（`"type":"assistant"` 和 `"usage"`），通过后再用 `JSONSerialization` 解析，用 `autoreleasepool` 包起来。
- 每条记录存：`timestamp`、`model`、`messageId`、`requestId`、`sessionId`、`isSidechain`、`isSubagentFile`、四个 token 数加上 1 小时缓存写入数、`isIncomplete`。**金额不存**，汇总时按当前价格现算，这样价格更新后历史金额也跟着变。
- 去重和"未完成"的规则照上面 CodexBar 的写。
- 增量缓存：`~/Library/Caches/kxisland/cost-usage/claude-v1.json`（或者用 property list 二进制格式），按文件存 `{inode, mtime, size, parsedBytes, rows}`。
  - 删掉 31 天以前的记录。
  - 文件已经不存在的，删掉对应条目。
  - 缓存版本不对，或者解析失败，就丢掉缓存全量重扫。
- 汇总 `ClaudeCostSummary`：`today`、`weekWindow`（需要传入 `sevenDay.resetsAt`）、`last30Days`、`daily: [(day, cost, tokens)]` 共 30 项，再加 `hasUnpriced` 和 `scannedAt`。日期按本地时区分天。
- 调度（放在 `ClaudeCostModel`，`@MainActor ObservableObject` 单例）：
  - app 启动后延迟 10 秒，在后台做一次扫描。
  - 用量标签页可见时，每 60 秒增量扫一次；切到这个标签页时立即扫一次。
  - 同一时刻只跑一个扫描。
  - 扫描放在 `Task.detached(priority: .utility)` 里，不能占主线程。
  - 结果有变化才赋值，避免多余的重绘。
- 日志里记一行耗时：`cost: scanned N files (M new bytes) in X ms`，category 用 `ClaudeIsland`。

### 4. 界面：`ClaudeIsland/ClaudeUsageTabView.swift`

- 按上面"UI 设计"一节实现。观察 `ClaudeQuotaModel.shared` 和 `ClaudeCostModel.shared`。
- 改上面列出的三处（`NotchViews`、`tabs`、`ContentView` 的 switch），再在调试控制里加 `tab:usage`。
- `onAppear` / `onDisappear` 通知 `ClaudeCostModel` 标签页是否可见。
- 重置倒计时用 `TimelineView(.periodic(from: .now, by: 30))` 更新。
- 无障碍：每一行条作为一个元素，读出来比如"5 小时额度剩余 62%，2 小时 14 分后重置"。
- 加一个 `#Preview`，放假数据：有超额用量和没有超额用量两种、有未定价记录、正在扫描。

### 5. 设置：`ClaudeSettingsView.swift`

在现有 "Usage bar" 分区里加一行只读信息 `LabeledContent("Prices")`，显示价格来源和更新时间。不加开关。

### 6. 文字和翻译

所有新的界面文字都加到 `Localizable.xcstrings` 的 zh-Hans。英文用加拿大英语，按 CDS 风格写成句首大写。

| 英文 | 中文 |
|---|---|
| Usage | 用量 |
| 5 hours left | 5 小时剩余 |
| This week left | 本周剩余 |
| Extra usage | 超额用量 |
| Resets in %@ | %@ 后重置 |
| Resets %@ | %@ 重置 |
| This month | 本月 |
| Cost (estimated) | 费用（估算） |
| Today | 今日 |
| This week's window | 本周窗口 |
| Last 30 days | 近 30 天 |
| No quota data | 无额度数据 |
| Some models have no price and are not counted | 部分模型没有价格，未计入金额 |
| No Claude Code logs found | 没有找到 Claude Code 日志 |
| Prices | 价格 |
| models.dev, updated %@ | models.dev，%@更新 |
| Built-in price table | 内置价格表 |

### 7. 致谢

在 `CREDITS.md` 里加上 CodexBar（Peter Steinberger，MIT）：说明计价规则、日志去重和 models.dev 缓存的做法参考了它，并附上 MIT 许可声明全文（照抄 `~/Documents/ChatGPT/codexbar/LICENSE`）。

### 8. 编译

先 `bash tools/dev/build-tools.sh`，再按 handoff 的"编译与运行"编 Debug 版。**启动 Debug 版前先退出安装版。**

## 验证

截图用 `tools/dev/.out/post "snapshot:<目录>"`，切换标签用 `post tab:usage`。日志用 handoff 里的 `log show` 命令看。

1. **标签**：展开刘海，第 4 个标签可见，可以点，切换动画和其他标签一样。截图看左右两列有没有重叠、文字有没有截断，中文和英文各截一张（`post lang:zh-Hans` / `post lang:en`）。停在用量标签页时用 `hooktest.sh approve` 弹一张权限卡片，处理完要回到用量标签页。
2. **额度**：真实账户数据下，5 小时和本周两条的百分比 = 100 − 设置页 "Current" 里显示的已用%，重置时间和 Claude Code `/usage` 一致。超额用量那一行：如果账户开了，金额和 claude.ai 的用量页对得上；没开的话这一行隐藏（截图）。
3. **费用和 CodexBar 对比**：同一时刻打开 CodexBar 的 Claude 页，对比今日、本周窗口（它叫"当前窗口"）、近 30 天的金额和 token 数。两边用的是同一份 models.dev 价格，差异应该在几个百分点以内。差得多就逐项查：去重、1 小时缓存写入、subagent 文件、超长行。把两边的数字都记进 handoff。
4. **构造日志测试**：在 scratchpad 里造一个假的 projects 目录。用一个只在 DEBUG 下生效的设置键或调试命令（比如 `cost:root:<路径>` / `cost:dump`）指定根目录，并把汇总打到日志里。每个用例都要有具体的期望数字：
   - 同一个 `message.id + requestId` 出现 3 次，最后一次的 token 最多：只算最后一次。
   - 1 小时缓存写入 1,000,000 个 token，模型 `claude-opus-5-5`：按输入价 × 2 计，等于 $8。
   - 未完成的行（`stop_reason` 是 null、只有 input）：不计价。
   - 未知模型 `claude-foo-9`：token 算进去，金额不算，`hasUnpriced = true`。
   - 文件最后一行没有换行符：不解析。补上换行再扫一次，这一行被算进去，而且只算一次。
   - 往文件末尾追加新行：日志显示只读了新增的字节。
   - 一行超过 1 MB（`usage` 在行尾）：照样算进去。
   - 同一条回复同时出现在 subagent 文件和主会话文件里：只算一次。
5. **价格兜底**：用一个只在 DEBUG 下生效的设置键，把 models.dev 的 URL 改成一个不可达的地址：
   - 有缓存时：用缓存，设置页显示"models.dev 缓存 · …"。
   - 再删掉缓存文件：用内置表，设置页显示"内置价格表"，金额仍然合理。
   - 恢复 URL 后，等后台刷新完成（可以把上次尝试时间清零），回到 models.dev。
6. **性能**：删掉扫描缓存后启动，记下第一次全量扫描的耗时（435 MB）和内存峰值。扫描过程中刘海动画不能卡顿，请用户亲眼看。第二次扫描（没有新数据）应该在 100 ms 以内。
7. **隐私**：抓包或者看日志，确认 models.dev 的请求里没有模型名、路径或用户信息。只有一个 GET 请求。
8. **请用户亲眼看**：打开标签页的样子、刷新按钮、数字变化的动画。

汇报时把"代码已改 / 编译通过 / 截图验证 / 和 CodexBar 对比 / 用户确认"分开说。

## 收尾

- 更新 `docs/handoff.md`：新文件列表、`tiers` 的核实结论、和 CodexBar 对比的数字、首次扫描耗时、没测到的项目。
- 用户确认之后：
  - 把 README 和 README.zh-CN 的 Roadmap 里 "A new tab in the open notch with detailed Claude usage" 打勾。
  - `install.sh` 安装，提醒用户在设置里点 Refresh now 重新授权钥匙串。
- `git status`，看 diff，**问用户再提交**。

## 不做 / 已知限制

- 不显示 Opus 周额度和 Sonnet 周额度（用户明确不要）。
- 金额是按 API 价格估算的，不是订阅实际扣的钱。models.dev 的价格是社区维护的，可能有错或者更新慢。
- 不扫 Claude Code 以外的工具（Codex 等），这属于 Roadmap 里"支持其他 AI 编程工具"那一项。
- 不读 `CLAUDE_CONFIG_DIR`：GUI app 拿不到 shell 里设的环境变量。用户以后需要的话，再加一个设置项。
- 状态栏文件（`/tmp/open-island-rl.json`）里没有超额用量；只用状态栏、不用账户读取时，超额用量那一行不显示。
