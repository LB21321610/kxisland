//
//  SettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//
//  kxisland: rebuilt. Sidebar with search on the left; on the right the
//  preview (SettingsStage), the page's title and its rows. The pages are in
//  SettingsPages*.swift and ClaudeIsland/, the shared pieces in SettingsKit.swift.
//

import Defaults
import Sparkle
import SwiftUI

struct SettingsView: View {
    let updaterController: SPUStandardUpdaterController?
    // Read so the window follows the accent colour the moment it changes.
    @Default(.useCustomAccentColor) private var usesCustomAccent
    @Default(.customAccentColorData) private var customAccent

    init(updaterController: SPUStandardUpdaterController? = nil) {
        self.updaterController = updaterController
    }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar()
                .frame(width: SettingsMetrics.sidebarWidth)
            VStack(spacing: 0) {
                SettingsStage()
                SettingsPageView(updater: updaterController?.updater)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .overlay { BuddyMedalPreviewLayer() }
        .coordinateSpace(.named(BuddyMedalPreview.space))
        .ignoresSafeArea()
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
    }
}

// MARK: - Sidebar

private struct SettingsSidebar: View {
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var setup = ClaudeHookSetup.shared
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @Namespace private var space

    private var results: [SettingsSearchEntry] { SettingsSearchEntry.matches(query) }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsWindowDragArea().frame(height: 44)
            searchField
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            if isSearching {
                resultList
            } else {
                pageList
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(VisualEffectView(material: .sidebar, blendingMode: .behindWindow))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .onSubmit { submit() }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onExitCommand { endSearch() }
            if isSearching {
                Button(action: endSearch) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(searchFocused ? 0.09 : 0.055)))
        .animation(.easeOut(duration: 0.15), value: searchFocused)
        .background {
            Button("") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: query) { highlighted = 0 }
        #if DEBUG
        // `settings:search:<text>` types into the search field, `settings:search!` opens the first result.
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugSettingsSearch"))) { note in
            if let text = note.object as? String { query = text } else { submit() }
        }
        #endif
    }

    private var pageList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(SettingsPageGroup.all) { group in
                    if let title = group.title {
                        Text(LocalizedStringKey(title))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 9)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                    }
                    ForEach(group.pages) { page in
                        SettingsSidebarItem(
                            page: page,
                            isSelected: navigator.page == page,
                            needsAttention: page == .start && !setup.isInstalled,
                            space: space
                        ) {
                            listFocused = true
                            navigator.go(to: page)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onMoveCommand { direction in
            switch direction {
            case .up: navigator.step(-1)
            case .down: navigator.step(1)
            default: break
            }
        }
    }

    private var resultList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                let results = results
                if results.isEmpty {
                    Text("No setting matches. Try a shorter word.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 9)
                        .padding(.top, 6)
                }
                ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                    Button { open(at: index) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: entry.title.trimmingCharacters(in: CharacterSet(charactersIn: ":：")))
                                .font(.system(size: 12))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(verbatim: entry.place)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(index == highlighted ? 0.08 : 0)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { highlighted = index } }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        guard isSearching, !results.isEmpty else { return .ignored }
        highlighted = min(max(highlighted + offset, 0), results.count - 1)
        return .handled
    }

    private func open(at index: Int) {
        let results = results
        guard results.indices.contains(index) else { return }
        let entry = results[index]
        navigator.go(to: entry.page, sub: entry.sub, row: entry.row)
    }

    private func submit() {
        guard results.isEmpty else { return open(at: highlighted) }
        let text = query
        Task {
            guard await SportsExtras.shared.submit(text) else { return }
            if query == text { query = "" }
            navigator.go(to: .sports)
        }
    }

    private func endSearch() {
        query = ""
        searchFocused = false
    }
}

private struct SettingsSidebarItem: View {
    let page: SettingsPage
    let isSelected: Bool
    let needsAttention: Bool
    let space: Namespace.ID
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                Text(LocalizedStringKey(page.title))
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if needsAttention {
                    Circle().fill(.orange).frame(width: 7, height: 7)
                        .accessibilityLabel(Text("Setup not finished"))
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 29)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.primary.opacity(0.09))
                        .matchedGeometryEffect(id: "selection", in: space)
                } else if isHovering {
                    RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Page

/// Title, tabs and rows of the open page.
private struct SettingsPageView: View {
    let updater: SPUUpdater?
    @ObservedObject private var navigator = SettingsNavigator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let page = navigator.page
        let sub = navigator.subpage(of: page)
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header(page, sub)
                rows(page, sub)
                    .id(sub?.rawValue ?? page.rawValue)
                    .transition(change(12))
            }
            .id(page)
            .transition(change(18))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    /// New rows come from the side they are on in the sidebar; old ones just go.
    private func change(_ distance: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.07)).combined(with: .offset(y: distance * navigator.direction)),
            removal: .opacity.animation(.easeIn(duration: 0.07))
        )
    }

    private func header(_ page: SettingsPage, _ sub: SettingsSubpage?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(LocalizedStringKey(page.title))
                .font(.system(size: 22, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(LocalizedStringKey(page.summary))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            if let sub {
                SettingsTabs(page: page, selection: sub)
                    .padding(.top, 14)
            }
        }
        .frame(maxWidth: SettingsMetrics.contentWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.margin)
        .padding(.top, 20)
        .padding(.bottom, sub == nil ? 16 : 0)
        .overlay(alignment: .bottom) {
            SettingsHairline()
        }
    }

    private func rows(_ page: SettingsPage, _ sub: SettingsSubpage?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    content(page, sub)
                }
                .frame(maxWidth: SettingsMetrics.contentWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SettingsMetrics.margin)
                .padding(.top, 20)
                .padding(.bottom, 36)
            }
            .onChange(of: navigator.target) { _, target in
                guard let target else { return }
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(target, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func content(_ page: SettingsPage, _ sub: SettingsSubpage?) -> some View {
        switch page {
        case .start: KxislandGetStartedView()
        case .behaviour: BehaviourSettings()
        case .look: LookSettings()
        case .ai: ClaudeSettingsView(tab: sub ?? .aiConnection)
        case .music: MusicSettings(tab: sub ?? .musicPlayback)
        case .calendar: CalendarSettings()
        case .weather: WeatherSettingsView(tab: sub ?? .weatherPlace)
        case .sports: SportsSettingsView() // kxisland
        case .shelf: ShelfSettings()
        case .battery:
            if sub == .batteryDevices { DeviceBatterySettingsView() } else { MacBatterySettings() }
        case .sound: VolumeSettings()
        case .phone: PhoneCompanionSettingsView()
        case .app: AppSettings()
        case .about: AboutSettings(updater: updater)
        }
    }
}

private struct SettingsTabs: View {
    let page: SettingsPage
    let selection: SettingsSubpage
    @Namespace private var space

    var body: some View {
        HStack(spacing: 22) {
            ForEach(page.sections) { sub in
                let isSelected = sub == selection
                Button {
                    SettingsNavigator.shared.go(to: page, sub: sub)
                } label: {
                    Text(LocalizedStringKey(sub.title))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.bottom, 9)
                        .overlay(alignment: .bottom) {
                            if isSelected {
                                Rectangle()
                                    .fill(.primary)
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "underline", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
