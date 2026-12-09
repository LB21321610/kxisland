//
//  ClaudeDesktopSessionIndex.swift
//  boringNotch
//
//  kxisland: maps a Claude Code session UUID (the hooks' session_id, our
//  AgentSession.id) to the Claude desktop app's own "local_…" session, read
//  from ~/Library/Application Support/Claude/claude-code-sessions/<account>/
//  <org>/local_*.json. Read only; never writes those files. The same mapping
//  Perch uses (MIT, github.com/asafofer/perch, Sources/PerchCore/SessionScan.swift).
//

import Foundation

struct ClaudeDesktopSession: Equatable, Sendable {
    /// The desktop app's id, e.g. "local_2bbd…"; what the page URL ends with.
    let localID: String
    let cliSessionID: String
    let title: String
    let cwd: String?
    let isArchived: Bool
    let lastActivityAt: Date?
    /// Other unarchived sessions in the same organisation share this title, so
    /// matching a sidebar row by title is not reliable.
    let titleIsShared: Bool
}

final class ClaudeDesktopSessionIndex: @unchecked Sendable {
    static let shared = ClaudeDesktopSessionIndex()

    /// `local_` ids the desktop app accepts in its deep link.
    static func isValidLocalID(_ id: String) -> Bool {
        id.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil
    }

    private struct Record: Decodable {
        let sessionId: String
        let cliSessionId: String?
        let title: String?
        let cwd: String?
        let isArchived: Bool?
        let lastActivityAt: Double?
    }

    private struct Entry {
        let modified: Date
        let organisation: String
        let record: Record?
    }

    private let queue = DispatchQueue(label: "kxisland.desktop-session-index", qos: .userInitiated)
    private var entries: [String: Entry] = [:] // by file path
    private let root: URL

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)) {
        self.root = root
    }

    /// Re-reads changed files (by modification date) and looks the session up.
    func lookup(cliSessionID: String) async -> ClaudeDesktopSession? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.refresh()
                continuation.resume(returning: self.find { $0.cliSessionId == cliSessionID })
            }
        }
    }

    /// The desktop session with this `local_` id (from the last refresh).
    func lookup(localID: String) async -> ClaudeDesktopSession? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.refresh()
                continuation.resume(returning: self.find { $0.sessionId == localID })
            }
        }
    }

    /// Same as `lookup(localID:)`, blocking; call off the main thread.
    func lookupNow(localID: String) -> ClaudeDesktopSession? {
        queue.sync {
            refresh()
            return find { $0.sessionId == localID }
        }
    }

    private func find(_ matches: (Record) -> Bool) -> ClaudeDesktopSession? {
        guard let (entry, record) = entries.values
            .compactMap({ entry in entry.record.map { (entry, $0) } })
            .filter({ matches($0.1) })
            .max(by: { ($0.1.lastActivityAt ?? 0) < ($1.1.lastActivityAt ?? 0) }) else { return nil }
        let title = record.title ?? ""
        let sameTitle = entries.values.filter { other in
            guard other.organisation == entry.organisation, let r = other.record else { return false }
            return r.isArchived != true && (r.title ?? "") == title
        }.count
        return ClaudeDesktopSession(
            localID: record.sessionId,
            cliSessionID: record.cliSessionId ?? "",
            title: title,
            cwd: record.cwd,
            isArchived: record.isArchived ?? false,
            lastActivityAt: record.lastActivityAt.map { Date(timeIntervalSince1970: $0 / 1000) },
            titleIsShared: title.isEmpty || sameTitle > 1
        )
    }

    private func refresh() {
        let fm = FileManager.default
        var seen = Set<String>()
        let accounts = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for account in accounts {
            let organisations = (try? fm.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? []
            for organisation in organisations {
                let files = (try? fm.contentsOfDirectory(at: organisation, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                for file in files where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    let path = file.path
                    seen.insert(path)
                    let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    if let old = entries[path], old.modified == modified { continue }
                    let record = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
                    entries[path] = Entry(modified: modified, organisation: organisation.path,
                                          record: record.flatMap { Self.isValidLocalID($0.sessionId) ? $0 : nil })
                }
            }
        }
        for path in entries.keys where !seen.contains(path) { entries[path] = nil }
    }
}
