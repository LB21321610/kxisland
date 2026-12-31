//
//  ClaudeIslandDebugControl.swift
//  boringNotch
//
//  kxisland: Debug-only test hook. Lets a local script approve / deny / answer
//  the current Claude request without clicking, so the bridge round trip can be
//  verified automatically. Compiled out of Release builds and inactive unless
//  `defaults write theboringteam.boringnotch kxislandDebugControl -bool YES`.
//
//  Trigger (Swift / ObjC): post the distributed notification
//  "kxisland.debug.resolve" with object = "approve" | "deny" | "answer:<text>",
//  plus "later" (snooze the request card), "popstate" (log popout state) and
//  "quota:reload" (read the Claude usage cache file now) and
//  "quota:set:<key>=<value>" (write a usage-bar setting in-process) and
//  "quota:probe" (read the usage through Claude Code's /usage now; skips the
//  cooldown and the 15-minute limit; logs the result, never the screen) and
//  "quota:refresh" (same as the "Refresh now" button) and
//  "quota:state" (log the account status, backoff and Claude Code read times)
//  and "quota:forecast[:<tool>:<used>:<used 30 min ago>:<reset in min>]" (log,
//  or set, the 5-hour run-out forecast's samples) and "quota:history" (log the
//  quota record and the plan advice), "quota:history:demo:<scenario>" (show a
//  made-up record, memory only; see ClaudeQuotaHistoryDemo) and
//  "quota:history:reset" (back to the real record), "panefilm:<cost|record>:<dir>"
//  (switch the Usage tab's right column and film it, 40 ms a frame), "quota:plannotice:<scenario>"
//  (show the plan suggestion line a demo would give) and "quota:plannotice:clear".
//  Also "settings:<pane>" / "settings:close", "settingsshot:<dir>" (Settings
//  window page by page) and "lang:en" / "lang:zh-Hans" (switch language;
//  relaunches). "snapshot:<dir>" also writes titled windows as titled-N.png.
//  "shelf:on" / "shelf:off" / "shelf:openByDefault=1|0" / "shelf:addtext:<t>" /
//  "shelf:removetext:<t>" / "shelf:state" exercise the shelf-off tab bar fix.
//  "notch:<w>x<h>" (e.g. notch:260x45) overrides the closed notch width / height
//  used for layout, to simulate other screens; "notch:reset" removes it. Both
//  close the notch first; send "open" afterwards.
//  "viz:state" logs the music-bar tap (status, processes, rate, levels);
//  "viz:trace:<seconds>" logs the bar levels 5 times a second;
//  "viz:processes" logs every Core Audio process; "viz:hold:1|0" keeps the
//  tap off (random bars) for comparison.
//  "ax:probe" logs AXIsProcessTrusted() in this process and in the XPC helper,
//  and how many windows the Claude desktop app shows to this process (read
//  only); "ax:prompt" asks for Accessibility through the helper (as Settings).
//  "chat:lookup:<uuid>" logs the desktop session for a Claude Code session id,
//  "chat:tail:<uuid>" the transcript tail (roles and lengths, never the text),
//  "chat:dry:<uuid>|<text>" runs every send step but does not press Send,
//  "chat:send:<uuid>|<text>" sends for real (test sessions only),
//  "chat:select:<uuid>" opens the notch on that conversation.
//  "tabs:state|hide:<tab>|show:<tab>|move:<tab>:<place from 0>|reset|line|remember:1|0"
//  exercise the choice of tabs ("line" clicks the "finished" line).
//  "icons:<devices|mirror|gear|battery>=1|0" switches a header icon.
//  "sports:..." plays saved games and drives the scores (see handleSports, SportsReplay).
//  "fantasy:..." drives the Fantasy page (see handleFantasy).
//  "onboarding" plays the first launch again (settings are only changed by its buttons).
//  "onboarding:tap:<x>,<y>" clicks in that window (points from its top left).
//  "film:<seconds>:<dir>" saves what this app's windows look like, as often as it can;
//  "filmclose:<seconds>:<dir>" only the right end of the closed notch, at 2x.
//  "todo:..." drives the to-do list on the Home tab (see TodoDebug).
//  "buddy:state" logs what the notch buddy is up to; "buddy:act:<name>[,<name>]" plays clips
//  now, "buddy:event:<name>" reports one, "buddy:world:rain,falling,feels=-20,idle=400,…|off"
//  makes up the weather, time and battery, "buddy:look:<x>,<y>" moves the pointer for it
//  (points of its canvas), "buddy:pet:<name>" plays the preview in Settings.
//  "buddy:medals" logs earned medals; "buddy:medals:reset" clears them.
//  "buddy:days:30" makes it the 30th day together (0 forgets all), "buddy:wear:cap,heart" puts pieces on or takes them off.
//  "settingstap:<x>,<y>" clicks in the Settings window, "settingsmove:<x>,<y>" moves the pointer
//  there (points from its top left), "settingsscroll:<x>,<y>,<points>" turns the wheel there, "settingslook:dark|light", "settingsesc" presses Escape in it,
//  "settingsgrab:<file>" saves what it looks like now, "settingsfilm:<seconds>:<dir>" as fast as it can, named by milliseconds.
//  "phone:dump|pair|allow|deny|remove|age:<days>" exercise the phone second screen.
//

#if DEBUG
import AppKit
import Defaults
import Foundation
import OpenIslandCore

@MainActor
enum ClaudeIslandDebugControl {
    static let notificationName = Notification.Name("kxisland.debug.resolve")
    private static var observer: NSObjectProtocol?

