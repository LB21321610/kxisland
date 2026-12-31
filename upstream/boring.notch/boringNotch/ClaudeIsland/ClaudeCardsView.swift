//
//  ClaudeCardsView.swift
//  boringNotch
//
//  kxisland: the open-notch "Claude" view: permission / question / completion
//  cards, or a short session list when nothing needs you.
//

import OpenIslandCore
import SwiftUI

struct ClaudeNotchView: View {
    @ObservedObject private var model = ClaudeIslandModel.shared
    @ObservedObject private var popout = ClaudePopoutController.shared
    @ObservedObject private var chat = ClaudeChatController.shared

    var body: some View {
        Group {
            if let session = popout.displayedRequest(in: model.state) {
                let pendingCount = ClaudePopoutController.pendingSessions(in: model.state).count
                if let request = session.permissionRequest {
                    ClaudePermissionCard(session: session, request: request, pendingCount: pendingCount)
                        .id(ClaudePopoutController.requestKey(for: session))
                } else if let prompt = session.questionPrompt {
                    ClaudeQuestionCard(session: session, prompt: prompt, pendingCount: pendingCount)
                        .id(ClaudePopoutController.requestKey(for: session))
                }
            } else if case let .completion(notice) = popout.presentation {
                ClaudeCompletionCard(notice: notice)
            } else if let id = chat.selectedID, let session = model.sessions.first(where: { $0.id == id }) {
                ClaudeSessionChatView(session: session)
            } else {
                ClaudeSessionList(sessions: model.sessions, isBridgeReady: model.isBridgeReady)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 4)
        .transition(.opacity)
        // Closing the notch or leaving the tab goes back to the list (drafts are kept).
        .onDisappear {
            chat.deselect()
            popout.claudeViewDisappeared()
        }
    }
}

// MARK: - Shared pieces

private struct ClaudeCardHeader: View {
    let icon: String
    let iconColor: Color
    let title: String
    let session: String
    let directory: String?
    var tool: AgentTool? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(iconColor)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
            if let tool {
                AgentToolTag(tool: tool)
            }
            Spacer(minLength: 8)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.gray)
                .lineLimit(1)
                .truncationMode(.middle)
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(ClaudeIslandStyle.attention))
            }
        }
    }

    private var subtitle: String {
        guard let directory, !directory.isEmpty else { return session }
        let folder = (directory as NSString).lastPathComponent
        return session.contains(folder) ? session : "\(session) · \(folder)"
    }
}

private struct ClaudeCardButtonStyle: ButtonStyle {
    var fill: Color
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Capsule())
    }
}

/// "Claude" / "Codex" in a small capsule, so sessions of both tools can share
/// one list and the cards say which tool is asking.
struct AgentToolTag: View {
    let tool: AgentTool

    var body: some View {
        Text(verbatim: Self.name(tool))
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Self.colour(tool))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Self.colour(tool).opacity(0.18)))
            .fixedSize()
            .accessibilityLabel(Text(verbatim: tool.displayName))
    }

    static func name(_ tool: AgentTool) -> String {
        switch tool {
        case .claudeCode: return "Claude"
        default: return tool.displayName
        }
    }

    /// The session title without the "Claude · " / "Codex · " prefix the
    /// hooks give it, since the tag already says which tool it is.
    static func title(_ title: String, tool: AgentTool) -> String {
        for prefix in ["\(name(tool)) · ", "\(tool.displayName) · "] where title.hasPrefix(prefix) {
            let rest = title.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? title : rest
        }
        return title
    }

    static func colour(_ tool: AgentTool) -> Color {
        switch tool {
        case .claudeCode: return ClaudeIslandStyle.accent
        case .codex: return Color(red: 0.55, green: 0.78, blue: 1.0)
        case .workbuddy: return Color(red: 0.2, green: 0.83, blue: 0.6)
        default: return .gray
        }
    }
}

private func sessionDirectory(_ session: AgentSession) -> String? {
    session.jumpTarget?.workingDirectory
}

