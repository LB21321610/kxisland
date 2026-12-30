// Tests of CodexStepWatcher. The log lines are written after the rollout
// format; none is a recording of a real session.

import Foundation

var passed = 0
var failed = 0
func expect<T: Equatable>(_ got: T, _ wanted: T, _ name: String) {
    if got == wanted { passed += 1 } else { failed += 1; print("FAIL \(name): got \(got), wanted \(wanted)") }
}

func line(_ type: String, _ payload: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["timestamp": "2026-12-29T12:00:00.000Z", "type": type, "payload": payload])
}
func call(_ id: String, _ name: String = "exec", type: String = "custom_tool_call") -> Data {
    line("response_item", ["type": type, "call_id": id, "name": name])
}
/// The start or an end of a turn.
func turn(_ type: String, _ id: String? = nil, root: String? = nil) -> Data {
    var payload = ["type": type]
    payload["turn_id"] = id
    payload["root_turn_id"] = root
    return line("event_msg", payload)
}
func output(_ id: String, type: String = "custom_tool_call_output") -> Data {
    line("response_item", ["type": type, "call_id": id, "output": "ok"])
}

do { // One call after the other.
    var steps = CodexSteps()
    expect(steps.read(call("a")), true, "a call is a step")
    expect(steps.runningTool, "exec", "it runs")
    expect(steps.read(output("a")), true, "its result is a step")
    expect(steps.runningTool, nil, "it is over")
    expect(steps.read(call("b", "shell", type: "function_call")), true, "the older kind of call")
    expect(steps.read(output("b", type: "function_call_output")), true, "and its result")
    expect(steps.runningTool, nil, "over, too")
}

do { // Two at once: over only when both are.
    var steps = CodexSteps()
    _ = steps.read(call("a", "one"))
    _ = steps.read(call("b", "two"))
    _ = steps.read(output("a"))
    expect(steps.runningTool, "two", "the other one still runs")
    _ = steps.read(output("b"))
    expect(steps.runningTool, nil, "both over")
}

do { // Written once, when they are over: a step, but nothing runs afterwards.
    var steps = CodexSteps()
    expect(steps.read(line("response_item", ["type": "web_search_call", "status": "completed"])), true, "a web search is a step")
    expect(steps.runningTool, nil, "and over")
}

do { // The end of a turn ends its calls, also those without a result.
    for end in ["task_started", "turn_started", "task_complete", "turn_complete", "turn_aborted"] {
        var steps = CodexSteps()
        _ = steps.read(call("a"))
        expect(steps.read(line("event_msg", ["type": end])), false, "\(end) is no step")
        expect(steps.runningTool, nil, "\(end): nothing runs")
    }
}

do { // Interrupted, until the next turn starts.
    var steps = CodexSteps()
    _ = steps.read(call("a"))
    expect(steps.isInterrupted, false, "at work")
    _ = steps.read(line("event_msg", ["type": "turn_aborted", "reason": "interrupted"]))
    _ = steps.read(line("event_msg", ["type": "item_completed"]))
    expect(steps.isInterrupted, true, "interrupted")
    _ = steps.read(line("event_msg", ["type": "task_started"]))
    expect(steps.isInterrupted, false, "a new turn")
    _ = steps.read(line("event_msg", ["type": "task_complete"]))
    expect(steps.isInterrupted, false, "finished is not interrupted")
}

do { // Codex has two names for the start and for the end of a turn.
    for (start, end) in [("task_started", "task_complete"), ("turn_started", "turn_complete")] {
        var steps = CodexSteps()
        _ = steps.read(turn("turn_aborted", "A"))
        _ = steps.read(turn(start, "B"))
        _ = steps.read(call("b"))
        expect(steps.isInterrupted, false, "\(start): B is at work")
        _ = steps.read(turn(end, "B"))
        expect(steps.isInterrupted, false, "\(end): B is finished, not interrupted")
        expect(steps.runningTool, nil, "\(end): nothing runs")
    }
}

do { // Which turn it is, and an end that comes late.
    var steps = CodexSteps()
    _ = steps.read(turn("task_started", "A"))
    _ = steps.read(turn("turn_aborted", "A"))
    expect(steps.turnID, "A", "A was interrupted")
    _ = steps.read(turn("task_started", "B"))
    _ = steps.read(call("b"))
    _ = steps.read(turn("turn_aborted", "A"))
    expect(steps.isInterrupted, false, "A's late end does not end B")
    expect(steps.turnID, "B", "it is still B")
    expect(steps.runningTool, "exec", "whose tool still runs")
    _ = steps.read(turn("turn_aborted", "B"))
    expect(steps.isInterrupted, true, "B's own end does")

    // The root is the turn that led to this one; hooks know a turn by its own id.
    var woken = CodexSteps()
    _ = woken.read(turn("task_started", "B", root: "A"))
    expect(woken.turnID, "B", "a turn is known by its own id")
}

