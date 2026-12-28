//
//  ClaudeDesktopComposer.swift
//  boringNotch
//
//  kxisland: types a message into a Claude desktop app Code session and presses
//  Send, through the Accessibility API, the same way a person would. Approach
//  adapted from Perch (MIT, github.com/asafofer/perch,
//  Sources/Perch/ClaudeComposer.swift), changed for what the desktop app
//  actually shows here (see docs/archive/plans/notch-chat-plan.md): sidebar rows are AXLinks,
//  the labels are localised ("发送" / "Send"), the sidebar may be collapsed.
//
//  Every step is checked and the send is abandoned on any doubt: Send is only
//  pressed when the page URL ends with the target session id, the pane below it
//  shows that session too (the URL can change first), the field holds exactly
//  the text, and the Send button is enabled. Logs steps and reasons,
//  never the message.
//

import AppKit
import ApplicationServices
import os

enum ClaudeSendRoute: String, Sendable {
    case alreadyShown, sidebar, deepLink
}

enum ClaudeSendFailure: String, Error, Sendable {
    case notTrusted, notRunning, noWindow, claudeHidden, windowMinimised, couldNotSwitch, paneNotReady, noComposer
    case sessionRunning, draftStuck, textDidNotLand, sendUnavailable, pressFailed
}

struct ClaudeSendOutcome: Sendable, Equatable {
    let result: ClaudeSendResult
    /// What the user had typed in Claude's message box, when it could not be put back.
    let lostDraft: String?
}

enum ClaudeSendResult: Sendable, Equatable {
    case sent(ClaudeSendRoute)
    /// Send was pressed but the field did not empty: it may or may not have gone.
    case uncertain
    /// Debug only: every check passed; Send was not pressed.
    case dryRun(ClaudeSendRoute)
    case failed(ClaudeSendFailure)
}

final class ClaudeDesktopComposer: @unchecked Sendable {
    static let shared = ClaudeDesktopComposer()
    static let bundleID = "com.anthropic.claudefordesktop"
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    private static let sendLabels = ["发送", "Send"]
    private static let stopLabels = ["停止", "Stop"]
    private static let showSidebarLabels = ["显示侧边栏", "Show sidebar"]
    private static let hideSidebarLabels = ["隐藏侧边栏", "关闭侧边栏", "收起侧边栏", "Hide sidebar", "Close sidebar", "Collapse sidebar"]

    /// One send at a time.
    private let queue = DispatchQueue(label: "kxisland.desktop-composer", qos: .userInitiated)

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static var isClaudeRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Opens the session in the desktop app (brings Claude to the front).
    static func openInClaude(_ localID: String) {
        guard ClaudeDesktopSessionIndex.isValidLocalID(localID),
              let url = URL(string: "claude://code/continue?session=\(localID)") else { return }
        NSWorkspace.shared.open(url)
    }

    func send(_ text: String, to target: ClaudeDesktopSession, allowDeepLink: Bool, dryRun: Bool = false) async -> ClaudeSendOutcome {
        await withCheckedContinuation { continuation in
            queue.async {
                let run = Run(text: text, target: target, allowDeepLink: allowDeepLink)
                run.dryRun = dryRun
                let result = run.perform()
                continuation.resume(returning: ClaudeSendOutcome(result: result, lostDraft: run.lostDraft))
            }
        }
    }

    // MARK: - One send

    private final class Run {
        let text: String
        let target: ClaudeDesktopSession
        let allowDeepLink: Bool
        var expandedSidebar = false
        var unfoldedGroups: [String] = []
        var dryRun = false
        /// The box's draft, taken out and not seen back in it.
        private(set) var lostDraft: String?
        /// The main pane right before the last click that switched sessions.
        private var paneBefore: Pane?
        /// Nothing but the target was opened on the way, so any change since
        /// `paneBefore` is the target appearing.
        private var switchedDirectly = true

        init(text: String, target: ClaudeDesktopSession, allowDeepLink: Bool) {
            self.text = text
            self.target = target
            self.allowDeepLink = allowDeepLink
        }

        func log(_ message: String) {
            ClaudeDesktopComposer.logger.notice("composer: \(message, privacy: .public)")
        }

