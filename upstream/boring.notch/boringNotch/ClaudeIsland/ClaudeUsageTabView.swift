//
//  ClaudeUsageTabView.swift
//  boringNotch
//
//  kxisland: the open notch's fourth tab. Left: what is left of the 5-hour and
//  weekly quotas, plus extra usage when the account has it. Right, switched
//  between two pages: an estimated API cost of the Claude Code and Codex logs
//  (today, this week's window, the last 30 days) and a 30-day bar chart; or
//  the quota record with a plan suggestion (ClaudeQuotaRecordView).
//

import OpenIslandCore
import SwiftUI

struct ClaudeUsageTabView: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var cost = ClaudeCostModel.shared
    @ObservedObject private var sources = QuotaSourceModel.shared
    /// The AIs to show open with a button in the top row, and from there all sources added in Settings.
    private enum Page { case usage, picker, sources }
    @State private var page = Page.usage

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if page == .picker {
                QuotaPickerPage(onShowSources: { page = .sources }, onBack: { page = .usage })
            } else if page == .sources, !sources.sources.isEmpty {
                QuotaSourcesPage(palette: quota.palette, now: context.date) { page = .usage }
            } else {
            ClaudeUsageTabContent(
                snapshot: quota.snapshot,
                snapshotSource: quota.snapshotSource,
                extra: quota.extraUsage,
                accountStatus: quota.accountStatus,
                loginNotice: ClaudeLoginExpiryNotice.text(expiresAt: quota.loginExpiresAt, now: context.date),
                isStale: quota.isStale(now: context.date),
                palette: quota.palette,
                summary: cost.claudeSummary,
                codexSummary: cost.codexSummary,
                combinedSummary: cost.combinedSummary,
                isScanning: cost.isScanning,
                pricingStatus: cost.pricingStatus,
                shown: quota.tabShown,
                codex: quota.codexSnapshot,
                codexSource: quota.codexSource,
                codexStale: quota.isCodexStale(now: context.date),
                claudeForecast: quota.claudeForecast(now: context.date),
                codexForecast: quota.codexForecast(now: context.date),
                planAdvice: quota.planAdvice(now: context.date),
                now: context.date,
                onRefresh: {
                    ClaudeQuotaModel.shared.reloadNow(reason: "usage tab", userInitiated: true, onlyInTab: true)
                    if quota.tabShown.contains(.claude) || quota.tabShown.contains(.codex) {
                        ClaudeCostModel.shared.scan(reason: "refresh button")
                    }
                    if showsSource { sources.refreshNow() }
                },
                onPick: { page = .picker }
            )
            }
        }
        .onAppear {
            ClaudeQuotaModel.shared.setUsageTabVisible(true)
            ClaudeCostModel.shared.setTabVisible(true)
            if showsSource { sources.refresh() }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugUsagePage"))) { note in
            page = note.object as? String == "picker" ? .picker : note.object as? String == "sources" ? .sources : .usage
        }
        #endif
        .onDisappear {
            ClaudeQuotaModel.shared.setUsageTabVisible(false)
            ClaudeCostModel.shared.setTabVisible(false)
        }
    }

    private var showsSource: Bool { quota.tabShown.contains { $0.sourceID != nil } }
}