    static func installIfEnabled() {
        guard observer == nil,
              UserDefaults.standard.bool(forKey: "kxislandDebugControl") else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName, object: nil, queue: .main
        ) { note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { handle(command) }
        }
        ClaudeIslandModel.logger.notice("Debug control enabled")
    }

    private static func handle(_ command: String) {
        if command.hasPrefix("snapshot:") {
            snapshot(to: String(command.dropFirst("snapshot:".count)))
            return
        }
        if command == "open" || command == "close" {
            let models = ClaudeNotchRegistry.shared.viewModels
            ClaudeIslandModel.logger.notice("debug \(command, privacy: .public) models=\(models.map { $0.screenUUID ?? "nil" }.joined(separator: ","), privacy: .public)")
            if let vm = ClaudeNotchRegistry.shared.selectedViewModel {
                command == "open" ? vm.open() : vm.close()
            }
            return
        }
        if command.hasPrefix("settings:") {
            // settings:<pane> opens Settings on a pane (General, Claude, About, ...);
            // settings:close closes it.
            let pane = String(command.dropFirst("settings:".count))
            if pane == "close" {
                SettingsWindowController.shared.window?.close()
                return
            }
            if pane.hasPrefix("search") {
                NotificationCenter.default.post(name: Notification.Name("kxisland.debugSettingsSearch"),
                                                object: pane == "search!" ? nil : String(pane.dropFirst("search:".count)))
                return
            }
            SettingsWindowController.shared.showWindow()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: Notification.Name("kxisland.selectSettingsTab"), object: pane)
            }
            return
        }
        if command.hasPrefix("settingstap:") {
            tap(String(command.dropFirst("settingstap:".count)), in: SettingsWindowController.shared.window)
            return
        }
        if command.hasPrefix("settingsmove:") {
            move(String(command.dropFirst("settingsmove:".count)), in: SettingsWindowController.shared.window)
            return
        }
        if command.hasPrefix("settingslook:") {
            SettingsWindowController.shared.window?.appearance = NSAppearance(named: command.hasSuffix("dark") ? .darkAqua : .aqua)
            return
        }
        if command.hasPrefix("settingsscroll:") {
            scroll(String(command.dropFirst("settingsscroll:".count)), in: SettingsWindowController.shared.window)
            return
        }
        if command.hasPrefix("settingsfilm:") {
            filmSettings(String(command.dropFirst("settingsfilm:".count)))
            return
        }
        if command == "settingsesc" {
            guard let window = SettingsWindowController.shared.window,
                  let event = NSEvent.keyEvent(
                      with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                      windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                      isARepeat: false, keyCode: 53
                  ) else { return }
            NSApp.postEvent(event, atStart: false)
            return
        }
        if command.hasPrefix("settingsgrab:") {
            guard let window = SettingsWindowController.shared.window, let image = captureOwnWindow(window) else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: String(command.dropFirst("settingsgrab:".count))))
            return
        }
        if command.hasPrefix("settingsshot:") {
            settingsShot(to: String(command.dropFirst("settingsshot:".count)))
            return
        }
        if command.hasPrefix("lang:") {
            // lang:en / lang:zh-Hans switches language (relaunches the app).
            if let language = AppLanguage(rawValue: String(command.dropFirst("lang:".count))) {
                AppLanguage.switchTo(language)
            }
            return
        }
        if command.hasPrefix("tab:") {
            switch command.dropFirst("tab:".count) {
            case "shelf": BoringViewCoordinator.shared.currentView = .shelf
            case "claude": BoringViewCoordinator.shared.currentView = .claude
            case "usage": BoringViewCoordinator.shared.currentView = .usage
            case "weather": BoringViewCoordinator.shared.currentView = .weather
            case "sports": BoringViewCoordinator.shared.currentView = .sports
            case "devices": BoringViewCoordinator.shared.currentView = .devices
            default: BoringViewCoordinator.shared.currentView = .home
            }
            return
        }
        if command.hasPrefix("todo:") {
            TodoDebug.handle(String(command.dropFirst("todo:".count)))
            return
        }
        if command.hasPrefix("tabs:") {
            handleTabs(command.split(separator: ":").dropFirst().map(String.init))
            return
        }
        if command.hasPrefix("icons:") {
            let parts = command.dropFirst("icons:".count).split(separator: "=").map(String.init)
            guard parts.count == 2 else { return }
            let on = parts[1] == "1"
            switch parts[0] {
            case "devices": UserDefaults.standard.set(on, forKey: DeviceBatterySettings.showInHeaderKey)
            case "mirror": Defaults[.showMirror] = on
            case "gear": Defaults[.settingsIconInNotch] = on
            default: Defaults[.showBatteryIndicator] = on
            }
            return
        }
        if command == "handback" {
            // The "Answer in Codex" button of the Codex request being shown.
            let model = ClaudeIslandModel.shared
            if let session = ClaudePopoutController.shared.displayedRequest(in: model.state), let request = session.permissionRequest {
                model.handBack(sessionID: session.id, requestID: request.id)
            }
            return
        }
        if command == "later" {
            let popout = ClaudePopoutController.shared
            if let session = popout.displayedRequest(in: ClaudeIslandModel.shared.state) {
                popout.snoozeRequest(of: session)
            }
            return
        }
        if command == "popstate" {
            let vm = ClaudeNotchRegistry.shared.selectedViewModel
            ClaudeIslandModel.logger.notice("popstate presentation=\(String(describing: ClaudePopoutController.shared.presentation), privacy: .public) notch=\(String(describing: vm?.notchState), privacy: .public) view=\(String(describing: BoringViewCoordinator.shared.currentView), privacy: .public) preventClose=\(SharingStateManager.shared.preventNotchClose, privacy: .public) keyWindow=\(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "nil", privacy: .public) allowsKeyboard=\(BoringNotchSkyLightWindow.allowsKeyboard, privacy: .public) appActive=\(NSApp.isActive, privacy: .public)")
            return
        }
        if command == "dump" {
            dumpWindows()
            return
        }
        if command == "quota:reload" {
            ClaudeQuotaModel.shared.reloadNow(reason: "debug command", userInitiated: false)
            return
        }
        if command == "quota:state" {
            ClaudeQuotaModel.shared.logDebugState()
            return
        }
        if command == "quota:refresh" {
            // Same as the "Refresh now" button.
            ClaudeQuotaModel.shared.reloadNow(reason: "debug refresh", userInitiated: true)
            return
        }
        if command == "quota:probe" {
            let modified = ClaudeQuotaAccountFetcher.credentialsModificationDate()
            ClaudeIslandModel.logger.notice("debug quota:probe keychain modified \(String(describing: modified), privacy: .public)")
            Task {
                let outcome = await ClaudeCodeUsageProbe.shared.read(userInitiated: true)
                ClaudeIslandModel.logger.notice("debug quota:probe \(String(describing: outcome), privacy: .public)")
            }
            return
        }
        if command == "codexhooks:install" || command == "codexhooks:uninstall" || command == "codexhooks:status" {
            // Same as the Codex section's buttons in Settings.
            Task {
                let setup = CodexHookSetup.shared
                if command == "codexhooks:install" { await setup.install() }
                if command == "codexhooks:uninstall" { setup.uninstall() }
                setup.refresh()
                ClaudeIslandModel.logger.notice("debug \(command, privacy: .public) installed=\(setup.isInstalled, privacy: .public) folders=\(setup.installed.count, privacy: .public)/\(setup.directories.count, privacy: .public) message=\(setup.lastMessage ?? "-", privacy: .public) error=\(setup.lastError ?? "-", privacy: .public)")
            }
            return
        }
        if command.hasPrefix("quota:sources:") {
            // quota:sources:demo (fixed answers) / quota:sources:site:<port> (ask
            // tools/dev/quota-tests/server.py) / quota:sources:reset. Memory only.
            // quota:sources:settings and quota:sources:editor[:<id>] show the settings.
            // quota:sources:keychain:<port> saves one source for real, reads it from
            // the pretend site and deletes it again. quota:sources:editor:new:<kind>
            // opens the editor on one type.
            debugQuotaSources(String(command.dropFirst("quota:sources:".count)))
            return
        }
        if command.hasPrefix("quota:page:") {
            // quota:page:<usage|picker|sources>: the Usage tab's page, when the tab is open.
            NotificationCenter.default.post(name: Notification.Name("kxisland.debugUsagePage"), object: String(command.dropFirst("quota:page:".count)))
            return
        }
        if command == "quota:codex" {
            let quota = ClaudeQuotaModel.shared
            let layout = quota.closedLayout
            func text(_ r: ClaudeQuotaReading) -> String {
                "\(r.provider):\(r.label)=\(Int(r.usedPercentage.rounded()))"
            }
            ClaudeIslandModel.logger.notice("debug quota:codex closed=\(QuotaShown.text(quota.closedShown), privacy: .public) tab=\(QuotaShown.text(quota.tabShown), privacy: .public) source=\(quota.codexSource ?? "none", privacy: .public) \(quota.codexSnapshot.map { ClaudeQuotaModel.describe($0) } ?? "nil", privacy: .public) failure=\(String(describing: quota.codexAccountFailure), privacy: .public) left=\(layout.left.map(text).joined(separator: ","), privacy: .public) right=\(layout.right.map(text).joined(separator: ","), privacy: .public)")
            return
        }
        if command.hasPrefix("quota:forecast") {
            // quota:forecast:<claude|codex>:<used now>:<used 30 min ago>:<reset in minutes>
            let parts = command.split(separator: ":").map(String.init)
            if parts.count >= 6, let usedNow = Double(parts[3]), let usedAgo = Double(parts[4]), let resetIn = Double(parts[5]) {
                let now = Date()
                let resetsAt = now.addingTimeInterval(resetIn * 60)
                ClaudeQuotaModel.shared.debugSetSamples(codex: parts[2] == "codex", [
                    ClaudeQuotaSample(time: now.addingTimeInterval(-30 * 60), used: usedAgo, resetsAt: resetsAt),
                    ClaudeQuotaSample(time: now, used: usedNow, resetsAt: resetsAt),
                ])
            }
            let quota = ClaudeQuotaModel.shared
            ClaudeIslandModel.logger.notice("debug quota:forecast claude=\(String(describing: quota.claudeForecast(now: Date())), privacy: .public) samples=\(quota.claudeFiveHourSamples.count, privacy: .public) codex=\(String(describing: quota.codexForecast(now: Date())), privacy: .public) samples=\(quota.codexFiveHourSamples.count, privacy: .public)")
            return
        }
        if command == "quota:history" {
            ClaudeQuotaModel.shared.logHistory()
            return
        }
        if command == "quota:history:reset" {
            ClaudeQuotaModel.shared.debugSetHistoryDemo(nil)
            ClaudeQuotaModel.shared.logHistory()
            return
        }
        if command.hasPrefix("panefilm:") {
            // panefilm:<cost|record>:<dir> switches the Usage tab's right
            // column and captures the notch window as composited on screen
            // (window server, not a redraw) every 40 ms for 1 s, then slower to 2.5 s.
            let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { return }
            paneFilm(to: parts[1], directory: parts[2])
            return
        }
        if command.hasPrefix("quota:plannotice:") {
            // quota:plannotice:<scenario> shows the line the demo's suggestion
            // would give (no mark kept); quota:plannotice:clear forgets the last one.
            let argument = String(command.dropFirst("quota:plannotice:".count))
            if argument == "clear" {
                ClaudeQuotaAlertSettings.lastPlanNotice = nil
            } else if let demo = ClaudeQuotaHistoryDemo.make(argument) {
                let advice = ClaudePlanAdvisor.advise(.init(history: demo.history, plan: demo.plan, extraSpent: nil, now: Date()))
                if let notice = ClaudePlanNotice.notice(for: advice, last: nil, now: Date()) {
                    ClaudeQuotaAlertModel.shared.showPlanNotice(notice.message)
                } else {
                    ClaudeIslandModel.logger.notice("debug quota:plannotice \(argument, privacy: .public) gives no line (\(String(describing: advice.verdict), privacy: .public))")
                }
            }
            ClaudeIslandModel.logger.notice("debug quota:plannotice \(ClaudeQuotaAlertModel.shared.debugState, privacy: .public)")
            return
        }
        if command.hasPrefix("quota:history:demo:") {
            let scenario = String(command.dropFirst("quota:history:demo:".count))
            guard let demo = ClaudeQuotaHistoryDemo.make(scenario) else {
                ClaudeIslandModel.logger.notice("debug quota:history unknown scenario \(scenario, privacy: .public); known: \(ClaudeQuotaHistoryDemo.scenarios.joined(separator: ","), privacy: .public)")
                return
            }
            ClaudeQuotaModel.shared.debugSetHistoryDemo(demo)
            ClaudeQuotaModel.shared.logHistory()
            return
        }
        if command.hasPrefix("quota:alert") {
            handleQuotaAlert(command)
            return
        }
        // kxisland: "completion:demo[:<title>]" queues a made-up "finished" line
        // (the frontmost-app check is skipped).
        if command.hasPrefix("completion:demo") {
            let title = command.split(separator: ":", maxSplits: 2).dropFirst(2).first.map(String.init) ?? "kxisland"
            ClaudeCompletionLineModel.shared.show(ClaudeCompletionNotice(
                sessionID: "debug-completion", title: title, summary: "", lastAssistantMessage: nil,
                workingDirectory: nil, timestamp: Date()
            ))
            return
        }
        if command.hasPrefix("quota:set:") {
            setQuotaPreference(String(command.dropFirst("quota:set:".count)))
            return
        }
        if command.hasPrefix("cost:") {
            handleCost(String(command.dropFirst("cost:".count)))
            return
        }
        if command.hasPrefix("buddy:") {
            NotchBuddyDirector.shared.debug(String(command.dropFirst("buddy:".count)))
            return
        }
        if command.hasPrefix("weather:") {
            handleWeather(String(command.dropFirst("weather:".count)))
            return
        }
        if command.hasPrefix("sports:") {
            handleSports(String(command.dropFirst("sports:".count)))
            return
        }
        if command.hasPrefix("fantasy:") {
            handleFantasy(String(command.dropFirst("fantasy:".count)))
            return
        }
        if command == "onboarding" {
            KxislandOnboarding.shared.show(step: .welcome, on: NSScreen.main)
            return
        }
        if command.hasPrefix("onboarding:tap:") {
            tap(String(command.dropFirst("onboarding:tap:".count)), in: NSApp.windows.first { $0.identifier?.rawValue == "OnboardingWindow" })
            return
        }
        if command.hasPrefix("film:") {
            film(String(command.dropFirst("film:".count)))
            return
        }
        if command.hasPrefix("filmclose:") {
            film(String(command.dropFirst("filmclose:".count)), isClose: true)
            return
        }
        if command.hasPrefix("phone:") {
            handlePhone(String(command.dropFirst("phone:".count)))
            return
        }
        if command == "sessions" {
            dumpSessions()
            return
        }
        if command.hasPrefix("shelf:") {
            handleShelf(String(command.dropFirst("shelf:".count)))
            return
        }
        if command.hasPrefix("notch:") {
            handleNotchSize(String(command.dropFirst("notch:".count)))
            return
        }
        if command.hasPrefix("viz:") {
            handleViz(String(command.dropFirst("viz:".count)))
            return
        }
        if command == "ax:probe" || command == "ax:prompt" {
            axProbe(prompt: command == "ax:prompt")
            return
        }
        if command.hasPrefix("chat:") {
            handleChat(String(command.dropFirst("chat:".count)))
            return
        }
        if command.hasPrefix("devices:") {
            DeviceBatteryProbe.handle(String(command.dropFirst("devices:".count)))
            return
        }
        let model = ClaudeIslandModel.shared
        guard let session = model.activeActionableSession else {
            ClaudeIslandModel.logger.notice("debug \(command, privacy: .public): no actionable session")
            return
        }
        ClaudeIslandModel.logger.notice("debug \(command, privacy: .public) session=\(session.id, privacy: .public)")
        if command == "approve" {
            model.approve(sessionID: session.id)
        } else if command == "approvealways" { // kxisland: the card's "don't ask again" button
            model.approveAlways(sessionID: session.id)
        } else if command == "deny" {
            model.deny(sessionID: session.id)
        } else if command.hasPrefix("answer:") {
            let text = String(command.dropFirst("answer:".count))
            model.answer(sessionID: session.id, response: ClaudeQuestionAnswerBuilder.response(for: session, choosing: text))
        }
    }

    /// Renders every visible window of this app into `<dir>/window-<n>.png`.
    /// CGWindowListCreateImage is unavailable in the current SDK but still works
    /// for this process's own windows (no screen-recording permission needed).
    private static func captureOwnWindow(_ window: NSWindow) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        // optionIncludingWindow = 8; boundsIgnoreFraming | bestResolution = 9
        return create(.null, 8, UInt32(window.windowNumber), 9)?.takeRetainedValue()
    }

    /// `settingsmove:<x>,<y>`: the pointer over the window, without moving the real one.
    private static func move(_ argument: String, in window: NSWindow?) {
        let parts = argument.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, let window,
              let event = NSEvent.mouseEvent(
                  with: .mouseMoved, location: NSPoint(x: parts[0], y: window.frame.height - parts[1]), modifierFlags: [],
                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                  eventNumber: 0, clickCount: 0, pressure: 0
              ) else { return }
        window.contentView?.mouseMoved(with: event)
    }

    /// `settingsscroll:<x>,<y>,<points>`: the wheel goes to whichever view the window finds there.
    private static func scroll(_ argument: String, in window: NSWindow?) {
        let parts = argument.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 3, let window,
              let view = window.contentView?.superview?.hitTest(NSPoint(x: parts[0], y: window.frame.height - parts[1])),
              let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(parts[2]), wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else { return }
        ClaudeIslandModel.logger.notice("debug scroll on \(String(describing: type(of: view)).prefix(60), privacy: .public)")
        view.scrollWheel(with: event)
    }

    /// `settingsfilm:<seconds>:<dir>`
    private static func filmSettings(_ argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let seconds = Double(parts[0]), let window = SettingsWindowController.shared.window else { return }
        let directory = URL(fileURLWithPath: parts[1])
        let start = Date()
        Task { @MainActor in
            while Date().timeIntervalSince(start) < seconds {
                let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                if let image = captureOwnWindow(window) {
                    Task.detached {
                        try? NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.95])?
                            .write(to: directory.appendingPathComponent(String(format: "%05d.jpg", elapsed)))
                    }
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// `onboarding:tap:<x>,<y>`, `settingstap:<x>,<y>`: a real click, through the window's own hit testing.
    private static func tap(_ argument: String, in window: NSWindow?) {
        let parts = argument.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2,
              let window, window.isVisible else {
            ClaudeIslandModel.logger.notice("debug tap: no window")
            return
        }
        let point = NSPoint(x: parts[0], y: window.frame.height - parts[1])
        var hit = window.contentView?.superview?.hitTest(point)
        var path: [String] = []
        while let view = hit, path.count < 6 { path.append(String(describing: type(of: view)).prefix(60) + ""); hit = view.superview }
        ClaudeIslandModel.logger.notice("debug tap \(argument, privacy: .public) on \(path.joined(separator: " < "), privacy: .public)")
        for (type, delay) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.08)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { return }
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    /// `film:<seconds>:<dir>`: the top middle of the main screen, this app's
    /// windows only (so no screen-recording permission), named by milliseconds.
    private static func film(_ argument: String, isClose: Bool = false) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let seconds = Double(parts[0]), let screen = NSScreen.main else { return }
        typealias CreateImage = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImageFromArray") else { return }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        let area = isClose ? CGRect(x: screen.frame.midX + 60, y: 0, width: 220, height: 110)
            : CGRect(x: screen.frame.midX - 350, y: 0, width: 700, height: screen.frame.height)
        let resolution: UInt32 = isClose ? 8 : 16 // best, or 1x
        let directory = URL(fileURLWithPath: parts[1])
        let start = Date()
        Task { @MainActor in
            while Date().timeIntervalSince(start) < seconds {
                let numbers = NSApp.windows.filter { $0.isVisible && $0.occlusionState.contains(.visible) }.map(\.windowNumber)
                var seen = Set<Int>()
                let ids = numbers.filter { $0 > 0 && seen.insert($0).inserted }
                let list = CFArrayCreateMutable(nil, ids.count, nil)
                ids.forEach { CFArrayAppendValue(list, UnsafeRawPointer(bitPattern: UInt($0))) }
                let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                await Task.detached {
                    guard let image = create(area, list!, resolution)?.takeRetainedValue() else { return }
                    let url = directory.appendingPathComponent(String(format: "%05d.png", elapsed))
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }.value
            }
            ClaudeIslandModel.logger.notice("film done")
        }
    }

    /// `settingsshot:<dir>` captures the Settings window page by page, scrolling
    /// the detail pane, as page-0.png, page-1.png, ...
    private static func handleTabs(_ parts: [String]) {
        let model = NotchTabsModel.shared
        let tab = parts.dropFirst().first.flatMap(NotchTab.init(rawValue:))
        switch parts.first {
        case "hide": if let tab { model.setShown(tab, false) }
        case "show": if let tab { model.setShown(tab, true) }
        case "move": if let tab, let index = parts.last.flatMap(Int.init) { model.move(tab, to: index) }
        case "reset": [NotchTabSettings.orderKey, NotchTabSettings.hiddenKey, NotchTabSettings.shownKey].forEach(UserDefaults.standard.removeObject(forKey:))
        case "remember": BoringViewCoordinator.shared.openLastTabByDefault = parts.last == "1"
        case "line": if let vm = ClaudeNotchRegistry.shared.selectedViewModel { ClaudeCompletionLineModel.shared.open(in: vm) }
        default: break
        }
        let notch = ClaudeNotchRegistry.shared.selectedViewModel?.notchState
        ClaudeIslandModel.logger.notice("tabs: state visible=\(model.layout.visible.map(\.rawValue).joined(separator: ","), privacy: .public) order=\(model.layout.orderText, privacy: .public) hidden=\(model.layout.hiddenText, privacy: .public) view=\(String(describing: BoringViewCoordinator.shared.currentView), privacy: .public) notch=\(String(describing: notch), privacy: .public) weatherUsed=\(WeatherSettings.isUsed, privacy: .public)")
    }

    private static func settingsShot(to directory: String) {
        guard let window = SettingsWindowController.shared.window, window.isVisible,
              let content = window.contentView else { return }
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
        }
        // The detail pane is the widest scroll view.
        guard let scroll = scrollViews(in: content).max(by: { $0.frame.width < $1.frame.width }),
              let document = scroll.documentView else { return }
        let visible = scroll.contentView.bounds.height
        let total = document.frame.height
        var page = 0
        var offset: CGFloat = 0
        func capture() {
            let y = document.isFlipped ? offset : max(0, total - visible - offset)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if let image = captureOwnWindow(window) {
                    let url = URL(fileURLWithPath: directory).appendingPathComponent("page-\(page).png")
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }
                page += 1
                offset += visible * 0.85
                if offset < total - visible * 0.15, page < 12 {
                    capture()
                } else {
                    ClaudeIslandModel.logger.notice("settingsshot \(directory, privacy: .public) pages=\(page, privacy: .public)")
                }
            }
        }
        capture()
    }

    private static func paneFilm(to pane: String, directory: String) {
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 300 && !$0.styleMask.contains(.titled) }
        UserDefaults.standard.set(pane, forKey: ClaudeUsageRightPane.key)
        let start = Date()
        // 40 ms apart for 1 s, then every 250 ms up to 2.5 s.
        for frame in 0..<31 {
            let delay = frame < 25 ? Double(frame) * 0.04 : 1 + Double(frame - 24) * 0.25
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                for window in windows {
                    guard let image = captureOwnWindow(window) else { continue }
                    let url = URL(fileURLWithPath: directory)
                        .appendingPathComponent(String(format: "film-%d-%02d-%04dms.png", window.windowNumber, frame, elapsed))
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
        ClaudeIslandModel.logger.notice("panefilm \(pane, privacy: .public) windows=\(windows.count, privacy: .public)")
    }

    private static func snapshot(to directory: String) {
        for (index, window) in NSApp.windows.enumerated() where window.isVisible && window.styleMask.contains(.titled) {
            guard let image = captureOwnWindow(window) else { continue }
            let rep = NSBitmapImageRep(cgImage: image)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("titled-\(index).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            ClaudeIslandModel.logger.notice("snapshot \(url.path, privacy: .public) (window capture)")
        }
        // Popovers draw on a material that `cacheDisplay` leaves out: captured as windows too.
        for (index, window) in NSApp.windows.enumerated() where window.isVisible && String(describing: type(of: window)).contains("Popover") {
            guard let image = captureOwnWindow(window) else { continue }
            let url = URL(fileURLWithPath: directory).appendingPathComponent("popover-\(index).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            ClaudeIslandModel.logger.notice("snapshot \(url.path, privacy: .public) (popover capture)")
        }
        for (index, window) in NSApp.windows.enumerated() where window.isVisible {
            guard let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("window-\(index).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            ClaudeIslandModel.logger.notice("snapshot \(url.path, privacy: .public) frame=\(NSStringFromRect(window.frame), privacy: .public) level=\(window.level.rawValue, privacy: .public)")
        }
    }

    /// viz:state / viz:trace:<seconds> / viz:processes / viz:hold:1|0 (music bars).
    private static func handleViz(_ argument: String) {
        let controller = MusicRhythmController.shared
        if argument == "state" {
            controller.logState()
        } else if argument.hasPrefix("trace:"), let seconds = Double(argument.dropFirst("trace:".count)) {
            controller.trace(seconds: seconds)
        } else if argument == "processes" {
            controller.logProcesses()
        } else if argument == "hold:1" || argument == "hold:0" {
            controller.setDebugHold(argument == "hold:1")
        } else {
            ClaudeIslandModel.logger.notice("debug viz: unknown \(argument, privacy: .public)")
        }
    }

    /// shelf:on / shelf:off (Enable shelf), shelf:openByDefault=1|0,
    /// shelf:addtext:<text> / shelf:removetext:<text> (a test text item),
    /// shelf:state (log tab, notch state and shelf settings). Writes go through
    /// Defaults in-process, same as the Settings toggles.
    private static func handleShelf(_ argument: String) {
        let shelf = ShelfStateViewModel.shared
        if argument == "on" || argument == "off" {
            Defaults[.boringShelf] = argument == "on"
        } else if argument.hasPrefix("openByDefault=") {
            Defaults[.openShelfByDefault] = argument.hasSuffix("=1")
        } else if argument.hasPrefix("addtext:") {
            shelf.add([ShelfItem(kind: .text(string: String(argument.dropFirst("addtext:".count))))])
        } else if argument.hasPrefix("removetext:") {
            let text = String(argument.dropFirst("removetext:".count))
            for item in shelf.items {
                if case .text(let string) = item.kind, string == text { shelf.remove(item) }
            }
        } else if argument != "state" {
            ClaudeIslandModel.logger.notice("debug shelf: unknown \(argument, privacy: .public)")
            return
        }
        let vm = ClaudeNotchRegistry.shared.selectedViewModel
        ClaudeIslandModel.logger.notice("shelfstate after=\(argument, privacy: .public) boringShelf=\(Defaults[.boringShelf], privacy: .public) openShelfByDefault=\(Defaults[.openShelfByDefault], privacy: .public) openLastTab=\(BoringViewCoordinator.shared.openLastTabByDefault, privacy: .public) items=\(shelf.items.count, privacy: .public) view=\(String(describing: BoringViewCoordinator.shared.currentView), privacy: .public) notch=\(String(describing: vm?.notchState), privacy: .public)")
    }

    private static func debugQuotaSources(_ argument: String) {
        let model = QuotaSourceModel.shared
        let now = Date()
        typealias Demo = (source: QuotaSource, snapshot: QuotaSourceSnapshot?, error: QuotaSourceError?)
        if argument == "settings" {
            SettingsWindowController.shared.showWindow()
            SettingsNavigator.shared.go(to: .ai, sub: .aiUsage, row: "Add an AI service")
            return
        }
        if argument.hasPrefix("editor") {
            NotificationCenter.default.post(name: Notification.Name("kxisland.debugQuotaSourceEditor"), object: argument.split(separator: ":").dropFirst().first.map(String.init),
                                            userInfo: ["kind": argument.split(separator: ":").dropFirst(2).first.map(String.init) ?? ""])
            return
        }
        if argument.hasPrefix("keychain:") {
            let source = QuotaSource(id: "debug-keychain", kind: .relay, name: "debug", address: "http://127.0.0.1:\(argument.dropFirst("keychain:".count))/newapi")
            Task { @MainActor in
                let saved = await model.save(source, key: "sk-test")
                try? await Task.sleep(for: .seconds(2))
                let answer = model.snapshots[source.id].map(QuotaSourceText.summary) ?? model.errors[source.id].map(QuotaSourceText.error) ?? "none"
                let stored = await QuotaSourceKeychain.load(allowPrompt: false)?.keys.sorted() ?? ["unreadable"]
                let plain = UserDefaults.standard.data(forKey: QuotaSourceSettings.sourcesKey).map { String(decoding: $0, as: UTF8.self).contains("sk-test") } ?? false
                let removed = await model.remove(source)
                let left = await QuotaSourceKeychain.load(allowPrompt: false)?.count ?? -1
                ClaudeIslandModel.logger.notice("debug quota:sources:keychain saved=\(saved, privacy: .public) answer=\(answer, privacy: .public) stored=\(stored, privacy: .public) keyInSettings=\(plain, privacy: .public) removed=\(removed, privacy: .public) keysLeft=\(left, privacy: .public) listLeft=\(QuotaSourceSettings.load().count, privacy: .public)")
            }
            return
        }
        if argument == "reset" {
            model.debugDemo(nil)
        } else if argument == "demo" {
            let usd = QuotaUnit.currency("USD"), cny = QuotaUnit.currency("CNY")
            let demo: [Demo] = [
                (QuotaSource(id: "demo-relay", kind: .relay, name: "api.example.com", lowBalance: 5),
                 QuotaSourceSnapshot(balances: [.init(scope: .account, remaining: 36.52, used: 120.4, unit: usd),
                                                .init(scope: .key, remaining: 8, used: 2, total: 10, unit: usd)], backend: .newAPI, fetchedAt: now), nil),
                (QuotaSource(id: "demo-deepseek", kind: .deepSeek, name: "DeepSeek", lowBalances: ["CNY": 10]),
                 QuotaSourceSnapshot(balances: [.init(scope: .account, remaining: 5, unit: usd),
                                                .init(scope: .account, remaining: 3.27, unit: cny)], fetchedAt: now), nil),
                (QuotaSource(id: "demo-glm", kind: .zhipuCN, name: "GLM"),
                 QuotaSourceSnapshot(windows: [.init(minutes: 300, usedPercentage: 42, resetsAt: now.addingTimeInterval(7_000)),
                                               .init(minutes: 10_080, usedPercentage: 81, resetsAt: now.addingTimeInterval(300_000))], plan: "pro", fetchedAt: now), nil),
                (QuotaSource(id: "demo-unlimited", kind: .relay, name: "relay two"),
                 QuotaSourceSnapshot(balances: [.init(scope: .key, used: 14.2, unit: usd, isUnlimited: true)], backend: .oneAPI, fetchedAt: now), nil),
                (QuotaSource(id: "demo-error", kind: .openRouter, name: "OpenRouter"), nil, .unauthorized),
            ]
            model.debugDemo(demo)
        } else if argument == "demo2" {
            // The services added later: plans, credits, spending, a key without a balance.
            let usd = QuotaUnit.currency("USD")
            let demo: [Demo] = [
                (QuotaSource(id: "demo-gemini", kind: .antigravity, name: "Gemini"),
                 QuotaSourceSnapshot(windows: [.init(minutes: 300, usedPercentage: 35, resetsAt: now.addingTimeInterval(7_000), pool: "Gemini"),
                                               .init(minutes: 10_080, usedPercentage: 61, resetsAt: now.addingTimeInterval(300_000), pool: "Gemini"),
                                               .init(minutes: 300, usedPercentage: 0, pool: "Claude/GPT")], fetchedAt: now), nil),
                (QuotaSource(id: "demo-grok", kind: .grokCLI, name: "Grok"),
                 QuotaSourceSnapshot(windows: [.init(minutes: 10_080, usedPercentage: 30, resetsAt: now.addingTimeInterval(200_000))], plan: "SuperGrok", fetchedAt: now), nil),
                (QuotaSource(id: "demo-mimo", kind: .miMoPlanCN, name: "MiMo"),
                 QuotaSourceSnapshot(windows: [.init(minutes: 43_200, usedPercentage: 15, resetsAt: now.addingTimeInterval(1_500_000), isPeriod: true,
                                                     credits: .init(remaining: 8_500_000, total: 10_000_000))], plan: "pro", fetchedAt: now), nil),
                (QuotaSource(id: "demo-mimoapi", kind: .miMoAPI, name: "MiMo API", lowBalance: 10),
                 QuotaSourceSnapshot(balances: [.init(scope: .account, remaining: 88.5, unit: .currency("CNY"))], fetchedAt: now), nil),
                (QuotaSource(id: "demo-openai", kind: .openAI, name: "OpenAI API", options: .init(budget: 50)),
                 QuotaSourceSnapshot(balances: [.init(scope: .account, used: 12.3, unit: usd, isMonthSpend: true)], fetchedAt: now).applying(budget: 50), nil),
                (QuotaSource(id: "demo-claude", kind: .anthropic, name: "Claude API"),
                 QuotaSourceSnapshot(balances: [.init(scope: .account, used: 3.21, unit: usd, isMonthSpend: true)], fetchedAt: now), nil),
                (QuotaSource(id: "demo-geminikey", kind: .geminiAPI, name: "Gemini API"), QuotaSourceSnapshot(isKeyOnly: true, fetchedAt: now), nil),
                (QuotaSource(id: "demo-custom", kind: .custom, name: "api.example.com", address: "https://api.example.com/v1/balance",
                             options: .init(remainingPath: "data.balance", currency: "USD")), nil, .noField),
            ]
            model.debugDemo(demo)
        } else if argument.hasPrefix("site:") {
            let port = argument.dropFirst("site:".count)
            let demo: [Demo] = ["newapi", "oneapi", "sub2api", "busy", "elsewhere"].map {
                (QuotaSource(id: "site-\($0)", kind: .relay, name: $0, address: "http://127.0.0.1:\(port)/\($0)"), nil, nil)
            }
            model.debugDemo(demo)
        }
        let layout = ClaudeQuotaModel.shared.closedLayout
        func text(_ readings: [ClaudeQuotaReading]) -> String { readings.map { $0.balance?.text ?? $0.label }.joined(separator: ",") }
        ClaudeIslandModel.logger.notice("debug quota:sources count=\(model.sources.count, privacy: .public) answers=\(model.sources.map { source in "\(source.name)=" + (model.snapshots[source.id].map(QuotaSourceText.summary) ?? model.errors[source.id].map(QuotaSourceText.error) ?? "none") }.joined(separator: "; "), privacy: .public) left=\(text(layout.left), privacy: .public) right=\(text(layout.right), privacy: .public)")
    }

    /// Usage alerts: `quota:alertstate` (log settings, marks, queue),
    /// `quota:alertclear` (forget the marks), `quota:alertsound` (play the sound),
    /// `quota:alertshow:<low|critical|exhausted|reset>:<claude|codex>:<minutes>` (show without marks),
    /// `quota:alerteval:<claude|codex>:<minutes>:<used>[:<reset in minutes>]`
    /// (run the real check on one fake fresh window; reset defaults to 120).
    private static func handleQuotaAlert(_ command: String) {
        let alerts = ClaudeQuotaAlertModel.shared
        let parts = command.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        func reading(_ provider: String, _ minutes: String, used: Double, resetIn: Double) -> ClaudeQuotaReading? {
            guard let minutes = Int(minutes) else { return nil }
            return ClaudeQuotaReading(
                kind: .init(windowMinutes: minutes),
                usedPercentage: used,
                resetsAt: Date().addingTimeInterval(resetIn * 60),
                provider: provider == "codex" ? .codex : .claude,
                cachedAt: Date()
            )
        }
        switch parts.count > 1 ? parts[1] : "" {
        case "alertclear":
            alerts.debugClearMarks()
        case "alertsound":
            alerts.playSound()
        case "alertshow" where parts.count >= 5:
            let level = ClaudeQuotaAlert.Level(rawValue: parts[2]) ?? .low
            let used: Double = level == .exhausted ? 100 : level == .critical ? 96 : 82
            if let reading = reading(parts[3], parts[4], used: used, resetIn: 133) {
                alerts.debugShow(level, reading: reading)
            }
        case "alerteval" where parts.count >= 5:
            let resetIn = parts.count >= 6 ? Double(parts[5]) ?? 120 : 120
            if let used = Double(parts[4]), let reading = reading(parts[2], parts[3], used: used, resetIn: resetIn) {
                alerts.evaluate([reading])
            }
        default:
            break
        }
        ClaudeIslandModel.logger.notice("debug \(command, privacy: .public) alertstate \(alerts.debugState, privacy: .public)")
    }

    /// `quota:set:<key>=<value>` writes one usage-bar setting in-process, the same
    /// way the Settings window does. Value "true"/"false", a number, or a string;
    /// no value removes the key.
    private static func setQuotaPreference(_ assignment: String) {
        let allowed = [ClaudeQuotaSettings.enabledKey, ClaudeQuotaSettings.windowKey,
                       ClaudeQuotaSettings.paletteKey, ClaudeQuotaSettings.refreshSecondsKey,
                       ClaudeQuotaSettings.valueKey, ClaudeQuotaSettings.useAccountKey,
                       ClaudeQuotaSettings.showWhenIdleKey, ClaudeQuotaSettings.useClaudeCodeKey,
                       ClaudeQuotaSettings.legacyAutoRenewKey,
                       QuotaPlace.closedNotch.key, QuotaPlace.usageTab.key,
                       ClaudeQuotaSettings.useCodexAccountKey, ClaudeQuotaSettings.planKey,
                       ClaudeUsageRightPane.key, ClaudeQuotaAlertSettings.planNoticeKey,
                       ClaudeQuotaAlertSettings.lowEnabledKey, ClaudeQuotaAlertSettings.exhaustedSoundKey,
                       ClaudeQuotaAlertSettings.criticalEnabledKey, ClaudeQuotaAlertSettings.resetNoticeKey,
                       ClaudeCodeUsageProbe.debugClaudePathKey, ClaudeQuotaSettings.debugTokenExpiredKey,
                       ClaudeQuotaSettings.debugRateLimitedKey, ClaudeQuotaSettings.debugSecurityToolFailsKey,
                       ClaudeQuotaSettings.styleKey, ClaudeCompletionSettings.styleKey,
                       ClaudePopoutSettings.completionEnabledKey]
            + WeatherAlertSettings.allKeys + SportsSettings.allKeys + PhoneCompanionSettings.allKeys + [PhoneCompanionModel.debugDryRunKey]
        let parts = assignment.split(separator: "=", maxSplits: 1).map(String.init)
        guard let key = parts.first, allowed.contains(key) else {
            ClaudeIslandModel.logger.notice("debug quota:set refused \(assignment, privacy: .public)")
            return
        }
        let defaults = UserDefaults.standard
        if parts.count < 2 || parts[1].isEmpty {
            defaults.removeObject(forKey: key)
        } else if parts[1] == "true" || parts[1] == "false" {
            defaults.set(parts[1] == "true", forKey: key)
        } else if let number = Int(parts[1]) {
            defaults.set(number, forKey: key)
        } else {
            defaults.set(parts[1], forKey: key)
        }
        ClaudeIslandModel.logger.notice("debug quota:set \(assignment, privacy: .public)")
    }

    /// `cost:root:<dir>` scans <dir> instead of ~/.claude/projects (own,
    /// fresh cache; `cost:root:` goes back), `cost:scan`, `cost:dump` (summary
    /// and, for few rows, each row in the log), `cost:priceurl:<url>` (models.dev
    /// URL; empty restores it), `cost:pricerefresh` (fetch prices now) and
    /// `cost:priceload` (re-read the price cache file).
    private static func handleCost(_ command: String) {
        let model = ClaudeCostModel.shared
        if command.hasPrefix("root:") {
            let path = String(command.dropFirst("root:".count))
            model.debugSetRoot(path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true))
        } else if command == "scan" {
            model.scan(reason: "debug command")
        } else if command == "dump" {
            model.debugDump()
        } else if command.hasPrefix("priceurl:") {
            let url = String(command.dropFirst("priceurl:".count))
            if url.isEmpty {
                UserDefaults.standard.removeObject(forKey: ModelsDevCatalogCache.debugURLKey)
            } else {
                UserDefaults.standard.set(url, forKey: ModelsDevCatalogCache.debugURLKey)
            }
            ClaudeIslandModel.logger.notice("cost: price url \(url.isEmpty ? "default" : url, privacy: .public)")
        } else if command == "pricerefresh" {
            ModelsDevCatalogCache.shared.refreshIfNeeded(force: true)
        } else if command == "priceload" {
            ModelsDevCatalogCache.shared.reloadFromDisk()
        } else {
            ClaudeIslandModel.logger.notice("debug cost: unknown \(command, privacy: .public)")
        }
    }

    /// `weather:refresh` (ignores the one-minute gap), `weather:press` (as the
    /// refresh button), `weather:wake` (posts a wake notification), `weather:dump`,
    /// `weather:city:<name>` (first search result; empty clears the city),
    /// `weather:search:<text>` (types into the Settings search field),
    /// `weather:location:on|off` (the setting only, no permission request),
    /// `weather:interval:<minutes>` (update interval, as the Settings picker),
    /// `weather:fixture:<file>` (Open-Meteo JSON instead of the network; empty
    /// goes back), `weather:url:<url>` (forecast URL; empty restores it) and
    /// `weather:age:<minutes>` (move the fetch time back).
    private static func handleWeather(_ command: String) {
        let model = WeatherModel.shared
        if command.hasPrefix("alerts:") {
            handleWeatherAlerts(String(command.dropFirst("alerts:".count)))
            return
        }
        if command == "refresh" {
            model.refresh(reason: "debug command", trigger: .forced)
        } else if command == "press" {
            // Same path as the tab's refresh button (one-minute gap applies).
            model.refresh(reason: "refresh button", trigger: .user)
        } else if command == "wake" {
            // In-process wake notification (tests the observer, not real sleep).
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        } else if command == "dump" {
            model.debugDump()
        } else if command.hasPrefix("city:") {
            let name = String(command.dropFirst("city:".count))
            guard !name.isEmpty else {
                WeatherSettings.setCity(nil)
                return
            }
            Task { @MainActor in
                let language = AppLanguage.current == .chinese ? "zh" : "en"
                switch await WeatherClient.search(name, language: language) {
                case let .success(places):
                    ClaudeIslandModel.logger.notice("weather: search \(name, privacy: .public) -> \(places.map(\.fullName).joined(separator: " | "), privacy: .public)")
                    if let first = places.first { WeatherSettings.setCity(first) }
                case let .failure(error):
                    ClaudeIslandModel.logger.notice("weather: search failed \(error.localizedDescription, privacy: .public)")
                }
            }
        } else if command.hasPrefix("interval:"), let minutes = Int(command.dropFirst("interval:".count)) {
            UserDefaults.standard.set(minutes, forKey: WeatherSettings.refreshMinutesKey)
        } else if command == "location:on" || command == "location:off" {
            // Writes the setting only: unlike the Settings toggle, never asks for permission.
            UserDefaults.standard.set(command == "location:on", forKey: WeatherSettings.useLocationKey)
        } else if command.hasPrefix("search:") {
            NotificationCenter.default.post(name: Notification.Name("kxisland.debugWeatherSearch"),
                                            object: String(command.dropFirst("search:".count)))
        } else if command.hasPrefix("fixture:") {
            let path = String(command.dropFirst("fixture:".count))
            model.debugFixture = path.isEmpty ? nil : URL(fileURLWithPath: path)
            ClaudeIslandModel.logger.notice("weather: fixture \(path.isEmpty ? "off" : path, privacy: .public)")
            model.refresh(reason: "debug fixture", trigger: .forced)
        } else if command.hasPrefix("url:") {
            let url = String(command.dropFirst("url:".count))
            if url.isEmpty {
                UserDefaults.standard.removeObject(forKey: WeatherClient.debugURLKey)
            } else {
                UserDefaults.standard.set(url, forKey: WeatherClient.debugURLKey)
            }
            ClaudeIslandModel.logger.notice("weather: url \(url.isEmpty ? "default" : url, privacy: .public)")
        } else if command.hasPrefix("age:"), let minutes = Int(command.dropFirst("age:".count)) {
            model.debugSetAge(minutes: minutes)
        } else {
            ClaudeIslandModel.logger.notice("debug weather: unknown \(command, privacy: .public)")
        }
    }

    /// `sports:dump`, `sports:leagues:<ids>` (comma-separated; empty clears),
    /// `sports:follow:<league>|<team id>|<abbreviation>|<name>`, `sports:unfollow`
    /// (all), `sports:toggle:<game id>` (the "Show in notch" button),
    /// `sports:open:<game id>` (its detail; empty goes back), `sports:tap:<game id>`
    /// (clicks its card as the Scores tab does), `sports:refresh`,
    /// `sports:sleep` / `sports:wake`, `sports:music:on|off` (pretend music plays), `sports:line` (click the line under the
    /// camera), `sports:news:<start|score|period|final>:<game id>` (as if it had
    /// just happened), `sports:find:league|team:<text>` (type into Settings),
    /// `sports:reset` (all score settings) and the replay's own (SportsReplay).
    private static func handleSports(_ command: String) {
        let model = SportsModel.shared
        if SportsReplay.shared.handle(command) { return }
        let argument = command.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        switch command.prefix(while: { $0 != ":" }) {
        case "dump":
            model.debugDump()
            ClaudeIslandModel.logger.notice("sports: dump alerts \(SportsAlertModel.shared.debugState, privacy: .public)")
        case "leagues": UserDefaults.standard.set(argument, forKey: SportsSettings.leaguesKey)
        case "follow":
            let parts = argument.split(separator: "|").map(String.init)
            guard parts.count == 4 else { return }
            model.setTeam(SportsTeam(leagueID: parts[0], teamID: parts[1], abbreviation: parts[2], name: parts[3]), true)
        case "unfollow": model.teams.forEach { model.setTeam($0, false) }
        case "toggle": if let game = model.debugGame(argument) { model.toggleClosed(game) }
        case "open": model.open(argument.isEmpty ? nil : model.debugGame(argument))
        case "tap": if let game = model.debugGame(argument) { model.openFromCard(game) }
        case "refresh": model.refresh()
        case "music": // looks like music playing; nothing is played
            MusicManager.shared.isPlaying = argument == "on"
            MusicManager.shared.isPlayerIdle = argument != "on"
        case "sleep": model.debugSleep(true)
        case "wake": model.debugSleep(false)
        case "line": if let vm = ClaudeNotchRegistry.shared.selectedViewModel { SportsAlertModel.shared.open(in: vm) }
        case "news":
            let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let game = model.debugGame(parts[1]) else { return }
            let kinds: [String: SportsNews.Kind] = ["start": .start, "score": .score(side: 0), "period": .periodEnd(max(1, game.period)), "final": .final]
            if let kind = kinds[parts[0]] { SportsAlertModel.shared.tell(SportsNews(kind: kind, game: game)) }
        case "find":
            let parts = argument.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return }
            NotificationCenter.default.post(name: Notification.Name(parts[0] == "team" ? "kxisland.debugSportsTeamSearch" : "kxisland.debugSportsLeagueSearch"), object: parts[1])
        case "reset": SportsSettings.allKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        default: ClaudeIslandModel.logger.notice("debug sports: unknown \(command, privacy: .public)")
        }
    }

    /// `fantasy:page` / `fantasy:scores` (the switch in the Scores tab),
    /// `fantasy:demo` (a made-up league, no requests) / `fantasy:demo:off`,
    /// `fantasy:home`, `fantasy:team:<id>`, `fantasy:matchup:<id>`, `fantasy:refresh`,
    /// `fantasy:signin` (opens ESPN's page, types nothing),
    /// `fantasy:dump` (counts only: nothing of the user's or the league's).
    private static func handleFantasy(_ command: String) {
        let model = FantasyModel.shared
        let parts = command.split(separator: ":").map(String.init)
        let id = parts.dropFirst().first.flatMap(Int.init)
        switch parts.first {
        case "page": UserDefaults.standard.set(SportsPage.fantasy.rawValue, forKey: SportsPage.key)
        case "scores": UserDefaults.standard.set(SportsPage.scores.rawValue, forKey: SportsPage.key)
        case "demo": command == "demo:off" ? model.debugShow(nil, [:]) : model.debugShow(FantasyDemo.board, FantasyDemo.rosters)
        case "home": model.open(.home)
        case "team": if let id { model.open(.team(id)) }
        case "matchup": if let id { model.open(.matchup(id)) }
        case "refresh": model.refresh()
        case "signin": FantasyAccount.shared.signIn()
        case "dump":
            ClaudeIslandModel.logger.notice("fantasy: dump phase=\(String(describing: model.phase), privacy: .public) teams=\(model.board?.teams.count ?? 0) matchups=\(model.board?.matchups.count ?? 0) rosters=\(model.rosters.count) error=\(model.lastError?.reason ?? "-", privacy: .public) signedIn=\(FantasyAccount.shared.state == .signedIn) leagues=\(FantasyAccount.shared.leagues.count)")
        default: ClaudeIslandModel.logger.notice("debug fantasy: unknown \(command, privacy: .public)")
        }
    }

    /// `phone:dump` (state and the last snapshot sent), `phone:pair` (open a
    /// pairing code, log the link), `phone:allow` / `phone:deny` (answer the
    /// allow window), `phone:remove` (first device), `phone:age:<days>` (move devices' last-seen time back).
    /// Settings: `quota:set:kxisland.phone.<key>=<value>`.
    private static func handlePhone(_ command: String) {
        let model = PhoneCompanionModel.shared
        if command == "dump" {
            model.debugDump()
        } else if command == "pair" {
            model.debugPair()
        } else if command == "allow" || command == "deny" {
            model.debugDecide(command == "allow")
        } else if command == "remove" {
            model.debugRemoveFirst()
        } else if command.hasPrefix("age:"), let days = Int(command.dropFirst("age:".count)) {
            model.debugAge(days: days)
        } else {
            ClaudeIslandModel.logger.notice("debug phone: unknown \(command, privacy: .public)")
        }
    }

    /// `weather:alerts:dump` (events, official alerts, marks, queue),
    /// `weather:alerts:demo:<rain|snow|thunder|freezing|wind|cold|heat|ecYellow|ecOrange|nwsRed>`
    /// (queue a made-up line, no mark), `weather:alerts:official:<file>` (EC or
    /// NWS JSON instead of the services; empty goes back), `weather:alerts:clear`
    /// (marks), `weather:alerts:eval` (check the cached forecast now, and ask
    /// the official services), `weather:alerts:list` (open the tab's list) and
    /// `weather:alerts:reset` (all alert settings to defaults). Settings: `quota:set:kxisland.weatherAlerts.<key>=<value>`.
    private static func handleWeatherAlerts(_ command: String) {
        let alerts = WeatherAlertModel.shared
        if command == "dump" {
            alerts.debugDump()
        } else if command.hasPrefix("demo:") {
            let name = String(command.dropFirst("demo:".count))
            if let demo = WeatherAlertModel.Demo(rawValue: name) {
                alerts.showDemo(demo)
            } else {
                ClaudeIslandModel.logger.notice("debug weather alerts: unknown demo \(name, privacy: .public)")
            }
        } else if command.hasPrefix("official:") {
            let path = String(command.dropFirst("official:".count))
            alerts.debugOfficialFixture = path.isEmpty ? nil : URL(fileURLWithPath: path)
            ClaudeIslandModel.logger.notice("weather alerts: official fixture \(path.isEmpty ? "off" : path, privacy: .public)")
        } else if command == "clear" {
            alerts.debugClearMarks()
            ClaudeIslandModel.logger.notice("weather alerts: marks cleared")
        } else if command == "eval" {
            alerts.evaluate(reason: "debug", fetchOfficial: true)
        } else if command == "list" {
            NotificationCenter.default.post(name: Notification.Name("kxisland.debugWeatherAlertList"), object: nil)
        } else if command == "reset" {
            // Every weatherAlerts.* setting back to its default (master switch off), marks included.
            WeatherAlertSettings.allKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            ClaudeIslandModel.logger.notice("weather alerts: settings reset")
        } else {
            ClaudeIslandModel.logger.notice("debug weather alerts: unknown \(command, privacy: .public)")
        }
    }

    private static func handleChat(_ argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let verb = parts[0]
        let rest = parts[1].split(separator: "|", maxSplits: 1).map(String.init)
        let id = rest[0]
        let text = rest.count > 1 ? rest[1] : ""
        Task { @MainActor in
            let desktop = await ClaudeDesktopSessionIndex.shared.lookup(cliSessionID: id)
            switch verb {
            case "lookup":
                ClaudeIslandModel.logger.notice("chat:lookup \(id, privacy: .public) -> \(desktop.map { "\($0.localID) shared=\($0.titleIsShared) archived=\($0.isArchived) titleLength=\($0.title.count)" } ?? "none", privacy: .public)")
            case "tail":
                let path = ClaudeIslandModel.shared.sessions.first { $0.id == id }?.claudeMetadata?.transcriptPath
                let url = ClaudeTranscriptTail.transcriptURL(sessionID: id, knownPath: path)
                let messages = url.map { ClaudeTranscriptTail.read(url: $0) } ?? []
                ClaudeIslandModel.logger.notice("chat:tail \(id, privacy: .public) url=\(url != nil, privacy: .public) \(messages.map { "\($0.role == .user ? "U" : "A")\($0.text.count)t\($0.toolCount)" }.joined(separator: " "), privacy: .public)")
            case "dry", "send":
                guard let desktop, !text.isEmpty else {
                    ClaudeIslandModel.logger.notice("chat:\(verb, privacy: .public) no desktop session or no text")
                    return
                }
                let outcome = await ClaudeDesktopComposer.shared.send(text, to: desktop, allowDeepLink: false, dryRun: verb == "dry")
                ClaudeIslandModel.logger.notice("chat:\(verb, privacy: .public) result \(String(describing: outcome.result), privacy: .public) draftLost=\(outcome.lostDraft != nil, privacy: .public)")
            case "select":
                guard let session = ClaudeIslandModel.shared.sessions.first(where: { $0.id == id }) else {
                    ClaudeIslandModel.logger.notice("chat:select no such session")
                    return
                }
                BoringViewCoordinator.shared.currentView = .claude
                ClaudeNotchRegistry.shared.selectedViewModel?.open()
                ClaudeChatController.shared.select(session)
            default:
                break
            }
        }
    }

    /// Where does the Accessibility grant land: main app or XPC helper?
    private static func axProbe(prompt: Bool) {
        let mainTrusted = AXIsProcessTrusted()
        var claudeWindows = "not running"
        if let claude = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first {
            let app = AXUIElementCreateApplication(claude.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 1)
            var value: AnyObject?
            let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            claudeWindows = "error=\(error.rawValue) count=\((value as? [AXUIElement])?.count ?? -1)"
        }
        Task {
            let helperTrusted = prompt
                ? await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                : await XPCHelperClient.shared.isAccessibilityAuthorized()
            let mainAfter = AXIsProcessTrusted()
            ClaudeIslandModel.logger.notice("ax:probe prompt=\(prompt, privacy: .public) main=\(mainTrusted, privacy: .public) helper=\(helperTrusted, privacy: .public) mainAfter=\(mainAfter, privacy: .public) claudeWindows=\(claudeWindows, privacy: .public)")
        }
    }

    private static func dumpSessions() {
        let model = ClaudeIslandModel.shared
        ClaudeIslandModel.logger.notice("sessions count=\(model.sessions.count, privacy: .public) running=\(model.runningCount, privacy: .public) attention=\(model.attentionCount, privacy: .public)")
        for session in model.sessions {
            ClaudeIslandModel.logger.notice("session \(session.id.prefix(8), privacy: .public) phase=\(session.phase.rawValue, privacy: .public) attach=\(String(describing: session.attachmentState), privacy: .public) ended=\(session.isSessionEnded, privacy: .public) updated=\(session.updatedAt.formatted(date: .omitted, time: .standard), privacy: .public) title=\(session.title, privacy: .public)")
        }
    }

    private static func dumpWindows() {
        for window in NSApp.windows {
            ClaudeIslandModel.logger.notice("window \(String(describing: type(of: window)), privacy: .public) visible=\(window.isVisible, privacy: .public) frame=\(NSStringFromRect(window.frame), privacy: .public) screen=\(NSStringFromRect(window.screen?.frame ?? .zero), privacy: .public)")
        }
        for vm in ClaudeNotchRegistry.shared.viewModels {
            ClaudeIslandModel.logger.notice("notch screen=\(vm.screenUUID ?? "nil", privacy: .public) closed=\(NSStringFromSize(vm.closedNotchSize), privacy: .public) effectiveHeight=\(vm.effectiveClosedNotchHeight, privacy: .public) size=\(NSStringFromSize(vm.notchSize), privacy: .public)")
        }
    }

    /// `notch:<w>x<h>` writes the debug notch width / height read by
    /// `getClosedNotchSize`; `notch:reset` removes them. Either side may be
    /// omitted (`notch:260x`, `notch:x45`) to keep the real value.
    private static func handleNotchSize(_ argument: String) {
        let widthKey = "kxisland.debugNotchWidth"
        let heightKey = "kxisland.debugNotchHeight"
        if argument == "reset" {
            UserDefaults.standard.removeObject(forKey: widthKey)
            UserDefaults.standard.removeObject(forKey: heightKey)
        } else {
            let parts = argument.split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                ClaudeIslandModel.logger.notice("debug notch: bad argument \(argument, privacy: .public)")
                return
            }
            for (part, key) in [(parts[0], widthKey), (parts[1], heightKey)] {
                if let value = Double(part) {
                    UserDefaults.standard.set(value, forKey: key)
                } else {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        }
        // adjustWindowPosition (on notchHeightChanged) sets notchSize to the closed
        // size even when the notch is open, so close first; close() also re-reads
        // closedNotchSize. Open again with `open`.
        for vm in ClaudeNotchRegistry.shared.viewModels {
            if vm.notchState == .open { vm.close() }
            vm.closedNotchSize = getClosedNotchSize(screenUUID: vm.screenUUID)
        }
        NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
        ClaudeIslandModel.logger.notice("debug notch: \(argument, privacy: .public)")
        dumpWindows()
    }
}
#endif
