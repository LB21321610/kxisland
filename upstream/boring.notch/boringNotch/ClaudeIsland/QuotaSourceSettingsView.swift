//
//  QuotaSourceSettingsView.swift
//  boringNotch
//
//  kxisland: Settings > AI > Usage > Other AI services: the list of sources
//  and the sheet that adds or edits one.
//

import SwiftUI

struct QuotaSourceSettingsSection: View {
    @ObservedObject private var model = QuotaSourceModel.shared
    @State private var editing: QuotaSourceDraft?

    var body: some View {
        SettingsSection("Other AI services", info: "Shows what is left at relay sites and official APIs, read every 5 minutes. Your keys are kept in this Mac's Keychain and only sent to the address of their own service. Asking for a balance uses no tokens.") {
            ForEach(model.sources) { source in
                SettingsRow("quotaSource.\(source.id)", title: Text(verbatim: source.name), detail: Text(verbatim: QuotaSourceText.kind(source.kind))) {
                    HStack(spacing: 10) {
                        state(source)
                        Button("Edit") { editing = QuotaSourceDraft(source) }
                    }
                }
            }
            SettingsRow("Add an AI service", detail: model.sources.isEmpty ? "Relay sites, DeepSeek, Kimi, OpenRouter, GLM" : nil) {
                HStack(spacing: 10) {
                    if !model.sources.isEmpty {
                        Button("Refresh now") { model.refreshNow() }
                    }
                    Button("Add…") { editing = QuotaSourceDraft() }
                }
            }
        }
        .sheet(item: $editing) { QuotaSourceEditor(draft: $0) }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("kxisland.debugQuotaSourceEditor"))) { note in
            editing = model.sources.first { $0.id == note.object as? String }.map { QuotaSourceDraft($0) } ?? QuotaSourceDraft()
        }
        #endif
    }

    private func state(_ source: QuotaSource) -> some View {
        let error = model.errors[source.id]
        let text = error.map(QuotaSourceText.error)
            ?? model.snapshots[source.id].map(QuotaSourceText.summary)
            ?? (model.reading.contains(source.id) ? String(localized: "Reading…") : String(localized: "No data yet"))
        return Text(verbatim: text)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(error == nil ? Color.secondary : .orange)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 240, alignment: .trailing)
    }
}

/// The two sides of the closed notch, for the "Other AI" choice.
struct QuotaSlotSettingsRows: View {
    @ObservedObject private var model = QuotaSourceModel.shared
    @AppStorage(ClaudeQuotaSettings.leftSlotKey) private var left: QuotaSlotChoice = .claude
    @AppStorage(ClaudeQuotaSettings.rightSlotKey) private var right: QuotaSlotChoice = .none

    var body: some View {
        SettingsRow("Left of the camera") { menu("Left of the camera", $left) }
        SettingsRow("Right of the camera") { menu("Right of the camera", $right) }
            // First time here: put the first added service on the free side.
            .onAppear { if UserDefaults.standard.object(forKey: ClaudeQuotaSettings.rightSlotKey) == nil, let first = model.sources.first { right = .source(first.id) } }
    }

    private func menu(_ label: String, _ selection: Binding<QuotaSlotChoice>) -> some View {
        SettingsMenu(label: label, selection: selection) {
            Text("Nothing").tag(QuotaSlotChoice.none)
            Text(verbatim: "Claude").tag(QuotaSlotChoice.claude)
            Text(verbatim: "Codex").tag(QuotaSlotChoice.codex)
            ForEach(model.sources) { source in
                if source.kind.currencies.isEmpty {
                    Text(verbatim: source.name).tag(QuotaSlotChoice.source(source.id))
                } else {
                    // The first currency that holds money, or a fixed one.
                    Text(verbatim: "\(source.name) · \(String(localized: "Automatic"))").tag(QuotaSlotChoice.source(source.id))
                    ForEach(source.kind.currencies, id: \.self) { code in
                        Text(verbatim: "\(source.name) · \(QuotaSourceText.currency(code))").tag(QuotaSlotChoice.source(source.id, currency: code))
                    }
                }
            }
        }
    }
}

struct QuotaSourceDraft: Identifiable {
    let id: String
    /// Nil when adding.
    let original: QuotaSource?
    var kind: QuotaSourceKind
    var name: String
    var address: String
    var low: String
    /// The same per currency (ISO code), for a service with several.
    var lows: [String: String] = [:]

    init() {
        id = UUID().uuidString
        original = nil
        kind = .relay
        name = ""
        address = ""
        low = ""
    }

    init(_ source: QuotaSource) {
        id = source.id
        original = source
        kind = source.kind
        name = source.name
        address = source.address ?? ""
        low = Self.text(source.lowBalance)
        for code in kind.currencies { lows[code] = Self.text(source.lowBalance(in: .currency(code))) }
    }

    private static func text(_ amount: Double?) -> String {
        amount.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    var base: URL? { kind.officialBase ?? QuotaSourceAddress.normalize(address) }

    /// The saved key belongs to the saved address: another host needs its own.
    var canKeepKey: Bool {
        guard let old = original?.base, let base else { return false }
        return QuotaSourceAddress.sameOrigin(old, base)
    }

    private static func amount(_ text: String) -> Double? { QuotaSourceParser.number(text).flatMap { $0 > 0 ? $0 : nil } }

    /// Only the fields that are shown count.
    var isLowValid: Bool {
        let shown = kind.currencies.isEmpty ? [low] : kind.currencies.map { lows[$0] ?? "" }
        return shown.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty || Self.amount($0) != nil }
    }

