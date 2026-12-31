//
//  ClaudeQuotaRecordView.swift
//  boringNotch
//
//  kxisland: the Usage tab's "Quota record" page (right column, next to the
//  cost page). The weekly peak of the last four weeks and this one, how often
//  the 5-hour quota ran out, and a plan suggestion (ClaudePlanAdvisor). Laid
//  out no taller than the cost page, so the notch does not grow.
//

import SwiftUI

struct ClaudeQuotaRecordPane: View {
    let advice: ClaudePlanAdvice
    let palette: ClaudeQuotaPaletteChoice
    let now: Date
    /// Of the extra usage; nil is dollars.
    let currency: String?

    /// Four weeks that ended and the current one.
    private static let slots = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 4)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 3)
            ClaudeWeekBars(slots: slots, palette: palette)
                .frame(height: 28)
                .accessibilityHidden(true)
            HStack(spacing: ClaudeWeekBars.spacing) {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, week in
                    Text(week.map(label) ?? "—")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(week?.isCurrent == true ? .white : .gray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spokenWeeks))
            Spacer(minLength: 5)
            Text(fiveHourLine)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Text(adviceLine)
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .help(firmerText.map { Text($0) } ?? Text(verbatim: ""))
            Spacer(minLength: 0)
        }
    }

    /// Right-aligned so the current week is always last.
    private var slots: [ClaudePlanAdvice.Week?] {
        let weeks = Array(advice.weeks.suffix(Self.slots))
        return Array(repeating: nil, count: Self.slots - weeks.count) + weeks
    }

    // MARK: Text

    /// "Max · Weekly peak, last 4 weeks (dashed line = 100%)".
    private var subtitle: String {
        let text = String(localized: "Weekly peak, last 4 weeks (dashed line = 100%)")
        guard let plan = advice.plan.plan else { return text }
        return "\(plan.displayName) · \(text)"
    }

    private func label(_ week: ClaudePlanAdvice.Week) -> String {
        let percent = Int(min(week.peakUsed, 100).rounded())
        if week.isCurrent { return String(localized: "Now \(percent)%") }
        if let days = week.daysEarly, days >= 0.05 {
            return String(localized: "\(Self.oneDecimal(days)) d early")
        }
        if week.hitAt != nil { return "100%" }
        // Not read near its end (the Mac was off): the peak may have been higher.
        return week.isComplete ? "\(percent)%" : "≥\(percent)%"
    }

    private var spokenWeeks: String {
        let parts = advice.weeks.map(label)
        return String(localized: "Weekly peak, last 4 weeks: \(parts.joined(separator: ", "))")
    }

    private var fiveHourLine: String {
        let hits = advice.fiveHourHitsThisWeek
        if hits == 0 {
            if advice.plan.plan == .ultra { return String(localized: "Ultra has no 5-hour limit") }
            return String(localized: "5-hour quota: not run out this week")
        }
        if let start = advice.fiveHourPeakStartHour {
            return String(localized: "5-hour run-outs: \(hits) this week, mostly \(start)–\((start + 2) % 24)")
        }
        return String(localized: "5-hour run-outs: \(hits) this week")
    }

    /// One complete week only: when the regular suggestion comes.
    private var firmerText: String? {
        guard case let .oneWeek(days) = advice.basis else { return nil }
        return String(localized: "Firmer after \(days) more days of records")
    }

    private var adviceLine: String {
        if case .oneWeek = advice.basis, let line = oneWeekLine { return line }
        switch advice.verdict {
        case let .needsPlan(unsupported):
            if let unsupported { return String(localized: "No suggestion for the \(unsupported) plan") }
            return String(localized: "Choose your plan in Settings > AI to get a suggestion")
        case let .collecting(days):
            return String(localized: "Suggestion after \(days) more days of records")
        case let .keep(plan, reason):
            return String(localized: "Suggestion: keep \(plan.displayName) · \(Self.text(reason))")
        case let .keepWithCredits(plan, reason, spent):
            var line = String(localized: "Suggestion: keep \(plan.displayName), turn on usage credits for the odd week · \(Self.text(reason))")
            if let spent, spent > 0 {
                line += " · " + String(localized: "\(ClaudeUsageTabContent.money(spent, currency: currency)) this month")
            }
            return line
        case let .upgrade(_, to, reason):
            return String(localized: "Suggestion: \(to.displayName) (\(Self.price(to))) · \(Self.text(reason))")
        case let .downgrade(_, to, reason):
            return String(localized: "Suggestion: \(to.displayName) (\(Self.price(to))) would do · \(Self.text(reason))")
        case let .beyondUltra(reason):
            return String(localized: "Even Ultra may not be enough: add usage credits · \(Self.text(reason))")
        }
    }

    /// The suggestion from one complete week: says so, and puts an upgrade as
    /// "if every week is like this".
    private var oneWeekLine: String? {
        switch advice.verdict {
        case let .keep(plan, reason):
            return String(localized: "Based on 1 week: keep \(plan.displayName) · \(Self.text(reason, oneWeek: true))")
        case let .upgrade(_, to, reason):
            return String(localized: "Based on 1 week: if every week is like this, \(to.displayName) (\(Self.price(to))) · \(Self.text(reason, oneWeek: true))")
        case let .downgrade(_, to, reason):
            return String(localized: "Based on 1 week: \(to.displayName) (\(Self.price(to))) may do · \(Self.text(reason, oneWeek: true))")
        case let .beyondUltra(reason):
            return String(localized: "Based on 1 week: even Ultra may not be enough · \(Self.text(reason, oneWeek: true))")
        case .needsPlan, .collecting, .keepWithCredits:
            return nil
        }
    }

    static func text(_ reason: ClaudePlanAdvice.Reason, oneWeek: Bool = false) -> String {
        switch reason {
        case let .weeklyMultiple(plan, factor, atLeast):
            let factor = oneDecimal(factor)
            return atLeast
                ? String(localized: "your weekly use is at least \(factor)× \(plan.displayName)")
                : String(localized: "your weekly use is \(factor)× \(plan.displayName)")
        case let .fiveHourPerWeek(perWeek):
            return String(localized: "the 5-hour quota runs out \(oneDecimal(perWeek)) times a week")
        case let .highestShare(plan, percent):
            let percent = Int(percent.rounded())
            return oneWeek
                ? String(localized: "peaked at \(percent)% of \(plan.displayName)")
                : String(localized: "recent weeks peaked at \(percent)% of \(plan.displayName)")
        case let .weeksUsedUp(count, total):
            if count == 0 { return String(localized: "close to the limit, but never ran out") }
            return String(localized: "ran out in \(count) of \(total) weeks")
        }
    }

    /// "$200/mo" / "$200/月".
    static func price(_ plan: ClaudePlan) -> String {
        String(localized: "$\(ClaudePlanCatalog.info(plan).monthlyDollars)/mo")
    }

    /// 2 → "2", 1.46 → "1.5".
    static func oneDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}

