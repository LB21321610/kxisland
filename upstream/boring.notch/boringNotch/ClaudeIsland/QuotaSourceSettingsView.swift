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
        SettingsSection("Other AI services", info: "Shows what is left of plans, API balances and relay sites, read every 5 minutes. Your keys are kept in this Mac's Keychain and only sent to the address you see for their service. Asking for a balance uses no tokens.") {
            ForEach(model.sources) { source in
                SettingsRow("quotaSource.\(source.id)", title: Text(verbatim: source.name), detail: Text(verbatim: QuotaSourceText.kind(source.kind))) {
                    HStack(spacing: 10) {
                        state(source)
                        Button("Edit") { editing = QuotaSourceDraft(source) }
                    }
                }
            }
            SettingsRow("Add an AI service", detail: model.sources.isEmpty ? "Gemini, Grok, MiMo, DeepSeek, Kimi, GLM, relay sites, your own address and more" : nil) {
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
            var draft = model.sources.first { $0.id == note.object as? String }.map { QuotaSourceDraft($0) } ?? QuotaSourceDraft()
            if let kind = (note.userInfo?["kind"] as? String).flatMap(QuotaSourceKind.init) { draft.kind = kind }
            editing = draft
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
    var team = ""
    var budget = ""
    var keyHeader = QuotaSourceOptions.KeyHeader.bearer
    var remainingPath = ""
    var usedPath = ""
    var totalPath = ""
    var divisor = ""
    var currency = ""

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
        guard let options = source.options else { return }
        team = options.team ?? ""
        budget = Self.text(options.budget)
        keyHeader = options.keyHeader ?? .bearer
        remainingPath = options.remainingPath ?? ""
        usedPath = options.usedPath ?? ""
        totalPath = options.totalPath ?? ""
        divisor = Self.text(options.divisor)
        currency = options.currency ?? ""
    }

    private static func text(_ amount: Double?) -> String {
        amount.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    var base: URL? { QuotaSource.base(kind, address: address.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// The saved key belongs to the saved address: another host needs its own.
    var canKeepKey: Bool {
        guard let old = original?.base, let base else { return false }
        return QuotaSourceAddress.sameOrigin(old, base)
    }

    private static func amount(_ text: String) -> Double? { QuotaSourceParser.number(text).flatMap { $0 > 0 ? $0 : nil } }

    /// Empty, or a number above 0.
    private static func isAmount(_ text: String) -> Bool { trimmed(text) == nil || amount(text) != nil }

    private static func trimmed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Spending has nothing to fall below until there is a budget.
    var showsLow: Bool { kind.hasBalance && (!kind.needsBudget || Self.amount(budget) != nil) }

    /// Only the fields that are shown count.
    var isLowValid: Bool {
        guard showsLow else { return true }
        return (kind.currencies.isEmpty ? [low] : kind.currencies.map { lows[$0] ?? "" }).allSatisfy(Self.isAmount)
    }

    var isBudgetValid: Bool { !kind.needsBudget || Self.isAmount(budget) }
    var isTeamValid: Bool { !kind.needsTeam || QuotaSourceOptions.normalizeTeam(team) != nil }
    /// What is left, or both numbers it follows from.
    var isCustomValid: Bool {
        kind != .custom || (Self.isAmount(divisor)
            && (Self.trimmed(remainingPath) != nil || (Self.trimmed(usedPath) != nil && Self.trimmed(totalPath) != nil)))
    }

    var isValid: Bool { base != nil && isLowValid && isBudgetValid && isTeamValid && isCustomValid }

    var options: QuotaSourceOptions {
        var options = QuotaSourceOptions()
        if kind.needsTeam { options.team = QuotaSourceOptions.normalizeTeam(team) }
        if kind.needsBudget { options.budget = Self.amount(budget) }
        if kind == .custom {
            options.keyHeader = keyHeader
            options.remainingPath = Self.trimmed(remainingPath)
            options.usedPath = Self.trimmed(usedPath)
            options.totalPath = Self.trimmed(totalPath)
            options.divisor = Self.amount(divisor)
            options.currency = Self.trimmed(currency).map { String($0.uppercased().prefix(5)) }
        }
        return options
    }

    var source: QuotaSource {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return QuotaSource(
            id: id, kind: kind, name: typed.isEmpty ? QuotaSourceText.defaultName(kind, base: base) : typed,
            address: base == kind.officialBase ? nil : base?.absoluteString,
            lowBalance: showsLow && kind.currencies.isEmpty ? Self.amount(low) : nil,
            lowBalances: kind.currencies.isEmpty ? nil : lows.compactMapValues(Self.amount),
            backend: original?.kind == kind && original?.base == base ? original?.backend : nil,
            options: options.isEmpty ? nil : options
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
        draft.isValid && (!draft.kind.usesKey || typedKey != nil || draft.canKeepKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.original == nil ? "Add an AI service" : "Edit AI service")
                .font(.system(size: 15, weight: .semibold))

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                field("Type") {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(QuotaSourceKind.Group.allCases, id: \.self) { group in
                            Section {
                                ForEach(QuotaSourceKind.allCases.filter { $0.group == group }) { Text(verbatim: QuotaSourceText.kind($0)).tag($0) }
                            } header: {
                                Text(verbatim: QuotaSourceText.group(group))
                            }
                        }
                    }
                    .labelsHidden()
                }
                if draft.kind.officialBase == nil {
                    field("Address") {
                        TextField("Address", text: $draft.address, prompt: Text(verbatim: draft.kind == .custom ? "https://api.example.com/v1/balance" : "https://api.example.com"))
                    }
                } else if draft.kind.allowsOtherAddress {
                    // Empty: the service's own.
                    field("Address (optional)") {
                        TextField("Address (optional)", text: $draft.address, prompt: Text(verbatim: draft.kind.officialBase?.absoluteString ?? ""))
                    }
                }
                if draft.kind.usesKey {
                    field("API key") {
                        SecureField("API key", text: $key, prompt: Text(draft.canKeepKey ? "Saved; leave empty to keep it" : "Paste the key"))
                    }
                }
                if draft.kind.needsTeam {
                    field("Team ID") {
                        TextField("Team ID", text: $draft.team, prompt: Text(verbatim: "00000000-0000-0000-0000-000000000000"))
                    }
                }
                if draft.kind == .custom { customFields }
                field("Name") {
                    TextField("Name", text: $draft.name, prompt: Text(verbatim: QuotaSourceText.defaultName(draft.kind, base: draft.base)))
                }
                if draft.kind.needsBudget {
                    field("Monthly budget") {
                        TextField("Monthly budget", text: $draft.budget, prompt: Text("US dollars, empty to show the spending only"))
                    }
                }
                if draft.showsLow {
                    field("Alert below") {
                        if draft.kind.currencies.isEmpty {
                            TextField("Alert below", text: $draft.low, prompt: Text("Amount, empty for no alert"))
                        } else {
                            VStack(spacing: 6) {
                                ForEach(draft.kind.currencies, id: \.self) { code in
                                    HStack(spacing: 6) {
                                        Text(verbatim: QuotaUnit.currency(code).symbol)
                                            .fixedSize()
                                            .frame(minWidth: 12)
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

            if let hint = QuotaSourceText.hint(draft.kind) { note(verbatim: hint, isError: false) }
            if draft.kind.usesKey, !draft.address.isEmpty, draft.base == nil {
                note("Use an https:// address without a user name or query. Plain http only works for this Mac.", isError: true)
            } else if draft.original != nil, draft.kind.usesKey, draft.base != nil, !draft.canKeepKey, typedKey == nil {
                note("The address changed: enter the key for it. The saved key is not sent there.", isError: false)
            } else if !draft.isLowValid {
                note("The alert amount must be a number above 0.", isError: true)
            } else if !draft.isBudgetValid {
                note("The budget must be a number above 0.", isError: true)
            }
            if let otherHost {
                note("The key is sent to \(otherHost), not to the service itself. Only use an address you trust.", isError: false)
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
        .onChange(of: draft.kind) { old, new in
            message = nil
            // An address typed for one service is not another one's.
            if old != new { draft.address = draft.original?.kind == new ? draft.original?.address ?? "" : "" }
        }
        .confirmationDialog("Delete this AI service?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its key is removed from the Keychain too.")
        }
    }

    /// The host of an address typed in place of an official one.
    private var otherHost: String? {
        guard draft.kind.allowsOtherAddress, let base = draft.base, let official = draft.kind.officialBase,
              !QuotaSourceAddress.sameOrigin(base, official) else { return nil }
        return base.host
    }

    /// Where a custom source's numbers are.
    @ViewBuilder
    private var customFields: some View {
        field("Key sent as") {
            Picker("Key sent as", selection: $draft.keyHeader) {
                ForEach(QuotaSourceOptions.KeyHeader.allCases, id: \.self) { Text(verbatim: $0.header).tag($0) }
            }
            .labelsHidden()
        }
        field("Field with what is left") {
            TextField("Field with what is left", text: $draft.remainingPath, prompt: Text(verbatim: "data.balance"))
        }
        field("Field with what was used") {
            TextField("Field with what was used", text: $draft.usedPath, prompt: Text("Optional"))
        }
        field("Field with the total") {
            TextField("Field with the total", text: $draft.totalPath, prompt: Text("Optional"))
        }
        field("Divide by") {
            TextField("Divide by", text: $draft.divisor, prompt: Text("Optional; 100 for cents"))
        }
        field("Currency") {
            TextField("Currency", text: $draft.currency, prompt: Text("USD, CNY… empty for plain numbers"))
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
            let result = await QuotaSourceModel.shared.test(id: draft.id, kind: draft.kind, base: base, key: typedKey, options: draft.options)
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
            let saved = await QuotaSourceModel.shared.save(draft.source, key: draft.kind.usesKey ? typedKey : nil)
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
