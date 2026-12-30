//
//  CodexStepWatcher.swift
//  boringNotch
//
//  kxisland: when Codex starts and finishes a tool. Its hooks do not say (the
//  ones for tools are not installed: Codex prints a line for each), but its
//  session log, ~/.codex/sessions/.../rollout-*.jsonl, does. Follows the logs
//  of the sessions at work and reports only which tool runs and whether the turn
//  was interrupted (no hook says that either); never logs what is in them.
//  Foundation only, tested by tools/dev/codex-step-tests/run.sh.
//

import Foundation

/// Which tool calls of one session run, line by line of its log.
struct CodexSteps {
    /// The calls without a result so far, oldest first.
    private var running: [(id: String, name: String)] = []

    var runningTool: String? { running.last?.name }
    /// The turn was interrupted, and no other has started.
    fileprivate(set) var isInterrupted = false
    /// The turn that started or ended last, if the log says.
    private(set) var turnID: String?
    private var startedTurn: String?
    /// Interrupted turns that another has followed.
    private var superseded: [String] = []

    /// Each is given once.
    mutating func takeSuperseded() -> [String] {
        defer { superseded = [] }
        return superseded
    }

    /// True if a tool has started or finished with this line.
    mutating func read(_ line: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any], let type = payload["type"] as? String else { return false }
        switch object["type"] as? String {
        case "event_msg":
            let isStart = ["task_started", "turn_started"].contains(type)
            guard isStart || ["task_complete", "turn_complete", "turn_aborted"].contains(type) else { return false }
            let turn = payload["turn_id"] as? String
            // The end of an earlier turn, come late, does not end this one.
            if !isStart, let turn, let startedTurn, turn != startedTurn {
                if type == "turn_aborted" { superseded.append(turn) }
                return false
            }
            if isStart {
                if isInterrupted, let turnID { superseded.append(turnID) }
                startedTurn = turn
            }
            turnID = turn
            // An interrupted call never gets a result.
            running = []
            isInterrupted = type == "turn_aborted"
            return false
        case "response_item":
            let id = payload["call_id"] as? String
            if type.hasSuffix("_output") {
                running.removeAll { $0.id == id }
                return true
            }
            guard type.hasSuffix("_call") else { return false }
            // The others (a web search, a picture) are written once they are over.
            if let id, ["function_call", "custom_tool_call", "local_shell_call"].contains(type) {
                running.append((id, payload["name"] as? String ?? type))
            }
            return true
        default:
            return false
        }
    }
}

final class CodexStepWatcher: @unchecked Sendable {
    /// Something new in the log of `session`: this many tools started or finished, and `tool` runs now.
    /// `turn` is the one that was interrupted, or the last known; `superseded` were interrupted before it.
    typealias Report = @Sendable (
        _ session: String, _ steps: Int, _ tool: String?, _ isInterrupted: Bool, _ turn: String?, _ superseded: [String]
    ) -> Void

    private struct Tail {
        let path: String
        /// Tells a file that took its place; nil until there is one.
        var file: UInt64?
        var offset: UInt64 = 0
        /// The start of a line whose end is not written yet.
        var rest = Data()
        var steps = CodexSteps()
    }

    private let interval: TimeInterval
    private let report: Report
    // All below only on this queue.
    private let queue = DispatchQueue(label: "kxisland.codex-steps", qos: .utility)
    private var tails: [String: Tail] = [:]
    private var timer: DispatchSourceTimer?

    init(interval: TimeInterval = 0.5, report: @escaping Report) {
        self.interval = interval
        self.report = report
    }

    /// Follows these logs (paths by session id) from where they end now, and no others.
    /// Of what they hold already, only interruptions are told.
    func watch(_ paths: [String: String]) {
        queue.async { [self] in
            tails = paths.reduce(into: [:]) { result, item in
                let known = tails[item.key].flatMap { $0.path == item.value ? $0 : nil }
                result[item.key] = known ?? follow(item.value, session: item.key)
            }
            if tails.isEmpty {
                timer?.cancel()
                timer = nil
            } else if timer == nil {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(100))
                timer.setEventHandler { [weak self] in self?.look() }
                timer.resume()
                self.timer = timer
            }
        }
    }

    private static func file(at path: String) -> (id: UInt64, size: UInt64)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let id = attributes[.systemFileNumber] as? UInt64, let size = attributes[.size] as? UInt64 else { return nil }
        return (id, size)
    }

    /// Starts at the end of the log. Of one that does not exist yet, all will be new.
    private func follow(_ path: String, session: String) -> Tail {
        guard let file = Self.file(at: path) else { return Tail(path: path) }
        // The interruption of the last turn is among the last lines.
        var tail = Tail(path: path, file: file.id, offset: file.size - min(file.size, 64 * 1024))
        for line in Self.newLines(&tail) { _ = tail.steps.read(line) }
        // Without its id it may be any earlier turn.
        let isInterrupted = tail.steps.isInterrupted && tail.steps.turnID != nil, superseded = tail.steps.takeSuperseded()
        if isInterrupted || !superseded.isEmpty {
            report(session, 0, tail.steps.runningTool, isInterrupted, tail.steps.turnID, superseded)
        }
        tail.steps.isInterrupted = false
        return tail
    }

    /// The lines completed since the last time.
    private static func newLines(_ tail: inout Tail) -> [Data] {
        guard let handle = FileHandle(forReadingAtPath: tail.path) else { return [] }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: tail.offset)) != nil, let data = try? handle.readToEnd() else { return [] }
        tail.offset += UInt64(data.count)
        var lines = (tail.rest + data).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }
        tail.rest = lines.removeLast()
        return lines
    }

    private func look() {
        for (session, var tail) in tails {
            guard let file = Self.file(at: tail.path) else { continue }
            // Cut or replaced.
            if file.size < tail.offset || (tail.file != nil && tail.file != file.id) {
                tails[session] = follow(tail.path, session: session)
                continue
            }
            guard file.size > tail.offset else { continue }
            tail.file = file.id
            let lines = Self.newLines(&tail)
            let count = lines.filter { tail.steps.read($0) }.count, superseded = tail.steps.takeSuperseded()
            tails[session] = tail
            if !lines.isEmpty {
                report(session, count, tail.steps.runningTool, tail.steps.isInterrupted, tail.steps.turnID, superseded)
            }
        }
    }
}
