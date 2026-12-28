//
//  TodoDebug.swift
//  boringNotch
//
//  kxisland: Debug-only commands for the to-do list, sent like the others (see
//  ClaudeIslandDebugControl): "todo:demo|empty|notasked|denied|nolists" show a
//  made-up list kept in memory, so testing never touches the user's own
//  reminders; "todo:real" goes back. "todo:fail:1|0" makes saving fail,
//  "todo:arrive:<title>" adds one from outside, "todo:mode:calendar|todo",
//  "todo:click:<x>,<y>" clicks in the open notch (points from its window's top
//  left), "todo:type:<text>", "todo:return", "todo:esc", "todo:state" (log).
//

#if DEBUG
import AppKit
import Defaults

@MainActor
private final class DemoTodoStore: TodoStore {
    var access: TodoAccess
    var items: [TodoItem]
    var fails = false

    init(access: TodoAccess = .granted, items: [TodoItem] = []) {
        self.access = access
        self.items = items
    }

    func open() async -> [TodoItem] { items }

    func add(_ title: String) throws -> String {
        if fails { throw TodoError.noList }
        let item = TodoItem(id: UUID().uuidString, title: title, created: Date())
        items.append(item)
        return item.id
    }

    func complete(_ id: String) throws {
        if fails { throw TodoError.notFound }
        items.removeAll { $0.id == id }
    }

    static var sample: [TodoItem] {
        let calendar = Calendar.current, now = Date()
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        let orange = TodoItem.Colour(red: 1, green: 0.62, blue: 0.04), green = TodoItem.Colour(red: 0.19, green: 0.82, blue: 0.35)
        return [
            TodoItem(id: "a", title: "交物理实验报告", due: day(-1), colour: orange),
            TodoItem(id: "b", title: "Renew the library books before they charge a late fee", due: day(-6), colour: green),
            TodoItem(id: "c", title: "买牛奶", due: day(0)),
            TodoItem(id: "d", title: "给牙医打电话", due: calendar.date(bySettingHour: 23, minute: 30, second: 0, of: now), hasTime: true, colour: orange),
            TodoItem(id: "e", title: "整理照片", created: day(-3), colour: green),
            TodoItem(id: "f", title: "Look up flights", created: day(-9)),
            TodoItem(id: "g", title: "下周的事（不该显示）", due: day(7)),
        ]
    }
}

@MainActor
enum TodoDebug {
    private static var demo: DemoTodoStore?

    static func handle(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "demo": use(DemoTodoStore(items: DemoTodoStore.sample))
        case "empty": use(DemoTodoStore())
        case "notasked": use(DemoTodoStore(access: .notAsked))
        case "denied": use(DemoTodoStore(access: .denied))
        case "nolists": use(DemoTodoStore(access: .noLists))
        case "real":
            demo = nil
            TodoModel.shared.debugUse(RemindersTodoStore())
        case "fail": demo?.fails = argument == "1"
        case "arrive":
            demo?.items.append(TodoItem(id: UUID().uuidString, title: argument, created: Date()))
            TodoModel.shared.reload()
        case "mode": if let mode = HomeSideMode(rawValue: argument) { Defaults[.homeSideMode] = mode }
        case "click":
            let point = argument.split(separator: ",").compactMap { Double($0) }
            if point.count == 2 { click(x: point[0], y: point[1]) }
        case "type": argument.forEach { key(String($0), code: 0) }
        case "return": key("\r", code: 36)
        case "esc": key("\u{1b}", code: 53)
        case "state": logState()
        default: break
        }
    }

    private static func use(_ store: DemoTodoStore) {
        demo = store
        TodoModel.shared.debugUse(store)
    }

    private static var window: NSWindow? {
        NSApp.windows.first { $0 is BoringNotchSkyLightWindow && $0.isVisible }
    }

    private static func click(x: Double, y: Double) {
        guard let window else { return }
        let point = NSPoint(x: x, y: window.frame.height - y)
        for (type, delay) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.06)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                window.sendEvent(event)
            }
        }
    }

    /// Only reaches the field when the notch window really has the keyboard.
    private static func key(_ characters: String, code: UInt16) {
        guard let window, window.isKeyWindow else {
            TodoModel.logger.notice("debug key dropped: the notch is not the key window")
            return
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }

    private static func logState() {
        let model = TodoModel.shared
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil"
        // Titles only of the made-up list: the real ones stay out of the log.
        let titles = demo == nil ? "(real)" : model.items.map(\.title).joined(separator: " | ")
        TodoModel.logger.notice("""
        debug state access=\(String(describing: model.access), privacy: .public) loaded=\(model.isLoaded) \
        items=\(model.items.count) ticked=\(model.ticked.count) draft=\(model.draft.count) failed=\(model.saveFailed) \
        key=\(window?.isKeyWindow == true) allows=\(BoringNotchSkyLightWindow.allowsKeyboard) \
        appActive=\(NSApp.isActive) front=\(front, privacy: .public) mode=\(Defaults[.homeSideMode].rawValue, privacy: .public) \
        titles=\(titles, privacy: .public)
        """)
    }
}
#endif
