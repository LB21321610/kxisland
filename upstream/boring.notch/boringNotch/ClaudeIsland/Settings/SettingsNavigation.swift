//
//  SettingsNavigation.swift
//  boringNotch
//
//  kxisland: the pages of the Settings window, which page is open, and the
//  search over every setting. Pages are grouped by the question they answer:
//  how the notch behaves, what it shows, and everything outside it.
//

import Defaults
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case start
    case behaviour, look
    case ai, music, calendar, weather, sports, shelf, battery, sound
    case phone, app, about

    var id: String { rawValue }

    /// Key in Localizable.xcstrings.
    var title: String {
        switch self {
        case .start: return "Get started"
        case .behaviour: return "Behaviour"
        case .look: return "Appearance"
        case .ai: return "AI"
        case .music: return "Music"
        case .calendar: return "Calendar and to-dos"
        case .weather: return "Weather"
        case .sports: return "Scores"
        case .shelf: return "Shelf"
        case .battery: return "Battery and devices"
        case .sound: return "Volume and brightness"
        case .phone: return "Phone"
        case .app: return "General"
        case .about: return "About"
        }
    }

    /// One sentence under the title: what this page is for.
    var summary: String {
        switch self {
        case .start: return "settings.summary.start"
        case .behaviour: return "settings.summary.behaviour"
        case .look: return "settings.summary.look"
        case .ai: return "settings.summary.ai"
        case .music: return "settings.summary.music"
        case .calendar: return "settings.summary.calendar"
        case .weather: return "settings.summary.weather"
        case .sports: return "settings.summary.sports"
        case .shelf: return "settings.summary.shelf"
        case .battery: return "settings.summary.battery"
        case .sound: return "settings.summary.sound"
        case .phone: return "settings.summary.phone"
        case .app: return "settings.summary.app"
        case .about: return "settings.summary.about"
        }
    }

    var symbol: String {
        switch self {
        case .start: return "checklist"
        case .behaviour: return "cursorarrow.motionlines"
        case .look: return "paintbrush"
        case .ai: return "sparkle"
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun"
        case .sports: return "sportscourt"
        case .shelf: return "tray"
        case .battery: return "battery.75percent"
        case .sound: return "speaker.wave.2"
        case .phone: return "iphone"
        case .app: return "gearshape"
        case .about: return "info.circle"
        }
    }

    var sections: [SettingsSubpage] {
        switch self {
        case .ai: return [.aiConnection, .aiNotch, .aiUsage, .aiAlerts]
        case .music: return [.musicPlayback, .musicControls, .musicLook]
        case .weather: return [.weatherPlace, .weatherAlerts]
        case .battery: return [.batteryMac, .batteryDevices]
        default: return []
        }
    }

    /// Names used by other parts of the app (`kxisland.selectSettingsTab`)
    /// and by the previous Settings window.
    static func legacy(_ name: String) -> (page: SettingsPage, sub: SettingsSubpage?)? {
        switch name {
        case "Get started": return (.start, nil)
        case "General": return (.app, nil)
        case "Appearance", "Advanced": return (.look, nil)
        case "Media": return (.music, nil)
        case "Calendar": return (.calendar, nil)
        case "Weather": return (.weather, nil)
        case "Scores": return (.sports, nil)
        case "HUD": return (.sound, nil)
        case "Battery": return (.battery, .batteryMac)
        case "Devices": return (.battery, .batteryDevices)
        case "Phone": return (.phone, nil)
        case "Shelf": return (.shelf, nil)
        case "Shortcuts": return (.behaviour, nil)
        case "Claude": return (.ai, nil)
        case "About": return (.about, nil)
        default:
            if let sub = SettingsSubpage(rawValue: name) { return (sub.page, sub) }
            return SettingsPage(rawValue: name).map { ($0, nil) }
        }
    }
}

/// Tabs inside the longer pages.
enum SettingsSubpage: String, Identifiable {
    case aiConnection, aiNotch, aiUsage, aiAlerts
    case musicPlayback, musicControls, musicLook
    case weatherPlace, weatherAlerts
    case batteryMac, batteryDevices

    var id: String { rawValue }

    var page: SettingsPage {
        switch self {
        case .aiConnection, .aiNotch, .aiUsage, .aiAlerts: return .ai
        case .musicPlayback, .musicControls, .musicLook: return .music
        case .weatherPlace, .weatherAlerts: return .weather
        case .batteryMac, .batteryDevices: return .battery
        }
    }

