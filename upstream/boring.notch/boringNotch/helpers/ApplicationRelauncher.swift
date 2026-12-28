//
//  ApplicationRelauncher.swift
//  boringNotch
//
//  Created by Corentin132 on 03/10/2025.
//

import AppKit

enum ApplicationRelauncher {
    /// kxisland: relaunches this copy of the app (not whichever copy owns the
    /// bundle id: the dev build, the installed app and one still called Boring
    /// Notch share it). Waits for this process to exit first so the bridge
    /// socket is free.
    static func restart() {
        let appPath = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            // LaunchServices can refuse (-600) right after the old copy exits: retry.
            "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /bin/sleep 0.5; "
                + "for i in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/open \"$0\" && exit 0; /bin/sleep 1; done",
            appPath,
        ]
        do {
            try process.run()
        } catch {
            ClaudeIslandModel.logger.error("relaunch failed \(error.localizedDescription, privacy: .public)")
            return
        }
        NSApp.terminate(nil)
    }
}