// MARK: - Permission

struct ClaudePermissionCard: View {
    let session: AgentSession
    let request: PermissionRequest
    let pendingCount: Int
    @ObservedObject private var popout = ClaudePopoutController.shared
    /// The "always allow" changes are listed, waiting for the confirm button.
    @State private var confirmingAlways: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeCardHeader(
                icon: "hand.raised.fill",
                iconColor: ClaudeIslandStyle.attention,
                title: ClaudeCoreText.localized(request.title),
                session: AgentToolTag.title(session.title, tool: session.tool),
                directory: sessionDirectory(session),
                tool: session.tool,
                trailing: pendingCount > 1 ? String(localized: "\(pendingCount) waiting") : nil
            )

            if confirmingAlways == request.id {
                alwaysList
            } else {
                requestDetails
            }

            Spacer(minLength: 0)

            if confirmingAlways == request.id {
                alwaysButtons
            } else {
                buttons
            }
        }
        // A new request replaced the one the list was for.
        .onChange(of: request.id) { _, _ in confirmingAlways = nil }
    }

    /// Every change "always allow" makes and where it is saved.
    private var alwaysList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Claude Code will remember all of these:")
                .font(.callout)
                .foregroundStyle(.gray)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(ClaudePermissionAlways.lines(request.suggestedUpdates).enumerated()), id: \.offset) { _, line in
                        Text(verbatim: "• " + line)
                            .font(.caption)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textSelection(.enabled)
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: 64)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
        }
    }

    private var alwaysButtons: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { confirmingAlways = nil }
                .buttonStyle(ClaudeCardButtonStyle(fill: Color.white.opacity(0.15)))
                .keyboardShortcut(.cancelAction)
            Button("Allow and Remember") {
                ClaudeIslandModel.shared.approveAlways(sessionID: session.id, requestID: request.id)
            }
            .buttonStyle(ClaudeCardButtonStyle(fill: ClaudeIslandStyle.accent))
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var requestDetails: some View {
        if !request.summary.isEmpty {
            Text(ClaudeCoreText.localized(request.summary))
                .font(.callout)
                .foregroundStyle(.gray)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }

        if !request.affectedPath.isEmpty {
            ClaudeRequestText(text: request.affectedPath)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if session.tool.waitsForTheNotch {
                // It waits for the notch and shows no prompt of its own:
                // "Later" would leave it stuck, so hand the request back.
                Button(session.tool == .codex ? "Answer in Codex" : "Answer in WorkBuddy") {
                    ClaudeIslandModel.shared.handBack(sessionID: session.id, requestID: request.id)
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.gray)
                .help(Text(session.tool == .codex ? "Codex shows its own approval prompt instead" : "WorkBuddy shows its own approval prompt instead"))
            } else {
                Button("Later") { popout.snoozeRequest(of: session) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.gray)
            }
            Spacer()
            if request.requiresTerminalApproval {
                Text("Approve this one in the terminal")
                    .font(.callout)
                    .foregroundStyle(.gray)
            } else {
                Button(ClaudeCoreText.localized(request.secondaryActionTitle.isEmpty ? "Deny" : request.secondaryActionTitle)) {
                    ClaudeIslandModel.shared.deny(sessionID: session.id, requestID: request.id)
                }
                .buttonStyle(ClaudeCardButtonStyle(fill: Color.white.opacity(0.15)))
                // kxisland: Claude Code's own "don't ask again" suggestion.
                if !session.tool.waitsForTheNotch, let always = ClaudePermissionAlways.buttonTitle(request.suggestedUpdates) {
                    Button {
                        // Lists every change first; the confirm button applies them.
                        confirmingAlways = request.id
                    } label: {
                        Text(verbatim: always)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(ClaudeCardButtonStyle(fill: ClaudeIslandStyle.accent.opacity(0.35)))
                    .help(ClaudePermissionAlways.detail(request.suggestedUpdates))
                }
                Button(ClaudeCoreText.localized(request.primaryActionTitle.isEmpty ? "Allow" : request.primaryActionTitle)) {
                    ClaudeIslandModel.shared.approve(sessionID: session.id, requestID: request.id)
                }
                .buttonStyle(ClaudeCardButtonStyle(fill: ClaudeIslandStyle.accent))
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// What is to be approved, as tall as the card allows. Says so when it does not
/// all fit: overlay scroll bars are hidden until you scroll.
private struct ClaudeRequestText: View {
    let text: String
    @State private var textHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0

    private var isCut: Bool { textHeight > visibleHeight + 1 }

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
                // The last lines scroll clear of the label below.
                .padding(.bottom, isCut ? 14 : 0)
        }
        .frame(maxHeight: max(textHeight, 1))
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { visibleHeight = $0 }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
        .overlay(alignment: .bottomTrailing) {
            if isCut {
                Label("Scroll to see all of it", systemImage: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(ClaudeIslandStyle.attention))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .layoutPriority(1)
    }
}

// MARK: - Question

struct ClaudeQuestionCard: View {
    let session: AgentSession
    let prompt: QuestionPrompt
    let pendingCount: Int
    @ObservedObject private var popout = ClaudePopoutController.shared
    @State private var selections: [String: [String]] = [:]
    @State private var freeform: [String: String] = [:]

    private var questions: [QuestionPromptItem] {
        ClaudeQuestionAnswerBuilder.questions(for: prompt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClaudeCardHeader(
                icon: "questionmark.bubble.fill",
                iconColor: ClaudeIslandStyle.attention,
                title: questions.count == 1 ? (questions[0].header.isEmpty ? String(localized: "Question") : questions[0].header) : String(localized: "\(questions.count) questions"),
                session: AgentToolTag.title(session.title, tool: session.tool),
                directory: sessionDirectory(session),
                tool: session.tool,
                trailing: pendingCount > 1 ? String(localized: "\(pendingCount) waiting") : nil
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(questions.enumerated()), id: \.offset) { _, item in
                        questionView(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)

            HStack(spacing: 8) {
                Button("Later") { popout.snoozeRequest(of: session) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.gray)
                Spacer()
                Button("Submit") { submit() }
                    .buttonStyle(ClaudeCardButtonStyle(fill: isComplete ? ClaudeIslandStyle.accent : Color.white.opacity(0.1),
                                                       foreground: isComplete ? .white : .gray))
                    .disabled(!isComplete)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func questionView(_ item: QuestionPromptItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.question)
                .font(.callout)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(item.options) { option in
                        optionChip(option, in: item)
                    }
                }
            }
            .scrollIndicators(.never)
            if let other = item.options.first(where: \.allowsFreeform),
               selected(item).contains(other.label) {
                TextField("Your answer", text: Binding(
                    get: { freeform[item.question] ?? "" },
                    set: { freeform[item.question] = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.callout)
                .onSubmit { if isComplete { submit() } }
                .onAppear { ClaudeChatKeyboard.allow() }
                .onDisappear { ClaudeChatKeyboard.release() }
            }
        }
    }

    private func optionChip(_ option: QuestionOption, in item: QuestionPromptItem) -> some View {
        let isSelected = selected(item).contains(option.label)
        return Button {
            toggle(option.label, in: item)
        } label: {
            HStack(spacing: 4) {
                if item.multiSelect {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                }
                Text(option.allowsFreeform ? ClaudeCoreText.localized(option.label) : option.label)
            }
            .font(.callout)
            .foregroundStyle(isSelected ? .black : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(isSelected ? ClaudeIslandStyle.attention : Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(option.description)
    }

    private func selected(_ item: QuestionPromptItem) -> [String] {
        selections[item.question] ?? []
    }

    private func toggle(_ label: String, in item: QuestionPromptItem) {
        var current = selected(item)
        if item.multiSelect {
            if let index = current.firstIndex(of: label) { current.remove(at: index) } else { current.append(label) }
        } else {
            current = current == [label] ? [] : [label]
        }
        selections[item.question] = current
    }

    /// Selections with the free-form option replaced by the typed text.
    private var resolvedSelections: [String: [String]] {
        var result: [String: [String]] = [:]
        for item in questions {
            let freeformLabels = Set(item.options.filter(\.allowsFreeform).map(\.label))
            result[item.question] = selected(item).compactMap { label in
                guard freeformLabels.contains(label) else { return label }
                let text = (freeform[item.question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
        }
        return result
    }

    private var isComplete: Bool {
        let resolved = resolvedSelections
        return !questions.isEmpty && questions.allSatisfy { !(resolved[$0.question] ?? []).isEmpty }
    }

    private func submit() {
        guard isComplete else { return }
        let response = ClaudeQuestionAnswerBuilder.response(questions: questions, selections: resolvedSelections)
        ClaudeIslandModel.shared.answer(sessionID: session.id, requestID: prompt.id, response: response)
    }
}

// MARK: - Completion

struct ClaudeCompletionCard: View {
    let notice: ClaudeCompletionNotice
    @ObservedObject private var popout = ClaudePopoutController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ClaudeCardHeader(
                    icon: "checkmark.circle.fill",
                    iconColor: .green,
                    title: String(localized: "Done"),
                    session: AgentToolTag.title(notice.title, tool: notice.tool),
                    directory: notice.workingDirectory,
                    tool: notice.tool
                )
                Button {
                    popout.dismissCompletion()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.gray)
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                Text(Self.render(message))
                    .font(.callout)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollIndicators(.never)
        }
    }

    private var message: String {
        let text = (notice.lastAssistantMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? ClaudeCoreText.localized(notice.summary) : text
    }

    static func render(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

// MARK: - Session list

struct ClaudeSessionList: View {
    let sessions: [AgentSession]
    let isBridgeReady: Bool

    private var visible: [AgentSession] {
        Array(sessions.filter { !$0.isSessionEnded }.prefix(20))
    }

    var body: some View {
        if visible.isEmpty {
            VStack(spacing: 6) {
                Image("AIIcons/claude")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                    .foregroundStyle(ClaudeIslandStyle.accent)
                Text(isBridgeReady ? "No Claude or Codex sessions" : "Not connected to the hooks bridge")
                    .font(.callout)
                    .foregroundStyle(.gray)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible) { session in
                        row(session)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .claudeScrollKeepsNotchOpen()
        }
    }

    private func row(_ session: AgentSession) -> some View {
        ClaudeSessionRow(session: session)
    }

    static func color(for phase: SessionPhase) -> Color {
        switch phase {
        case .running: return ClaudeIslandStyle.accent
        case .waitingForApproval, .waitingForAnswer: return ClaudeIslandStyle.attention
        case .completed: return .green
        }
    }
}

/// A session in the list; tap to open the conversation (or its waiting request).
private struct ClaudeSessionRow: View {
    let session: AgentSession
    @State private var hovering = false

    var body: some View {
        Button {
            // A request put away with "Later" comes back instead of the conversation.
            if ClaudePopoutController.shared.showHiddenRequest(of: session) { return }
            // Its transcript is not in Claude's format: go to the conversation itself.
            if session.tool == .workbuddy { WorkBuddyApp.open(session); return }
            ClaudeChatController.shared.select(session)
        } label: {
            content
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(color(for: session.phase))
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    AgentToolTag(tool: session.tool)
                    Text(AgentToolTag.title(session.title, tool: session.tool))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(ClaudeCoreText.localized(session.phase.displayName))
                        .font(.caption)
                        .foregroundStyle(color(for: session.phase))
                    Spacer()
                    Text(session.updatedAt, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                if !session.summary.isEmpty {
                    Text(ClaudeCoreText.localized(session.summary))
                        .font(.caption)
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                }
            }
        }
    }

    private func color(for phase: SessionPhase) -> Color { ClaudeSessionList.color(for: phase) }
}
