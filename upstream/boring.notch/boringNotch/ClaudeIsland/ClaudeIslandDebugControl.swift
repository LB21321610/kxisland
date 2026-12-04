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
//  plus "later" (snooze the popout card) and "popstate" (log popout state).
//

#if DEBUG
import AppKit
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
        if command.hasPrefix("tab:") {
            switch command.dropFirst("tab:".count) {
            case "shelf": BoringViewCoordinator.shared.currentView = .shelf
            case "claude": BoringViewCoordinator.shared.currentView = .claude
            default: BoringViewCoordinator.shared.currentView = .home
            }
            return
        }
        if command == "later" {
            ClaudePopoutController.shared.snoozeCurrentRequest()
            return
        }
        if command == "popstate" {
            let vm = ClaudeNotchRegistry.shared.selectedViewModel
            ClaudeIslandModel.logger.notice("popstate presentation=\(String(describing: ClaudePopoutController.shared.presentation), privacy: .public) notch=\(String(describing: vm?.notchState), privacy: .public) view=\(String(describing: BoringViewCoordinator.shared.currentView), privacy: .public) preventClose=\(SharingStateManager.shared.preventNotchClose, privacy: .public)")
            return
        }
        if command == "dump" {
            dumpWindows()
            return
        }
        if command == "sessions" {
            dumpSessions()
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
        } else if command == "deny" {
            model.deny(sessionID: session.id)
        } else if command.hasPrefix("answer:") {
            let text = String(command.dropFirst("answer:".count))
            model.answer(sessionID: session.id, response: ClaudeQuestionAnswerBuilder.response(for: session, choosing: text))
        }
    }

    /// Renders every visible window of this app into `<dir>/window-<n>.png`.
    private static func snapshot(to directory: String) {
        for (index, window) in NSApp.windows.enumerated() where window.isVisible {
            guard let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("window-\(index).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            ClaudeIslandModel.logger.notice("snapshot \(url.path, privacy: .public) frame=\(NSStringFromRect(window.frame), privacy: .public) level=\(window.level.rawValue, privacy: .public)")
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
    }
}
#endif
