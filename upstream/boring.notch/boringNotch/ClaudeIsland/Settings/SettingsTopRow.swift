//
//  SettingsTopRow.swift
//  boringNotch
//
//  kxisland: Settings > Appearance: what the open notch's top row shows. Tabs
//  can be hidden and reordered (drag a row, or its arrows); the icons on the
//  right are the same switches as on their own pages.
//

import Defaults
import SwiftUI

struct TopRowSettings: View {
    let hasCamera: Bool
    @AppStorage(DeviceBatterySettings.showInHeaderKey) private var showDevices = true

    var body: some View {
        SettingsSection("Top row of the open notch", info: "Home always stays: the notch goes back to it when it closes. With the Claude tab hidden, requests, questions and finished cards still open by themselves. Hiding Usage, Weather or Scores hides only the tab; usage and scores in the closed notch, and the alerts, keep their own switches. The Shelf switch is the one from the Shelf page and turns off the whole shelf.") {
            SettingsNote("Tabs on the left. Drag to reorder, or use the arrows.")
            TopRowTabList()
            SettingsNote("Icons on the right.")
            SettingsToggle("Device battery", isOn: $showDevices)
            SettingsDefaultsToggle("Mirror", .showMirror)
                .disabled(!hasCamera)
            SettingsDefaultsToggle("Settings gear", .settingsIconInNotch)
            SettingsDefaultsToggle("Mac battery", .showBatteryIndicator)
        }
    }
}

private struct TopRowTabList: View {
    @ObservedObject private var model = NotchTabsModel.shared
    @State private var drag: Drag?
    /// Resets itself when the drag ends in any way, also a cancelled one.
    @GestureState private var isDragging = false

    private struct Drag: Equatable {
        let tab: NotchTab
        let from: Int
        let count: Int
        var distance: CGFloat

        /// Where the row lands when it is let go.
        var target: Int { min(max(from + Int((distance / TopRowTabList.rowHeight).rounded()), 0), count - 1) }
    }

    private static let rowHeight: CGFloat = 40
    private static let space = "TopRowTabList"

    var body: some View {
        let tabs = model.layout.order
        VStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                row(tab, index: index, count: tabs.count)
                    .frame(height: Self.rowHeight)
                    .background {
                        if drag?.tab == tab {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(.regularMaterial)
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                                .padding(.horizontal, -8)
                                .transition(.opacity)
                        }
                    }
                    .offset(y: offset(of: tab, at: index))
                    // The rows making way glide; the dragged one stays under the pointer.
                    .animation(drag?.tab == tab ? nil : SettingsMotion.select, value: drag?.target)
                    .zIndex(drag?.tab == tab ? 1 : 0)
            }
        }
        .background(alignment: .top) {
            ForEach(1..<max(tabs.count, 2), id: \.self) { index in
                SettingsHairline().offset(y: CGFloat(index) * Self.rowHeight)
            }
        }
        .coordinateSpace(.named(Self.space))
        .onChange(of: isDragging) { _, dragging in
            // After `onEnded`: only a cancelled drag still has something to put back.
            guard !dragging else { return }
            DispatchQueue.main.async {
                if drag != nil { withAnimation(SettingsMotion.select) { drag = nil } }
            }
        }
    }

    private func offset(of tab: NotchTab, at index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if drag.tab == tab { return drag.distance }
        if index > drag.from, index <= drag.target { return -Self.rowHeight }
        if index < drag.from, index >= drag.target { return Self.rowHeight }
        return 0
    }

    private func row(_ tab: NotchTab, index: Int, count: Int) -> some View {
        let isShown = model.layout.isShown(tab)
        let name = L(tab.title)
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Image(systemName: tab.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .opacity(isShown ? 1 : 0.45)
                    .accessibilityHidden(true)
                Text(verbatim: name)
                    .font(.system(size: 13))
                    .opacity(isShown ? 1 : 0.45)
                if !tab.canHide {
                    Text("Always shown")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(reorder(tab, from: index, count: count))
            Group {
                arrow("chevron.up", "Move up", tab, to: index - 1)
                    .disabled(index == 0)
                arrow("chevron.down", "Move down", tab, to: index + 1)
                    .disabled(index == count - 1)
            }
            .buttonStyle(.borderless)
            Toggle(isOn: Binding(
                get: { isShown },
                set: { shown in withAnimation(SettingsMotion.select) { model.setShown(tab, shown) } }
            )) { Text(verbatim: name) }
                .settingsSwitch()
                .disabled(!tab.canHide)
        }
    }

    /// The keyboard's and VoiceOver's way to reorder.
    private func arrow(_ symbol: String, _ label: String, _ tab: NotchTab, to index: Int) -> some View {
        Button {
            withAnimation(SettingsMotion.select) { model.move(tab, to: index) }
        } label: {
            Image(systemName: symbol)
        }
        .accessibilityLabel(Text(verbatim: "\(L(tab.title)), \(L(label))"))
    }

    private func reorder(_ tab: NotchTab, from index: Int, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                if drag?.tab == tab {
                    drag?.distance = value.translation.height
                } else {
                    drag = Drag(tab: tab, from: index, count: count, distance: value.translation.height)
                }
            }
            .onEnded { _ in
                guard let ended = drag else { return }
                withAnimation(SettingsMotion.select) {
                    drag = nil
                    if ended.target != ended.from { model.move(ended.tab, to: ended.target) }
                }
            }
    }
}
