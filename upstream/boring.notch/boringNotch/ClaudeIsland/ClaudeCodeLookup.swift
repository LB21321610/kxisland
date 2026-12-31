//
//  ClaudeCodeLookup.swift
//  boringNotch
//
//  kxisland: where Claude Code is on this Mac and where it keeps its login;
//  also the folders Claude Code and Codex use.
//

import Foundation

enum ClaudeCodeLookup {
    /// The account name Claude Code gives its Keychain items: `$USER` (seen in
    /// its own `security … -a` calls, 2.1.356).
    static func keychainAccount(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let user = environment["USER"], !user.isEmpty { return user }
        return NSUserName()
    }

    /// Whether Claude Code keeps its login in a file, as it does when it cannot
    /// use the Keychain. The file is not opened. Looks where a Claude Code
    /// started by kxisland would.
    static func hasCredentialsFile(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        var directory = home.appendingPathComponent(".claude", isDirectory: true)
        if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(".credentials.json").path)
    }

    /// `claude` on the PATH of the user's shell (the app's own PATH lacks the
    /// user's additions). A login shell first; it does not read .zshrc, where
    /// nvm and npm folders are usually added, so then an interactive one. Each
    /// gets 3 seconds. Blocks: never call it on the main thread.
    static func findInShell(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        // +m: with job control an interactive shell stops when it is not in the
        // terminal's foreground. `whence -p` skips aliases and functions.
        for options in [["-lc"], ["+m", "-lic"]] {
            guard let shell = QuotaSourceLocal.run("/bin/zsh", options + ["whence -p claude"], environment: environment,
                                                   folder: home, timeout: 3) else { continue }
            // The user's startup files may print lines of their own.
            let path = String(decoding: shell.output, as: UTF8.self).split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last { $0.hasPrefix("/") && $0.hasSuffix("/claude") && FileManager.default.isExecutableFile(atPath: $0) }
            if let path { return path }
        }
        return nil
    }

    /// `CLAUDE_CONFIG_DIR` and `CODEX_HOME` as a terminal has them (an app
    /// opened from the Finder does not see what the shell's startup files set);
    /// only those that are set there. Interactive, since it is usually set in .zshrc; without .zshrc
    /// when that takes more than 3 seconds. Blocks: never call it on the main
    /// thread.
    static func directoriesInShell(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String: URL] {
        let shell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        // +m: see findInShell. Other shells, such as fish, do not know it.
        let jobControlOff = ["zsh", "bash"].contains((shell as NSString).lastPathComponent) ? ["+m"] : []
        for options in [jobControlOff + ["-lic"], ["-lc"]] {
            guard let answer = QuotaSourceLocal.run(shell, options + ["/usr/bin/env | /usr/bin/grep -E '^(CLAUDE_CONFIG_DIR|CODEX_HOME)='"],
                                                    environment: environment, folder: home, timeout: 3) else { continue }
            var found: [String: URL] = [:]
            // The user's startup files may print lines of their own.
            for line in String(decoding: answer.output, as: UTF8.self).split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, parts[1].hasPrefix("/") else { continue }
                found[parts[0]] = URL(fileURLWithPath: parts[1], isDirectory: true)
            }
            return found
        }
        return [:]
    }

    /// The folders whose settings Claude Code (or Codex) reads on this Mac: `base`, which
    /// apps such as Claude's desktop app use, and `shell`, which a terminal uses.
    static func configDirectories(base: URL, shell: URL?) -> [URL] {
        guard let shell, shell.resolvingSymlinksInPath().path != base.resolvingSymlinksInPath().path else { return [base] }
        return FileManager.default.fileExists(atPath: base.path) ? [base, shell] : [shell]
    }

    /// Asked once per launch. Blocks the first time: never read these on the
    /// main thread.
    private static let shellDirectories = directoriesInShell()
    static var shellConfigDirectory: URL? { shellDirectories["CLAUDE_CONFIG_DIR"] }
    static var shellCodexHome: URL? { shellDirectories["CODEX_HOME"] }

    /// The folders with Claude Code's transcripts: in `~/.claude`, and in
    /// `CLAUDE_CONFIG_DIR` as apps and as a terminal see it. Blocks the first
    /// time, like `shellConfigDirectory`.
    static func projectFolders() -> [URL] {
        projectFolders(environment: ProcessInfo.processInfo.environment,
                       home: FileManager.default.homeDirectoryForCurrentUser, shell: shellConfigDirectory)
    }

    static func projectFolders(environment: [String: String], home: URL, shell: URL?) -> [URL] {
        let variable = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        return unique([home.appendingPathComponent(".claude", isDirectory: true), variable, shell].compactMap { $0 }
            .map { $0.appendingPathComponent("projects", isDirectory: true) })
    }

    /// The folders Codex uses, the one a terminal uses first. Blocks the first
    /// time, like `shellCodexHome`.
    static func codexHomes() -> [URL] {
        codexHomes(environment: ProcessInfo.processInfo.environment,
                   home: FileManager.default.homeDirectoryForCurrentUser, shell: shellCodexHome)
    }

    static func codexHomes(environment: [String: String], home: URL, shell: URL?) -> [URL] {
        let variable = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        return unique([shell, variable, home.appendingPathComponent(".codex", isDirectory: true)].compactMap { $0 })
    }

    /// Links are resolved: listing a folder does not follow a link to it, and
    /// no folder may be read twice.
    static func unique(_ folders: [URL]) -> [URL] {
        var seen = Set<String>()
        return folders.map { $0.resolvingSymlinksInPath() }.filter { seen.insert($0.path).inserted }
    }
}