/// One bar per week, full height = 100% (the dashed line). The current week in
/// the palette's "plenty" colour, weeks that ran out in its top colour, weeks
/// not read near their end faded.
private struct ClaudeWeekBars: View {
    static let spacing: CGFloat = 6

    let slots: [ClaudePlanAdvice.Week?]
    let palette: ClaudeQuotaPaletteChoice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bars rise from the baseline, one after another, when the page appears.
    @State private var risen = false

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack(alignment: .top) {
                HStack(alignment: .bottom, spacing: Self.spacing) {
                    ForEach(Array(slots.enumerated()), id: \.offset) { index, week in
                        let fill = week.map { $0.hitAt != nil ? 1 : min(max($0.peakUsed / 100, 0), 1) } ?? 0
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(colour(week))
                            .opacity(week.map { $0.isCurrent || $0.isComplete ? 1 : 0.5 } ?? 1)
                            .frame(height: max(week == nil ? 1 : 2, height * fill))
                            // Rises by scaling only: the layout never changes, so
                            // the bars cannot reflow while they grow.
                            .scaleEffect(x: 1, y: risen ? 1 : 0.02, anchor: .bottom)
                            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8).delay(0.05 + Double(index) * 0.04), value: risen)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0.5))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: 0.5))
                }
                .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: slots.map { $0?.peakUsed ?? -1 })
        .onAppear { risen = true }
    }

    private func colour(_ week: ClaudePlanAdvice.Week?) -> Color {
        let colours = ClaudeQuotaPalette.of(palette).bright
        guard let week else { return Color.white.opacity(0.12) }
        if week.isCurrent { return colours[0].color }
        if week.hitAt != nil { return colours[colours.count - 1].color }
        return Color(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255)
    }
}