    /// GLM plans have windows, not a balance.
    var hasBalance: Bool { kind != .zhipuCN && kind != .zaiGlobal }

    var source: QuotaSource {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return QuotaSource(
            id: id, kind: kind, name: typed.isEmpty ? QuotaSourceText.defaultName(kind, base: base) : typed,
            address: kind == .relay ? base?.absoluteString : nil,
            lowBalance: hasBalance && kind.currencies.isEmpty ? Self.amount(low) : nil,
            lowBalances: kind.currencies.isEmpty ? nil : lows.compactMapValues(Self.amount),
            backend: original?.kind == kind && original?.base == base ? original?.backend : nil
        )
    }
}

private struct QuotaSourceEditor: View {
    @State var draft: QuotaSourceDraft
    @State private var key = ""
    @State private var isBusy = false
    @State private var message: (text: String, isError: Bool)?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    private var typedKey: String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private var isComplete: Bool {
        draft.base != nil && draft.isLowValid && (typedKey != nil || draft.canKeepKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.original == nil ? "Add an AI service" : "Edit AI service")
                .font(.system(size: 15, weight: .semibold))

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                field("Type") {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(QuotaSourceKind.allCases) { Text(verbatim: QuotaSourceText.kind($0)).tag($0) }
                    }
                    .labelsHidden()
                }
                if draft.kind == .relay {
                    field("Address") {
                        TextField("Address", text: $draft.address, prompt: Text(verbatim: "https://api.example.com"))
                    }
                }
                field("API key") {
                    SecureField("API key", text: $key, prompt: Text(draft.canKeepKey ? "Saved; leave empty to keep it" : "Paste the key"))
                }
                field("Name") {
                    TextField("Name", text: $draft.name, prompt: Text(verbatim: QuotaSourceText.defaultName(draft.kind, base: draft.base)))
                }
                if draft.hasBalance {
                    field("Alert below") {
                        if draft.kind.currencies.isEmpty {
                            TextField("Alert below", text: $draft.low, prompt: Text("Amount, empty for no alert"))
                        } else {
                            VStack(spacing: 6) {
                                ForEach(draft.kind.currencies, id: \.self) { code in
                                    HStack(spacing: 6) {
                                        Text(verbatim: QuotaUnit.currency(code).symbol)
                                            .frame(width: 12)
                                            .accessibilityHidden(true)
                                        TextField(QuotaSourceText.currency(code), text: Binding { draft.lows[code] ?? "" } set: { draft.lows[code] = $0 }, prompt: Text("Amount, empty for no alert"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .textFieldStyle(.roundedBorder)

            if draft.kind == .relay, !draft.address.isEmpty, draft.base == nil {
                note("Use an https:// address without a user name or query. Plain http only works for this Mac.", isError: true)
            } else if draft.original != nil, draft.base != nil, !draft.canKeepKey, typedKey == nil {
                note("The address changed: enter the key for it. The saved key is not sent there.", isError: false)
            } else if !draft.isLowValid {
                note("The alert amount must be a number above 0.", isError: true)
            }
            if let message { note(verbatim: message.text, isError: message.isError) }

            HStack(spacing: 10) {
                if draft.original != nil {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
                Spacer()
                if isBusy { ProgressView().controlSize(.small) }
                Button("Test") { test() }.disabled(!isComplete)
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.disabled(!isComplete).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .disabled(isBusy)
        .onChange(of: draft.kind) { _, _ in message = nil }
        .confirmationDialog("Delete this AI service?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its key is removed from the Keychain too.")
        }
    }

    private func field(_ title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 13))
                .gridColumnAlignment(.trailing)
            control()
        }
    }

    private func note(_ text: LocalizedStringKey, isError: Bool) -> some View { note(Text(text), isError: isError) }
    private func note(verbatim text: String, isError: Bool) -> some View { note(Text(verbatim: text), isError: isError) }

    private func note(_ text: Text, isError: Bool) -> some View {
        text
            .font(.system(size: 11))
            .foregroundStyle(isError ? Color.orange : .secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func test() {
        guard let base = draft.base else { return }
        isBusy = true
        message = nil
        Task {
            let result = await QuotaSourceModel.shared.test(id: draft.id, kind: draft.kind, base: base, key: typedKey)
            isBusy = false
            switch result {
            case let .success(snapshot):
                let parts = [snapshot.backend?.displayName, QuotaSourceText.summary(snapshot)].compactMap { $0 }
                message = (String(localized: "It works: \(parts.joined(separator: " · "))"), false)
            case let .failure(error):
                message = (QuotaSourceText.error(error), true)
            }
        }
    }

    private func save() {
        isBusy = true
        message = nil
        Task {
            let saved = await QuotaSourceModel.shared.save(draft.source, key: typedKey)
            isBusy = false
            if saved { dismiss() } else { message = (String(localized: "The key could not be saved in the Keychain. Nothing was changed."), true) }
        }
    }

    private func remove() {
        guard let source = draft.original else { return }
        isBusy = true
        Task {
            let removed = await QuotaSourceModel.shared.remove(source)
            isBusy = false
            if removed { dismiss() } else { message = (String(localized: "The key could not be removed from the Keychain. Nothing was changed."), true) }
        }
    }
}