    var title: String {
        switch self {
        case .aiConnection: return "Connection"
        case .aiNotch: return "In the notch"
        case .aiUsage: return "Usage"
        case .aiAlerts: return "settings.tab.alerts"
        case .musicPlayback: return "Playback"
        case .musicControls: return "Buttons"
        case .musicLook: return "Look"
        case .weatherPlace: return "Forecast"
        case .weatherAlerts: return "Alerts"
        case .batteryMac: return "This Mac"
        case .batteryDevices: return "Your devices"
        }
    }
}

struct SettingsPageGroup: Identifiable {
    let title: String?
    let pages: [SettingsPage]
    var id: String { title ?? "top" }

    static let all: [SettingsPageGroup] = [
        .init(title: nil, pages: [.start]),
        .init(title: "The notch", pages: [.behaviour, .look]),
        .init(title: "What it shows", pages: [.ai, .music, .calendar, .weather, .sports, .shelf, .battery, .sound]),
        .init(title: "Everything else", pages: [.phone, .app, .about]),
    ]
}

// MARK: - Navigator

/// Which page is open. Lives outside the window's views, so the window can be
/// torn down when it closes and still reopen where it was.
@MainActor
final class SettingsNavigator: ObservableObject {
    static let shared = SettingsNavigator()

    @Published private(set) var page: SettingsPage
    @Published private(set) var subpages: [SettingsPage: SettingsSubpage] = [:]
    /// The row a search result points at: scrolled to and lit up for a moment.
    @Published private(set) var target: String?
    /// 1 when the last page change went down the sidebar, -1 when it went up.
    private(set) var direction: CGFloat = 1

    private var targetTask: Task<Void, Never>?

    private init() {
        ClaudeHookSetup.shared.refresh() // nothing has read the hooks yet after a launch
        page = ClaudeHookSetup.shared.isInstalled ? .behaviour : .start
        NotificationCenter.default.addObserver(
            forName: Notification.Name("kxisland.selectSettingsTab"), object: nil, queue: .main
        ) { note in
            let name = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let place = SettingsPage.legacy(name) else { return }
                SettingsNavigator.shared.go(to: place.page, sub: place.sub)
            }
        }
    }

    func subpage(of page: SettingsPage) -> SettingsSubpage? {
        subpages[page] ?? page.sections.first
    }

    func go(to page: SettingsPage, sub: SettingsSubpage? = nil, row: String? = nil) {
        let order = SettingsPage.allCases
        if let from = order.firstIndex(of: self.page), let to = order.firstIndex(of: page), from != to {
            direction = to > from ? 1 : -1
        }
        targetTask?.cancel()
        withAnimation(SettingsMotion.page) {
            if let sub { subpages[page] = sub }
            self.page = page
            target = nil
        }
        guard let row else { return }
        targetTask = Task {
            // After the page has been laid out, so there is a row to scroll to.
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { target = row }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { target = nil }
        }
    }

    func step(_ offset: Int) {
        let order = SettingsPageGroup.all.flatMap(\.pages)
        guard let index = order.firstIndex(of: page), order.indices.contains(index + offset) else { return }
        go(to: order[index + offset])
    }
}

// MARK: - Search

struct SettingsSearchEntry: Identifiable {
    /// The row's title key, which is also its scroll anchor.
    let row: String
    let page: SettingsPage
    let sub: SettingsSubpage?
    /// Extra words people may type, both languages.
    let words: String

    var id: String { "\(page.rawValue).\(sub?.rawValue ?? "").\(row)" }
    var title: String { L(row) }
    var place: String {
        guard let sub else { return L(page.title) }
        return "\(L(page.title)) › \(L(sub.title))"
    }

    private init(_ row: String, _ page: SettingsPage, _ sub: SettingsSubpage? = nil, _ words: String = "") {
        self.row = row
        self.page = page
        self.sub = sub
        self.words = words
    }

