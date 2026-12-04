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
//  "kxisland.debug.resolve" with object = "approve" | "deny" | "answer:<text>".
//

#if DEBUG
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
}
#endif
