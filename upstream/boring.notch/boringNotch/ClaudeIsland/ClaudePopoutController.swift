//
//  ClaudePopoutController.swift
//  boringNotch
//
//  kxisland: opens the notch on the selected screen when Claude needs you
//  (permission / question) or finishes a turn, and puts things back afterwards.
//

import Combine
import Defaults
import Foundation
import OpenIslandCore
import SwiftUI

enum ClaudePopoutSettings {
    static let requestsEnabledKey = "kxisland.claudePopoutRequests"
    static let completionEnabledKey = "kxisland.claudePopoutCompletion"
    static let completionSecondsKey = "kxisland.claudeCompletionSeconds"

    static var requestsEnabled: Bool {
        UserDefaults.standard.object(forKey: requestsEnabledKey) as? Bool ?? true
    }

    static var completionEnabled: Bool {
        UserDefaults.standard.object(forKey: completionEnabledKey) as? Bool ?? true
    }

    static var completionSeconds: Int {
        let value = UserDefaults.standard.integer(forKey: completionSecondsKey)
        return value > 0 ? value : 5
    }
}

@MainActor
final class ClaudePopoutController: ObservableObject {
    static let shared = ClaudePopoutController()

    enum Presentation: Equatable {
        case request(sessionID: String, requestKey: String)
        case completion(ClaudeCompletionNotice)
    }

    /// What the popout is currently showing, nil when it is not active.
    @Published private(set) var presentation: Presentation?
    /// Requests put away with "Later" while the Claude tab is on screen. They
    /// come back when the tab is opened again or their session is clicked.
    @Published private(set) var hiddenRequestKeys: Set<String> = []

    private let model = ClaudeIslandModel.shared
    private let coordinator = BoringViewCoordinator.shared
    private weak var targetViewModel: BoringViewModel?
    private var savedView: NotchViews?
    private var didAutoOpen = false
    private var holdsNotchOpen = false
    private var snoozedRequestKeys: Set<String> = []
    private var lastSeenCompletionID: UUID?
    private var completionTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var notchStateCancellable: AnyCancellable?
    private var isStarted = false

    private init() {}

