//
//  ClaudeSessionChat.swift
//  boringNotch
//
//  kxisland: tap a row in the Claude tab's session list to see the session's
//  last few messages and, for a Claude desktop app Code session, send it a
//  message (typed into the desktop app through Accessibility, see
//  ClaudeDesktopComposer). If sending fails the text goes to the clipboard.
//

import AppKit
import OpenIslandCore
import SwiftUI

/// Sending from the notch is experimental and off by default: it drives the
/// desktop app's window through Accessibility and private window-server calls,
/// any of which an update can break.
enum ClaudeChatSettings {
    static let sendEnabledKey = "kxisland.claudeChatSendExperimental"
    static var sendEnabled: Bool { UserDefaults.standard.bool(forKey: sendEnabledKey) }
}

/// How much taller the open notch gets while a conversation is shown.
let claudeChatExtraHeight: CGFloat = 60

enum ClaudeChatStatus: Equatable {
    case idle
    case sending
    case sent
    /// Send was pressed but it is unclear whether it went; the text was copied.
    case uncertain
    /// Not sent; the text was copied to the clipboard.
    case failed(ClaudeSendFailure)
}

@MainActor
final class ClaudeChatController: ObservableObject {
    static let shared = ClaudeChatController()

    @Published private(set) var selectedID: String?
    /// Tool of the selected session: Codex sessions are read from Codex's
    /// rollout file and cannot be sent to.
    @Published private(set) var selectedTool: AgentTool = .claudeCode
    @Published private(set) var messages: [ClaudeChatMessage] = []
    @Published private(set) var desktop: ClaudeDesktopSession?
    @Published private(set) var lookedUp = false
    @Published private(set) var isTrusted = ClaudeDesktopComposer.isTrusted
    @Published private(set) var statuses: [String: ClaudeChatStatus] = [:]
    /// Sessions whose last send could not put back what was typed in Claude's
    /// own message box; it was copied.
    @Published private(set) var draftCopied: Set<String> = []
    @Published var drafts: [String: String] = [:]

    private var watcher: DispatchSourceFileSystemObject?
    private var reloadWork: DispatchWorkItem?
    private var trustTimer: Timer?

    var isSending: Bool { statuses.values.contains(.sending) }

    func status(for id: String) -> ClaudeChatStatus { statuses[id] ?? .idle }

    func select(_ session: AgentSession) {
        // Drop the previous session's watcher first: until the new transcript is
        // found, a write to the old one (or reloadSoon from the view) would load
        // the old file under the new id and show its messages here.
        stopWatching()
        selectedID = session.id
        selectedTool = session.tool
        messages = []
        desktop = nil
        lookedUp = false
        if statuses[session.id] != .sending {
            statuses[session.id] = .idle
            draftCopied.remove(session.id)
        }
        let id = session.id
        if session.tool == .codex {
            lookedUp = true
            resolveTranscript(for: id, tool: .codex, knownPath: Self.transcriptPath(session))
            return
        }
        refreshTrust()
        Task {
            let found = await ClaudeDesktopSessionIndex.shared.lookup(cliSessionID: id)
            guard selectedID == id else { return }
            desktop = found
            lookedUp = true
        }
        resolveTranscript(for: id, tool: session.tool, knownPath: Self.transcriptPath(session))
    }

    static func transcriptPath(_ session: AgentSession) -> String? {
        session.tool == .codex ? session.codexMetadata?.transcriptPath : session.claudeMetadata?.transcriptPath
    }

    /// Finds the transcript off the main thread and watches it. A new session
    /// (just started, or after /clear) may not have written it yet: then
    /// `reloadSoon` looks again on the next hook event.
    private func resolveTranscript(for id: String, tool: AgentTool, knownPath: String?) {
        guard resolvingID != id else { return }
        resolvingID = id
        Task.detached(priority: .userInitiated) {
            let url = tool == .codex
                ? ClaudeTranscriptTail.codexTranscriptURL(sessionID: id, knownPath: knownPath)
                : ClaudeTranscriptTail.transcriptURL(sessionID: id, knownPath: knownPath)
            await MainActor.run {
                if self.resolvingID == id { self.resolvingID = nil }
                guard self.selectedID == id, self.watchedURL == nil else { return }
                self.watch(url, for: id)
            }
        }
    }

