// Tests of the Codex cost scanner and price formula. The log lines are written
// after the rollout format; none is a recording of a real session.

import Foundation
import os

/// Stand-in for the app's logger so the price cache can compile on its own.
final class ClaudeIslandModel {
    static let logger = Logger(subsystem: "kxisland.test", category: "cost")
}

var passed = 0
var failed: [String] = []
func check(_ name: String, _ condition: Bool, _ got: @autoclosure () -> Any = "") {
    if condition { passed += 1 } else { failed.append(name); print("FAIL \(name) \(got())") }
}
func equal<T: Equatable>(_ name: String, _ a: T, _ b: T) { check(name, a == b, "got \(a), wanted \(b)") }
func close(_ name: String, _ a: Double, _ b: Double) {
    check(name, abs(a - b) < 0.000001, "got \(a), wanted \(b)")
}

func line(_ object: [String: Any]) -> Data {
    let data = try! JSONSerialization.data(withJSONObject: object)
    return data
}

func record(at timestamp: String, model: String, response: String, input: Int, cached: Int, output: Int, write: Int = 0) -> Data {
    line([
        "timestamp": timestamp,
        "type": "token_usage_record",
        "payload": [
            "response_id": response,
            "model": model,
            "session_id": "sess-1",
            "usage": [
                "input_tokens": input,
                "cached_input_tokens": cached,
                "cache_write_input_tokens": write,
                "output_tokens": output,
                "reasoning_output_tokens": 0,
                "total_tokens": input + output,
            ],
        ],
    ])
}

func tokenCount(at timestamp: String, last: [String: Int]?, total: [String: Int]) -> Data {
    var info: [String: Any] = ["total_token_usage": total]
    if let last { info["last_token_usage"] = last }
    return line([
        "timestamp": timestamp,
        "type": "event_msg",
        "payload": [
            "type": "token_count",
            "info": info,
        ],
    ])
}

func usage(_ input: Int, _ cached: Int, _ output: Int, _ write: Int = 0) -> [String: Int] {
    [
        "input_tokens": input,
        "cached_input_tokens": cached,
        "cache_write_input_tokens": write,
        "output_tokens": output,
    ]
}

let turn = line([
    "timestamp": "2026-12-29T12:00:00.000Z",
    "type": "turn_context",
    "payload": ["model": "gpt-6.2-sol"],
])
let meta = line([
    "timestamp": "2026-12-29T12:00:00.000Z",
    "type": "session_meta",
    "payload": ["id": "sess-1", "session_id": "sess-1"],
])

// Records win over the snapshots of the same replies, and a repeated response counts once.
let withBoth = CodexCostScanner.parseLines([
    meta, turn,
    record(at: "2026-12-29T12:01:00.000Z", model: "gpt-6.2-sol", response: "r1", input: 1000, cached: 800, output: 20),
    tokenCount(at: "2026-12-29T12:01:00.000Z", last: usage(1000, 800, 20), total: usage(1000, 800, 20)),
    record(at: "2026-12-29T12:02:00.000Z", model: "gpt-6.2-sol", response: "r1", input: 1000, cached: 800, output: 20),
    record(at: "2026-12-29T12:03:00.000Z", model: "gpt-6.3-astra", response: "r2", input: 500, cached: 0, output: 10, write: 40),
], cutoff: 0)
equal("records, not snapshots", withBoth.count, 2)
equal("first model", withBoth.first?.model, "gpt-6.2-sol")
equal("cached stays inside input", withBoth.first?.tokens.uncached, 200)
equal("cached count", withBoth.first?.cached, 800)
equal("second model", withBoth.dropFirst().first?.model, "gpt-6.3-astra")
equal("cache write kept", withBoth.dropFirst().first?.cacheWrite, 40)
equal("display total does not add cached again", withBoth.first?.tokens.total, 1020)

// Older logs: last_token_usage is the increment. A zero last is a reset, not a bill.
let older = CodexCostScanner.parseLines([
    meta, turn,
    tokenCount(at: "2026-12-29T12:01:00.000Z", last: usage(0, 0, 0), total: usage(10_000, 9_000, 100)),
    tokenCount(at: "2026-12-29T12:02:00.000Z", last: usage(1200, 1000, 30), total: usage(11_200, 10_000, 130)),
    tokenCount(at: "2026-12-29T12:03:00.000Z", last: usage(0, 0, 0), total: usage(11_200, 10_000, 130)),
], cutoff: 0)
equal("one real increment", older.count, 1)
equal("increment model from turn", older.first?.model, "gpt-6.2-sol")
equal("increment input", older.first?.input, 1200)
equal("increment cached", older.first?.cached, 1000)
equal("session kept", older.first?.sess, "sess-1")

