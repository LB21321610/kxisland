//
//  ClaudeTranscriptTail.swift
//  boringNotch
//
//  kxisland: the last few messages of a Claude Code transcript
//  (~/.claude/projects/<dir>/<session id>.jsonl), read from the end of the
//  file. Text only; tool calls are counted. Never logs message contents.
//

import Foundation

struct ClaudeChatMessage: Identifiable, Equatable, Sendable {
    enum Role: Sendable { case user, assistant }
    let id: String
    let role: Role
    var text: String
    var toolCount: Int
}

enum ClaudeTranscriptTail {
    /// The transcript file for a session: the hooks' path, else
    /// ~/.claude/projects/*/<session id>.jsonl (or where else Claude Code
    /// keeps them). Not on the main thread: see `ClaudeCodeLookup.projectFolders`.
    static func transcriptURL(sessionID: String, knownPath: String?) -> URL? {
        let fm = FileManager.default
        if let knownPath, !knownPath.isEmpty, fm.fileExists(atPath: knownPath) {
            return URL(fileURLWithPath: knownPath)
        }
        guard sessionID.range(of: "^[A-Za-z0-9-]{8,64}$", options: .regularExpression) != nil else { return nil }
        let folders = ClaudeCodeLookup.projectFolders()
            .flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        return folders
            .map { $0.appendingPathComponent("\(sessionID).jsonl") }
            .first { fm.fileExists(atPath: $0.path) }
    }

    /// Which tool wrote the transcript.
    enum Format: Sendable {
        /// Claude Code: ~/.claude/projects/<dir>/<session id>.jsonl
        case claude
        /// Codex: ~/.codex/sessions/YYYY/MM/DD/rollout-<time>-<thread id>.jsonl
        case codex
    }

    /// A Codex rollout file: the hooks' path, else
    /// ~/.codex/sessions/YYYY/MM/DD/rollout-*-<session id>.jsonl, searched
    /// from the newest day (or where else Codex keeps them). Not on the main
    /// thread: see `ClaudeCodeLookup.codexHomes`.
    static func codexTranscriptURL(sessionID: String, knownPath: String?) -> URL? {
        let fm = FileManager.default
        if let knownPath, !knownPath.isEmpty, fm.fileExists(atPath: knownPath) {
            return URL(fileURLWithPath: knownPath)
        }
        guard sessionID.range(of: "^[A-Za-z0-9-]{8,64}$", options: .regularExpression) != nil else { return nil }
        // Day folders newest first: a session being looked at is usually
        // recent, so this stops long before the whole tree is listed.
        let suffix = "-\(sessionID).jsonl"
        for home in ClaudeCodeLookup.codexHomes() {
            for day in CodexQuotaLogReader.dayDirectories(root: home.appendingPathComponent("sessions", isDirectory: true)) {
                if let url = CodexQuotaLogReader.rolloutFiles(in: day).first(where: { $0.lastPathComponent.hasSuffix(suffix) }) {
                    return url
                }
            }
        }
        return nil
    }