        func perform() -> ClaudeSendResult {
            log("start target=\(target.localID) titleShared=\(target.titleIsShared) front=\(Self.frontApp())")
            guard ClaudeDesktopSessionIndex.isValidLocalID(target.localID) else { return .failed(.couldNotSwitch) }
            guard AXIsProcessTrusted() else { return .failed(.notTrusted) }
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: ClaudeDesktopComposer.bundleID).first else {
                return .failed(.notRunning)
            }
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 1)
            AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            // A hidden (Cmd-H) or minimised window is not redrawn, so its sidebar
            // cannot be used; a closed window is not offered at all (tested
            // 2026-12-09). Stop before clicking anything.
            if app.isHidden { return .failed(.claudeHidden) }
            // A closed window (red button) stays in the window server, ordered out,
            // and Accessibility no longer offers it. The user accepted a ~0.1 s
            // flash for that case: reopen it, put the previous app back in front
            // at once, send behind it, then close the window again.
            var reopened = false
            if (Self.attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []).isEmpty,
               Self.windowServerState(pid: app.processIdentifier) == .closed {
                reopened = reopenBehind(app, ax: ax)
            }
            guard let page = wait(reopened ? 5 : 3, { Self.page(in: ax) }) else {
                log("no claude.ai page (window on another Space?); \(Self.describeWindows(ax))")
                return .failed(.noWindow)
            }
            defer { if reopened { closeWindow(of: page) } }
            let before = Self.showing(page)
            log("showing \(before ?? "nil")")
            if before != target.localID, Self.isMinimised(page) { return .failed(.windowMinimised) }

            // Switch to the target session.
            var route = ClaudeSendRoute.alreadyShown
            if before != target.localID {
                // The user wants Claude left in the background: the sidebar, even for
                // shared titles (every click is checked against the page URL).
                if switchBySidebar(to: target.localID, title: target.title, cwd: target.cwd, in: page) {
                    route = .sidebar
                } else if allowDeepLink, switchByLink(to: target.localID, in: page) {
                    route = .deepLink
                } else {
                    restore(before, route: .sidebar, page: page)
                    return .failed(.couldNotSwitch)
                }
                guard paneShowsTarget(page) else {
                    restore(before, route: route, page: page)
                    return .failed(.paneNotReady)
                }
            }
            log("route \(route.rawValue) front=\(Self.frontApp())")