do { // An interrupted turn that another has followed.
    var steps = CodexSteps()
    _ = steps.read(turn("task_started", "A"))
    _ = steps.read(turn("turn_aborted", "A"))
    expect(steps.takeSuperseded(), [], "A is the last one so far")
    _ = steps.read(turn("task_started", "B"))
    expect(steps.takeSuperseded(), ["A"], "B follows A")
    expect(steps.takeSuperseded(), [], "told once")
    _ = steps.read(turn("turn_aborted", "A"))
    expect(steps.takeSuperseded(), ["A"], "A's late end")
    _ = steps.read(turn("task_complete", "B"))
    _ = steps.read(turn("task_started", "C"))
    expect(steps.takeSuperseded(), [], "B was finished, not interrupted")
}

do { // Everything else.
    var steps = CodexSteps()
    expect(steps.read(line("response_item", ["type": "message", "role": "assistant"])), false, "a message")
    expect(steps.read(line("response_item", ["type": "reasoning"])), false, "a thought")
    expect(steps.read(line("event_msg", ["type": "token_count"])), false, "a count")
    expect(steps.read(Data("{\"type\":\"response_it".utf8)), false, "half a line")
    expect(steps.read(Data()), false, "nothing")
}

// Following files.

struct Report: Equatable { var session: String, steps: Int, tool: String?, isInterrupted = false, turn: String? = nil, superseded: [String] = [] }
final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Report] = []
    func add(_ report: Report) { lock.withLock { all.append(report) } }
    func take() -> [Report] {
        Thread.sleep(forTimeInterval: 0.25)
        return lock.withLock { defer { all = [] }; return all }
    }
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func append(_ data: Data, to url: URL) {
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    let handle = try! FileHandle(forWritingTo: url)
    _ = try! handle.seekToEnd()
    handle.write(data)
    try! handle.close()
}
let end = Data("\n".utf8)

do {
    let reports = Reports(), log = folder.appendingPathComponent("log.jsonl"), later = folder.appendingPathComponent("later.jsonl")
    append(call("old") + end + output("old") + end, to: log)
    let watcher = CodexStepWatcher(interval: 0.05) { reports.add(Report(session: $0, steps: $1, tool: $2, isInterrupted: $3, turn: $4, superseded: $5)) }
    watcher.watch(["s": log.path, "t": later.path])
    expect(reports.take(), [], "what was there before is no news")

    append(call("a") + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 1, tool: "exec")], "a call")
    append(output("a") + end + call("b", "two") + end + output("b") + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 3, tool: nil)], "quick ones are counted one by one")
    append(line("response_item", ["type": "reasoning"]) + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 0, tool: nil)], "no step, but it lives")

    let whole = call("c", "three") + end
    append(whole.prefix(30), to: log)
    expect(reports.take(), [], "half a line waits")
    append(whole.dropFirst(30), to: log)
    expect(reports.take(), [Report(session: "s", steps: 1, tool: "three")], "for its other half")

    append(call("x") + end, to: later)
    expect(reports.take(), [Report(session: "t", steps: 1, tool: "exec")], "a file that comes later is read from its start")

    let abort = line("event_msg", ["type": "turn_aborted"]) + end, start = line("event_msg", ["type": "task_started"]) + end
    append(abort, to: later)
    expect(reports.take(), [Report(session: "t", steps: 0, tool: nil, isInterrupted: true)], "interrupted")
    append(start, to: later)
    expect(reports.take(), [Report(session: "t", steps: 0, tool: nil)], "and on again")
    append(abort + start, to: later)
    expect(reports.take(), [Report(session: "t", steps: 0, tool: nil)], "the next turn follows at once: it is not the one interrupted")

    // Asked again for the same files, it goes on where it was.
    watcher.watch(["s": log.path])
    append(output("c") + end, to: log)
    append(output("x") + end, to: later)
    expect(reports.take(), [Report(session: "s", steps: 1, tool: nil)], "goes on with one, leaves the other")

    watcher.watch([:])
    append(call("d") + end, to: log)
    expect(reports.take(), [], "not watched any more")
    watcher.watch(["s": log.path])
    expect(reports.take(), [], "nothing from the time between")
}

