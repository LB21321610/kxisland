//
//  ClaudeUsageScreenParser.swift
//  boringNotch
//
//  kxisland: reads the plan usage from Claude Code's /usage panel, as shown on
//  a ClaudeTerminalScreen. Checked against Claude Code 2.1.337:
//
//      Current session
//      ██▌                                                5% used
//      Resets 1:50am (America/Toronto)
//      Current week (all models)
//      █████████████████▌                                 35% used
//      Resets Dec 9 at 7am (America/Toronto)
//
//  The panel first shows cached numbers with "Refreshing usage…"; nothing is
//  returned while that line is on screen, or when it says it could not refresh
//  them. A week's reset always has its date. Same approach as CodexBar's
//  ClaudeStatusProbe. No OpenIslandCore types, so it compiles on its own for
//  tests.
//

import Foundation

struct ClaudeUsageScreenWindow: Equatable, Sendable {
    let usedPercentage: Double
    let resetsAt: Date?
}

struct ClaudeUsageScreenReading: Equatable, Sendable {
    let session: ClaudeUsageScreenWindow?
    let week: ClaudeUsageScreenWindow?
}

enum ClaudeUsageScreenParser {
    /// How many lines below a header the percentage and reset lines may be.
    private static let lookahead = 4
    /// A session lasts 5 hours, so its reset is never further away than this.
    private static let maxSessionLead: TimeInterval = 6 * 60 * 60

    /// The panel says its numbers are old: Claude Code could not refresh them
    /// (Claude Code 2.1.303 to 2.1.356). "Partial usage data" and "Per-model
    /// breakdown unavailable" are not that: both windows are new then.
    static func couldNotRefresh(lines: [String]) -> Bool {
        lines.contains { line in
            let text = line.trimmingCharacters(in: .whitespaces).lowercased()
            return ["showing last-known usage", "couldn't refresh usage data", "could not refresh usage data"].contains(where: text.hasPrefix)
        }
    }

    /// The usage on screen, or nil while the panel is missing, still
    /// refreshing, could not be refreshed, or shows neither window.
    static func parse(lines: [String], now: Date) -> ClaudeUsageScreenReading? {
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        if trimmed.contains(where: { $0.lowercased().hasPrefix("refreshing usage") }) || couldNotRefresh(lines: lines) { return nil }

        let sessionHeader = trimmed.firstIndex { $0.lowercased().hasPrefix("current session") }
        let weekHeaders = trimmed.indices.filter { trimmed[$0].lowercased().hasPrefix("current week") }
        let weekHeader = weekHeaders.first { trimmed[$0].lowercased().contains("all models") }
            ?? weekHeaders.first { !trimmed[$0].contains("(") }
            ?? weekHeaders.first

        let session = sessionHeader.flatMap { window(after: $0, in: trimmed, now: now) }.map { endingToday($0, now: now) }
        let week = weekHeader.flatMap { window(after: $0, in: trimmed, now: now) }
        guard session != nil || week != nil else { return nil }
        return ClaudeUsageScreenReading(session: session, week: week)
    }

    private static func window(after header: Int, in lines: [String], now: Date) -> ClaudeUsageScreenWindow? {
        let end = min(lines.count, header + 1 + lookahead)
        guard header + 1 < end else { return nil }
        var used: Double?
        var resetsAt: Date?
        for index in (header + 1)..<end {
            let line = lines[index]
            let lower = line.lowercased()
            // The next window's header ends this one.
            if lower.hasPrefix("current ") { break }
            if used == nil, let value = percentage(in: line) { used = value }
            if resetsAt == nil, lower.hasPrefix("resets") { resetsAt = resetDate(line, now: now) }
        }
        guard let used else { return nil }
        return ClaudeUsageScreenWindow(usedPercentage: used, resetsAt: resetsAt)
    }

    /// Just after its reset the panel can still show the old session: its time
    /// alone was then read as tomorrow's (see `resetDate`), but has just passed.
    private static func endingToday(_ session: ClaudeUsageScreenWindow, now: Date) -> ClaudeUsageScreenWindow {
        guard let resetsAt = session.resetsAt, resetsAt.timeIntervalSince(now) > maxSessionLead else { return session }
        return ClaudeUsageScreenWindow(usedPercentage: session.usedPercentage, resetsAt: resetsAt.addingTimeInterval(-24 * 60 * 60))
    }

    /// "35% used" → 35, "65% left" → 35.
    static func percentage(in line: String) -> Double? {
        let pattern = #"(\d{1,3}(?:\.\d+)?)\s*%\s*(used|left)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let numberRange = Range(match.range(at: 1), in: line),
              let kindRange = Range(match.range(at: 2), in: line),
              let value = Double(line[numberRange]), (0...100).contains(value) else { return nil }
        return line[kindRange].lowercased() == "left" ? 100 - value : value
    }

