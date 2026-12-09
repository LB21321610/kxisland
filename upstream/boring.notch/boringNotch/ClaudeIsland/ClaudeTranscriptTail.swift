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
    /// ~/.claude/projects/*/<session id>.jsonl.
    static func transcriptURL(sessionID: String, knownPath: String?) -> URL? {
        let fm = FileManager.default
        if let knownPath, !knownPath.isEmpty, fm.fileExists(atPath: knownPath) {
            return URL(fileURLWithPath: knownPath)
        }
        guard sessionID.range(of: "^[A-Za-z0-9-]{8,64}$", options: .regularExpression) != nil else { return nil }
        let projects = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
        let folders = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        return folders
            .map { $0.appendingPathComponent("\(sessionID).jsonl") }
            .first { fm.fileExists(atPath: $0.path) }
    }

    /// The last `limit` messages (a user prompt, or Claude's reply with the
    /// tools it used). Reads at most `maxBytes` from the end of the file.
    static func read(url: URL, limit: Int = 6, maxBytes: Int = 8 << 20) -> [ClaudeChatMessage] {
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
            let messages = parse(lines)
            if messages.count > limit || start == 0 || chunk >= maxBytes {
                return Array(messages.suffix(limit))
            }
            chunk *= 4
        }
    }

    private static func parse(_ lines: [Data.SubSequence]) -> [ClaudeChatMessage] {
        var messages: [ClaudeChatMessage] = []
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = object["type"] as? String, type == "user" || type == "assistant",
                  object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { continue }
            let id = object["uuid"] as? String ?? UUID().uuidString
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
