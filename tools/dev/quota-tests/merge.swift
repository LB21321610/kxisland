// Tests of which of Claude's three usage sources is shown (ClaudeQuotaMerge).

import Foundation
import OpenIslandCore

private typealias M = ClaudeQuotaMerge
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

/// Usage read at minute `read`; the windows end at the given minutes.
private func usage(_ five: Double?, ends fiveEnds: Double? = 120, week: Double? = nil, weekEnds: Double? = 4000, read: Double) -> ClaudeUsageSnapshot {
    ClaudeUsageSnapshot(fiveHour: five.map { ClaudeUsageWindow(usedPercentage: $0, resetsAt: fiveEnds.map(at)) },
                        sevenDay: week.map { ClaudeUsageWindow(usedPercentage: $0, resetsAt: weekEnds.map(at)) },
                        cachedAt: at(read))
}

/// The source shown at minute `now`. `changed`: when Claude Code's numbers last changed.
private func shown(account: ClaudeUsageSnapshot? = nil, file: ClaudeUsageSnapshot? = nil, code: ClaudeUsageSnapshot? = nil,
                   changed: Double? = nil, now: Double) -> String? {
    M.newest(of: M.sources(account: account, statusLine: file, claudeCode: code,
                           claudeCodeChangedAt: changed.map(at) ?? code?.cachedAt), now: at(now))?.name
}

/// The 5-hour usage that counts after the file was read with these numbers;
/// each is (minute it was written, usage).
private func file(_ writes: [(Double, Double)], ends: Double = 120) -> ClaudeStatusLineReading {
    var reading = ClaudeStatusLineReading()
    for (minute, used) in writes { reading.read(usage(used, ends: ends, read: minute), now: at(minute)) }
    return reading
}
private func five(_ reading: ClaudeStatusLineReading) -> Double? { reading.current?.fiveHour?.usedPercentage }