/// The tab's content from plain values (previews use it directly).
struct ClaudeUsageTabContent: View {
    let snapshot: ClaudeUsageSnapshot?
    let snapshotSource: String?
    let extra: ClaudeExtraUsage?
    let accountStatus: ClaudeQuotaAccountStatus
    /// Claude Code's login ends soon (ClaudeLoginExpiryNotice).
    var loginNotice: String? = nil
    let isStale: Bool
    let palette: ClaudeQuotaPaletteChoice
    let summary: ClaudeCostSummary?
    var codexSummary: ClaudeCostSummary? = nil
    var combinedSummary: ClaudeCostSummary? = nil
    let isScanning: Bool
    let pricingStatus: ModelsDevCatalogCache.Status
    var shown: [QuotaShownAI] = [.claude]
    var codex: CodexQuotaSnapshot? = nil
    var codexSource: String? = nil
    var codexStale = false
    /// When each tool's 5-hour window runs out at the current pace.
    var claudeForecast: ClaudeQuotaForecast? = nil
    var codexForecast: ClaudeQuotaForecast? = nil
    /// The quota record page's content; nil shows no switch (previews).
    var planAdvice: ClaudePlanAdvice? = nil
    let now: Date
    let onRefresh: () -> Void
    /// Opens the choice of the shown AIs.
    var onPick: (() -> Void)? = nil
    @AppStorage(ClaudeUsageRightPane.key) private var rightPane: ClaudeUsageRightPane = .cost
    @AppStorage(CostShownAI.key) private var costShown: CostShownAI = .claude
    /// The page on screen. Follows `rightPane` inside an animation: a change
    /// of the stored setting alone reaches the view outside the click's
    /// transaction, so the pages would swap without moving.
    @State private var shownPane: ClaudeUsageRightPane?
    @Namespace private var paneIndicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if shown.contains(.claude) || shown.contains(.codex) {
            claudeLayout
        } else {
            othersLayout
        }
    }

    private var claudeLayout: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if shown == [.claude] {
                    quotaColumn
                } else if shown == [.codex] {
                    codexQuotaColumn
                } else {
                    severalColumn
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1)
                .padding(.vertical, 2)
            rightColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
    }

    // MARK: Quota column

    /// Only the account has extra usage; the status line and Claude Code's
    /// /usage panel do not, so an older account value is not shown with them.
    private var showsExtra: Bool { extra?.isEnabled == true && snapshotSource == "account" }

    @ViewBuilder
    private var quotaColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if snapshot?.fiveHour == nil && snapshot?.sevenDay == nil {
                Text(accountStatus == .ok || accountStatus == .idle
                     ? String(localized: "No quota data") : accountStatus.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: showsExtra ? 9 : 14) {
                    ClaudeUsageBarRow(content: fiveHourRow, palette: palette)
                    ClaudeUsageBarRow(content: weekRow, palette: palette)
                    if showsExtra, let extra {
                        ClaudeUsageBarRow(content: extraRow(extra), palette: palette)
                    }
                }
                .opacity(isStale ? 0.4 : 1)
                .animation(.easeInOut(duration: 0.5), value: isStale)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Several AIs

    /// Claude and others beside the cost column: one below the other, in the
    /// chosen order, scrolling when they do not fit.
    private var severalColumn: some View {
        let list = VStack(alignment: .leading, spacing: 7) {
            ForEach(shown, id: \.self) { block($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            list.frame(maxHeight: .infinity)
            QuotaScroll { list }
        }
    }

    /// Several AIs without Claude, or one source: the full width, two to a row.
    private var othersLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Usage")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 6)
                pageButtons
            }
            .frame(height: 16)
            QuotaScroll {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: min(2, shown.count)),
                          alignment: .leading, spacing: 14) {
                    ForEach(shown, id: \.self) { block($0) }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
    }

    /// One AI's rows, each Claude and Codex row tagged with its tool.
    @ViewBuilder
    private func block(_ ai: QuotaShownAI) -> some View {
        switch ai {
        case .claude:
            let hasData = snapshot?.fiveHour != nil || snapshot?.sevenDay != nil
            rows(hasData ? [fiveHourRow, weekRow] : [.missing(label: noClaudeDataText)], .claudeCode, isStale: isStale)
        case .codex:
            rows(codexRows.isEmpty ? [.missing(label: String(localized: "No Codex usage data"))] : codexRows, .codex, isStale: codexStale)
        case let .source(id, _):
            QuotaChosenSource(id: id, palette: palette, now: now)
        }
    }

    private func rows(_ rows: [ClaudeUsageBarRow.Content], _ tool: AgentTool, isStale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                ClaudeUsageBarRow(content: tagged(row, tool, roomy: isRoomy), palette: palette)
            }
        }
        .opacity(isStale ? 0.4 : 1)
        .animation(.easeInOut(duration: 0.5), value: isStale)
    }

    /// Claude and Codex with three rows or fewer.
    private var isRoomy: Bool {
        shown.allSatisfy { $0.sourceID == nil }
            && (snapshot?.fiveHour == nil && snapshot?.sevenDay == nil ? 1 : 2) + max(1, codexRows.count) <= 3
    }

    private var noClaudeDataText: String {
        accountStatus == .ok || accountStatus == .idle ? String(localized: "No quota data") : accountStatus.summary
    }

    /// Up to three rows keep the forecast line under the bar; more rows have
    /// no room for it, so a run-out time takes the place of the
    /// reset countdown ("lasts until the reset" is left out).
    private func tagged(_ content: ClaudeUsageBarRow.Content, _ tool: AgentTool, roomy: Bool = true) -> ClaudeUsageBarRow.Content {
        var content = content
        content.tool = tool
        if !roomy, content.note != nil {
            if let short = content.shortNote { content.detail = short }
            content.note = nil
        }
        return content
    }

    // MARK: Codex

    /// Codex windows for the left column when Codex is the only AI shown.
    private var codexQuotaColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                AgentToolTag(tool: .codex)
                if let plan = codex?.planType, !plan.isEmpty {
                    Text(String(localized: "\(plan.capitalized) plan"))
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                }
            }
            .frame(height: 16)
            Spacer(minLength: 0)
            let rows = codexRows
            if rows.isEmpty {
                Text("No Codex usage data. It appears after Codex has answered once, or when the Codex account can be read.")
                    .font(.system(size: 12))
                    .foregroundStyle(.gray)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        ClaudeUsageBarRow(content: row, palette: palette)
                    }
                }
                .opacity(codexStale ? 0.4 : 1)
                .animation(.easeInOut(duration: 0.5), value: codexStale)
            }
            Spacer(minLength: 0)
        }
    }

    private var codexSourceLine: some View {
        HStack(spacing: 4) {
            if let cachedAt = codex?.cachedAt {
                let ago = ClaudeRelativeTime.text(cachedAt, now: now)
                Text(codexSource == "account" ? String(localized: "Account · \(ago)") : String(localized: "Codex log · \(ago)"))
                    .font(.system(size: 10))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
            pageButtons
        }
    }

    /// Choose the AIs, refresh.
    @ViewBuilder
    private var pageButtons: some View {
        if let onPick {
            QuotaPageButton(symbol: "checklist", label: "AIs to show", action: onPick)
        }
        QuotaPageButton(symbol: "arrow.clockwise", label: "Refresh now", action: onRefresh)
    }

    /// One row per Codex window, shortest first; a window whose reset time
    /// passed shows as missing until new data comes.
    private var codexRows: [ClaudeUsageBarRow.Content] {
        (codex?.windows ?? []).map { window in
            let label = Self.codexWindowLabel(window.windowMinutes)
            guard !isPast(window.resetsAt) else { return .missing(label: label) }
            let left = max(0, 100 - min(Int(window.usedPercentage.rounded()), 100))
            let forecast = window.windowMinutes == 300 ? codexForecast : nil
            let note = forecastNote(forecast)
            var detail: String?
            if let resetsAt = window.resetsAt {
                let seconds = resetsAt.timeIntervalSince(now)
                if seconds < 24 * 3600 {
                    detail = String(localized: "Resets in \(ClaudeQuotaGauge.countdown(until: resetsAt, now: now))")
                } else if seconds < 7 * 86_400 {
                    detail = String(localized: "Resets \(Self.weekday(resetsAt))")
                } else {
                    detail = String(localized: "Resets \(Self.monthDay(resetsAt))")
                }
            }
            return .init(
                label: label, value: "\(left)%", detail: detail,
                fill: Double(left) / 100, usedPercentage: window.usedPercentage,
                spoken: String(localized: "Codex \(label): \(left)% left. \(detail ?? "")") + (note.map { " " + $0 } ?? ""),
                note: note, shortNote: shortForecastNote(forecast)
            )
        }
    }

    static func codexWindowLabel(_ minutes: Int) -> String {
        switch minutes {
        case 300: return String(localized: "5 hours left")
        case 10_080: return String(localized: "This week left")
        case let m where m % 1440 == 0: return String(localized: "\(m / 1440) days left")
        default: return String(localized: "\(max(1, minutes / 60)) hours left")
        }
    }

    /// "Jan 3" / "1月3日" in the app's language.
    static func monthDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.rawValue)
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }

    /// "Account · 2 min ago" and the refresh button.
    private var sourceLine: some View {
        HStack(spacing: 4) {
            if let loginNotice, shown.contains(.claude) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help(Text(verbatim: loginNotice))
                    .accessibilityLabel(Text(verbatim: loginNotice))
            }
            Text(sourceText)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)
            pageButtons
        }
    }

    private var sourceText: String {
        if effectiveCost == .codex {
            guard let cachedAt = codex?.cachedAt else { return "" }
            let ago = ClaudeRelativeTime.text(cachedAt, now: now)
            return codexSource == "account" ? String(localized: "Account · \(ago)") : String(localized: "Codex log · \(ago)")
        }
        guard let cachedAt = snapshot?.cachedAt else { return "" }
        let ago = ClaudeRelativeTime.text(cachedAt, now: now)
        switch snapshotSource {
        case "account": return String(localized: "Account · \(ago)")
        case "Claude Code": return String(localized: "Claude Code · \(ago)")
        default: return String(localized: "Status line · \(ago)")
        }
    }

    /// Claude by default. Codex alone shows Codex. Both can switch.
    private var effectiveCost: CostShownAI {
        if shown == [.codex] { return .codex }
        if !shown.contains(.codex) { return .claude }
        if !shown.contains(.claude) { return .codex }
        return costShown
    }

    private var activeSummary: ClaudeCostSummary? {
        switch effectiveCost {
        case .claude: return summary
        case .codex: return codexSummary
        case .all: return combinedSummary
        }
    }

    private var canSwitchCost: Bool {
        shown.contains(.claude) && shown.contains(.codex)
    }

    private var fiveHourRow: ClaudeUsageBarRow.Content {
        let label = String(localized: "5 hours left")
        guard let window = snapshot?.fiveHour, !isPast(window.resetsAt) else {
            return .missing(label: label)
        }
        let left = Self.remaining(window)
        var detail: String?
        var spokenReset = ""
        if let resetsAt = window.resetsAt {
            if resetsAt.timeIntervalSince(now) < 24 * 3600 {
                detail = String(localized: "Resets in \(ClaudeQuotaGauge.countdown(until: resetsAt, now: now))")
                spokenReset = Self.spokenCountdown(until: resetsAt, now: now)
            } else {
                detail = String(localized: "Resets \(Self.weekday(resetsAt))")
                spokenReset = detail ?? ""
            }
        }
        let note = forecastNote(claudeForecast)
        return .init(
            label: label, value: "\(left)%", detail: detail,
            fill: Double(left) / 100, usedPercentage: window.usedPercentage,
            spoken: String(localized: "5-hour quota \(left)% left. \(spokenReset)") + (note.map { " " + $0 } ?? ""),
            note: note, shortNote: shortForecastNote(claudeForecast)
        )
    }

    /// "At this pace, runs out around 16:40" under a 5-hour bar.
    private func forecastNote(_ forecast: ClaudeQuotaForecast?) -> String? {
        switch forecast {
        case let .runsOut(date):
            return String(localized: "At this pace, runs out around \(Self.clockTime(date, now: now))")
        case .lastsUntilReset:
            return String(localized: "At this pace, lasts until the reset")
        case nil:
            return nil
        }
    }

    /// "Out ~16:40", in place of the reset countdown; nil unless it runs out first.
    private func shortForecastNote(_ forecast: ClaudeQuotaForecast?) -> String? {
        guard case let .runsOut(date) = forecast else { return nil }
        return String(localized: "Out ~\(Self.clockTime(date, now: now))")
    }

    /// "4:40 PM" / "16:40" (the language's clock), with the weekday when it is not today.
    static func clockTime(_ date: Date, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.rawValue)
        let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
        formatter.setLocalizedDateFormatFromTemplate(sameDay ? "jmm" : "EEEjmm")
        return formatter.string(from: date)
    }

    private var weekRow: ClaudeUsageBarRow.Content {
        let label = String(localized: "This week left")
        guard let window = snapshot?.sevenDay, !isPast(window.resetsAt) else {
            return .missing(label: label)
        }
        let left = Self.remaining(window)
        let detail = window.resetsAt.map { String(localized: "Resets \(Self.weekday($0))") }
        return .init(
            label: label, value: "\(left)%", detail: detail,
            fill: Double(left) / 100, usedPercentage: window.usedPercentage,
            spoken: String(localized: "Weekly quota \(left)% left. \(detail ?? "")")
        )
    }

    private func extraRow(_ extra: ClaudeExtraUsage) -> ClaudeUsageBarRow.Content {
        let label = String(localized: "Extra usage")
        guard let used = extra.usedPercentage else {
            // Without a monthly limit there is no share to show, only the amount.
            guard extra.limitDollars == nil, let usedDollars = extra.usedDollars else { return .missing(label: label) }
            let amount = Self.money(usedDollars, currency: extra.currency)
            return .init(
                label: label, value: amount, detail: String(localized: "This month, no limit"),
                fill: 0, usedPercentage: 0,
                spoken: String(localized: "Extra usage \(amount) this month, no limit")
            )
        }
        let amounts: String
        if let usedDollars = extra.usedDollars, let limit = extra.limitDollars {
            amounts = "\(Self.money(usedDollars, currency: extra.currency)) / \(Self.money(limit, currency: extra.currency))"
        } else {
            amounts = "\(Int(used.rounded()))%"
        }
        return .init(
            label: label, value: amounts, detail: String(localized: "This month"),
            fill: min(max(used / 100, 0), 1), usedPercentage: used,
            spoken: String(localized: "Extra usage \(amounts) this month")
        )
    }

    private func isPast(_ date: Date?) -> Bool {
        guard let date else { return false }
        return date <= now
    }

    private static func remaining(_ window: ClaudeUsageWindow) -> Int {
        max(0, 100 - min(Int(window.usedPercentage.rounded()), 100))
    }

    private static func spokenCountdown(until date: Date, now: Date) -> String {
        let minutes = max(0, Int(date.timeIntervalSince(now)) + 59) / 60
        return String(localized: "Resets in \(minutes / 60) h \(minutes % 60) min")
    }

    /// "Wed 15:00" / "周三 15:00" in the app's language.
    static func weekday(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.rawValue)
        formatter.setLocalizedDateFormatFromTemplate("EEEHHmm")
        return formatter.string(from: date)
    }

    static func money(_ value: Double, currency: String?) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "en_US")
        formatter.currencyCode = currency ?? "USD"
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = value < 100 ? 2 : 0
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    // MARK: Cost column

    /// "Est. cost | Quota record" over the chosen page.
    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if canSwitchCost {
                    costSourceButton(.claude)
                    costSourceButton(.codex)
                    costSourceButton(.all)
                    if recordAdvice != nil {
                        Text(verbatim: "|")
                            .font(.system(size: 10))
                            .foregroundStyle(.gray.opacity(0.6))
                            .accessibilityHidden(true)
                        paneButton(.record)
                    }
                } else if recordAdvice != nil {
                    paneButton(.cost)
                        .help(Text(ClaudePricingStatusText.text(pricingStatus, now: now)))
                    Text(verbatim: "|")
                        .font(.system(size: 10))
                        .foregroundStyle(.gray.opacity(0.6))
                        .accessibilityHidden(true)
                    paneButton(.record)
                } else {
                    Text("Cost (estimated)")
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .help(Text(ClaudePricingStatusText.text(pricingStatus, now: now)))
                }
                if showsRecord == false, activeSummary?.hasUnpriced == true {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .help(Text("Some models have no price and are not counted"))
                        .accessibilityLabel(Text("Some models have no price and are not counted"))
                }
                Spacer(minLength: 6)
                sourceLine
            }
            .frame(height: 16)

            // The cost page sits left of the record page: switching slides
            // the old page out and the new one in from its side.
            ZStack(alignment: .top) {
                if showsRecord, let recordAdvice {
                    ClaudeQuotaRecordPane(advice: recordAdvice, palette: palette, now: now, currency: extra?.currency)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(pageTransition(from: .trailing))
                } else {
                    VStack(alignment: .leading, spacing: 0) { costBody }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(pageTransition(from: .leading))
                }
            }
            .clipped()
        }
        // Holds the page from the start, so a change of the stored setting is
        // seen as a change (and animated) instead of being followed directly.
        .onAppear { if shownPane == nil { shownPane = rightPane } }
        .onChange(of: rightPane) { _, newPane in
            guard newPane != shownPane else { return }
            withAnimation(paneAnimation) { shownPane = newPane }
        }
    }

    private var paneAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    private func pageTransition(from edge: HorizontalEdge) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .offset(x: edge == .leading ? -28 : 28).combined(with: .opacity)
    }

    private var pane: ClaudeUsageRightPane { shownPane ?? rightPane }
    /// The record and its advice are about the Claude plan.
    private var recordAdvice: ClaudePlanAdvice? { shown.contains(.claude) ? planAdvice : nil }
    private var showsRecord: Bool { recordAdvice != nil && pane == .record }

    private func paneButton(_ pane: ClaudeUsageRightPane) -> some View {
        let selected = self.pane == pane
        return Button {
            guard self.pane != pane else { return }
            withAnimation(paneAnimation) { shownPane = pane }
            rightPane = pane
        } label: {
            Text(pane.title)
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : .gray)
                .lineLimit(1)
                // A short line under the chosen title slides to the other one.
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule()
                            .fill(ClaudeQuotaPalette.of(palette).bright[0].color)
                            .frame(height: 1.5)
                            .offset(y: 3)
                            .matchedGeometryEffect(id: "paneIndicator", in: paneIndicator)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func costSourceButton(_ source: CostShownAI) -> some View {
        let selected = effectiveCost == source
        return Button {
            if pane == .record {
                withAnimation(paneAnimation) { shownPane = .cost }
                rightPane = .cost
            }
            guard costShown != source else { return }
            costShown = source
        } label: {
            Text(source.title)
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : .gray)
                .lineLimit(1)
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule()
                            .fill(ClaudeQuotaPalette.of(palette).bright[0].color)
                            .frame(height: 1.5)
                            .offset(y: 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(ClaudePricingStatusText.text(pricingStatus, now: now)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var costBody: some View {
        let shownSummary = activeSummary
        if let shownSummary, shownSummary.hasNoLogs {
            Spacer(minLength: 0)
            Text(emptyCostText)
                .font(.system(size: 12))
                .foregroundStyle(.gray)
            Spacer(minLength: 0)
        } else {
            Spacer(minLength: 4)
            HStack(alignment: .top, spacing: 8) {
                costCell(String(localized: "Today"), total: shownSummary?.today)
                weekCell
                costCell(String(localized: "Last 30 days"), total: shownSummary?.last30Days)
            }
            Spacer(minLength: 6)
            ClaudeCostChart(days: shownSummary?.daily ?? [], palette: palette)
                .frame(height: 40)
            HStack {
                Text(shownSummary?.daily.first.map { Self.shortDate($0.day) } ?? "")
                Spacer(minLength: 4)
                Text(shownSummary.map { String(localized: "Today \(Self.cost($0.today.cost))") } ?? "")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.gray)
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
    }

    private var emptyCostText: String {
        switch effectiveCost {
        case .claude: return String(localized: "No Claude Code logs found")
        case .codex: return String(localized: "No Codex logs found")
        case .all: return String(localized: "No usage logs found")
        }
    }

    @ViewBuilder
    private var weekCell: some View {
        let title = String(localized: "This week's window")
        let shownSummary = activeSummary
        if shownSummary != nil, shownSummary?.weekWindow == nil {
            ClaudeCostCell(title: title, amount: "—", detail: String(localized: "No quota data"), isLoading: false)
        } else {
            costCell(title, total: shownSummary?.weekWindow)
        }
    }

    private func costCell(_ title: String, total: ClaudeCostTotal?) -> some View {
        ClaudeCostCell(
            title: title,
            amount: total.map { Self.cost($0.cost) } ?? "",
            detail: total.map { String(localized: "\(Self.tokens($0.tokens)) tok") } ?? "",
            isLoading: activeSummary == nil
        )
    }

    /// "≈$38.95"; no cents from $1,000 up.
    static func cost(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.minimumFractionDigits = value < 1000 ? 2 : 0
        formatter.maximumFractionDigits = value < 1000 ? 2 : 0
        return "≈$" + (formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value))
    }

    /// 950, 4.5K, 93M, 1.2B: one decimal under 10, none above.
    static func tokens(_ value: Int) -> String {
        guard value >= 1000 else { return "\(value)" }
        let units: [(Double, String)] = [(1e3, "K"), (1e6, "M"), (1e9, "B")]
        let number = Double(value)
        var unit = units.lastIndex { number >= $0.0 } ?? 0
        // 999,999 rounds to 1000K: show it as 1M instead.
        if unit < units.count - 1, (number / units[unit].0).rounded() >= 1000 {
            unit += 1
        }
        let (size, suffix) = units[unit]
        let scaled = number / size
        let text = scaled < 10
            ? String(format: "%.1f", scaled).replacingOccurrences(of: ".0", with: "")
            : String(Int(scaled.rounded()))
        return text + suffix
    }

    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM/dd"
        return formatter.string(from: date)
    }
}

// MARK: - Pieces

/// The Usage tab's right column: the cost page (default) or the quota record.
enum ClaudeUsageRightPane: String {
    case cost
    case record

    static let key = "kxisland.usageTab.rightPane"

    var title: String {
        switch self {
        // Short: the switch and "Account · 2 min ago" share one line.
        case .cost: return String(localized: "Est. cost")
        case .record: return String(localized: "Quota record")
        }
    }
}

/// One quota row: label and "value · detail" over an 8 pt bar.
struct ClaudeUsageBarRow: View {
    struct Content {
        var label: String
        var value: String
        var detail: String?
        /// 0...1, the bar's length.
        var fill: Double
        /// Picks the colour tier (tiers always go by what is used).
        var usedPercentage: Double
        var spoken: String
        var isMissing = false
        /// Tool tag before the label (the Usage tab showing both tools).
        var tool: AgentTool? = nil
        /// Small line under the bar (the 5-hour run-out forecast).
        var note: String? = nil
        /// A run-out time in a few words, for rows without room for the line.
        var shortNote: String? = nil

        static func missing(label: String) -> Self {
            Self(label: label, value: "—", detail: nil, fill: 0, usedPercentage: 0,
                 spoken: String(localized: "\(label): no data"), isMissing: true)
        }
    }

    let content: Content
    let palette: ClaudeQuotaPaletteChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let tool = content.tool {
                    AgentToolTag(tool: tool)
                }
                Text(content.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(content.value)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(content.isMissing ? .gray : .white)
                    .contentTransition(.numericText())
                if let detail = content.detail {
                    Text(verbatim: "· \(detail)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.gray)
                }
            }
            .lineLimit(1)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(colour)
                        .frame(width: geometry.size.width * min(max(content.fill, 0), 1))
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: content.fill)
            if let note = content.note {
                Text(note)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.gray)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(content.spoken))
    }

    private var colour: Color {
        let tier = ClaudeQuotaTier(percentage: content.usedPercentage)
        return ClaudeQuotaPalette.of(palette).bright[Int(tier.heat)].color
    }
}