    func start() {
        guard !isStarted else { return }
        isStarted = true
        // @Published emits on willSet, so use the emitted values, not model.state.
        model.$state
            .sink { [weak self] state in self?.evaluate(state) }
            .store(in: &cancellables)
        model.$lastCompletion
            .sink { [weak self] notice in self?.completionChanged(notice) }
            .store(in: &cancellables)
        // Nothing pops out during the first-launch animation: look again when
        // it ends (`receive` waits until the value is set and the notch closed).
        coordinator.$helloAnimationRunning
            .removeDuplicates()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.evaluate(self.model.state)
            }
            .store(in: &cancellables)
    }

    // MARK: - Queue

    /// Sessions waiting for the user, oldest first.
    static func pendingSessions(in state: SessionState) -> [AgentSession] {
        state.sessions
            .filter { $0.phase.requiresAttention && ($0.permissionRequest != nil || $0.questionPrompt != nil) }
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    static func requestKey(for session: AgentSession) -> String {
        if let request = session.permissionRequest { return "\(session.id)|p|\(request.id)" }
        if let prompt = session.questionPrompt { return "\(session.id)|q|\(prompt.id)" }
        return "\(session.id)|none"
    }

    /// The request card to show in the Claude view: the presented one, otherwise
    /// the oldest pending request (also snoozed ones, for manual viewing).
    /// None while a finished card is presented.
    func displayedRequest(in state: SessionState) -> AgentSession? {
        if case .completion = presentation { return nil }
        let pending = Self.pendingSessions(in: state)
        if case let .request(sessionID, key) = presentation,
           let session = pending.first(where: { $0.id == sessionID && Self.requestKey(for: $0) == key }) {
            return session
        }
        return pending.first { !hiddenRequestKeys.contains(Self.requestKey(for: $0)) }
    }

    // MARK: - Actions from the cards

    /// Hide the card of this session's request for now, whether it popped out or
    /// was opened by hand; the closed notch keeps the attention indicator.
    func snoozeRequest(of session: AgentSession) {
        let key = Self.requestKey(for: session)
        snoozedRequestKeys.insert(key)
        hiddenRequestKeys.insert(key)
        ClaudeIslandModel.logger.notice("popout snoozed \(key, privacy: .public)")
        if case let .request(_, shownKey) = presentation, shownKey == key { finish(closeNotch: true) }
        evaluate(model.state)
    }

    /// Brings back a request put away with "Later"; false when there is none.
    func showHiddenRequest(of session: AgentSession) -> Bool {
        hiddenRequestKeys.remove(Self.requestKey(for: session)) != nil
    }

    /// The Claude view went away: the next visit shows every waiting request again.
    func claudeViewDisappeared() {
        if !hiddenRequestKeys.isEmpty { hiddenRequestKeys = [] }
    }

    func dismissCompletion() {
        guard case .completion = presentation else { return }
        model.dismissCompletion()
        finish(closeNotch: true)
    }

    // MARK: - Reactions

    private func evaluate(_ state: SessionState) {
        let pending = Self.pendingSessions(in: state)
        let pendingKeys = Set(pending.map(Self.requestKey(for:)))
        snoozedRequestKeys.formIntersection(pendingKeys)
        if !hiddenRequestKeys.isSubset(of: pendingKeys) { hiddenRequestKeys.formIntersection(pendingKeys) }
        let candidates = pending.filter { !snoozedRequestKeys.contains(Self.requestKey(for: $0)) }

        if case let .request(_, key) = presentation {
            if pendingKeys.contains(key) { return }
            // The shown request was resolved (here, in the terminal, or it went away).
            if let next = candidates.first, ClaudePopoutSettings.requestsEnabled {
                ClaudeIslandModel.logger.notice("popout next request \(Self.requestKey(for: next), privacy: .public)")
                present(.request(sessionID: next.id, requestKey: Self.requestKey(for: next)))
            } else {
                ClaudeIslandModel.logger.notice("popout request resolved")
                finish(closeNotch: true)
            }
            return
        }

        guard ClaudePopoutSettings.requestsEnabled, let next = candidates.first else { return }
        ClaudeIslandModel.logger.notice("popout request \(Self.requestKey(for: next), privacy: .public)")
        present(.request(sessionID: next.id, requestKey: Self.requestKey(for: next)))
    }

    private func completionChanged(_ notice: ClaudeCompletionNotice?) {
        guard let notice, notice.id != lastSeenCompletionID else { return }
        lastSeenCompletionID = notice.id
        let style = ClaudeCompletionSettings.style
        guard style != .off else { return }
        if case .request = presentation { return }
        let hasPendingRequest = Self.pendingSessions(in: model.state)
            .contains { !snoozedRequestKeys.contains(Self.requestKey(for: $0)) }
        if hasPendingRequest, ClaudePopoutSettings.requestsEnabled { return }
        // kxisland: the conversation is open in the notch; the reply shows there.
        if ClaudeChatController.shared.selectedID == notice.sessionID {
            ClaudeIslandModel.logger.notice("popout completion skipped: conversation open")
            return
        }
        // kxisland: you are looking at the session's terminal or app already.
        let terminalApp = model.state.sessions.first { $0.id == notice.sessionID }?.jumpTarget?.terminalApp
        if ClaudeSessionFocus.isFrontmost(terminalApp: terminalApp) {
            ClaudeIslandModel.logger.notice("popout completion skipped: \(terminalApp ?? "-", privacy: .public) in front")
            return
        }

        if style == .line {
            ClaudeCompletionLineModel.shared.show(notice)
            return
        }
        // A request card opened by hand is on screen: it stays, an answer may be half typed.
        let notch = targetViewModel ?? ClaudeNotchRegistry.shared.selectedViewModel
        if notch?.notchState == .open, coordinator.currentView == .claude, displayedRequest(in: model.state) != nil {
            ClaudeIslandModel.logger.notice("popout completion skipped: request card open")
            return
        }
        ClaudeIslandModel.logger.notice("popout completion session=\(notice.sessionID, privacy: .public)")
        present(.completion(notice))
        scheduleCompletionDismiss()
    }

    // MARK: - Presenting

    private func present(_ newPresentation: Presentation) {
        guard !coordinator.helloAnimationRunning else { return }
        guard let viewModel = targetViewModel ?? ClaudeNotchRegistry.shared.selectedViewModel else {
            ClaudeIslandModel.logger.error("popout: no notch view model")
            return
        }

        if presentation == nil {
            targetViewModel = viewModel
            savedView = coordinator.currentView
            didAutoOpen = viewModel.notchState == .closed
            observeNotchState(of: viewModel)
        }

        if case .request = newPresentation {
            completionTask?.cancel()
            completionTask = nil
            if !holdsNotchOpen {
                holdsNotchOpen = true
                SharingStateManager.shared.beginInteraction()
            }
        } else if holdsNotchOpen {
            holdsNotchOpen = false
            SharingStateManager.shared.endInteraction()
        }

        presentation = newPresentation
        coordinator.currentView = .claude
        if viewModel.notchState == .closed {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
                viewModel.open()
            }
        }
    }

    private func finish(closeNotch: Bool) {
        completionTask?.cancel()
        completionTask = nil
        notchStateCancellable = nil

        let viewModel = targetViewModel
        // The shelf may have been turned off meanwhile.
        let restoreView = savedView == .shelf && !Defaults[.boringShelf] ? .home : savedView ?? .home
        let shouldClose = closeNotch && didAutoOpen

        presentation = nil
        targetViewModel = nil
        savedView = nil
        didAutoOpen = false

        if holdsNotchOpen {
            holdsNotchOpen = false
            SharingStateManager.shared.endInteraction()
        }

        if let viewModel, shouldClose, viewModel.notchState == .open, !viewModel.isMouseHovering() {
            withAnimation(.spring(response: 0.45, dampingFraction: 1.0)) {
                viewModel.close()
            }
        }
        // close() resets the tab, so restore afterwards.
        if coordinator.currentView == .claude {
            coordinator.currentView = restoreView
        }
    }

    /// If the user closes the notch themselves (for example by moving the mouse
    /// away from a completion card), stop presenting without reopening it.
    private func observeNotchState(of viewModel: BoringViewModel) {
        notchStateCancellable = viewModel.$notchState
            .dropFirst()
            .sink { [weak self] newState in
                guard newState == .closed else { return }
                Task { @MainActor in
                    guard let self, self.presentation != nil else { return }
                    if case let .request(_, key) = self.presentation {
                        self.snoozedRequestKeys.insert(key)
                    }
                    ClaudeIslandModel.logger.notice("popout: notch closed by user")
                    self.finish(closeNotch: false)
                }
            }
    }

    private func scheduleCompletionDismiss() {
        completionTask?.cancel()
        let seconds = ClaudePopoutSettings.completionSeconds
        completionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            // Pause while the pointer is over the notch.
            while !Task.isCancelled, let vm = self?.targetViewModel, vm.isMouseHovering() {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled, let self, case .completion = self.presentation else { return }
            ClaudeIslandModel.logger.notice("popout completion timed out")
            self.finish(closeNotch: true)
        }
    }
}
