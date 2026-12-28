//
//  QuotaSourcesPage.swift
//  boringNotch
//
//  kxisland: the Usage tab's page of other AI services (QuotaSourceModel):
//  one block each, two to a row, scrolling when there are more than fit.
//

import SwiftUI

struct QuotaSourcesPage: View {
    @ObservedObject private var model = QuotaSourceModel.shared
    let palette: ClaudeQuotaPaletteChoice
    let now: Date
    /// Back to the chosen AIs.
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                QuotaPageButton(symbol: "chevron.left", label: "Back", action: onBack)
                Text("Other AI")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 6)
                if let latest = model.snapshots.values.map(\.fetchedAt).max() {
                    Text(verbatim: ClaudeRelativeTime.text(latest, now: now))
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                }
                QuotaPageButton(symbol: "arrow.clockwise", label: "Refresh now") { model.refreshNow() }
            }
            .frame(height: 16)

            QuotaScroll {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(model.sources) { source in
                        QuotaChosenSource(id: source.id, palette: palette, now: now)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
        .onAppear { model.refresh() }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: min(2, model.sources.count))
    }
}

/// A small icon button in the Usage tab's top row.
struct QuotaPageButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.gray)
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(label))
        .accessibilityLabel(Text(label))
    }
}

struct QuotaSourceBlock: View {
    let source: QuotaSource
    let snapshot: QuotaSourceSnapshot?
    let error: QuotaSourceError?
    let isReading: Bool
    let isStale: Bool
    let palette: ClaudeQuotaPaletteChoice
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                QuotaMark(provider: QuotaSourceModel.provider(of: source))
                    .foregroundStyle(.white)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                Text(verbatim: source.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let plan = snapshot?.plan {
                    Text(verbatim: plan)
                        .font(.system(size: 10))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                }
            }
            if let snapshot {
                VStack(alignment: .leading, spacing: 7) {
                    if snapshot.isKeyOnly {
                        Text("The key works; no balance to read")
                            .font(.system(size: 11))
                            .foregroundStyle(.gray)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(snapshot.windows.enumerated()), id: \.offset) { _, window in
                        ClaudeUsageBarRow(content: row(window), palette: palette)
                    }
                    ForEach(Array(snapshot.balances.enumerated()), id: \.offset) { _, balance in
                        balanceRow(balance)
                    }
                }
                .opacity(isStale ? 0.4 : 1)
            } else if error == nil {
                Text(isReading ? "Reading…" : "No data yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
            }
            if let error {
                Text(verbatim: QuotaSourceText.error(error))
                    .font(.system(size: 10))
                    .foregroundStyle(ClaudeQuotaAlertStyle.low)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func balanceRow(_ balance: QuotaBalance) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: QuotaSourceText.amount(balance))
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint(balance))
                .contentTransition(.numericText())
            Text(verbatim: QuotaSourceText.detail(balance))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.gray)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func tint(_ balance: QuotaBalance) -> Color {
        guard let left = balance.remaining else { return .white }
        if left <= 0 { return ClaudeQuotaAlertStyle.usedUp }
        if let low = source.lowBalance(in: balance.unit), left < low { return ClaudeQuotaAlertStyle.low }
        return .white
    }

    private func row(_ window: QuotaSourceWindow) -> ClaudeUsageBarRow.Content {
        let span = window.isPeriod ? String(localized: "This period left")
            : window.minutes == 1440 ? String(localized: "Today left") : ClaudeUsageTabContent.codexWindowLabel(window.minutes)
        let label = window.pool.map { "\($0) · \(span)" } ?? span
        // The window has started over since the last read: the old number no longer holds.
        if let resetsAt = window.resetsAt, resetsAt <= now { return .missing(label: label) }
        let left = max(0, 100 - min(Int(window.usedPercentage.rounded()), 100))
        var detail: String?
        if let resetsAt = window.resetsAt {
            let seconds = resetsAt.timeIntervalSince(now)
            detail = seconds < 86_400
                ? String(localized: "Resets in \(ClaudeQuotaGauge.countdown(until: resetsAt, now: now))")
                : seconds < 7 * 86_400
                ? String(localized: "Resets \(ClaudeUsageTabContent.weekday(resetsAt))")
                : String(localized: "Resets \(ClaudeUsageTabContent.monthDay(resetsAt))")
        }
        if let credits = window.credits {
            let amounts = String(localized: "\(QuotaAmountText.full(credits.remaining, unit: .credits)) of \(QuotaAmountText.full(credits.total, unit: .credits))")
            detail = [amounts, detail].compactMap { $0 }.joined(separator: " · ")
        }
        return .init(
            label: label, value: "\(left)%", detail: detail,
            fill: Double(left) / 100, usedPercentage: window.usedPercentage,
            spoken: "\(source.name) \(label): \(left)%. \(detail ?? "")"
        )
    }
}