// No last field: the growth of the running total is the increment.
let totalsOnly = CodexCostScanner.parseLines([
    turn,
    tokenCount(at: "2026-12-29T12:01:00.000Z", last: nil, total: usage(100, 40, 5)),
    tokenCount(at: "2026-12-29T12:02:00.000Z", last: nil, total: usage(250, 180, 15)),
], cutoff: 0)
equal("total-only rows", totalsOnly.count, 2)
equal("first snapshot", totalsOnly.first?.input, 100)
equal("delta input", totalsOnly.dropFirst().first?.input, 150)
equal("delta cached", totalsOnly.dropFirst().first?.cached, 140)

// The same event written again, only later: the running total has not moved.
let repeated = CodexCostScanner.parseLines([
    meta, turn,
    tokenCount(at: "2026-12-29T12:01:00.000Z", last: usage(1200, 1000, 30), total: usage(1200, 1000, 30)),
    tokenCount(at: "2026-12-29T12:01:09.000Z", last: usage(1200, 1000, 30), total: usage(1200, 1000, 30)),
    tokenCount(at: "2026-12-29T12:02:00.000Z", last: usage(1200, 1000, 30), total: usage(2400, 2000, 60)),
], cutoff: 0)
equal("a repeated event counts once, an equal answer twice", repeated.count, 2)

// A session that went on after an update of Codex: old events, then records.
let mixed = CodexCostScanner.parseLines([
    meta, turn,
    tokenCount(at: "2026-12-29T12:01:00.000Z", last: usage(700, 0, 7), total: usage(700, 0, 7)),
    record(at: "2026-12-29T12:02:00.000Z", model: "gpt-6.2-sol", response: "r1", input: 900, cached: 600, output: 9),
    tokenCount(at: "2026-12-29T12:02:00.100Z", last: usage(900, 600, 9), total: usage(1600, 600, 16)),
], cutoff: 0)
equal("old events before the first record count", mixed.map(\.input), [700, 900])

// A fork: its parent's events again, all stamped with the time of the fork.
let fork = CodexCostScanner.parseLines([
    line(["timestamp": "2026-12-29T15:00:00.000Z", "type": "session_meta", "payload": ["id": "sess-2", "forked_from_id": "sess-1"]]),
    line(["timestamp": "2026-12-29T15:00:00.010Z", "type": "session_meta", "payload": ["id": "sess-1"]]),
    turn,
    tokenCount(at: "2026-12-29T15:00:00.020Z", last: usage(1000, 0, 10), total: usage(1000, 0, 10)),
    tokenCount(at: "2026-12-29T15:00:00.030Z", last: usage(2000, 900, 20), total: usage(3000, 900, 30)),
    tokenCount(at: "2026-12-29T15:00:07.000Z", last: usage(3000, 2000, 5), total: usage(6000, 2900, 35)),
], cutoff: 0)
equal("a fork counts only its own answers", fork.map(\.input), [3000])

// The id of a turn (UUIDv7) holds the time it began: the parent's turns began before
// the fork, however late their copies were written and however soon the fork answered.
func turnBegan(_ began: String) -> Data {
    let milliseconds = Int(ISO8601DateFormatter().date(from: began)!.timeIntervalSince1970 * 1000)
    let hex = String(format: "%012lx", milliseconds)
    return line(["timestamp": "2026-12-29T15:00:00.100Z", "type": "turn_context",
                 "payload": ["model": "gpt-6.2-sol", "turn_id": "\(hex.prefix(8))-\(hex.suffix(4))-7000-8000-000000000000"]])
}
let slowFork = CodexCostScanner.parseLines([
    line(["timestamp": "2026-12-29T15:00:00.100Z", "type": "session_meta",
          "payload": ["id": "sess-2", "forked_from_id": "sess-1", "timestamp": "2026-12-29T15:00:00.000Z"]]),
    turnBegan("2026-12-29T14:00:00Z"),
    tokenCount(at: "2026-12-29T15:00:00.120Z", last: usage(1000, 0, 10), total: usage(1000, 0, 10)),
    tokenCount(at: "2026-12-29T15:00:03.000Z", last: usage(2000, 900, 20), total: usage(3000, 900, 30)),
    turnBegan("2026-12-29T15:00:01Z"),
    tokenCount(at: "2026-12-29T15:00:04.000Z", last: usage(3000, 2000, 5), total: usage(6000, 2900, 35)),
], cutoff: 0)
equal("copies that were written slowly do not count", slowFork.map(\.input), [3000])
let quickFork = CodexCostScanner.parseLines([
    line(["timestamp": "2026-12-29T15:00:00.100Z", "type": "session_meta",
          "payload": ["id": "sess-2", "forked_from_id": "sess-1", "timestamp": "2026-12-29T15:00:00.000Z"]]),
    turnBegan("2026-12-29T14:00:00Z"),
    tokenCount(at: "2026-12-29T15:00:00.120Z", last: usage(1000, 0, 10), total: usage(1000, 0, 10)),
    turnBegan("2026-12-29T15:00:00Z"),
    tokenCount(at: "2026-12-29T15:00:01.500Z", last: usage(3000, 2000, 5), total: usage(4000, 2000, 15)),
], cutoff: 0)
equal("a quick first answer of a fork counts", quickFork.map(\.input), [3000])

