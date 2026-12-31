//
//  ClaudeIslandModel.swift
//  boringNotch
//
//  kxisland: owns the Open Island bridge (Unix socket server + observer client)
//  and the Claude session state shared by every notch window.
//

import Combine
import Foundation
import OpenIslandCore
import os

/// A finished Claude turn, kept so the notch can show a completion card.
struct ClaudeCompletionNotice: Equatable, Identifiable {
    let id = UUID()
    let sessionID: String
    let title: String
    let summary: String
    let lastAssistantMessage: String?
    let workingDirectory: String?
    let timestamp: Date
    var tool: AgentTool = .claudeCode
}

@MainActor
final class ClaudeIslandModel: ObservableObject {
    static let shared = ClaudeIslandModel()

    nonisolated static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "kxisland",
        category: "ClaudeIsland"
    )

    /// Running sessions that have not produced any event for this long are
    /// treated as stale (for example the terminal was closed without SessionEnd).
    static let runningStalenessWindow: TimeInterval = 15 * 60

    private static let reconnectDelay: Duration = .seconds(2)
    private static let maxReconnectDelay: Duration = .seconds(30)

    @Published private(set) var state = SessionState()
    @Published private(set) var isBridgeReady = false
    @Published private(set) var bridgeError: String?
    /// Most recent completed turn (Stop hook). Not set for SessionEnd or interrupts.
    @Published private(set) var lastCompletion: ClaudeCompletionNotice?
    /// A tool started or finished, or a prompt was sent.
    let steps = PassthroughSubject<Void, Never>()

    private let bridgeServer = BridgeServer()
    private var bridgeClient = LocalBridgeClient()
    private var bridgeTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var nextReconnectDelay = ClaudeIslandModel.reconnectDelay
    private var isStarted = false
    private lazy var codexSteps = CodexStepWatcher { session, steps, tool, isInterrupted, turn, superseded in
        Task { @MainActor in
            ClaudeIslandModel.shared.codexWorked(
                session, steps: steps, tool: tool, isInterrupted: isInterrupted, turn: turn, superseded: superseded
            )
        }
    }
    private var codexLogs: [String: String] = [:]

    private init() {}

    // MARK: - Derived state

    var sessions: [AgentSession] { state.sessions }

    var activeActionableSession: AgentSession? { state.activeActionableSession }

    /// Sessions currently running (excludes stale ones and ended sessions).
    var runningCount: Int { Self.runningSessions(in: state).count }

    static func runningSessions(in state: SessionState) -> [AgentSession] {
        let cutoff = Date().addingTimeInterval(-runningStalenessWindow)
        return state.sessionsByID.values.filter { session in
            session.phase == .running && !session.isSessionEnded && session.updatedAt >= cutoff
        }
    }

    var attentionCount: Int { state.attentionCount }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        #if DEBUG
        ClaudeIslandDebugControl.installIfEnabled()
        #endif
        ClaudeHookSetup.shared.updateHelperIfNeeded()

        do {
            try bridgeServer.start()
            Self.logger.notice("Bridge server listening at \(BridgeSocketLocation.defaultURL.path, privacy: .public)")
            bridgeError = nil
            connectObserver()
            restoreRecentSessions()
        } catch {
            isStarted = false
            bridgeError = String(localized: "Failed to start bridge: \(error.localizedDescription)")
            Self.logger.error("Failed to start bridge: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        reconnectTask?.cancel()
        reconnectTask = nil
        nextReconnectDelay = Self.reconnectDelay
        bridgeTask?.cancel()
        bridgeTask = nil
        bridgeClient.disconnect()
        bridgeServer.stop()
        isBridgeReady = false
        isStarted = false
        // A background Claude Code run must not outlive the app.
        ClaudeCodeUsageProbe.terminateRunning()
        Self.logger.notice("Bridge stopped")
    }

    // MARK: - Launch restore

    /// Reads recent Claude sessions from disk off the main thread, then merges
    /// them into the live state without overriding events already received.
    private func restoreRecentSessions() {
        Task.detached(priority: .utility) {
            let started = Date()
            let payload = ClaudeSessionRestore.load()
            let elapsed = Date().timeIntervalSince(started)
            await ClaudeIslandModel.shared.applyRestored(payload, elapsed: elapsed)
        }
    }

    private func applyRestored(_ payload: ClaudeSessionRestore.Payload, elapsed: TimeInterval) {
        guard !payload.isEmpty else {
            Self.logger.notice("restore: nothing to restore (\(String(format: "%.2f", elapsed), privacy: .public)s)")
            return
        }
        var sessions = ClaudeSessionRestore.merge(payload.registrySessions, into: state.sessions)
        sessions = ClaudeSessionRestore.merge(payload.discoveredSessions, into: sessions)
        let before = state.sessions.count
        commit(SessionState(sessions: sessions))
        Self.logger.notice("restore: registry=\(payload.registrySessions.count, privacy: .public) transcripts=\(payload.discoveredSessions.count, privacy: .public) sessions \(before, privacy: .public)->\(self.state.sessions.count, privacy: .public) in \(String(format: "%.2f", elapsed), privacy: .public)s")
    }

    // MARK: - User actions
    //
    // `requestID` is the id of the request the card showed (nil: whatever is
    // waiting, for the debug control). A request replaced since the card was
    // drawn is not answered: the card then shows the new one. Answers go to
    // the in-process bridge server, not through the observer socket, so an
    // observer that is reconnecting cannot lose them.

    func approve(sessionID: String, requestID: UUID? = nil) {
        resolvePermission(sessionID: sessionID, requestID: requestID, resolution: .allowOnce())
    }

    /// kxisland: allow, and apply Claude Code's own suggested rules / mode so
    /// it stops asking (the "don't ask again" option of its terminal prompt).
    /// The card lists every one of them before this is called.
    func approveAlways(sessionID: String, requestID: UUID? = nil) {
        guard let updates = state.session(id: sessionID)?.permissionRequest?.suggestedUpdates, !updates.isEmpty else {
            approve(sessionID: sessionID, requestID: requestID)
            return
        }
        resolvePermission(sessionID: sessionID, requestID: requestID, resolution: .allowOnce(updatedPermissions: updates))
    }

    func deny(sessionID: String, requestID: UUID? = nil) {
        resolvePermission(
            sessionID: sessionID,
            requestID: requestID,
            resolution: .deny(message: "Permission denied in the notch.", interrupt: false)
        )
    }

    func answer(sessionID: String, requestID: UUID? = nil, response: QuestionPromptResponse) {
        guard let prompt = state.session(id: sessionID)?.questionPrompt else {
            Self.logger.notice("answer ignored: session \(sessionID, privacy: .public) has no question")
            return
        }
        if let requestID, prompt.id != requestID {
            Self.logger.notice("answer ignored: session \(sessionID, privacy: .public) asks another question now")
            return
        }
        Self.logger.notice("answer session=\(sessionID, privacy: .public)")
        var newState = state
        newState.answerQuestion(sessionID: sessionID, response: response)
        commit(newState)
        bridgeServer.answerQuestion(sessionID: sessionID, requestID: prompt.id, response: response)
    }

    /// Codex and WorkBuddy show no approval prompt of their own while their
    /// PermissionRequest hook waits for the notch: this answers the hook with
    /// no decision, so they ask in their own window instead.
    func handBack(sessionID: String, requestID: UUID) {
        guard let session = state.session(id: sessionID), session.tool.waitsForTheNotch,
              session.permissionRequest?.id == requestID else { return }
        Self.logger.notice("handBack session=\(sessionID, privacy: .public) tool=\(session.tool.rawValue, privacy: .public)")
        if session.tool == .codex {
            bridgeServer.releaseCodexApproval(sessionID: sessionID, requestID: requestID)
        } else {
            bridgeServer.releaseClaudeRequest(sessionID: sessionID, requestID: requestID)
        }
    }

    func dismissCompletion() {
        lastCompletion = nil
    }

    private func resolvePermission(sessionID: String, requestID: UUID?, resolution: PermissionResolution) {
        guard let request = state.session(id: sessionID)?.permissionRequest else {
            Self.logger.notice("permission resolution ignored: session \(sessionID, privacy: .public) has no request")
            return
        }
        if let requestID, request.id != requestID {
            Self.logger.notice("permission resolution ignored: session \(sessionID, privacy: .public) waits on another request now")
            return
        }
        Self.logger.notice("resolvePermission session=\(sessionID, privacy: .public) approved=\(resolution.isApproved, privacy: .public)")
        var newState = state
        newState.resolvePermission(sessionID: sessionID, resolution: resolution)
        commit(newState)
        bridgeServer.resolvePermission(sessionID: sessionID, requestID: request.id, resolution: resolution)
    }

    // MARK: - Bridge observer

    /// Opens a new observer connection. Any failure schedules the next try
    /// through `scheduleReconnect()`, which backs off.
    private func connectObserver() {
        bridgeTask?.cancel()
        bridgeClient.disconnect()

        let client = LocalBridgeClient()
        bridgeClient = client

        let stream: AsyncThrowingStream<AgentEvent, Error>
        do {
            stream = try client.connect()
        } catch {
            isBridgeReady = false
            Self.logger.error("Observer connect failed: \(error.localizedDescription, privacy: .public)")
            scheduleReconnect()
            return
        }

        bridgeTask = Task { [weak self] in
            do {
                try await client.send(.registerClient(role: .observer))
                guard let self else { return }
                self.isBridgeReady = true
                self.nextReconnectDelay = Self.reconnectDelay
                Self.logger.notice("Bridge observer registered")
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.isBridgeReady = false
                Self.logger.error("Observer registration failed: \(error.localizedDescription, privacy: .public)")
                self.scheduleReconnect()
                return
            }

            do {
                for try await event in stream {
                    self?.handle(event)
                }
            } catch {}

            guard let self, !Task.isCancelled else { return }
            self.isBridgeReady = false
            Self.logger.notice("Bridge observer disconnected; reconnecting")
            self.scheduleReconnect()
        }
    }

    /// Tries again after `nextReconnectDelay`: 2 s, doubling up to 30 s while
    /// tries keep failing, back to 2 s once the observer registers.
    private func scheduleReconnect() {
        reconnectTask?.cancel()
        let delay = nextReconnectDelay
        nextReconnectDelay = min(delay * 2, Self.maxReconnectDelay)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.isStarted else { return }
            self.reconnectTask = nil
            self.connectObserver()
        }
    }

    private func handle(_ event: AgentEvent) {
        if case .sessionHeartbeat = event {
            var newState = state
            newState.apply(event)
            commit(newState)
            return
        }

        let wasAlreadyCompleted: Bool = {
            guard case let .sessionCompleted(payload) = event else { return false }
            return state.session(id: payload.sessionID)?.phase == .completed
        }()

        var newState = state
        newState.apply(event)
        commit(newState)

        Self.logger.notice("event \(Self.describe(event), privacy: .public)")
        if case let .activityUpdated(payload) = event, payload.phase == .running { steps.send() }

        if case let .sessionCompleted(payload) = event,
           !wasAlreadyCompleted,
           payload.isSessionEnd != true,
           payload.isInterrupt != true,
           let session = state.session(id: payload.sessionID) {
            lastCompletion = ClaudeCompletionNotice(
                sessionID: session.id,
                title: session.title,
                summary: payload.summary,
                lastAssistantMessage: session.codexMetadata?.lastAssistantMessage
                    ?? session.claudeMetadata?.lastAssistantMessage,
                workingDirectory: session.jumpTarget?.workingDirectory,
                timestamp: payload.timestamp,
                tool: session.tool
            )
        }
    }

    private func commit(_ newState: SessionState) {
        state = newState
        bridgeServer.updateStateSnapshot(newState)
        followCodex()
    }

    // MARK: - Codex at work

    /// Codex's hooks tell when a turn starts and finishes; what happens in between, and
    /// that it was interrupted, is in its session log, followed only during a turn. Not while
    /// a subagent's request is shown: it can outlive the turn, whose end would take its card
    /// away. An interruption in the meantime is told once that is answered.
    private func followCodex() {
        let logs = state.sessionsByID.values.reduce(into: [String: String]()) { logs, session in
            guard session.tool == .codex, session.phase != .completed, !session.isSessionEnded,
                  session.permissionRequest?.agentID == nil else { return }
            logs[session.id] = session.codexMetadata?.transcriptPath
        }
        guard logs != codexLogs else { return }
        codexLogs = logs
        codexSteps.watch(logs)
    }

    /// Only which tool runs, that the session is alive, and an interruption: cards and
    /// "finished" stay with the hooks. The bridge may already be ahead of `state`, so it
    /// is only told of the interruption.
    private func codexWorked(_ sessionID: String, steps count: Int, tool: String?, isInterrupted: Bool, turn: String?, superseded: [String]) {
        guard codexLogs[sessionID] != nil, let session = state.session(id: sessionID), var metadata = session.codexMetadata else { return }
        metadata.currentTool = tool
        Self.logger.info("codex steps=\(count, privacy: .public) running=\(tool != nil, privacy: .public) session=\(sessionID, privacy: .public)")
        state.apply(.sessionMetadataUpdated(SessionMetadataUpdated(sessionID: sessionID, codexMetadata: metadata, timestamp: .now)))
        for turn in superseded { bridgeServer.endCodexTurn(sessionID: sessionID, turnID: turn) }
        if isInterrupted {
            // The next turn may have started already: that one goes on.
            let isCurrent = metadata.mayBeInTurn(turn)
            if isCurrent {
                handle(.sessionCompleted(SessionCompleted(
                    sessionID: sessionID, summary: "Codex turn was interrupted.", timestamp: .now, isInterrupt: true
                )))
            }
            bridgeServer.endCodexTurn(sessionID: sessionID, turnID: turn)
            if isCurrent { return }
        }
        guard session.phase == .running else { return }
        for _ in 0..<count { steps.send() }
    }

    nonisolated static func describe(_ event: AgentEvent) -> String {
        switch event {
        case let .sessionStarted(p): return "sessionStarted session=\(p.sessionID) tool=\(p.tool.rawValue)"
        case let .activityUpdated(p): return "activityUpdated session=\(p.sessionID) phase=\(p.phase.rawValue)"
        case let .permissionRequested(p): return "permissionRequested session=\(p.sessionID) tool=\(p.request.toolName ?? "?")"
        case let .questionAsked(p): return "questionAsked session=\(p.sessionID)"
        case let .sessionCompleted(p): return "sessionCompleted session=\(p.sessionID) end=\(p.isSessionEnd ?? false) interrupt=\(p.isInterrupt ?? false)"
        case let .jumpTargetUpdated(p): return "jumpTargetUpdated session=\(p.sessionID)"
        case let .sessionMetadataUpdated(p): return "sessionMetadataUpdated session=\(p.sessionID)"
        case let .claudeSessionMetadataUpdated(p): return "claudeSessionMetadataUpdated session=\(p.sessionID)"
        case let .geminiSessionMetadataUpdated(p): return "geminiSessionMetadataUpdated session=\(p.sessionID)"
        case let .openCodeSessionMetadataUpdated(p): return "openCodeSessionMetadataUpdated session=\(p.sessionID)"
        case let .cursorSessionMetadataUpdated(p): return "cursorSessionMetadataUpdated session=\(p.sessionID)"
        case let .piSessionMetadataUpdated(p): return "piSessionMetadataUpdated session=\(p.sessionID)"
        case let .hermesSessionMetadataUpdated(p): return "hermesSessionMetadataUpdated session=\(p.sessionID)"
        case let .sessionHeartbeat(p): return "sessionHeartbeat session=\(p.sessionID)"
        case let .actionableStateResolved(p): return "actionableStateResolved session=\(p.sessionID)"
        }
    }
}