            let result = write(in: page, route: route)
            restore(before, route: route, page: page)
            log("done \(String(describing: result)) front=\(Self.frontApp())")
            return result
        }

        /// Reopens Claude's closed window and gives the front back to the app
        /// that had it; true once the window is back.
        private func reopenBehind(_ app: NSRunningApplication, ax: AXUIElement) -> Bool {
            let previous = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication }
            log("window closed; reopening behind \(previous?.bundleIdentifier ?? "?")")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: app.bundleURL ?? Bundle.main.bundleURL, configuration: configuration) { _, _ in }
            let back = wait(3) { (Self.attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []).isEmpty ? nil : true } != nil
            if let previous, previous.bundleIdentifier != ClaudeDesktopComposer.bundleID,
               previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                DispatchQueue.main.sync { _ = previous.activate() }
            }
            log("window back=\(back) front=\(Self.frontApp())")
            pause(0.4)
            return back
        }

        /// Closes the window holding the page (its close button), as we found it.
        private func closeWindow(of page: AXUIElement) {
            guard let window = Self.attr(page, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID(),
                  let close = Self.attr(window as! AXUIElement, kAXCloseButtonAttribute),
                  CFGetTypeID(close) == AXUIElementGetTypeID() else {
                log("could not close the reopened window")
                return
            }
            let pressed = AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString) == .success
            log("closed the reopened window=\(pressed)")
        }

        /// Steps 5–7: draft out, text in, three checks, Send, draft back.
        private func write(in page: AXUIElement, route: ClaudeSendRoute) -> ClaudeSendResult {
            guard let field = wait(2, { Self.composer(in: page) }) else { return .failed(.noComposer) }
            log("buttons before: \(Self.buttonLabels(near: field))")
            // While Claude works the empty box shows Stop, but once there is text
            // the app offers Send and queues the message (seen 2026-12-09).
            let draft = Self.value(field)
            if !Self.trimmed(draft).isEmpty {
                AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, "" as CFString)
                guard wait(1, { Self.trimmed(Self.value(field)).isEmpty ? true : nil }) != nil else {
                    putBack(draft, into: field)
                    return .failed(.draftStuck)
                }
            }
            AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
            let button = wait(1.5) { () -> AXUIElement? in
                guard let b = Self.sendButton(near: field, labels: ClaudeDesktopComposer.sendLabels),
                      Self.attr(b, kAXEnabledAttribute) as? Bool == true else { return nil }
                return b
            }
            let onTarget = Self.showing(page) == target.localID
                && Self.composer(in: page).map { CFEqual($0, field) } == true
            let landed = Self.comparable(Self.value(field)) == Self.comparable(text)
            log("checks onTarget=\(onTarget) landed=\(landed) sendEnabled=\(button != nil) buttons=\(Self.buttonLabels(near: field))")
            guard onTarget, landed, let button else {
                putBack(draft, into: field)
                if !onTarget { return .failed(.couldNotSwitch) }
                if !landed { return .failed(.textDidNotLand) }
                return .failed(Self.isRunning(near: field) ? .sessionRunning : .sendUnavailable)
            }
            if dryRun {
                putBack(draft, into: field)
                return .dryRun(route)
            }
            guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                putBack(draft, into: field)
                return .failed(.pressFailed)
            }
            let cleared = wait(3, { Self.trimmed(Self.value(field)).isEmpty ? true : nil }) != nil
            log("pressed Send; field emptied=\(cleared)")
            if !Self.trimmed(draft).isEmpty { returnDraft(draft, in: page, settled: cleared) }
            return cleared ? .sent(route) : .uncertain
        }

        private func putBack(_ draft: String, into field: AXUIElement) {
            AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, draft as CFString)
            let back = wait(1, { Self.comparable(Self.value(field)) == Self.comparable(draft) ? true : nil }) != nil
            lostDraft = back || Self.trimmed(draft).isEmpty ? nil : draft
            log("draft put back=\(back)")
        }

        /// The draft back after Send was pressed. Only over an empty box or our
        /// own text (the chat copies that when it is unclear whether it went),
        /// never over something typed meanwhile, and only in the target session.
        private func returnDraft(_ draft: String, in page: AXUIElement, settled: Bool) {
            // Not settled: the box may still be emptied by the late send, taking
            // the draft with it, so keep watching for a moment.
            let end = Date().addingTimeInterval(settled ? 0 : 3)
            repeat {
                guard let field = wait(1, { Self.composer(in: page) }), Self.showing(page) == target.localID else {
                    lostDraft = draft
                    break
                }
                let now = Self.comparable(Self.value(field))
                if now == Self.comparable(draft) {
                    lostDraft = nil
                } else if now.isEmpty || now == Self.comparable(text) {
                    putBack(draft, into: field)
                } else {
                    lostDraft = draft
                    break
                }
                if Date() < end { pause(0.2) }
            } while Date() < end
            log("draft returned=\(lostDraft == nil)")
        }

        // MARK: Switching

        /// Clicks sidebar rows titled like the session until the page URL ends
        /// with its id. The floating sidebar folds away after each click, so it
        /// is reopened and the rows looked up again every time. If no row
        /// matches, the session's folder group is unfolded and "show more" pressed.
        private func switchBySidebar(to id: String, title: String, cwd: String?, in page: AXUIElement) -> Bool {
            guard !title.isEmpty else { return false }
            var tried = 0
            var groupSteps = 0
            var scrollSteps = 0
            while tried < 6 {
                openSidebar(page)
                let rows = Self.sessionRows(titled: title, in: page)
                if tried < rows.count {
                    let row = rows[tried]
                    tried += 1
                    let from = Self.showing(page)
                    paneBefore = Self.pane(in: page)
                    switchedDirectly = tried == 1
                    guard AXUIElementPerformAction(row, kAXPressAction as CFString) == .success else { continue }
                    let now = wait(3) { () -> String? in
                        let showing = Self.showing(page)
                        return showing != from ? showing ?? "" : nil
                    }
                    if Self.showing(page) == id { log("sidebar row \(tried - 1) is the target"); return true }
                    log("sidebar row \(tried - 1) opened \(now ?? "nothing new"), not the target")
                    continue
                }
                // The list only holds what has been drawn, and a covered window is not
                // redrawn: scrolling its last row into view makes it add more rows.
                if scrollSteps < 8, scrollFurther(in: page) {
                    scrollSteps += 1
                    continue
                }
                // Still no (more) rows with this title: unfold the folder's group, then "show more".
                guard groupSteps < 4, revealMore(for: cwd, in: page, step: groupSteps) else { break }
                groupSteps += 1
                pause(0.6)
            }
            log("sidebar: target not found after \(tried) rows, \(scrollSteps) scrolls, \(groupSteps) group steps")
            return false
        }

        /// Scrolls the sidebar's last item into view; true if more items appeared.
        private func scrollFurther(in page: AXUIElement) -> Bool {
            openSidebar(page)
            let bar = Self.sidebar(page)
            let items = Self.all(in: bar) { ["AXLink", "AXButton"].contains(Self.role($0)) }
            guard let last = items.last else { return false }
            AXUIElementPerformAction(last, "AXScrollToVisible" as CFString)
            let grown = wait(1.5) { () -> Bool? in
                Self.all(in: Self.sidebar(page)) { ["AXLink", "AXButton"].contains(Self.role($0)) }.count > items.count ? true : nil
            } != nil
            if grown { log("sidebar: scrolled for more rows") }
            return grown
        }

        /// Step 0 unfolds the group (if folded); later steps press its "show more".
        private func revealMore(for cwd: String?, in page: AXUIElement, step: Int) -> Bool {
            openSidebar(page)
            let names = Self.groupNames(for: cwd)
            let bar = Self.sidebar(page)
            if let heading = Self.firstIn(bar, { e in
                Self.role(e) == "AXButton" && Self.attr(e, "AXExpanded") != nil
                    && names.contains { name in Self.title(e) == name || Self.title(e).hasPrefix(name + " · ") }
            }), Self.attr(heading, "AXExpanded") as? Bool == false {
                log("sidebar: unfolding group")
                AXUIElementPerformAction(heading, "AXScrollToVisible" as CFString)
                if AXUIElementPerformAction(heading, kAXPressAction as CFString) == .success {
                    unfoldedGroups.append(Self.title(heading))
                    return true
                }
                return false
            }
            guard let more = Self.firstIn(bar, { e in
                Self.role(e) == "AXButton" && names.contains { name in
                    let label = Self.label(e)
                    return label.hasPrefix("在 \(name) 中再显示") || label.hasPrefix("在 \(name) · ") && label.contains("中再显示")
                        || label.hasPrefix("Show") && label.contains(" in \(name)")
                }
            }) else { return false }
            log("sidebar: show more (step \(step))")
            AXUIElementPerformAction(more, "AXScrollToVisible" as CFString)
            return AXUIElementPerformAction(more, kAXPressAction as CFString) == .success
        }

        private func switchByLink(to id: String, in page: AXUIElement) -> Bool {
            guard ClaudeDesktopSessionIndex.isValidLocalID(id) else { return false }
            // After the sidebar, another session may still be appearing.
            switchedDirectly = paneBefore == nil
            paneBefore = Self.pane(in: page)
            Self.openLink("claude://code/continue?session=\(id)")
            let ok = wait(5, { Self.showing(page) == id ? true : nil }) != nil
            log("deep link showing target=\(ok)")
            return ok
        }

        /// The page URL changes before the pane does, and the old message box is
        /// still there for a moment. Waits until the pane shows the target: a
        /// message of its transcript that was not there before or, when only
        /// the target was opened and the old messages are gone, its title where
        /// another one was, or its title with a new message box.
        private func paneShowsTarget(_ page: AXUIElement) -> Bool {
            let before = paneBefore ?? Pane()
            let transcript = ClaudeTranscriptTail.transcriptURL(sessionID: target.cliSessionID, knownPath: nil)
                .flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
            var checked = before.messageIDs
            let sign = wait(4) { () -> String? in
                guard Self.showing(page) == target.localID else { return nil }
                let now = Self.pane(in: page)
                for id in now.messageIDs where checked.insert(id).inserted {
                    if transcript.range(of: Data("\"uuid\":\"\(id)\"".utf8)) != nil { return "message" }
                }
                guard switchedDirectly, now.messageIDs.isDisjoint(with: before.messageIDs),
                      let title = now.title, title == Self.trimmed(target.title) else { return nil }
                if let old = before.title, old != title { return "title" }
                if let old = before.field, let field = now.field, !CFEqual(old, field) { return "message box" }
                return nil
            }
            log("pane shows target=\(sign != nil) by \(sign ?? "nothing") direct=\(switchedDirectly)")
            return sign != nil
        }

        /// Step 8: back to the session that was showing, the same way we came.
        private func restore(_ before: String?, route: ClaudeSendRoute, page: AXUIElement) {
            defer { collapseSidebarIfWeExpanded(page) }
            guard let before, Self.showing(page) != before else { return }
            switch route {
            case .alreadyShown:
                return
            case .deepLink:
                _ = switchByLink(to: before, in: page)
            case .sidebar:
                guard let previous = ClaudeDesktopSessionIndex.shared.lookupNow(localID: before) else {
                    log("restore skipped: previous session not found")
                    return
                }
                let ok = switchBySidebar(to: before, title: previous.title, cwd: previous.cwd, in: page)
                log("restored by sidebar=\(ok)")
            }
        }

        /// Opens the floating sidebar if it is folded away.
        private func openSidebar(_ page: AXUIElement) {
            guard let toggle = Self.sidebarToggle(page, labels: ClaudeDesktopComposer.showSidebarLabels),
                  Self.attr(toggle, "AXExpanded") as? Bool != true else { return }
            if AXUIElementPerformAction(toggle, kAXPressAction as CFString) == .success {
                expandedSidebar = true
                _ = wait(1.5) { Self.attr(toggle, "AXExpanded") as? Bool == true ? true : nil }
                pause(0.3)
            }
        }

        /// Folds back groups we unfolded, then the sidebar if we opened it.
        private func collapseSidebarIfWeExpanded(_ page: AXUIElement) {
            if !unfoldedGroups.isEmpty {
                openSidebar(page)
                for name in unfoldedGroups {
                    if let heading = Self.firstIn(Self.sidebar(page), { Self.role($0) == "AXButton" && Self.title($0) == name && Self.attr($0, "AXExpanded") as? Bool == true }) {
                        AXUIElementPerformAction(heading, kAXPressAction as CFString)
                    }
                }
                unfoldedGroups = []
                pause(0.3)
            }
            guard expandedSidebar else { return }
            expandedSidebar = false
            if let toggle = Self.sidebarToggle(page, labels: ClaudeDesktopComposer.showSidebarLabels),
               Self.attr(toggle, "AXExpanded") as? Bool == true {
                AXUIElementPerformAction(toggle, kAXPressAction as CFString)
            } else if let hide = Self.sidebarToggle(page, labels: ClaudeDesktopComposer.hideSidebarLabels) {
                AXUIElementPerformAction(hide, kAXPressAction as CFString)
            }
        }

        // MARK: Waiting

        private func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

        private func wait<T>(_ seconds: Double, _ check: () -> T?) -> T? {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                if let value = check() { return value }
                Thread.sleep(forTimeInterval: 0.1)
            } while Date() < end
            return nil
        }

        /// The frontmost app's bundle id, read on the main thread (for the log).
        static func frontApp() -> String {
            DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?" }
        }

        static func openLink(_ string: String) {
            guard let url = URL(string: string) else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            let done = DispatchSemaphore(value: 0)
            NSWorkspace.shared.open(url, configuration: configuration) { _, _ in done.signal() }
            _ = done.wait(timeout: .now() + 3)
        }

        // MARK: Accessibility tree

        static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
        }
        static func string(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
        static func role(_ e: AXUIElement) -> String { string(e, kAXRoleAttribute) }
        static func value(_ e: AXUIElement) -> String { string(e, kAXValueAttribute) }
        static func label(_ e: AXUIElement) -> String { string(e, kAXDescriptionAttribute) }
        static func url(_ e: AXUIElement) -> URL? { attr(e, kAXURLAttribute) as? URL }
        static func classes(_ e: AXUIElement) -> [String] { attr(e, "AXDOMClassList") as? [String] ?? [] }
        static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        /// Text compared without whitespace: the editor turns line breaks into paragraphs.
        static func comparable(_ s: String) -> String { s.filter { !$0.isWhitespace && !$0.isNewline } }

        static func all(in root: AXUIElement, limit: Int = 8000, first: Bool = false, _ matches: (AXUIElement) -> Bool) -> [AXUIElement] {
            var found: [AXUIElement] = [], stack = [root], seen = 0
            while let e = stack.popLast(), seen < limit {
                seen += 1
                if matches(e) { found.append(e); if first { break } }
                stack.append(contentsOf: ((attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []).reversed())
            }
            return found
        }
        static func firstIn(_ root: AXUIElement, limit: Int = 8000, _ matches: (AXUIElement) -> Bool) -> AXUIElement? {
            all(in: root, limit: limit, first: true, matches).first
        }

        static func page(in app: AXUIElement) -> AXUIElement? {
            var windows = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                if let window = attr(app, name), CFGetTypeID(window) == AXUIElementGetTypeID() {
                    windows.append(window as! AXUIElement)
                }
            }
            for window in windows {
                if let page = firstIn(window, limit: 3000, { role($0) == "AXWebArea" && url($0)?.host == "claude.ai" }) {
                    return page
                }
            }
            return nil
        }

        /// For the log when no page is found: what the app shows to Accessibility.
        static func describeWindows(_ app: AXUIElement) -> String {
            var value: AnyObject?
            let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            let windows = (value as? [AXUIElement]) ?? []
            let focused = attr(app, kAXFocusedWindowAttribute) != nil
            let main = attr(app, kAXMainWindowAttribute) != nil
            let details = windows.prefix(4).map { window -> String in
                let areas = all(in: window, limit: 3000) { role($0) == "AXWebArea" }
                let hosts = areas.prefix(3).map { url($0)?.host ?? "nil" }.joined(separator: "/")
                let minimised = attr(window, kAXMinimizedAttribute) as? Bool ?? false
                return "[\(string(window, kAXSubroleAttribute)) min=\(minimised) webAreas=\(areas.count) hosts=\(hosts)]"
            }.joined(separator: " ")
            return "windowsError=\(error.rawValue) windows=\(windows.count) focused=\(focused) main=\(main) \(details)"
        }

        /// The Code session the window shows: the last part of the page URL.
        static func showing(_ page: AXUIElement) -> String? {
            guard let last = url(page)?.lastPathComponent, ClaudeDesktopSessionIndex.isValidLocalID(last) else { return nil }
            return last
        }

        static func title(_ e: AXUIElement) -> String { string(e, kAXTitleAttribute) }

        /// Session rows (links) whose label is the title, maybe followed by a
        /// status such as "运行中" or "未读回复".
        static func sessionRows(titled title: String, in page: AXUIElement) -> [AXUIElement] {
            all(in: sidebar(page)) { e in
                guard role(e) == "AXLink" else { return false }
                let text = label(e)
                return text == title || text.hasPrefix(title + " ")
            }
        }

        /// Sidebar group names a session with this working folder can be under.
        static func groupNames(for cwd: String?) -> [String] {
            guard let cwd, !cwd.isEmpty else { return ["无文件夹", "No folder"] }
            if cwd.contains("/Claude/scratch-workspaces/") { return ["无文件夹", "No folder"] }
            return [(cwd as NSString).lastPathComponent]
        }

        enum WindowServerState { case closed, ordered, none }

        /// Claude's normal windows in the window server: all ordered out means
        /// closed; one ordered in (but not offered by Accessibility) means it is
        /// on another Space. Uses SkyLight's SLSWindowIsOrderedIn (private).
        static func windowServerState(pid: pid_t) -> WindowServerState {
            typealias MainConnection = @convention(c) () -> Int32
            typealias IsOrderedIn = @convention(c) (Int32, Int32, UnsafeMutablePointer<Bool>) -> Int32
            guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
                  let connectionSymbol = dlsym(handle, "SLSMainConnectionID"),
                  let orderedSymbol = dlsym(handle, "SLSWindowIsOrderedIn") else { return .none }
            let connection = unsafeBitCast(connectionSymbol, to: MainConnection.self)()
            let isOrderedIn = unsafeBitCast(orderedSymbol, to: IsOrderedIn.self)
            let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            let mine = all.filter { info in
                guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                      (info[kCGWindowLayer as String] as? Int) == 0,
                      let bounds = info[kCGWindowBounds as String] as? [String: Any],
                      let height = bounds["Height"] as? Double else { return false }
                return height > 200
            }
            guard !mine.isEmpty else { return .none }
            for info in mine {
                guard let number = info[kCGWindowNumber as String] as? Int else { continue }
                var ordered = false
                if isOrderedIn(connection, Int32(number), &ordered) == 0, ordered { return .ordered }
            }
            return .closed
        }

        /// Whether the window holding the page is minimised.
        static func isMinimised(_ page: AXUIElement) -> Bool {
            guard let window = attr(page, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
            return attr(window as! AXUIElement, kAXMinimizedAttribute) as? Bool == true
        }

        static func sidebar(_ page: AXUIElement) -> AXUIElement {
            firstIn(page, limit: 600, { classes($0).contains("dframe-sidebar") }) ?? page
        }

        static func sidebarToggle(_ page: AXUIElement, labels: [String]) -> AXUIElement? {
            firstIn(sidebar(page), limit: 2000, { role($0) == "AXButton" && labels.contains(label($0)) })
        }

        /// What tells one session's pane from another's.
        struct Pane {
            var title: String?
            var field: AXUIElement?
            /// Ids of the messages drawn now; the transcript has the same ones.
            var messageIDs: Set<String> = []
        }

        static func pane(in page: AXUIElement) -> Pane {
            let root = mainPane(in: page)
            var pane = Pane(field: composer(in: page))
            if let bar = firstIn(root, { classes($0).contains("epitaxy-titlebar") }),
               let heading = firstIn(bar, { role($0) == "AXHeading" }) {
                pane.title = trimmed([title(heading), label(heading)].first { !trimmed($0).isEmpty } ?? "")
            }
            for element in all(in: root, { _ in true }) {
                let id = string(element, "AXDOMIdentifier")
                if let range = id.range(of: "[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", options: .regularExpression) {
                    pane.messageIDs.insert(String(id[range]))
                }
            }
            return pane
        }

        static func mainPane(in page: AXUIElement) -> AXUIElement {
            firstIn(page, { classes($0).contains("dframe-pane-primary") }) ?? page
        }

        /// The only ProseMirror text area in the main pane.
        static func composer(in page: AXUIElement) -> AXUIElement? {
            let pane = mainPane(in: page)
            let fields = all(in: pane, { role($0) == "AXTextArea" && classes($0).contains("ProseMirror") })
            return fields.count == 1 ? fields[0] : nil
        }

        static func buttonLabels(near field: AXUIElement) -> [String] {
            var box = field
            for _ in 0..<5 {
                guard let up = attr(box, kAXParentAttribute) else { break }
                box = up as! AXUIElement
            }
            return all(in: box, limit: 300, { role($0) == "AXButton" }).map {
                "\(label($0))\(attr($0, kAXEnabledAttribute) as? Bool == false ? "(off)" : "")"
            }
        }

        /// While Claude works, the Send button's place holds Stop.
        static func isRunning(near field: AXUIElement) -> Bool {
            sendButton(near: field, labels: ClaudeDesktopComposer.stopLabels) != nil
                && sendButton(near: field, labels: ClaudeDesktopComposer.sendLabels) == nil
        }

        /// A button with one of these labels within five levels above the field.
        static func sendButton(near field: AXUIElement, labels: [String]) -> AXUIElement? {
            var box = field
            for _ in 0..<5 {
                guard let up = attr(box, kAXParentAttribute) else { break }
                box = up as! AXUIElement
            }
            return firstIn(box, limit: 300, { role($0) == "AXButton" && labels.contains(label($0)) })
        }
    }
}