    static func matches(_ query: String) -> [SettingsSearchEntry] {
        let terms = query.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        func score(_ entry: SettingsSearchEntry) -> Int? {
            if entry.row == "Buddy medals", !BuddyMedalStore.collectionIsReachable { return nil }
            if ["Skin shop", "Dress up"].contains(entry.row), !Defaults[.showNotHumanFace] { return nil }
            let title = entry.title.lowercased()
            let all = "\(title) \(entry.row.lowercased()) \(entry.place.lowercased()) \(entry.words)"
            guard terms.allSatisfy(all.contains) else { return nil }
            if title.hasPrefix(terms[0]) { return 0 }
            return terms.allSatisfy(title.contains) ? 1 : 2
        }
        return all
            .compactMap { entry in score(entry).map { ($0, entry) } }
            .enumerated()
            .sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }
            .map(\.element.1)
    }

    static let all: [SettingsSearchEntry] = [
        .init("Claude Code hooks", .start, nil, "install 安装 钩子 权限 permission"),
        .init("Accessibility", .start, nil, "权限 permission 辅助"),
        .init("System audio recording", .start, nil, "权限 permission 录音"),
        .init("Bluetooth", .start, nil, "权限 permission"),
        .init("Location", .start, nil, "权限 permission"),
        .init("Camera", .start, nil, "权限 permission 镜子"),

        .init("Open notch on hover", .behaviour, nil, "打开 mouse 鼠标"),
        .init("Hover delay", .behaviour, nil, "延迟 时间"),
        .init("Extend hover area", .behaviour, nil, "范围"),
        .init("Enable haptic feedback", .behaviour, nil, "震动 触感 vibration"),
        .init("Remember last tab", .behaviour, nil, "标签"),
        .init("Enable gestures", .behaviour, nil, "手势 触控板 swipe trackpad"),
        .init("Close gesture", .behaviour, nil, "上滑"),
        .init("Gesture sensitivity", .behaviour, nil, "灵敏度"),
        .init("Toggle Notch Open:", .behaviour, nil, "快捷键 shortcut keyboard hotkey"),
        .init("Toggle Sneak Peek:", .behaviour, nil, "快捷键 shortcut keyboard hotkey"),
        .init("Show on all displays", .behaviour, nil, "屏幕 monitor screen 外接"),
        .init("Preferred display", .behaviour, nil, "屏幕 monitor screen"),
        .init("Automatically switch displays", .behaviour, nil, "屏幕 monitor screen"),
        .init("Full screen behavior", .behaviour, nil, "全屏 隐藏 fullscreen"),
        .init("Show notch on lock screen", .behaviour, nil, "锁屏"),
        .init("Hide from screen recording", .behaviour, nil, "录屏 截图 共享屏幕 screenshot"),

        .init("Top row of the open notch", .look, nil, "标签 顺序 排序 隐藏 图标 主页 暂存架 暂存器 claude 用量 天气 比分 tabs order reorder hide icons home shelf usage weather scores"),
        .init("Show the notch buddy", .look, nil, "刘海小人 吉祥物 表情 笑脸 舌头 动画 庆祝 cool face mascot character tongue"),
        .init("Stays while music plays and Claude works", .look, nil, "刘海小人 音乐 听歌 耳机 跳舞 电脑 打字 音频条 三个点 buddy music headphones dance laptop typing bars dots"),
        .init("Eyes follow the pointer", .look, nil, "刘海小人 眼睛 鼠标 跟随 buddy eyes mouse cursor"),
        .init("Reacts to the weather, the time and your Mac", .look, nil, "刘海小人 天气 下雨 打伞 睡觉 动画 buddy umbrella rain sleep"),
        .init("Skin shop", .look, nil, "刘海小人 皮肤 商店 换装 小怪兽 鱼鱼 解锁 实验功能 buddy skin shop outfit monster little fish unlock experimental"),
        .init("Dress up", .look, nil, "刘海小人 装扮 打扮 换装 衣服 帽子 眼镜 签到 天数 试穿 小怪兽 鱼鱼 实验功能 buddy outfit clothes hat glasses wear days streak little fish experimental"),
        .init("Buddy medals", .look, nil, "刘海小人 勋章 荣耀 收集 荣誉 medal honor collect buddy"),
        .init("Device battery", .look, nil, "设备 电量 图标 顶栏 icon airpods iphone"),
        .init("Mirror", .look, nil, "镜子 摄像头 图标 顶栏 icon camera"),
        .init("Settings gear", .look, nil, "齿轮 设置 图标 顶栏 icon"),
        .init("Mac battery", .look, nil, "电量 电池 图标 顶栏 icon"),
        .init("Accent color", .look, nil, "颜色 colour 强调色 主题"),
        .init("Notch height on notch displays", .look, nil, "高度 大小 size"),
        .init("Notch height on non-notch displays", .look, nil, "高度 大小 size 外接"),
        .init("Enable window shadow", .look, nil, "阴影"),
        .init("Corner radius scaling", .look, nil, "圆角"),
        .init("Hide title bar", .look, nil, "标题栏"),
        .init("Show settings icon in notch", .look, nil, "齿轮 gear"),
        .init("Enable boring mirror", .look, nil, "镜子 摄像头 camera"),
        .init("Mirror shape", .look, nil, "镜子 形状"),
        .init("Preview background", .look, nil, "壁纸 桌面 背景 刷新 预览 wallpaper desktop refresh"),
        .init("App icon", .look, nil, "图标"),

        .init("Claude Code hooks", .ai, .aiConnection, "install 安装 卸载 钩子"),
        .init("Codex hooks", .ai, .aiConnection, "install 安装 卸载 openai"),
        .init("WorkBuddy hooks", .ai, .aiConnection, "install 安装 卸载 腾讯 tencent codebuddy"),
        .init("Status", .ai, .aiConnection, "bridge 桥接 会话 sessions"),
        .init("Send messages to Claude desktop app sessions from the notch", .ai, .aiConnection, "发送 聊天 chat 实验"),
        .init("Show Claude indicator in the closed notch", .ai, .aiNotch, "运行 指示"),
        .init("Open the notch when Claude asks for permission or a reply", .ai, .aiNotch, "批准 权限 弹出"),
        .init("When Claude finishes", .ai, .aiNotch, "完成 通知"),
        .init("Show usage in the closed notch", .ai, .aiUsage, "额度 quota limit"),
        .init("AIs in the closed notch", .ai, .aiUsage, "codex claude 额度 选择 多个 工具"),
        .init("AIs in the Usage tab", .ai, .aiUsage, "codex claude 额度 选择 多个 工具"),
        .init("Add an AI service", .ai, .aiUsage, "中转站 余额 额度 key relay balance newapi oneapi sub2api deepseek harness dsh kimi moonshot openrouter glm 智谱 z.ai gemini antigravity grok xai mimo 小米 minimax stepfun 阶跃 copilot opencode mistral openai anthropic vercel venice poe litellm 自定义 custom url 地址 套餐 token plan"),
        .init("Style", .ai, .aiUsage, "数字 条形 number bar 额度"),
        .init("Window", .ai, .aiUsage, "5 小时 7 天 5h 7d 额度"),
        .init("Colours", .ai, .aiUsage, "配色 霓虹 极光 额度"),
        .init("Refresh every", .ai, .aiUsage, "刷新 额度"),
        .init("Read usage from your Claude account", .ai, .aiUsage, "账号 额度 钥匙串 keychain"),
        .init("Read Codex usage from your Codex account", .ai, .aiUsage, "账号 额度"),
        .init("Claude plan", .ai, .aiUsage, "pro max ultra 套餐"),
        .init("Prices", .ai, .aiUsage, "费用 cost 价格"),
        .init("Low usage", .ai, .aiAlerts, "80% 额度 提醒"),
        .init("Almost used up", .ai, .aiAlerts, "95% 额度 提醒"),
        .init("Play a sound when usage runs out", .ai, .aiAlerts, "声音 额度 用完"),
        .init("Say when the 5-hour quota resets", .ai, .aiAlerts, "重置 额度"),
        .init("Suggest a plan change (at most once a week)", .ai, .aiAlerts, "套餐 升级"),

        .init("Music Source", .music, .musicPlayback, "spotify apple music youtube 播放器"),
        .init("Show music live activity", .music, .musicPlayback, "播放 实时"),
        .init("Show sneak peek on playback changes", .music, .musicPlayback, "切歌 歌名 预览"),
        .init("Sneak Peek Style", .music, .musicPlayback, "预览 样式"),
        .init("Media inactivity timeout", .music, .musicPlayback, "暂停 超时"),
        .init("Media controls", .music, .musicControls, "按钮 随机 循环 音量 收藏 shuffle repeat"),
        .init("Show lyrics below artist name", .music, .musicControls, "歌词"),
        .init("Colored spectrogram", .music, .musicLook, "频谱 音频条 bars"),
        .init("Player tinting", .music, .musicLook, "着色 颜色"),
        .init("Enable blur effect behind album art", .music, .musicLook, "模糊 光晕 封面"),
        .init("Tilt album art toward the pointer, with a highlight", .music, .musicLook, "倾斜 封面 3d"),
        .init("Slider color", .music, .musicLook, "进度条 颜色"),
        .init("Audio bars", .music, .musicLook, "节奏 频谱 visualizer"),
        .init("Custom vizualizers (Lottie)", .music, .musicLook, "动画 lottie json"),

        .init("Show calendar", .calendar, nil, "日程"),
        .init("Show to-do list", .calendar, nil, "待办 todo 清单 任务 提醒事项 reminders task"),
        .init("Hide completed reminders", .calendar, nil, "提醒事项 完成"),
        .init("Hide all-day events", .calendar, nil, "全天"),
        .init("Auto-scroll to next event", .calendar, nil, "滚动"),
        .init("Always show full event titles", .calendar, nil, "标题"),
        .init("Calendars", .calendar, nil, "选择"),
        .init("Reminders", .calendar, nil, "提醒事项"),

        .init("City", .weather, .weatherPlace, "地点 位置 place"),
        .init("Use current location", .weather, .weatherPlace, "定位"),
        .init("Update every", .weather, .weatherPlace, "刷新 更新"),
        .init("Data source", .weather, .weatherPlace, "open-meteo"),
        .init("Weather alerts", .weather, .weatherAlerts, "预警 提醒 下雨"),
        .init("Heads-up", .weather, .weatherAlerts, "提前"),
        .init("Official alerts", .weather, .weatherAlerts, "官方 预警"),
        .init("Quiet hours", .weather, .weatherAlerts, "勿扰 夜间"),

        .init("Scores tab in the open notch", .sports, nil, "体育 比分 标签 sports tab"),
        .init("Show scores while the notch is closed", .sports, nil, "体育 比分 收起 比赛 sports game closed"),
        .init("Score alerts", .sports, nil, "体育 比分 提醒 进球 得分 终场 sports goal final"),
        .init("Leagues", .sports, nil, "体育 联赛 nba nfl mlb nhl 英超 欧冠 中超 f1 网球 高尔夫 sports soccer football"),
        .init("Your teams", .sports, nil, "体育 主队 球队 顺序 sports follow favourite favorite"),
        .init("ESPN Fantasy account", .sports, nil, "体育 篮球 范特西 登录 退出 账号 联盟 fantasy basketball sign in out login league espn"),
        .init("Scores from", .sports, nil, "体育 比分 数据来源 主要来源 备用 腾讯体育 espn tencent source"),

        .init("Enable shelf", .shelf, nil, "文件 拖放 files"),
        .init("Open shelf by default if items are present", .shelf, nil, "默认"),
        .init("Expanded drag detection area", .shelf, nil, "拖拽 范围"),
        .init("Copy items on drag", .shelf, nil, "复制 拷贝"),
        .init("Remove from shelf after dragging", .shelf, nil, "移除"),
        .init("Quick Share Service", .shelf, nil, "隔空投送 airdrop 分享"),

        .init("Show battery indicator", .battery, .batteryMac, "电量"),
        .init("Show power status notifications", .battery, .batteryMac, "充电 插电"),
        .init("Show battery percentage", .battery, .batteryMac, "百分比"),
        .init("Show power status icons", .battery, .batteryMac, "图标 充电"),
        .init("Your devices", .battery, .batteryDevices, "airpods iphone 耳机 蓝牙 添加"),
        .init("Show when a device connects", .battery, .batteryDevices, "连接 耳机"),
        .init("Low battery warning at", .battery, .batteryDevices, "低电量"),
        .init("Show battery in the open notch", .battery, .batteryDevices, "电量"),

        .init("Replace system HUD", .sound, nil, "hud 音量 亮度 替换"),
        .init("Option key behaviour", .sound, nil, "option 键"),
        .init("HUD style", .sound, nil, "样式 内联"),
        .init("Progress bar style", .sound, nil, "渐变 进度条"),
        .init("Enable glowing effect", .sound, nil, "发光"),
        .init("Tint progress bar with accent color", .sound, nil, "强调色"),
        .init("Show HUD in open notch", .sound, nil, "hud 展开"),

        .init("Phone second screen", .phone, nil, "iphone 副屏 二维码"),
        .init("Phones", .phone, nil, "添加 配对 二维码"),
        .init("Pages", .phone, nil, "页面 时钟 顺序"),
        .init("Rotate pages", .phone, nil, "轮换"),
        .init("Port", .phone, nil, "端口 网络"),

        .init("Interface language", .app, nil, "语言 english 中文"),
        .init("Launch at login", .app, nil, "开机 启动 自启"),
        .init("Show menu bar icon", .app, nil, "菜单栏 图标"),
        .init("Quit app", .app, nil, "退出 关闭"),

        .init("Version", .about, nil, "版本"),
        .init("Automatically check for updates", .about, nil, "更新"),
        .init("Automatically download updates", .about, nil, "更新 下载"),
    ]
}