func mergeTests() {
    // MARK: As before

    equal("nothing read", shown(now: 0), nil)
    equal("the newer one", shown(account: usage(50, read: 0), file: usage(51, read: 3), now: 3), "status line")
    equal("less in the same window is older", shown(account: usage(60, read: 0), file: usage(40, read: 3), now: 3), "account")
    equal("one point less is rounding", shown(account: usage(60, read: 0), file: usage(59, read: 3), now: 3), "status line")
    equal("the account overrules old numbers", shown(account: usage(20, read: 11), file: usage(60, read: 0), code: usage(60, read: 0), now: 11), "account")
    equal("not numbers nearly as new", shown(account: usage(20, read: 9), code: usage(60, read: 0), now: 9), "Claude Code")

    // MARK: Usage that really dropped (review item 2)

    equal("Claude Code overrules an old account", shown(account: usage(nil, week: 80, read: 0), code: usage(nil, week: 16, read: 360), now: 360), "Claude Code")
    equal("not an account nearly as new", shown(account: usage(nil, week: 80, read: 0), code: usage(nil, week: 16, read: 9), now: 9), "account")
    equal("Claude Code overrules an old status line", shown(file: usage(80, read: 0), code: usage(16, read: 11), now: 11), "Claude Code")
    equal("Claude Code repeating its numbers proves nothing",
          shown(account: usage(80, read: 0), code: usage(40, read: 60), changed: 1, now: 60), "account")
    equal("the status line overrules an old account", shown(account: usage(80, read: 0), file: usage(16, read: 61), now: 61), "status line")
    equal("not one from the last hour", shown(account: usage(80, read: 0), file: usage(16, read: 59), now: 59), "account")
    equal("the account is back", shown(account: usage(17, read: 400), file: usage(80, read: 0), code: usage(16, read: 360), now: 400), "account")

    let first = usage(40, week: 30, read: 0)
    equal("Claude Code's first numbers", M.changedAt(first, previous: nil, changedAt: nil), at(0))
    equal("the same numbers again", M.changedAt(usage(40, ends: 121, week: 30, read: 15), previous: first, changedAt: at(0)), at(0))
    equal("other numbers", M.changedAt(usage(41, week: 30, read: 15), previous: first, changedAt: at(0)), at(15))
    equal("the same usage in a new window", M.changedAt(usage(40, ends: 420, week: 30, read: 125), previous: first, changedAt: at(0)), at(125))

    // MARK: Windows that ended (item 4)

    let fresh = usage(10, ends: 415, week: 30, read: 125)
    equal("an ended window written later", shown(file: usage(92, week: 29.5, read: 130), code: fresh, now: 130), "Claude Code")
    equal("the same with the account", shown(account: fresh, file: usage(92, week: 29.5, read: 130), now: 130), "account")
    equal("an ended week written later", shown(file: usage(5, ends: 300, week: 90, weekEnds: 100, read: 130),
                                               code: usage(5, ends: 300, week: 1, weekEnds: 10180, read: 125), now: 130), "Claude Code")
    equal("an unused window has no reset time", shown(account: usage(0, ends: nil, week: 30, read: 125),
                                                     file: usage(92, week: 29.5, read: 130), now: 130), "account")
    equal("no reset time, but read before the reset", shown(account: usage(50, ends: nil, read: 110), file: usage(92, read: 130), now: 130), "status line")
    equal("an ended window is all there is", shown(account: usage(80, read: 100), file: usage(92, read: 110), now: 130), "status line")
    equal("reset times rounded differently are one window", shown(account: usage(92, ends: 120, read: 119), code: usage(80, ends: 121, read: 118), now: 120.5), "account")
    equal("an ended window overrules nothing", shown(account: usage(50, ends: 415, week: 30, read: 125), code: usage(92, week: 10, read: 200), now: 200), "account")
    check("behind once its window ended", M.isBehind(usage(92, read: 130), fresh, now: at(130)))
    check("the new window is not behind", !M.isBehind(usage(10, ends: 415, week: 20, read: 125), usage(92, week: 30, read: 130), now: at(130)))

    // MARK: Whether the status line is enough (else Claude Code is started)

    func current(account: ClaudeUsageSnapshot? = nil, file: ClaudeUsageSnapshot, code: ClaudeUsageSnapshot? = nil, now: Double) -> Bool {
        M.isStatusLineCurrent(in: M.sources(account: account, statusLine: file, claudeCode: code, claudeCodeChangedAt: code?.cachedAt), now: at(now))
    }
    check("the status line alone", current(file: usage(40, read: 0), now: 1))
    check("not behind the account", !current(account: usage(60, read: 0), file: usage(40, read: 1), now: 1))
    check("not one that is overruled", !current(file: usage(80, read: 0), code: usage(16, read: 11), now: 11))
    check("an overruled account does not count",
          current(account: usage(80, read: 0), file: usage(17, read: 370), code: usage(16, read: 360), now: 370))

    // MARK: Several sessions write the status line file (item 5)

    equal("usage grows", five(file([(0, 40), (1, 60)])), 60)
    equal("an idle session's old numbers", five(file([(0, 60), (1, 40)])), 60)
    equal("sessions taking turns", five(file([(0, 60), (4, 40), (8, 61), (12, 40), (16, 62), (20, 45)])), 62)
    equal("an idle session after a break, then its answer", five(file([(0, 60), (180, 40), (181, 61)], ends: 290)), 61)
    equal("the numbers' own time stays", file([(0, 60), (5, 60), (6, 40)]).current?.cachedAt, at(0))
    equal("written once is not lasting", five(file([(0, 60), (1, 40), (1, 40)])), 60)
    equal("a drop that lasts", five(file([(0, 80), (1, 16), (6, 17), (11, 17)])), 17)
    equal("its time is when it changed", file([(0, 80), (1, 16), (6, 17), (11, 17)]).current?.cachedAt, at(6))
    equal("not lasting yet", five(file([(0, 80), (1, 16), (10, 17)])), 80)
    equal("a new window", five({ var r = file([(0, 80)]); r.read(usage(3, ends: 415, read: 125), now: at(125)); return r }()), 3)
    equal("an ended window does not come back", five({
        var r = file([(125, 10)], ends: 415)
        for minute in [130.0, 141, 160] { r.read(usage(92, read: minute), now: at(minute)) }
        return r
    }()), 10)
    equal("nor once the later one ended too", five({
        var r = file([(125, 10)], ends: 415)
        r.read(usage(92, read: 420), now: at(420))
        return r
    }()), 10)
    equal("no file", five({ var r = file([(0, 80)]); r.read(nil, now: at(1)); return r }()), nil)

    // MARK: All of it together

    var dropped = file([(0, 80), (1, 16)])
    dropped.confirmDrop(by: usage(16, read: 2), now: at(2))
    equal("the account confirms a drop", five(dropped), 16)
    equal("and is shown at once", shown(account: usage(16, read: 2), file: dropped.current, now: 2), "account")
    var idle = file([(0, 62), (1, 40)])
    idle.confirmDrop(by: usage(58, read: 2), now: at(2))
    equal("an account a little behind confirms nothing", five(idle), 62)
    var early = file([(5, 62), (6, 40)])
    early.confirmDrop(by: usage(40, read: 1), now: at(6))
    equal("nor does one read before the higher numbers", five(early), 62)
    let lasting = file([(300, 80), (361, 16), (366, 17), (371, 18)], ends: 500)
    equal("no account, no Claude Code: a drop still shows",
          shown(account: usage(80, ends: 500, read: 300), file: lasting.current, now: 371), "status line")
}