func summary(_ week: Double?) -> ClaudeCostSummary {
    var summary = ClaudeCostSummary()
    summary.weekWindow = week.map { .init(cost: $0, tokens: 10) }
    return summary
}
equal("two known weeks add up", ClaudeCostSummary.combined(summary(2), summary(3)).weekWindow, .init(cost: 5, tokens: 20))
check("an unknown week leaves the sum unknown", ClaudeCostSummary.combined(summary(nil), summary(3)).weekWindow == nil)

let weekNow = ISO8601DateFormatter().date(from: "2026-12-29T18:00:00Z")!
func codexWeek(_ resetsAt: Date?) -> ClaudeCostTotal? {
    CodexCostScanner.summarize(withBoth, weekResetsAt: resetsAt, hasNoLogs: false, now: weekNow).weekWindow
}
check("no weekly reset, no Codex week", codexWeek(nil) == nil)
check("nor after a reset that has passed", codexWeek(weekNow.addingTimeInterval(-60)) == nil)
equal("the week before the reset counts", codexWeek(weekNow.addingTimeInterval(86_400))?.tokens, 1570)

let rates = CodexBuiltInPricing.table["gpt-6.2-sol"]!
let small = CodexModelPricing.cost(
    tokens: CodexCostTokens(input: 100_000, cached: 80_000, cacheWrite: 0, output: 1_000),
    rates: rates
)
// 20k uncached * $2 + 80k cached * $0.10 + 1k output * $10, per million
let standardWanted = 0.058
close("standard price", small, standardWanted)

let long = CodexModelPricing.cost(
    tokens: CodexCostTokens(input: 300_000, cached: 200_000, cacheWrite: 0, output: 1_000),
    rates: rates
)
// over 272k: whole request at the long tier ($4 / $0.20 / $15)
let longWanted = 0.455
close("long context", long, longWanted)

equal("strips a date", CodexModelPricing.modelIDCandidates("gpt-5.4-2026-12-01").contains("gpt-5.4"), true)
equal("unknown placeholder", CodexModelPricing.modelIDCandidates("<synthetic>").isEmpty, true)

if CommandLine.arguments.count > 1 {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    let small = CodexCostScanner.parseFile(folder.appendingPathComponent("sessions/log.jsonl.zst"), cutoff: 0)
    equal("archive rows", small?.map(\.input), [42])
    // Over 64 MB unpacked, two frames, and a line that is longer than a piece.
    let large = CodexCostScanner.parseFile(folder.appendingPathComponent("sessions/large.jsonl.zst"), cutoff: 0)
    equal("rows at both ends of a large archive", large?.map(\.input), [42, 43])
    let broken = folder.appendingPathComponent("sessions/broken.jsonl.zst")
    check("an archive that is cut off cannot be read", CodexCostScanner.parseFile(broken, cutoff: 0) == nil)

    let now = ISO8601DateFormatter().date(from: "2026-12-29T18:00:00Z")!
    let scanner = CodexCostScanner(roots: [folder.appendingPathComponent("sessions")], cacheURL: folder.appendingPathComponent("cache.json"))
    equal("one file of three cannot be read", scanner.scan(now: now).changedFiles, 2)
    try! Data(contentsOf: folder.appendingPathComponent("whole.jsonl.zst")).write(to: broken)
    equal("and is read once it can be", scanner.scan(now: now).changedFiles, 1)
}

if failed.isEmpty {
    print("ok \(passed)")
} else {
    print("\(failed.count) failed, \(passed) passed")
    exit(1)
}