    func deselect() {
        selectedID = nil
        stopWatching()
        trustTimer?.invalidate()
        trustTimer = nil
    }

    /// Re-read the transcript soon (hooks said something happened). With no
    /// transcript found yet, look for it again (`knownPath`: the hooks' path,
    /// which can arrive after the session was selected).
    func reloadSoon(knownPath: String? = nil) {
        guard let id = selectedID else { return }
        guard let url = watchedURL else {
            resolveTranscript(for: id, tool: selectedTool, knownPath: knownPath)
            return
        }
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.load(url, for: id) }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private var watchedURL: URL?
    /// The session whose transcript is being looked for (one lookup at a time).
    private var resolvingID: String?

    private func watch(_ url: URL?, for id: String) {
        guard selectedID == id else { return }
        stopWatching()
        watchedURL = url
        guard let url else { return }
        load(url, for: id)
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .extend], queue: .main)
        source.setEventHandler { [weak self] in self?.reloadSoon() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func stopWatching() {
        watcher?.cancel()
        watcher = nil
        watchedURL = nil
        reloadWork?.cancel()
    }

    /// Reads can overlap and finish out of order: each is numbered, and one
    /// older than what is already shown is dropped.
    private var startedLoads = 0
    private var shownLoad = 0

    private func load(_ url: URL, for id: String) {
        startedLoads += 1
        let number = startedLoads
        let format: ClaudeTranscriptTail.Format = selectedTool == .codex ? .codex : .claude
        Task.detached(priority: .userInitiated) {
            let tail = ClaudeTranscriptTail.read(url: url, format: format, limit: 6)
            await MainActor.run {
                guard self.selectedID == id, number > self.shownLoad else { return }
                self.shownLoad = number
                if self.messages != tail { self.messages = tail }
            }
        }
    }

    // MARK: Accessibility permission

    func refreshTrust() {
        updateTrust()
        guard !isTrusted, trustTimer == nil else { return }
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateTrust()
                if self.isTrusted || self.selectedID == nil {
                    self.trustTimer?.invalidate()
                    self.trustTimer = nil
                }
            }
        }
    }

    /// Publishes a change only: every publish redraws the conversation.
    private func updateTrust() {
        let trusted = ClaudeDesktopComposer.isTrusted
        if trusted != isTrusted { isTrusted = trusted }
    }

    func requestTrust() {
        Task {
            _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
            refreshTrust()
        }
    }

    // MARK: Sending

    func send(sessionID: String) {
        let text = (drafts[sessionID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard ClaudeChatSettings.sendEnabled, !text.isEmpty, !isSending,
              let target = desktop, target.cliSessionID == sessionID else { return }
        statuses[sessionID] = .sending
        draftCopied.remove(sessionID)
        Task {
            // Never the deep link: it always brings Claude to the front.
            let outcome = await ClaudeDesktopComposer.shared.send(text, to: target, allowDeepLink: false)
            let lostDraft = outcome.lostDraft
            if lostDraft != nil { draftCopied.insert(sessionID) }
            switch outcome.result {
            case .sent, .dryRun:
                if let lostDraft { copy(lostDraft) }
                drafts[sessionID] = ""
                statuses[sessionID] = .sent
                reloadSoon()
            case .uncertain:
                copy([text, lostDraft].compactMap { $0 }.joined(separator: "\n\n"))
                drafts[sessionID] = ""
                statuses[sessionID] = .uncertain
                reloadSoon()
            case let .failed(reason):
                copy([text, lostDraft].compactMap { $0 }.joined(separator: "\n\n"))
                statuses[sessionID] = .failed(reason)
                if reason == .notTrusted { refreshTrust() }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - View

struct ClaudeSessionChatView: View {
    let session: AgentSession
    @ObservedObject private var chat = ClaudeChatController.shared
    @EnvironmentObject private var vm: BoringViewModel
    @FocusState private var fieldFocused: Bool
    @AppStorage(ClaudeChatSettings.sendEnabledKey) private var sendEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            messagesView
            footer
        }
        .onAppear { setTall(true) }
        .onDisappear { setTall(false) }
        .onChange(of: session.updatedAt) { _, _ in chat.reloadSoon(knownPath: ClaudeChatController.transcriptPath(session)) }
        // vm.open() resets the size even while already open (e.g. a card pops up).
        .onChange(of: vm.notchSize) { _, _ in setTall(true) }
    }

    private func setTall(_ tall: Bool) {
        guard vm.notchState == .open else { return }
        let height = openNotchSize.height + (tall ? claudeChatExtraHeight : 0)
        guard vm.notchSize.height != height else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
            vm.notchSize = CGSize(width: openNotchSize.width, height: height)
        }
    }

    private var title: String {
        if let desktopTitle = chat.desktop?.title, !desktopTitle.isEmpty { return desktopTitle }
        return AgentToolTag.title(session.title, tool: session.tool)
    }

    private var isRunning: Bool { session.phase == .running }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                chat.deselect()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.gray)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Back"))
            AgentToolTag(tool: session.tool)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(ClaudeCoreText.localized(session.phase.displayName))
                .font(.caption)
                .foregroundStyle(ClaudeSessionList.color(for: session.phase))
            Spacer(minLength: 8)
            if let desktop = chat.desktop {
                Button {
                    ClaudeDesktopComposer.openInClaude(desktop.localID)
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(.gray)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Open in Claude"))
            }
        }
    }

    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if chat.messages.isEmpty {
                        Text("No messages yet")
                            .font(.callout)
                            .foregroundStyle(.gray)
                    }
                    ForEach(chat.messages) { message in
                        ClaudeChatBubble(message: message).equatable().id(message.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .claudeScrollKeepsNotchOpen()
            .onAppear { proxy.scrollTo(chat.messages.last?.id, anchor: .bottom) }
            .onChange(of: chat.messages) { _, messages in
                withAnimation { proxy.scrollTo(messages.last?.id, anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if !sendEnabled {
            if chat.desktop != nil {
                Text("Sending from the notch is experimental and off (Settings > AI > Experimental).")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
        } else if let desktop = chat.desktop {
            if !chat.isTrusted {
                HStack(spacing: 8) {
                    Text("Sending needs Accessibility permission. If it still fails after you allow it, restart kxisland.")
                        .font(.caption)
                        .foregroundStyle(.gray)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Allow") { chat.requestTrust() }
                        .buttonStyle(ClaudeChatButtonStyle(fill: ClaudeIslandStyle.accent))
                }
            } else {
                composer(desktop)
            }
        } else if chat.lookedUp, chat.selectedTool == .claudeCode {
            Text("Only Claude desktop app sessions can be sent to from here.")
                .font(.caption)
                .foregroundStyle(.gray)
        }
    }

    private func composer(_ desktop: ClaudeDesktopSession) -> some View {
        let status = chat.status(for: session.id)
        let draft = Binding(
            get: { chat.drafts[session.id] ?? "" },
            set: { chat.drafts[session.id] = $0 }
        )
        let canSend = !chat.isSending
            && !(chat.drafts[session.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                // One line: a vertical (multi-line) field swallows Return on macOS.
                TextField(String(localized: "Message Claude"), text: draft)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($fieldFocused)
                    .disabled(status == .sending)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                    .onSubmit { if canSend { chat.send(sessionID: session.id) } }
                Button {
                    chat.send(sessionID: session.id)
                } label: {
                    if status == .sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.callout.weight(.bold))
                    }
                }
                .buttonStyle(ClaudeChatButtonStyle(fill: canSend ? ClaudeIslandStyle.accent : Color.white.opacity(0.1)))
                .disabled(!canSend)
            }
            statusLine(status, desktop: desktop)
        }
        .onAppear { ClaudeChatKeyboard.allow() }
        .onDisappear { ClaudeChatKeyboard.release() }
    }

    @ViewBuilder
    private func statusLine(_ status: ClaudeChatStatus, desktop: ClaudeDesktopSession) -> some View {
        HStack(spacing: 6) {
            switch status {
            case .idle:
                Text(isRunning ? String(localized: "Claude is replying; your message will wait until it finishes.")
                     : String(localized: "Claude stays in the background. Not when its window is minimised, hidden or on another desktop."))
                    .foregroundStyle(.gray)
            case .sending:
                Text("Sending…").foregroundStyle(.gray)
            case .sent:
                Text("Sent").foregroundStyle(.green)
            case .uncertain:
                Text("Maybe sent; check in Claude. The text was copied.")
                    .foregroundStyle(ClaudeIslandStyle.attention)
                openButton(desktop)
            case let .failed(reason):
                Text("\(Self.reasonText(reason)) Copied; paste it in Claude.")
                    .foregroundStyle(ClaudeIslandStyle.attention)
                    .lineLimit(2)
                openButton(desktop)
            }
            if status != .sending, chat.draftCopied.contains(session.id) {
                Text("Your draft in Claude was copied.")
                    .foregroundStyle(ClaudeIslandStyle.attention)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
    }

    private func openButton(_ desktop: ClaudeDesktopSession) -> some View {
        Button("Open session") { ClaudeDesktopComposer.openInClaude(desktop.localID) }
            .buttonStyle(.plain)
            .foregroundStyle(ClaudeIslandStyle.accent)
    }

    static func reasonText(_ reason: ClaudeSendFailure) -> String {
        switch reason {
        case .notTrusted: return String(localized: "No Accessibility permission.")
        case .notRunning: return String(localized: "Claude isn't running.")
        case .noWindow: return String(localized: "Claude's window is on another desktop.")
        case .claudeHidden: return String(localized: "Claude is hidden (Cmd-H).")
        case .windowMinimised: return String(localized: "Claude's window is minimised.")
        case .couldNotSwitch: return String(localized: "Couldn't find this session in Claude's sidebar.")
        case .paneNotReady: return String(localized: "Claude didn't show this session in time, so nothing was sent.")
        case .noComposer: return String(localized: "Couldn't find Claude's message box.")
        case .sessionRunning: return String(localized: "Claude is still running.")
        case .draftStuck, .textDidNotLand: return String(localized: "Couldn't put the text in Claude's message box.")
        case .sendUnavailable, .pressFailed: return String(localized: "Claude's Send button wasn't available.")
        }
    }
}

/// Lets the notch window take the keyboard while a Claude text box (the chat
/// box, a question's free-form answer) is shown; gives it back to the app that
/// was in front when the last one goes away. Counted, because one box can
/// appear before the other disappears.
@MainActor
enum ClaudeChatKeyboard {
    private static var users = 0

    static func allow() {
        users += 1
        BoringNotchSkyLightWindow.allowsKeyboard = true
    }

    static func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        BoringNotchSkyLightWindow.allowsKeyboard = false
        let keyNotch = NSApp.windows.first { $0 is BoringNotchSkyLightWindow && $0.isKeyWindow }
        guard let keyNotch else { return }
        keyNotch.makeFirstResponder(nil)
        keyNotch.resignKey()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            front.activate()
        }
    }
}

/// Scrolling the content (fast, too) must not count as the swipe-up that closes
/// the notch, the same way the calendar is excluded.
private struct ClaudeScrollKeepsNotchOpen: ViewModifier {
    @EnvironmentObject private var vm: BoringViewModel

    func body(content: Content) -> some View {
        content
            .onHover { vm.isHoveringClaudeScroll = $0 }
            .onDisappear { vm.isHoveringClaudeScroll = false }
    }
}

extension View {
    func claudeScrollKeepsNotchOpen() -> some View { modifier(ClaudeScrollKeepsNotchOpen()) }
}

private struct ClaudeChatButtonStyle: ButtonStyle {
    var fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 26, minHeight: 24)
            .padding(.horizontal, 4)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Capsule())
    }
}

/// One message. Equatable: its Markdown is parsed again only when the message
/// changes, not on every hook event or typed character.
private struct ClaudeChatBubble: View, Equatable {
    let message: ClaudeChatMessage

    var body: some View {
        let isUser = message.role == .user
        return VStack(alignment: isUser ? .trailing : .leading, spacing: 2) {
            if !message.text.isEmpty {
                Text(ClaudeCompletionCard.render(message.text))
                    .font(.callout)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8)
                        .fill(isUser ? ClaudeIslandStyle.accent.opacity(0.35) : Color.white.opacity(0.08)))
            }
            if message.toolCount > 0 {
                Text("Used \(message.toolCount) tools")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(isUser ? .leading : .trailing, 40)
    }
}