    /// "Resets 1:50am (America/Toronto)", "Resets Dec 9 at 7am (America/Toronto)",
    /// and in another year "Resets Jan 6, 2027 at 7am (America/Toronto)".
    /// A time alone is its next occurrence; a date without a year is this
    /// year, or next year when more than a day has passed since it. Nil when
    /// the text is not recognised (the gauge then shows no countdown).
    static func resetDate(_ line: String, now: Date) -> Date? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("resets") { text = String(text.dropFirst(6)) }
        var timeZone = TimeZone.current
        if let open = text.firstIndex(of: "("), let close = text[open...].firstIndex(of: ")") {
            let name = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if let zone = TimeZone(identifier: name) { timeZone = zone }
            text = String(text[..<open])
        }
        text = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard !text.isEmpty else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.defaultDate = nil

        for format in ["h:mma", "ha"] {
            formatter.dateFormat = format
            guard let parsed = formatter.date(from: text) else { continue }
            let time = calendar.dateComponents([.hour, .minute], from: parsed)
            guard let today = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                            second: 0, of: now) else { return nil }
            return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)
        }

        for format in ["MMM d, yyyy 'AT' h:mma", "MMM d, yyyy 'AT' ha", "MMM d, yyyy, h:mma", "MMM d, yyyy, ha"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }

        for format in ["MMM d 'AT' h:mma", "MMM d 'AT' ha", "MMM d, h:mma", "MMM d, ha", "MMM d"] {
            formatter.dateFormat = format
            guard let parsed = formatter.date(from: text) else { continue }
            var parts = calendar.dateComponents([.month, .day, .hour, .minute], from: parsed)
            parts.year = calendar.component(.year, from: now)
            parts.second = 0
            guard var date = calendar.date(from: parts) else { return nil }
            if now.timeIntervalSince(date) > 24 * 60 * 60,
               let next = calendar.date(byAdding: .year, value: 1, to: date) {
                date = next
            }
            return date
        }
        return nil
    }
}

/// What Claude Code's screen shows, judged from the screen's text with all
/// whitespace removed, lowercased (ClaudeTerminalScreen.compactText).
/// Phrases checked against Claude Code 2.1.337.
enum ScreenText {
    enum Kind: Equatable {
        case unknown
        /// "Select login method", "Not logged in · run /login", the first-run
        /// theme picker: only the user can deal with these.
        case needsLogin
        /// The "Do you trust the files in this folder?" prompt.
        case trust
        /// Some other list of choices.
        case otherChoice
        /// The input box with its footer.
        case ready
    }

    static let loginMarkers = [
        "selectloginmethod", "notloggedin", "pleaserun/login", "run/login",
        "invalidapikey", "oauthtokenhasbeenrevoked", "oauthtokenrevoked",
        "choosethetextstyle",
    ]
    static let trustMarkers = [
        "doyoutrustthefilesinthisfolder", "yes,itrustthisfolder", "quicksafetycheck",
    ]
    static let choiceMarkers = ["entertoconfirm", "entertoselect", "esctocancel"]
    static let readyMarkers = ["forshortcuts", "shift+tabtocycle"]

    /// "Your login expires in 2 days · run /login to renew", shown from a few days
    /// before the login ends (Claude Code 2.1.356): the login still works.
    private static let expiryNotice = #"expires[a-z0-9]*[^a-z0-9/]{0,3}run/login"#

    static func classify(_ screenText: String) -> Kind {
        let text = screenText.replacingOccurrences(of: expiryNotice, with: "", options: .regularExpression)
        if loginMarkers.contains(where: text.contains) { return .needsLogin }
        if trustMarkers.contains(where: text.contains) { return .trust }
        if choiceMarkers.contains(where: text.contains) { return .otherChoice }
        if readyMarkers.contains(where: text.contains) { return .ready }
        return .unknown
    }

    /// What the notice above says about the login's end.
    enum LoginNotice: Equatable, Sendable {
        /// No notice: the login does not end soon.
        case none
        /// To the day or hour it names.
        case ends(Date)
        /// There is a notice, but its time was not understood.
        case unreadable
    }

    static func loginNotice(_ text: String, now: Date) -> LoginNotice {
        let pattern = #"(?:login|sign-in)expires(?:(today|tomorrow)|in(?:lessthan)?(an?|\d{1,3})(day|hour|minute))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return .none }
        func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
        if let day = group(1) {
            let calendar = Calendar.current
            let end = calendar.date(byAdding: .day, value: day == "today" ? 1 : 2, to: calendar.startOfDay(for: now))
            return end.map(LoginNotice.ends) ?? .unreadable
        }
        guard let number = group(2), let unit = group(3) else { return .unreadable }
        let seconds: TimeInterval = ["day": 86_400, "hour": 3600][unit] ?? 60
        return .ends(now.addingTimeInterval((Double(number) ?? 1) * seconds))
    }

    static func containsCursorQuery(_ bytes: [UInt8]) -> Bool {
        let query: [UInt8] = [0x1B, 0x5B, 0x36, 0x6E] // ESC [ 6 n
        guard bytes.count >= query.count else { return false }
        for start in 0...(bytes.count - query.count) where Array(bytes[start..<start + query.count]) == query {
            return true
        }
        return false
    }
}