private struct ClaudeCostCell: View {
    let title: String
    let amount: String
    let detail: String
    let isLoading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .frame(height: 13, alignment: .leading)
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(height: 20)
            } else {
                Text(amount)
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                Text(detail)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .animation(.smooth, value: amount)
    }
}

/// 30 bars, the tallest day full height; today in the palette's "plenty" colour.
private struct ClaudeCostChart: View {
    let days: [ClaudeCostDay]
    let palette: ClaudeQuotaPaletteChoice

    var body: some View {
        GeometryReader { geometry in
            let count = max(days.count, 30)
            let spacing: CGFloat = 2
            let width = max(1, (geometry.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let maxCost = days.map(\.cost).max() ?? 0
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    let isToday = index == days.count - 1
                    let height = maxCost > 0 ? geometry.size.height * CGFloat(day.cost / maxCost) : 0
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(isToday ? ClaudeQuotaPalette.of(palette).bright[0].color : Color(red: 0x48 / 255, green: 0x48 / 255, blue: 0x4A / 255))
                        .frame(width: width, height: max(day.cost > 0 ? 2 : 1, height))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: days.map(\.cost))
        }
        .accessibilityHidden(true)
    }
}

/// Short relative times ("just now", "2 min ago", "3 h ago", "4 d ago").
enum ClaudeRelativeTime {
    static func text(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        switch minutes {
        case 0: return String(localized: "just now")
        case ..<60: return String(localized: "\(minutes) min ago")
        case ..<(24 * 60): return String(localized: "\(minutes / 60) h ago")
        default: return String(localized: "\(minutes / (24 * 60)) d ago")
        }
    }
}

/// Where the prices come from, for Settings and the cost title's tooltip.
enum ClaudePricingStatusText {
    static func text(_ status: ModelsDevCatalogCache.Status, now: Date) -> String {
        guard let fetchedAt = status.fetchedAt else { return String(localized: "Built-in price table") }
        let ago = ClaudeRelativeTime.text(fetchedAt, now: now)
        let isStale = now.timeIntervalSince(fetchedAt) > ModelsDevCatalogCache.staleAfter
        return status.lastFetchFailed || isStale
            ? String(localized: "models.dev cache, updated \(ago)")
            : String(localized: "models.dev, updated \(ago)")
    }
}

// MARK: - Previews

#if DEBUG
private enum ClaudeUsagePreviewData {
    static let now = Date()
    static let snapshot = ClaudeUsageSnapshot(
        fiveHour: ClaudeUsageWindow(usedPercentage: 38, resetsAt: now.addingTimeInterval(2 * 3600 + 14 * 60)),
        sevenDay: ClaudeUsageWindow(usedPercentage: 59, resetsAt: now.addingTimeInterval(4 * 86_400)),
        cachedAt: now.addingTimeInterval(-120)
    )
    static let extra = ClaudeExtraUsage(isEnabled: true, usedDollars: 37.6, limitDollars: 50, utilization: 75.2, currency: "USD")
    static func summary(unpriced: Bool) -> ClaudeCostSummary {
        var summary = ClaudeCostSummary()
        summary.today = .init(cost: 38.95, tokens: 93_000_000)
        summary.weekWindow = .init(cost: 212.4, tokens: 512_000_000)
        summary.last30Days = .init(cost: 1_234.5, tokens: 2_900_000_000)
        let today = Calendar.current.startOfDay(for: now)
        summary.daily = (0..<30).map { index in
            ClaudeCostDay(day: Calendar.current.date(byAdding: .day, value: index - 29, to: today)!,
                          cost: index == 29 ? 38.95 : Double((index * 37) % 60), tokens: 0)
        }
        summary.hasUnpriced = unpriced
        return summary
    }

    static func content(extra: ClaudeExtraUsage?, summary: ClaudeCostSummary?, scanning: Bool = false) -> some View {
        ClaudeUsageTabContent(
            snapshot: snapshot, snapshotSource: "account", extra: extra, accountStatus: .ok,
            isStale: false, palette: .neon, summary: summary, isScanning: scanning,
            pricingStatus: .init(fetchedAt: now.addingTimeInterval(-3600), lastFetchFailed: false),
            now: now, onRefresh: {}
        )
        .frame(width: 616, height: 150)
        .padding(12)
        .background(.black)
    }
}

#Preview("With extra usage") {
    ClaudeUsagePreviewData.content(extra: ClaudeUsagePreviewData.extra, summary: ClaudeUsagePreviewData.summary(unpriced: false))
}

#Preview("No extra usage, unpriced models") {
    ClaudeUsagePreviewData.content(extra: nil, summary: ClaudeUsagePreviewData.summary(unpriced: true))
}

#Preview("First scan running") {
    ClaudeUsagePreviewData.content(extra: nil, summary: nil, scanning: true)
}
#endif
