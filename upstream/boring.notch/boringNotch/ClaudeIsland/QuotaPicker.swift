//
//  QuotaPicker.swift
//  boringNotch
//
//  kxisland: choosing the AIs whose usage is shown (QuotaShown): for the Usage
//  tab in the tab itself, for both places in Settings. Also the views the
//  Usage tab shows several AIs with.
//

import SwiftUI

/// One button for each AI; a chosen one carries its place in the order.
struct QuotaPicker: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var sources = QuotaSourceModel.shared
    let place: QuotaPlace

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
            button(.claude, "Claude")
            button(.codex, "Codex")
            ForEach(sources.sources) { button(.source($0.id), $0.name) }
        }
    }

    private func button(_ ai: QuotaShownAI, _ name: String) -> some View {
        let shown = quota.shown(in: place)
        let index = shown.firstIndex(where: ai.isSame)
        let canToggle = QuotaShown.canToggle(ai, in: shown)
        return Button {
            withAnimation(.smooth(duration: 0.2)) { ClaudeQuotaSettings.setShown(QuotaShown.toggled(ai, in: shown), in: place) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: index.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .foregroundStyle(index == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.effectiveAccent))
                QuotaMark(provider: ai.provider(named: name), size: 13)
                Text(verbatim: name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(index == nil ? 0.06 : 0.14)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canToggle)
        .opacity(canToggle || index != nil ? 1 : 0.4)
        .accessibilityAddTraits(index == nil ? [] : .isSelected)
    }
}

extension QuotaShownAI {
    /// Whose gauge it is. `name`: a source's.
    func provider(named name: String) -> ClaudeQuotaReading.Provider {
        switch self {
        case .claude: return .claude
        case .codex: return .codex
        case let .source(id, _): return .source(id: id, name: name)
        }
    }
}

/// The Usage tab's page with the picker.
struct QuotaPickerPage: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var sources = QuotaSourceModel.shared
    /// Opens the page of all added sources.
    let onShowSources: () -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                QuotaPageButton(symbol: "chevron.left", label: "Back", action: onBack)
                Text("AIs to show")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 6)
                Text(verbatim: "\(quota.tabShown.count) / \(QuotaShown.limit)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.gray)
                if !sources.sources.isEmpty {
                    QuotaPageButton(symbol: "circle.hexagongrid.fill", label: "Other AI", action: onShowSources)
                }
            }
            .frame(height: 16)
            QuotaScroll {
                VStack(alignment: .leading, spacing: 10) {
                    QuotaPicker(place: .usageTab)
                    if sources.sources.isEmpty {
                        Text("Add an AI service in Settings > AI > Usage to see its balance here.")
                            .font(.system(size: 11))
                            .foregroundStyle(.gray)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
    }
}

/// Settings: a place's picker, and for the closed notch which currency's
/// balance a chosen service shows (the Usage tab shows them all).
struct QuotaPickerSettingsSection: View {
    @ObservedObject private var quota = ClaudeQuotaModel.shared
    @ObservedObject private var sources = QuotaSourceModel.shared
    let place: QuotaPlace

    var body: some View {
        if place == .usageTab {
            SettingsSection("AIs in the Usage tab", info: "Up to 4. The numbers are the order. The list button in the Usage tab changes the same choice.") {
                QuotaPicker(place: .usageTab).padding(.vertical, 8)
            }
        } else {
            closedNotch
        }
    }

    private var closedNotch: some View {
        SettingsSection("AIs in the closed notch", info: "Up to 4. The numbers are the order from left to right. The more you choose, the smaller each one is.") {
            QuotaPicker(place: .closedNotch).padding(.vertical, 8)
            ForEach(sources.sources.filter { source in
                !source.kind.currencies.isEmpty && quota.closedShown.contains { $0.sourceID == source.id }
            }) { source in
                SettingsRow("quotaCurrency.\(source.id)", title: Text("\(source.name) balance")) {
                    SettingsMenu(label: source.name, selection: currency(of: source)) {
                        Text("Automatic").tag(String?.none)
                        ForEach(source.kind.currencies, id: \.self) { Text(verbatim: QuotaSourceText.currency($0)).tag(String?.some($0)) }
                    }
                }
            }
        }
    }

    private func currency(of source: QuotaSource) -> Binding<String?> {
        let id = source.id
        return Binding {
            // One left from an earlier type of the service counts as automatic.
            for case .source(id, let currency?) in quota.closedShown where source.kind.currencies.contains(currency) { return currency }
            return nil
        } set: { currency in
            ClaudeQuotaSettings.setShown(quota.closedShown.map { $0.sourceID == id ? .source(id, currency: currency) : $0 }, in: .closedNotch)
        }
    }
}

/// A list in the open notch; scrolling up in it must not close the notch.
struct QuotaScroll<Content: View>: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) { content.padding(.bottom, 4) }
            .scrollIndicators(.automatic)
            .onHover { vm.isHoveringClaudeScroll = $0 }
            .onDisappear { vm.isHoveringClaudeScroll = false }
    }
}

/// One chosen source in the Usage tab, by its id.
struct QuotaChosenSource: View {
    @ObservedObject private var model = QuotaSourceModel.shared
    let id: String
    let palette: ClaudeQuotaPaletteChoice
    let now: Date

    var body: some View {
        if let source = model.sources.first(where: { $0.id == id }) {
            QuotaSourceBlock(
                source: source, snapshot: model.snapshots[id], error: model.errors[id],
                isReading: model.reading.contains(id), isStale: model.isStale(id, now: now),
                palette: palette, now: now
            )
        }
    }
}
