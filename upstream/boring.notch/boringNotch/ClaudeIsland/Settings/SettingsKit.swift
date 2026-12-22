//
//  SettingsKit.swift
//  boringNotch
//
//  kxisland: the building blocks of the Settings window. Rows sit straight on
//  the window with hairlines between them; there are no boxes. Colour belongs
//  to the preview at the top, so the controls stay quiet.
//

import Defaults
import SwiftUI

enum SettingsMotion {
    static let page = Animation.smooth(duration: 0.28)
    /// The preview's notch: the same soft spring the real one has.
    static let notch = Animation.spring(response: 0.42, dampingFraction: 0.78)
    static let select = Animation.spring(response: 0.3, dampingFraction: 0.84)
    static let reveal = Animation.smooth(duration: 0.24)
}

enum SettingsMetrics {
    static let sidebarWidth: CGFloat = 212
    static let stageHeight: CGFloat = 184
    static let contentWidth: CGFloat = 600
    static let margin: CGFloat = 32
}

// MARK: - Section

/// A titled run of rows with a hairline between each two.
struct SettingsSection<Content: View>: View {
    private let title: String?
    private let badge: String?
    private let info: LocalizedStringKey?
    private let content: Content

    init(_ title: String? = nil, badge: String? = nil, info: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.badge = badge
        self.info = info
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(title))
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let badge { SettingsBadge(badge) }
                    if let info { SettingsInfo(info) }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 4)
                .settingsAnchor(title)
            }
            _VariadicView.Tree(HairlineLayout()) { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct HairlineLayout: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            let last = children.last?.id
            ForEach(children) { child in
                VStack(spacing: 0) {
                    child
                    if child.id != last { SettingsHairline() }
                }
                .transition(.opacity)
            }
        }
    }
}

struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

struct SettingsBadge: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(LocalizedStringKey(text))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.18)))
    }
}

// MARK: - Row

/// Title (with an optional short line under it) on the left, control on the right.
/// Longer explanations go behind the info button instead of the page.
struct SettingsRow<Control: View>: View {
    private let key: String
    private let title: Text
    private let detail: Text?
    private let badge: String?
    private let info: LocalizedStringKey?
    private let control: Control
    @Environment(\.isEnabled) private var isEnabled

    init(_ key: String, detail: LocalizedStringKey? = nil, badge: String? = nil, info: LocalizedStringKey? = nil,
         @ViewBuilder control: () -> Control) {
        self.init(key, title: Text(LocalizedStringKey(key)), detail: detail.map { Text($0) }, badge: badge, info: info, control: control)
    }

    /// `key` names the row for search; `title` is what it says.
    init(_ key: String, title: Text, detail: Text? = nil, badge: String? = nil, info: LocalizedStringKey? = nil,
         @ViewBuilder control: () -> Control) {
        self.key = key
        self.title = title
        self.detail = detail
        self.badge = badge
        self.info = info
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    title
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                    if let badge { SettingsBadge(badge) }
                    if let info { SettingsInfo(info) }
                }
                if let detail {
                    detail
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            Spacer(minLength: 0)
            control
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
        .settingsAnchor(key)
    }
}

/// A row whose control is a switch.
struct SettingsToggle: View {
    private let key: String
    private let title: Text
    private let detail: Text?
    private let badge: String?
    private let info: LocalizedStringKey?
    @Binding private var isOn: Bool

    init(_ key: String, isOn: Binding<Bool>, detail: LocalizedStringKey? = nil, badge: String? = nil, info: LocalizedStringKey? = nil) {
        self.init(key, title: Text(LocalizedStringKey(key)), isOn: isOn, detail: detail.map { Text($0) }, badge: badge, info: info)
    }

    init(_ key: String, title: Text, isOn: Binding<Bool>, detail: Text? = nil, badge: String? = nil, info: LocalizedStringKey? = nil) {
        self.key = key
        self.title = title
        self.detail = detail
        self.badge = badge
        self.info = info
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(key, title: title, detail: detail, badge: badge, info: info) {
            Toggle(isOn: $isOn.animation(SettingsMotion.reveal)) { title }
                .settingsSwitch()
        }
    }
}

extension View {
    /// The one look of a switch. Only switches and sliders wear the accent colour.
    func settingsSwitch() -> some View {
        labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(.effectiveAccent)
    }
}