do { // What happened just before the watch began.
    let reports = Reports()
    let watcher = CodexStepWatcher(interval: 0.05) { reports.add(Report(session: $0, steps: $1, tool: $2, isInterrupted: $3, turn: $4, superseded: $5)) }
    func log(_ name: String, _ lines: Data...) -> URL {
        let url = folder.appendingPathComponent(name)
        append(lines.reduce(Data()) { $0 + $1 + end }, to: url)
        return url
    }
    let long = log("long.jsonl", line("event_msg", ["type": "agent_message", "message": String(repeating: "x", count: 300_000)]),
                   turn("task_started", "A"), call("a"), turn("turn_aborted", "A"))
    let next = log("next.jsonl", turn("turn_aborted", "A"), turn("task_started", "B"))
    let old = log("old.jsonl", turn("turn_aborted"))
    watcher.watch(["long": long.path, "next": next.path, "old": old.path])
    expect(reports.take().sorted { $0.session < $1.session },
           [Report(session: "long", steps: 0, tool: nil, isInterrupted: true, turn: "A"),
            Report(session: "next", steps: 0, tool: nil, turn: "B", superseded: ["A"])],
           "an interruption before the watch is told, unless it does not say which turn it was")

    // Half a line that was there already.
    let half = folder.appendingPathComponent("half.jsonl"), abort = turn("turn_aborted", "A") + end
    append(turn("task_started", "A") + end + abort.prefix(20), to: half)
    watcher.watch(["half": half.path])
    expect(reports.take(), [], "half an interruption waits")
    append(abort.dropFirst(20), to: half)
    expect(reports.take(), [Report(session: "half", steps: 0, tool: nil, isInterrupted: true, turn: "A")], "for its other half")
}

do { // Watched from the middle of a turn: which one it is and what runs is known.
    let reports = Reports(), log = folder.appendingPathComponent("middle.jsonl")
    append(turn("task_started", "B") + end + call("b") + end, to: log)
    let watcher = CodexStepWatcher(interval: 0.05) { reports.add(Report(session: $0, steps: $1, tool: $2, isInterrupted: $3, turn: $4, superseded: $5)) }
    watcher.watch(["s": log.path])
    expect(reports.take(), [], "middle: no news")
    append(line("response_item", ["type": "reasoning"]) + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 0, tool: "exec", turn: "B")], "middle: its tool still runs")
    append(turn("turn_aborted", "A") + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 0, tool: "exec", turn: "B", superseded: ["A"])], "middle: A's late end does not end B")

    // An interruption that was told is not told again with the next line.
    append(turn("turn_aborted", "B") + end, to: log)
    _ = reports.take()
    watcher.watch([:])
    watcher.watch(["s": log.path])
    expect(reports.take(), [Report(session: "s", steps: 0, tool: nil, isInterrupted: true, turn: "B", superseded: ["A"])], "watched again: what was interrupted is told")
    append(line("event_msg", ["type": "token_count"]) + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 0, tool: nil, turn: "B")], "told once")
}

do { // Interrupted, and the next turn at work before anyone looked.
    let reports = Reports(), log = folder.appendingPathComponent("queued.jsonl")
    append(turn("task_started", "A") + end + call("a") + end, to: log)
    let watcher = CodexStepWatcher(interval: 0.05) { reports.add(Report(session: $0, steps: $1, tool: $2, isInterrupted: $3, turn: $4, superseded: $5)) }
    watcher.watch(["s": log.path])
    _ = reports.take()
    append(turn("turn_aborted", "A") + end + turn("task_started", "B") + end + call("b", "two") + end, to: log)
    expect(reports.take(), [Report(session: "s", steps: 1, tool: "two", turn: "B", superseded: ["A"])], "A is over, B at work")
}

do { // A log that is cut or replaced is followed on, and what it held is no news.
    for isReplaced in [false, true] {
        let reports = Reports(), log = folder.appendingPathComponent("cut-\(isReplaced).jsonl"), name = isReplaced ? "replaced" : "cut"
        append(turn("task_started", "A") + end + call("a") + end + output("a") + end, to: log)
        let watcher = CodexStepWatcher(interval: 0.05) { reports.add(Report(session: $0, steps: $1, tool: $2, isInterrupted: $3, turn: $4, superseded: $5)) }
        watcher.watch(["s": log.path])
        _ = reports.take()
        // The new one is longer than the old when it is replaced, so its size alone does not tell.
        let new = turn("task_started", "A") + end + (isReplaced ? (0..<9).reduce(Data()) { $0 + call("n\($1)") + end + output("n\($1)") + end } : Data())
        try! new.write(to: log, options: isReplaced ? .atomic : [])
        expect(reports.take(), [], "\(name): no news")
        append(call("b", "two") + end, to: log)
        expect(reports.take().map { [$0.tool ?? "", "\($0.steps)"] }, [["two", "1"]], "\(name): the next call is heard")
        try! FileManager.default.removeItem(at: log)
        expect(reports.take(), [], "\(name): gone for a moment")
        append(turn("turn_aborted", "A") + end, to: log)
        expect(reports.take(), [Report(session: "s", steps: 0, tool: nil, isInterrupted: true, turn: "A")], "\(name): and so is an interruption")
    }
}

print(failed == 0 ? "OK \(passed)" : "\(failed) failed, \(passed) passed")
exit(failed == 0 ? 0 : 1)