    /// The last `limit` messages (a user prompt, or Claude's reply with the
    /// tools it used). Reads at most `maxBytes` from the end of the file.
    static func read(url: URL, format: Format = .claude, limit: Int = 6, maxBytes: Int = 8 << 20) -> [ClaudeChatMessage] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        var chunk = 256 << 10
        while true {
            let length = min(UInt64(chunk), size)
            let start = size - length
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(length)) else { return [] }
            // Drop the first, probably partial, line unless we read from the start.
            var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
            if start > 0, !lines.isEmpty { lines.removeFirst() }
            // A line's byte offset in the file gives a message without its own
            // id the same id on every read, wherever the read started.
            let dataStart = data.startIndex
            let offset: (Data.SubSequence) -> UInt64 = { start + UInt64($0.startIndex - dataStart) }
            let messages = format == .codex ? parseCodex(lines, offset: offset) : parse(lines, offset: offset)
            if messages.count > limit || start == 0 || chunk >= maxBytes {
                return Array(messages.suffix(limit))
            }
            chunk = min(chunk * 4, maxBytes)
        }
    }

    private static func parse(_ lines: [Data.SubSequence], offset: (Data.SubSequence) -> UInt64) -> [ClaudeChatMessage] {
        var messages: [ClaudeChatMessage] = []
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = object["type"] as? String, type == "user" || type == "assistant",
                  object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { continue }
            let id = object["uuid"] as? String ?? "claude-\(offset(line))"
            let content = message["content"]
            if type == "user" {
                guard let text = userText(content) else { continue }
                messages.append(ClaudeChatMessage(id: id, role: .user, text: text, toolCount: 0))
                continue
            }
            var texts: [String] = []
            var tools = 0
            if let string = content as? String {
                texts.append(string)
            } else if let blocks = content as? [[String: Any]] {
                for block in blocks {
                    switch block["type"] as? String {
                    case "text": if let t = block["text"] as? String { texts.append(t) }
                    case "tool_use": tools += 1
                    default: break
                    }
                }
            }
            let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || tools > 0 else { continue }
            if let last = messages.last, last.role == .assistant {
                var merged = last
                if !text.isEmpty { merged.text = merged.text.isEmpty ? text : merged.text + "\n\n" + text }
                merged.toolCount += tools
                messages[messages.count - 1] = merged
            } else {
                messages.append(ClaudeChatMessage(id: id, role: .assistant, text: text, toolCount: tools))
            }
        }
        return messages
    }

    /// Codex rollout lines: `response_item` messages from the user and the
    /// assistant; any `*_call` item counts as a tool. Developer messages and the
    /// context Codex itself adds to the user's turn are skipped.
    private static func parseCodex(_ lines: [Data.SubSequence], offset: (Data.SubSequence) -> UInt64) -> [ClaudeChatMessage] {
        var messages: [ClaudeChatMessage] = []
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["type"] as? String == "response_item",
                  let payload = object["payload"] as? [String: Any],
                  let type = payload["type"] as? String else { continue }
            let id = payload["id"] as? String ?? "codex-\(offset(line))"
            if type.hasSuffix("_call") {
                if let last = messages.last, last.role == .assistant {
                    messages[messages.count - 1].toolCount += 1
                } else {
                    messages.append(ClaudeChatMessage(id: id, role: .assistant, text: "", toolCount: 1))
                }
                continue
            }
            guard type == "message", let role = payload["role"] as? String,
                  role == "user" || role == "assistant" else { continue }
            let parts = (payload["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            if role == "user" {
                let texts = parts.compactMap(codexUserText)
                guard !texts.isEmpty else { continue }
                messages.append(ClaudeChatMessage(id: id, role: .user, text: texts.joined(separator: "\n"), toolCount: 0))
                continue
            }
            let text = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = messages.last, last.role == .assistant {
                var merged = last
                merged.text = merged.text.isEmpty ? text : merged.text + "\n\n" + text
                messages[messages.count - 1] = merged
            } else {
                messages.append(ClaudeChatMessage(id: id, role: .assistant, text: text, toolCount: 0))
            }
        }
        return messages
    }

    /// What the user typed in one Codex input part; nil for the instructions
    /// and context Codex adds (AGENTS.md, `<environment_context>` and the
    /// other blocks in `codexContextTags`). For the desktop app's "Files
    /// mentioned by the user" wrapper, only the request after "## My request…"
    /// is kept.
    private static func codexUserText(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("# AGENTS.md instructions") else { return nil }
        if isCodexContextBlock(text) { return nil }
        if text.hasPrefix("# Files mentioned by the user"),
           let marker = text.range(of: "\n## My request") {
            let rest = text[marker.upperBound...]
            if let lineEnd = rest.firstIndex(of: "\n") {
                text = String(rest[lineEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text.isEmpty ? nil : text
    }

    /// Blocks Codex itself adds to the user's turn.
    private static let codexContextTags: Set<String> = [
        "environment_context", "user_instructions", "user_shell_command",
        "turn_aborted", "subagent_notification", "INSTRUCTIONS",
    ]

    /// `<tag …>…</tag>` with the same tag at both ends, and the tag one Codex
    /// adds (a known name, or snake_case like they all are): a prompt the user
    /// typed, such as `<div>…</div>` or `<T: Hashable>`, is kept.
    private static func isCodexContextBlock(_ text: String) -> Bool {
        guard text.hasPrefix("<"),
              let open = text.range(of: "^<([A-Za-z_][A-Za-z0-9_-]*)", options: .regularExpression) else { return false }
        let tag = String(text[open].dropFirst())
        guard text.hasSuffix("</\(tag)>") else { return false }
        return codexContextTags.contains(tag) || tag.contains("_")
    }

    /// A prompt the user typed; nil for tool results and for text Claude Code
    /// itself inserts (only the forms known for sure).
    private static func userText(_ content: Any?) -> String? {
        var text: String?
        if let string = content as? String {
            text = string
        } else if let blocks = content as? [[String: Any]] {
            if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
            let parts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            text = parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let generated = ["[Request interrupted by user", "<command-name>", "<command-message>",
                         "<local-command-stdout>", "<local-command-stderr>", "<local-command-caveat>"]
        if generated.contains(where: { trimmed.hasPrefix($0) }) { return nil }
        return trimmed
    }
}