/// The same for a setting stored with Defaults.
struct SettingsDefaultsToggle: View {
    private let key: String
    private let detail: LocalizedStringKey?
    private let badge: String?
    private let info: LocalizedStringKey?
    private let onChange: ((Bool) -> Void)?
    @Default private var value: Bool

    init(_ key: String, _ setting: Defaults.Key<Bool>, detail: LocalizedStringKey? = nil, badge: String? = nil,
         info: LocalizedStringKey? = nil, onChange: ((Bool) -> Void)? = nil) {
        self.key = key
        self.detail = detail
        self.badge = badge
        self.info = info
        self.onChange = onChange
        _value = Default(setting)
    }

    var body: some View {
        SettingsToggle(key, isOn: $value, detail: detail, badge: badge, info: info)
            .onChange(of: value) { _, new in onChange?(new) }
    }
}

/// A status line: name on the left, words on the right.
struct SettingsValue: View {
    let key: String
    /// What the row says, when the key is only its name for search.
    var title: String?
    let value: Text
    var tint: Color = .secondary

    var body: some View {
        SettingsRow(key, title: Text(LocalizedStringKey(title ?? key))) {
            value
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// Slider with its value written next to it.
struct SettingsSlider<Value: BinaryFloatingPoint>: View where Value.Stride: BinaryFloatingPoint {
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride
    let label: String
    let text: Text

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: $value, in: range, step: step) { Text(LocalizedStringKey(label)) }
                .labelsHidden()
                .controlSize(.small)
                .tint(.effectiveAccent)
                .frame(width: 150)
            text
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 40, alignment: .trailing)
        }
    }
}

/// A paragraph under a section, for things worth reading before switching it on.
struct SettingsNote: View {
    let text: Text
    var tint: Color = .secondary

    init(_ text: LocalizedStringKey, tint: Color = .secondary) {
        self.text = Text(text)
        self.tint = tint
    }

    init(verbatim text: String, tint: Color = .secondary) {
        self.text = Text(verbatim: text)
        self.tint = tint
    }

    var body: some View {
        text
            .font(.system(size: 11))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }
}

/// The full explanation, one click away.
struct SettingsInfo: View {
    let text: LocalizedStringKey
    @State private var isShown = false
    @State private var isHovering = false

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(isHovering || isShown ? .primary : .tertiary)
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text("More about this setting"))
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            Text(text)
                .font(.system(size: 12))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(16)
        }
    }
}

// MARK: - Choices

/// A few options side by side; the marker slides to the chosen one.
struct SettingsChoice<Value: Hashable, Label: View>: View {
    @Binding private var selection: Value
    private let options: [Value]
    private let label: (Value) -> Label
    @Namespace private var space
    @Environment(\.isEnabled) private var isEnabled

    init(selection: Binding<Value>, options: [Value], @ViewBuilder label: @escaping (Value) -> Label) {
        _selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(SettingsMotion.select) { selection = option }
                } label: {
                    label(option)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(nsColor: .settingsMarker))
                                    .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "marker", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .opacity(isEnabled ? 1 : 0.45)
    }
}

extension NSColor {
    /// The sliding marker of `SettingsChoice`: white on light, a lifted grey on dark.
    static let settingsMarker = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.18)
            : .white
    }
}

/// A plain pull-down for longer lists of options.
struct SettingsMenu<Value: Hashable, Options: View>: View {
    let label: String
    @Binding var selection: Value
    @ViewBuilder let options: Options

    var body: some View {
        Picker(selection: $selection) { options } label: { Text(LocalizedStringKey(label)) }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
    }
}

// MARK: - Search anchor

private struct SettingsAnchor: ViewModifier {
    let key: String
    @ObservedObject private var navigator = SettingsNavigator.shared

    func body(content: Content) -> some View {
        content
            .background {
                if navigator.target == key {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.effectiveAccent.opacity(0.16))
                        .padding(.horizontal, -10)
                        .transition(.opacity)
                }
            }
            .id(key)
    }
}

extension View {
    /// Names a row so search can scroll to it and light it up.
    func settingsAnchor(_ key: String) -> some View { modifier(SettingsAnchor(key: key)) }
}
