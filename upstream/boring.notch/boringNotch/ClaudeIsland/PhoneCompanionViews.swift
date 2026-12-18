//
//  PhoneCompanionViews.swift
//  boringNotch
//
//  kxisland: Settings > Phone (switch, add phone with QR code and typed code,
//  paired devices, pages) and the small window that asks before a new phone
//  is allowed.
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct PhoneCompanionSettingsView: View {
    @ObservedObject private var model = PhoneCompanionModel.shared
    @AppStorage(PhoneCompanionSettings.portKey) private var port = PhoneCompanionSettings.defaultPort
    @AppStorage(PhoneCompanionSettings.rotateSecondsKey) private var rotateSeconds = 0
    @AppStorage(PhoneCompanionSettings.fixedPageKey) private var fixedPage = "clock"
    @AppStorage(PhoneCompanionSettings.pagesKey) private var pagesText = PhoneSnapshot.allPages.joined(separator: ",")
    @AppStorage(PhoneCompanionSettings.quotaValueKey) private var quotaValue: ClaudeQuotaValueChoice = .used
    @State private var showingAdd = false
    @State private var confirmRemoveAll = false
    @State private var portText = ""

    var body: some View {
        Form {
            Section {
                Toggle("Phone second screen", isOn: Binding(get: { model.isEnabled }, set: { model.setEnabled($0) }))
                if model.isEnabled {
                    statusRow
                }
            } footer: {
                Text("A phone on the same Wi-Fi opens a web page from this Mac and shows the clock, usage, weather and music; it can also control music and refresh usage. Nothing is sent through the internet. While this is off, nothing listens for connections.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.isEnabled {
                Section {
                    if model.keysUnavailable {
                        HStack(alignment: .top) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("kxisland cannot read its phone keys in the Keychain, so these phones cannot connect for now. They are kept; nothing was removed.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if model.devices.isEmpty {
                        Text("No phones yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.devices) { device in
                            HStack {
                                Image(systemName: "iphone")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: device.name)
                                    Text(lastSeenText(device))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    model.removeDevice(device.id)
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(Text("Remove"))
                            }
                        }
                    }
                    HStack {
                        if !model.devices.isEmpty {
                            Button("Remove All…") { confirmRemoveAll = true }
                        }
                        Spacer()
                        Button("Add Phone…") {
                            model.startPairing()
                            showingAdd = true
                        }
                        .disabled(model.listeningPort == nil)
                    }
                } header: {
                    Text("Phones")
                } footer: {
                    Text("A removed phone is refused the next time it connects. Phones not used for 30 days are removed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(Array(PhoneCompanionSettings.pageOrder.enumerated()), id: \.element) { index, page in
                        pageRow(page, index: index)
                    }
                    Picker("Main page", selection: $fixedPage) {
                        ForEach(PhoneCompanionSettings.pages, id: \.self) { page in
                            Text(Self.pageName(page)).tag(page)
                        }
                    }
                    Picker("Usage shows", selection: $quotaValue) {
                        ForEach(ClaudeQuotaValueChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    Picker("Rotate pages", selection: $rotateSeconds) {
                        Text("Off").tag(0)
                        ForEach(PhoneCompanionSettings.rotateChoices.filter { $0 > 0 }, id: \.self) { seconds in
                            Text("Every \(seconds) s").tag(seconds)
                        }
                    }
                } header: {
                    Text("Pages")
                } footer: {
                    Text("The phone stays on the main page. It switches to the music page for 5 s when the song changes and to the usage page for 10 s on a usage alert, unless the screen was touched in the last 30 s.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    HStack {
                        Text("Port")
                        Spacer()
                        TextField("", text: $portText)
                            .frame(width: 80)
                            .multilineTextAlignment(.trailing)
                            .onSubmit(applyPort)
                        Button("Apply", action: applyPort)
                            .disabled(Int(portText) == port || !(1024...65535).contains(Int(portText) ?? 0))
                    }
                } footer: {
                    Text("Web pages cannot keep an iPhone screen on. To keep it on, set Settings > Display & Brightness > Auto-Lock to Never, or use Guided Access with its Display Auto-Lock set to Never. The connection is encrypted, but the page itself is plain HTTP: someone on the same Wi-Fi who can change your traffic could change the page.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Phone")
        .onAppear { portText = String(port) }
        .sheet(isPresented: $showingAdd, onDismiss: { model.cancelPairing() }) {
            PhoneCompanionAddSheet(isPresented: $showingAdd)
        }
        .confirmationDialog("Remove all phones?", isPresented: $confirmRemoveAll) {
            Button("Remove All", role: .destructive) { model.removeAllDevices() }
        } message: {
            Text("Every phone will have to be added again.")
        }
    }

    @ViewBuilder private var statusRow: some View {
        HStack(alignment: .top) {
            if let error = model.listenError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Cannot listen on port \(String(port)): \(error)")
                    .foregroundStyle(.secondary)
            } else if model.listeningPort != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.address ?? "-")
                        .textSelection(.enabled)
                    Text(model.connectionCount == 0 ? String(localized: "No phone connected") : String(localized: "\(model.connectionCount) connected"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
                Text("Starting…").foregroundStyle(.secondary)
            }
        }
    }

    private func pageRow(_ page: String, index: Int) -> some View {
        let shown = PhoneCompanionSettings.pages
        let isShown = shown.contains(page)
        return HStack {
            Toggle(isOn: Binding(get: { isShown }, set: { setShown(page, $0) })) {
                Text(Self.pageName(page))
            }
            .disabled(isShown && shown.count == 1)
            Spacer()
            Button { move(page, by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .disabled(!isShown || shown.first == page)
            Button { move(page, by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
                .disabled(!isShown || shown.last == page)
        }
    }

    private func setShown(_ page: String, _ show: Bool) {
        var pages = PhoneCompanionSettings.pages
        if show, !pages.contains(page) { pages.append(page) }
        if !show { pages.removeAll { $0 == page } }
        guard !pages.isEmpty else { return }
        pagesText = pages.joined(separator: ",")
    }

    private func move(_ page: String, by offset: Int) {
        var pages = PhoneCompanionSettings.pages
        guard let index = pages.firstIndex(of: page), pages.indices.contains(index + offset) else { return }
        pages.swapAt(index, index + offset)
        pagesText = pages.joined(separator: ",")
    }

    private func applyPort() {
        guard let value = Int(portText), (1024...65535).contains(value) else { return }
        port = value
    }

    private func lastSeenText(_ device: PhoneCompanionDevice) -> String {
        guard let seen = device.lastSeen else { return String(localized: "Never connected") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return String(localized: "Last connected \(formatter.localizedString(for: seen, relativeTo: Date()))")
    }

    static func pageName(_ page: String) -> String {
        switch page {
        case "clock": return String(localized: "Clock")
        case "quota": return String(localized: "Usage")
        case "weather": return String(localized: "Weather")
        case "music": return String(localized: "Music")
        default: return page
        }
    }
}

private struct PhoneCompanionAddSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var model = PhoneCompanionModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Phone")
                .font(.headline)
            if let pairing = model.pairing {
                HStack(alignment: .top, spacing: 16) {
                    if let image = Self.qrImage(pairing.url) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 180, height: 180)
                            .background(Color.white)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Scan the code with the iPhone camera and open the link in Safari.")
                        Text("2. In Safari tap Share > Add to Home Screen.")
                        Text("3. Open it from the Home Screen. This Mac then asks you to allow it.")
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("Code valid for \(Self.remaining(pairing.expiresAt, now: context.date)), single use.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 260, alignment: .leading)
                }
                Divider()
                Text("No camera? Open this address on the phone, add it to the Home Screen, open it and type the code:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: model.address ?? "-")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                Text(verbatim: pairing.code)
                    .font(.system(.title3, design: .monospaced))
                    .textSelection(.enabled)
            } else if model.isReadingKeys {
                Text("Reading the phone keys in the Keychain. If macOS asks, allow it.")
                    .foregroundStyle(.secondary)
                    .frame(width: 456, alignment: .leading)
            } else {
                Text(model.pairingNote ?? String(localized: "The phone is being checked. Look for the window asking to allow it."))
                    .foregroundStyle(.secondary)
                    .frame(width: 456, alignment: .leading)
                if model.pairingNote != nil {
                    Button("New Code") { model.startPairing() }
                }
            }
            HStack {
                Spacer()
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 496)
    }

    static func remaining(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        // White quiet zone around the code.
        let padded = output.composited(over: CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -16, dy: -16)))
        let rep = NSCIImageRep(ciImage: padded)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - Allow window

@MainActor
enum PhoneCompanionConfirmPanel {
    private static var panel: NSPanel?

    static func show() {
        hide()
        let view = PhoneCompanionConfirmView()
        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    static func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct PhoneCompanionConfirmView: View {
    @ObservedObject private var model = PhoneCompanionModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let confirmation = model.confirmation {
                Label("A phone wants to connect", systemImage: "iphone")
                    .font(.headline)
                Text(verbatim: "\(confirmation.name) · \(confirmation.peer)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline) {
                    Text("Check code")
                    Text(verbatim: confirmation.code)
                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                }
                Text("Allow only if the phone shows the same code.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(max(0, Int(confirmation.expiresAt.timeIntervalSince(context.date)))) s")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("Deny") { model.resolveConfirmation(false) }
                    Button("Allow") { model.resolveConfirmation(true) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
