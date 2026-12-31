import Dispatch
import Darwin
import Foundation

public final class BridgeServer: @unchecked Sendable {
    private struct ClientConnection {
        let id: UUID
        let fileDescriptor: Int32
        let readSource: DispatchSourceRead
        var role: BridgeClientRole?
        var buffer = Data()
        var scanCursor = 0
    }

    private struct PendingApproval {
        let clientID: UUID
        let payload: CodexHookPayload
        let request: PermissionRequest

        var hookEventName: CodexHookEventName { payload.hookEventName }
    }

    private struct PendingClaudeToolContext {
        let sessionID: String
        let toolUseID: String?
        let toolName: String?
        let toolInput: ClaudeHookJSONValue?
    }

    /// kxisland: a tool call that has started and not ended yet.
    private struct RunningTool {
        let key: String
        let name: String?
        let preview: String?
    }

    private struct PendingTaskCreation {
        let sessionID: String
        let tempID: String
    }

    private struct ClaudeTranscriptCursor {
        var transcriptPath: String
        var readOffset: UInt64
        var pendingLines = LineSplitter()
    }

    private struct PendingClaudeInteraction {
        enum Kind {
            case permission(ClaudeHookPayload, PermissionRequest)
            case question(ClaudeHookPayload, QuestionPrompt)
        }

        let clientID: UUID
        let kind: Kind
        /// kxisland: the tool call that waits, when Claude Code named it.
        let toolUseID: String?

        var payload: ClaudeHookPayload {
            switch kind {
            case let .permission(payload, _), let .question(payload, _): payload
            }
        }

        /// kxisland: the id of the PermissionRequest / QuestionPrompt shown for it.
        var requestID: UUID {
            switch kind {
            case let .permission(_, request): request.id
            case let .question(_, prompt): prompt.id
            }
        }
    }

    private struct PendingOpenCodeInteraction {
        enum Kind {
            case permission(OpenCodeHookPayload)
            case question(OpenCodeHookPayload)
        }

        let clientID: UUID
        let kind: Kind
        /// kxisland: the id of the PermissionRequest / QuestionPrompt shown for it.
        let requestID: UUID
    }

    private struct Listener {
        let fileDescriptor: Int32
        let acceptSource: DispatchSourceRead
        let socketURL: URL
    }

    private struct PendingCursorInteraction {
        let clientID: UUID
        let payload: CursorHookPayload
    }

    private let socketURL: URL
    private let queue = DispatchQueue(label: "app.openisland.bridge.server")
    private let queueKey = DispatchSpecificKey<Void>()

    private var listeners: [Listener] = []
    private var clients: [UUID: ClientConnection] = [:]
    /// kxisland: waiting requests per session, oldest first. The first one is
    /// shown; the next is shown once it is settled.
    private var pendingApprovals: [String: [PendingApproval]] = [:]
    private var pendingClaudeToolContexts: [String: PendingClaudeToolContext] = [:]
    private var pendingClaudeInteractions: [String: [PendingClaudeInteraction]] = [:]
    private var pendingOpenCodeInteractions: [String: PendingOpenCodeInteraction] = [:]
    private var pendingCursorInteractions: [String: PendingCursorInteraction] = [:]
    /// Caches Agent tool description from preToolUse for use by the next subagentStart.
    private var pendingAgentDescriptions: [String: String] = [:]
    /// Maps toolUseID → temporary task ID for TaskCreate, so postToolUse can update with real ID.
    private var pendingTaskCreations: [String: PendingTaskCreation] = [:]
    /// kxisland: phase each compacting Claude session returns to (PreCompact
    /// sets it to running, SessionStart with source "compact" ends that).
    private var phaseAfterCompaction: [String: SessionPhase] = [:]
    /// Tracks the portion of each live Claude transcript already inspected for
    /// terminal background-agent task notifications.
    private var claudeTranscriptCursors: [String: ClaudeTranscriptCursor] = [:]
    /// kxisland: per session, in the order they started. Tools run in parallel,
    /// so the end of one says nothing about the others.
    private var runningTools: [String: [RunningTool]] = [:]
    /// kxisland: sessions whose main agent has finished its turn. A subagent can
    /// still ask; once that is settled the session is finished, not at work.
    private var endedTurns: Set<String> = []
    private var stateSnapshot = SessionState()
    /// Local working state: tracks sessions emitted by this server between
    /// snapshot pushes from AppModel. This is NOT a duplicate of AppModel's
    /// state — it only contains sessions created via bridge hooks and is
    /// overwritten whenever AppModel pushes a fresh snapshot.
    private var localState = SessionState()

    public init(
        socketURL: URL = BridgeSocketLocation.defaultURL
    ) {
        self.socketURL = socketURL
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        stop()
    }

    public func start() throws {
        guard listeners.isEmpty else {
            return
        }

        // Primary socket in a stable, user-owned directory.
        let primaryListener = try bindListener(at: socketURL)
        listeners.append(primaryListener)

        // Also listen on the legacy /tmp path so that older hook binaries
        // (from already-running Claude Code sessions) can still connect.
        let legacyURL = BridgeSocketLocation.legacyURL
        if legacyURL != socketURL {
            if let legacyListener = try? bindListener(at: legacyURL) {
                listeners.append(legacyListener)
            }
        }
    }

    private func bindListener(at url: URL) throws -> Listener {
        let parentURL = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd != -1 else {
            throw BridgeTransportError.systemCallFailed("socket", errno)
        }

        do {
            var reuseAddress: Int32 = 1
            guard setsockopt(
                fd, SOL_SOCKET, SO_REUSEADDR,
                &reuseAddress, socklen_t(MemoryLayout<Int32>.size)
            ) != -1 else {
                throw BridgeTransportError.systemCallFailed("setsockopt", errno)
            }

            try withUnixSocketAddress(path: url.path) { address, length in
                guard bind(fd, address, length) != -1 else {
                    throw BridgeTransportError.systemCallFailed("bind", errno)
                }
            }

            guard listen(fd, 16) != -1 else {
                throw BridgeTransportError.systemCallFailed("listen", errno)
            }

            try makeSocketNonBlocking(fd)
        } catch {
            close(fd)
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingClients(on: fd)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()

        return Listener(fileDescriptor: fd, acceptSource: source, socketURL: url)
    }

    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopLocked()
        } else {
            queue.sync {
                stopLocked()
            }
        }
    }

    /// kxisland: hands a waiting Codex PermissionRequest back to Codex without
    /// a decision. The hook prints nothing, so Codex shows its own approval
    /// prompt (while the hook waits, Codex shows none). The next waiting
    /// request of the session, if any, is shown instead.
    public func releaseCodexApproval(sessionID: String, requestID: UUID) {
        queue.async { [self] in
            guard let pending = pendingApprovals[sessionID]?.first,
                  pending.request.id == requestID,
                  pending.hookEventName == .permissionRequest else { return }
            removeCodexApprovals(sessionID: sessionID, summary: "Handed back to Codex to approve there.") {
                $0.request.id == requestID
            }
            presentPendingCodexApproval(sessionID: sessionID)
        }
    }

    /// kxisland: same as `releaseCodexApproval` for an agent with Claude's
    /// hooks: the hook ends without a decision, so the agent asks by itself.
    public func releaseClaudeRequest(sessionID: String, requestID: UUID) {
        queue.async { [self] in
            let agent = localState.session(id: sessionID)?.tool.displayName ?? "the agent"
            if removeClaudeInteractions(
                sessionID: sessionID,
                summary: "Handed back to \(agent) to approve there.",
                where: { $0.requestID == requestID }
            ) {
                presentPendingClaudeInteraction(sessionID: sessionID)
            }
        }
    }

    /// kxisland: releases what still waits of an interrupted Codex turn, for
    /// which no Stop hook runs. Requests known to be of another turn stay.
    public func endCodexTurn(sessionID: String, turnID: String?) {
        queue.async { [self] in
            let isOver = { (approval: PendingApproval) in
                turnID == nil || approval.payload.turnID == nil || approval.payload.turnID == turnID
            }
            guard pendingApprovals[sessionID]?.contains(where: isOver) == true else { return }
            removeCodexApprovals(sessionID: sessionID, summary: "Codex turn was interrupted.", where: isOver)
            presentPendingCodexApproval(sessionID: sessionID)
        }
    }

    /// kxisland: answers a permission request in process (the notch card),
    /// so a down observer socket cannot lose the answer. `requestID` is the id
    /// of the PermissionRequest the card showed: when the session waits on
    /// another request by now, nothing is answered.
    public func resolvePermission(sessionID: String, requestID: UUID?, resolution: PermissionResolution) {
        queue.async { [self] in
            // A client id that is not connected: the acknowledgement goes nowhere.
            handle(.resolvePermission(sessionID: sessionID, requestID: requestID, resolution: resolution), from: UUID())
        }
    }

    /// kxisland: same for a question (`requestID` = the QuestionPrompt's id).
    public func answerQuestion(sessionID: String, requestID: UUID?, response: QuestionPromptResponse) {
        queue.async { [self] in
            handle(.answerQuestion(sessionID: sessionID, requestID: requestID, response: response), from: UUID())
        }
    }

    // MARK: - Waiting requests (kxisland)
    //
    // A session can wait on several requests at once (parallel tool calls,
    // subagents). Each hook stays connected until its own request is settled.

    /// Whether an answer was given to another request than the one that waits now.
    private func isForAnotherRequest(_ requestID: UUID?, sessionID: String) -> Bool {
        guard let requestID else { return false }
        let shown = pendingClaudeInteractions[sessionID]?.first?.requestID
            ?? pendingOpenCodeInteractions[sessionID]?.requestID
            ?? pendingApprovals[sessionID]?.first?.request.id
        return shown != nil && shown != requestID
    }

    private func phaseWithoutRequest(sessionID: String) -> SessionPhase {
        endedTurns.contains(sessionID) ? .completed : .running
    }

    /// The shown request ended without an answer from here.
    private func emitRequestGone(sessionID: String, summary: String) {
        emit(.actionableStateResolved(ActionableStateResolved(
            sessionID: sessionID, summary: summary, phase: endedTurns.contains(sessionID) ? .completed : nil, timestamp: .now
        )))
    }

    /// Queues a Claude request and shows it when nothing older waits.
    private func enqueueClaudeInteraction(_ interaction: PendingClaudeInteraction) {
        let sessionID = interaction.payload.sessionID
        pendingClaudeInteractions[sessionID, default: []].append(interaction)
        guard let shown = pendingClaudeInteractions[sessionID]?.first else { return }
        let session = localState.session(id: sessionID)
        if session?.permissionRequest?.id != shown.requestID, session?.questionPrompt?.id != shown.requestID {
            presentPendingClaudeInteraction(sessionID: sessionID)
        }
    }

    /// Shows the oldest waiting Claude request of the session, if any. Call it
    /// after the events of whatever settled the one before it.
    private func presentPendingClaudeInteraction(sessionID: String) {
        guard let interaction = pendingClaudeInteractions[sessionID]?.first else { return }
        switch interaction.kind {
        case let .permission(_, request):
            emit(.permissionRequested(PermissionRequested(sessionID: sessionID, request: request, timestamp: .now)))
        case let .question(_, prompt):
            emit(.questionAsked(QuestionAsked(sessionID: sessionID, prompt: prompt, timestamp: .now)))
        }
    }

    /// Drops waiting Claude requests that were settled elsewhere and lets their
    /// hooks finish without a decision. Returns whether any was dropped.
    @discardableResult
    private func removeClaudeInteractions(
        sessionID: String,
        summary: String = "Approval was handled outside Open Island.",
        where isSettled: (PendingClaudeInteraction) -> Bool
    ) -> Bool {
        let waiting = pendingClaudeInteractions[sessionID] ?? []
        let settled = waiting.filter(isSettled)
        guard let shown = waiting.first, !settled.isEmpty else { return false }

        let remaining = waiting.filter { interaction in !settled.contains { $0.requestID == interaction.requestID } }
        pendingClaudeInteractions[sessionID] = remaining.isEmpty ? nil : remaining
        if remaining.first?.requestID != shown.requestID {
            emitRequestGone(sessionID: sessionID, summary: summary)
        }
        for interaction in settled {
            send(.response(.acknowledged), to: interaction.clientID)
        }
        return true
    }

    /// The tool call of this event is over: drops the request that waited for
    /// it, and only that one (other calls of the turn may still wait).
    private func settleClaudeInteraction(for payload: ClaudeHookPayload) -> Bool {
        removeClaudeInteractions(sessionID: payload.sessionID) { interaction in
            guard interaction.payload.agentID == payload.agentID else { return false }
            if let waiting = interaction.toolUseID, let finished = payload.toolUseID {
                return waiting == finished
            }
            // The answers are part of the finished question's input.
            if case .question = interaction.kind { return payload.toolName == interaction.payload.toolName }
            return interaction.payload.permissionCorrelationKey == payload.permissionCorrelationKey
        }
    }

    /// Queues a Codex request and shows it when nothing older waits.
    private func enqueueCodexApproval(_ approval: PendingApproval) {
        let sessionID = approval.payload.sessionID
        pendingApprovals[sessionID, default: []].append(approval)
        if localState.session(id: sessionID)?.permissionRequest?.id != pendingApprovals[sessionID]?.first?.request.id {
            presentPendingCodexApproval(sessionID: sessionID)
        }
    }

    private func presentPendingCodexApproval(sessionID: String) {
        guard let approval = pendingApprovals[sessionID]?.first else { return }
        emit(.permissionRequested(PermissionRequested(sessionID: sessionID, request: approval.request, timestamp: .now)))
    }

    /// Same as `removeClaudeInteractions`. A PermissionRequest without a
    /// decision makes Codex ask by itself; a PreToolUse without one would run
    /// the command, so that one is denied.
    private func removeCodexApprovals(
        sessionID: String,
        summary: String = "Approval was handled outside Open Island.",
        where isSettled: (PendingApproval) -> Bool
    ) {
        let waiting = pendingApprovals[sessionID] ?? []
        let settled = waiting.filter(isSettled)
        guard let shown = waiting.first, !settled.isEmpty else { return }

        let remaining = waiting.filter { approval in !settled.contains { $0.request.id == approval.request.id } }
        pendingApprovals[sessionID] = remaining.isEmpty ? nil : remaining
        if remaining.first?.request.id != shown.request.id {
            emitRequestGone(sessionID: sessionID, summary: summary)
        }
        for approval in settled {
            let response: BridgeResponse = approval.hookEventName == .permissionRequest
                ? .acknowledged
                : .codexHookDirective(.deny(reason: "The request ended before it was answered."))
            send(.response(response), to: approval.clientID)
        }
    }

    /// An observer that (re)connects has missed the events of the gap: shows
    /// it every request that still waits, and the session when it is unknown.
    private func presentAllPendingRequests() {
        for (sessionID, waiting) in pendingClaudeInteractions {
            guard let payload = waiting.first?.payload else { continue }
            if stateSnapshot.session(id: sessionID) == nil { emit(claudeSessionStarted(for: payload)) }
            presentPendingClaudeInteraction(sessionID: sessionID)
        }
        for (sessionID, waiting) in pendingApprovals {
            guard let payload = waiting.first?.payload else { continue }
            if stateSnapshot.session(id: sessionID) == nil { emit(codexSessionStarted(for: payload)) }
            presentPendingCodexApproval(sessionID: sessionID)
        }
    }

    /// Pushes the authoritative session state from AppModel so BridgeServer
    /// can read session data without maintaining its own copy.
    public func updateStateSnapshot(_ snapshot: SessionState) {
        queue.async { [self] in
            stateSnapshot = snapshot
            localState = snapshot
        }
    }

    private func stopLocked() {
        pendingApprovals.removeAll()
        pendingClaudeInteractions.removeAll()
        pendingClaudeToolContexts.removeAll()
        pendingAgentDescriptions.removeAll()
        pendingTaskCreations.removeAll()
        phaseAfterCompaction.removeAll()
        runningTools.removeAll()
        endedTurns.removeAll()
        pendingOpenCodeInteractions.removeAll()
        pendingCursorInteractions.removeAll()

        let activeConnections = Array(clients.values)
        activeConnections.forEach { $0.readSource.cancel() }
        clients.removeAll()

        for listener in listeners {
            listener.acceptSource.cancel()
        }
        listeners.removeAll()

        // Do NOT delete socket files here.  start() / bindListener() already
        // clean up stale sockets before binding.  Deleting in stop() causes
        // a race when the old process is being terminated while a new process
        // has already created its socket at the same path.
    }

    private func acceptPendingClients(on listeningFileDescriptor: Int32) {
        while true {
            let clientFileDescriptor = accept(listeningFileDescriptor, nil, nil)

            if clientFileDescriptor == -1 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }

                return
            }

            do {
                try disableSocketSigPipe(clientFileDescriptor)
                try makeSocketNonBlocking(clientFileDescriptor)
                configureClient(fileDescriptor: clientFileDescriptor)
            } catch {
                close(clientFileDescriptor)
            }
        }
    }

    private func configureClient(fileDescriptor: Int32) {
        let clientID = UUID()
        let readSource = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)

        readSource.setEventHandler { [weak self] in
            self?.readAvailableData(from: clientID)
        }
        readSource.setCancelHandler { [weak self] in
            guard let self else {
                return
            }

            if let client = self.clients[clientID] {
                close(client.fileDescriptor)
            } else {
                close(fileDescriptor)
            }
        }

        clients[clientID] = ClientConnection(
            id: clientID,
            fileDescriptor: fileDescriptor,
            readSource: readSource,
            role: nil
        )
        readSource.resume()

        send(.hello(BridgeHello()), to: clientID)
    }

    private func readAvailableData(from clientID: UUID) {
        guard var client = clients[clientID] else {
            return
        }

        var localBuffer = [UInt8](repeating: 0, count: 8_192)

        while true {
            let bytesRead = read(client.fileDescriptor, &localBuffer, localBuffer.count)

            if bytesRead > 0 {
                client.buffer.append(localBuffer, count: bytesRead)

                do {
                    let envelopes = try BridgeCodec.decodeLines(
                        from: &client.buffer,
                        scanCursor: &client.scanCursor
                    )
                    clients[clientID] = client

                    for envelope in envelopes {
                        if case let .command(command) = envelope {
                            handle(command, from: clientID)
                        }
                    }

                    // A command may have set the role or dropped the client.
                    guard let current = clients[clientID] else { return }
                    client = current
                } catch {
                    removeClient(clientID)
                    return
                }

                continue
            }

            if bytesRead == 0 {
                removeClient(clientID)
                return
            }

            if errno == EAGAIN || errno == EWOULDBLOCK {
                clients[clientID] = client
                return
            }

            removeClient(clientID)
            return
        }
    }

    private func handle(_ command: BridgeCommand, from clientID: UUID) {
        switch command {
        case let .registerClient(role):
            guard var client = clients[clientID] else {
                return
            }

            client.role = role
            clients[clientID] = client
            send(.response(.acknowledged), to: clientID)
            presentAllPendingRequests()

        case let .requestQuestion(sessionID, prompt):
            guard hasSession(id: sessionID) else {
                send(.response(.acknowledged), to: clientID)
                return
            }

            emit(
                .questionAsked(
                    QuestionAsked(
                        sessionID: sessionID,
                        prompt: prompt,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case let .resolvePermission(sessionID, requestID, resolution):
            guard !isForAnotherRequest(requestID, sessionID: sessionID) else {
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingClaudeInteractions[sessionID] != nil {
                resolvePendingClaudeInteraction(sessionID: sessionID, resolution: resolution)
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingOpenCodeInteractions[sessionID] != nil {
                resolvePendingOpenCodeInteraction(sessionID: sessionID, resolution: resolution)
                send(.response(.acknowledged), to: clientID)
                return
            }

            if let interaction = pendingCursorInteractions.removeValue(forKey: sessionID) {
                let directive: CursorHookDirective
                let summary: String
                let phase: SessionPhase
                switch resolution {
                case .allowOnce:
                    directive = CursorHookDirective(continue: true, permission: .allow)
                    summary = "Permission approved."
                    phase = .running
                case let .deny(message, _):
                    directive = CursorHookDirective(continue: true, permission: .deny, agentMessage: message)
                    summary = message ?? "Permission denied in Open Island."
                    phase = .completed
                }

                emit(
                    phase == .completed
                        ? .sessionCompleted(
                            SessionCompleted(
                                sessionID: sessionID,
                                summary: summary,
                                timestamp: .now
                            )
                        )
                        : .activityUpdated(
                            SessionActivityUpdated(
                                sessionID: sessionID,
                                summary: summary,
                                phase: phase,
                                timestamp: .now
                            )
                        )
                )

                send(.response(.cursorHookDirective(directive)), to: interaction.clientID)
                send(.response(.acknowledged), to: clientID)
                return
            }

            guard let pendingApproval = pendingApprovals[sessionID]?.first else {
                emitRequestGone(sessionID: sessionID, summary: "Permission request is no longer active.")
                send(.response(.acknowledged), to: clientID)
                return
            }

            let approvedSummary = pendingApproval.hookEventName == .permissionRequest
                ? "Permission approved. Codex continued the tool."
                : "Permission approved. Codex continued the command."
            let deniedSummary: String = {
                if case let .deny(message, _) = resolution {
                    return message ?? "Permission denied in Open Island."
                }

                return "Permission denied in Open Island."
            }()

            // One refused call does not end the turn: Codex tells the model and
            // goes on until its Stop hook.
            let turnGoesOn: Bool = {
                if case .deny(_, interrupt: true) = resolution { return false }
                return true
            }()

            localState.resolvePermission(sessionID: sessionID, resolution: resolution)
            emit(
                turnGoesOn
                    ? .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: sessionID,
                            summary: resolution.isApproved ? approvedSummary : deniedSummary,
                            phase: phaseWithoutRequest(sessionID: sessionID),
                            timestamp: .now
                        )
                    )
                    : .sessionCompleted(
                        SessionCompleted(
                            sessionID: sessionID,
                            summary: deniedSummary,
                            timestamp: .now
                        )
                    )
            )
            resolvePendingApproval(sessionID: sessionID, resolution: resolution)
            presentPendingCodexApproval(sessionID: sessionID)
            send(.response(.acknowledged), to: clientID)

        case let .answerQuestion(sessionID, requestID, response):
            guard !isForAnotherRequest(requestID, sessionID: sessionID) else {
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingClaudeInteractions[sessionID] != nil {
                resolvePendingClaudeQuestion(sessionID: sessionID, response: response)
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingOpenCodeInteractions[sessionID] != nil {
                resolvePendingOpenCodeQuestion(sessionID: sessionID, response: response)
                send(.response(.acknowledged), to: clientID)
                return
            }

            let summary = response.displaySummary.isEmpty
                ? "Answered the question."
                : "Answered: \(response.displaySummary)"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case let .processCodexHook(payload):
            handleCodexHook(payload, from: clientID)

        case let .processClaudeHook(payload):
            handleClaudeHook(payload, from: clientID)

        case let .processOpenCodeHook(payload):
            handleOpenCodeHook(payload, from: clientID)

        case let .processCursorHook(payload):
            handleCursorHook(payload, from: clientID)

        case let .processGeminiHook(payload):
            handleGeminiHook(payload, from: clientID)

        case let .processGrokHook(payload):
            handleGrokHook(payload, from: clientID)
        case let .processPiHook(payload):
            handlePiHook(payload, from: clientID)
        case let .processHermesHook(payload):
            handleHermesHook(payload, from: clientID)
        }
    }

    private func handleCodexHook(_ payload: CodexHookPayload, from clientID: UUID) {
        if CodexInternalSessionFilter.isInternalReview(transcriptPath: payload.transcriptPath) {
            send(.response(.acknowledged), to: clientID)
            return
        }

        // Filter out Codex.app internal invocations (e.g. conversation title
        // generation).  These fire hooks but have no transcript file — they're
        // ephemeral API calls, not user-facing sessions.
        if payload.terminalApp == "Codex.app",
           (payload.transcriptPath ?? "").isEmpty {
            send(.response(.acknowledged), to: clientID)
            return
        }

        if payload.agentID == nil {
            switch payload.hookEventName {
            case .userPromptSubmit, .preToolUse, .permissionRequest, .postToolUse: endedTurns.remove(payload.sessionID)
            case .sessionStart, .stop: break
            }
        }

        switch payload.hookEventName {
        case .sessionStart:
            // A new process: no subagent of the old one is left.
            removeCodexApprovals(sessionID: payload.sessionID) { _ in true }
            emit(codexSessionStarted(for: payload))
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(for: payload)
            synchronizeCodexMetadata(for: payload)
            let prompt = payload.prompt ?? payload.promptPreview ?? "User submitted a prompt to Codex."
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: "Prompt: \(prompt)",
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(for: payload)
            synchronizeCodexMetadata(for: payload)

            let command = payload.commandPreview ?? "Bash command"

            enqueueCodexApproval(PendingApproval(
                clientID: clientID,
                payload: payload,
                request: PermissionRequest(
                    title: "Run Bash command",
                    summary: "Codex wants to run a shell command.",
                    affectedPath: payload.commandText ?? command,
                    primaryActionTitle: "Allow",
                    secondaryActionTitle: "Deny",
                    agentID: payload.agentID
                )
            ))

        case .permissionRequest:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(for: payload)
            synchronizeCodexMetadata(for: payload)

            enqueueCodexApproval(PendingApproval(
                clientID: clientID,
                payload: payload,
                request: PermissionRequest(
                    title: payload.permissionRequestTitle,
                    summary: payload.permissionRequestSummary,
                    affectedPath: payload.permissionRequestAffectedPath,
                    primaryActionTitle: "Allow",
                    secondaryActionTitle: "Deny",
                    toolName: payload.toolName,
                    toolUseID: payload.toolUseID,
                    agentID: payload.agentID
                )
            ))

        case .postToolUse:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(for: payload)
            synchronizeCodexMetadata(for: payload)
            let command = payload.commandPreview ?? "Bash command"
            let responsePreview = payload.toolResponsePreview
            let summary = responsePreview.map { "Bash finished: \(command) · \($0)" } ?? "Bash finished: \(command)"

            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stop:
            // Subagents outlive the turn, and so do their requests.
            removeCodexApprovals(sessionID: payload.sessionID) { $0.payload.agentID == payload.agentID }
            if payload.agentID == nil { endedTurns.insert(payload.sessionID) }
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(for: payload)
            synchronizeCodexMetadata(for: payload)
            let summary = payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "Codex completed the turn."

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: summary,
                        timestamp: .now,
                        requestStillWaits: pendingApprovals[payload.sessionID] != nil ? true : nil
                    )
                )
            )
            presentPendingCodexApproval(sessionID: payload.sessionID)
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func handleClaudeHook(_ payload: ClaudeHookPayload, from clientID: UUID) {
        // Subagent processes fire their own hooks with agentID set.
        // The parent session already receives SubagentStart/SubagentStop events,
        // so we suppress subagent hooks to avoid creating duplicate sessions.
        // kxisland: except its permission requests and questions, which wait for
        // the user like the parent's and are shown on the parent session.
        if payload.agentID != nil, !payload.hookEventName.isSubagentLifecycle {
            switch payload.hookEventName {
            case .preToolUse:
                rememberClaudeToolContext(for: payload)
            case .permissionRequest:
                ensureClaudeSessionExists(for: payload)
                enqueueClaudeRequest(for: payload, from: clientID)
                return
            case .postToolUse, .postToolUseFailure, .permissionDenied:
                if settleClaudeInteraction(for: payload) {
                    presentPendingClaudeInteraction(sessionID: payload.sessionID)
                }
                pendingClaudeToolContexts.removeValue(forKey: payload.permissionCorrelationKey)
            default:
                break
            }
            send(.response(.acknowledged), to: clientID)
            return
        }

        reconcileCompletedClaudeSubagents(for: payload)

        // On every event from the parent session, opportunistically clean up
        // subagents whose SubagentStop and task notification were never received.
        cleanUpStaleSubagents(forSession: payload.sessionID)

        switch payload.hookEventName {
        case .userPromptSubmit, .preToolUse, .permissionRequest, .postToolUse, .postToolUseFailure, .permissionDenied, .sessionEnd:
            endedTurns.remove(payload.sessionID)
        case .sessionStart, .notification, .stop, .stopFailure, .subagentStart, .subagentStop, .preCompact:
            break
        }

        switch payload.hookEventName {
        case .sessionStart:
            // Only a compaction leaves subagents running.
            let keepsSubagents = payload.source == .compact
            removeClaudeInteractions(sessionID: payload.sessionID) { !keepsSubagents || $0.payload.agentID == nil }

            // A compaction is not a new session: keep what is known, and go
            // on with the turn it interrupted, if there was one.
            if payload.source == .compact,
               let session = localState.session(id: payload.sessionID), !session.isSessionEnded {
                let known = phaseAfterCompaction.removeValue(forKey: payload.sessionID) ?? session.phase
                // "Running" leaves the card of a subagent that still waits in place.
                let phase = pendingClaudeInteractions[payload.sessionID] != nil ? .running : known
                synchronizeClaudeJumpTarget(for: payload)
                synchronizeClaudeMetadata(for: payload)
                emit(
                    .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: payload.sessionID,
                            summary: payload.implicitStartSummary,
                            phase: phase,
                            timestamp: .now
                        )
                    )
                )
                presentPendingClaudeInteraction(sessionID: payload.sessionID)
                send(.response(.acknowledged), to: clientID)
                return
            }

            // kxisland: resumed without its folder (WorkBuddy): what is known stays.
            let known = payload.cwd.isEmpty ? localState.session(id: payload.sessionID) : nil
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: known?.title ?? payload.sessionTitle,
                        tool: payload.resolvedAgentTool,
                        origin: .live,
                        initialPhase: .completed,
                        summary: payload.implicitStartSummary,
                        timestamp: .now,
                        jumpTarget: Self.mergeJumpTargetPreservingExistingResolvedFields(incoming: payload.defaultJumpTarget, existing: known?.jumpTarget),
                        claudeMetadata: payload.defaultClaudeMetadata.isEmpty ? nil : payload.defaultClaudeMetadata,
                        isRemote: payload.remote == true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            let clearedStale = removeClaudeInteractions(sessionID: payload.sessionID) { $0.payload.agentID == nil }
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.promptPreview.map { "Prompt: \($0)" } ?? payload.implicitStartSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            if clearedStale { presentPendingClaudeInteraction(sessionID: payload.sessionID) }
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)
            rememberClaudeToolContext(for: payload)

            // Cache Agent tool description for upcoming subagentStart
            if payload.toolName == "Agent",
               case let .object(obj) = payload.toolInput,
               case let .string(desc) = obj["description"],
               !desc.isEmpty {
                pendingAgentDescriptions[payload.sessionID] = desc
            }

            // Capture task creation/updates from TaskCreate, TaskUpdate tools
            if let toolName = payload.toolName,
               case let .object(obj) = payload.toolInput {
                if toolName == "TaskCreate" {
                    let tempID = updateTask(from: obj, toolName: toolName, sessionID: payload.sessionID)
                    if let tempID, let toolUseID = payload.toolUseID {
                        pendingTaskCreations[toolUseID] = PendingTaskCreation(
                            sessionID: payload.sessionID,
                            tempID: tempID
                        )
                    }
                } else if toolName == "TaskUpdate" {
                    _ = updateTask(from: obj, toolName: toolName, sessionID: payload.sessionID)
                }
            }

            let summary = payload.toolName.map { "Running \($0)" } ?? "Running \(payload.resolvedAgentTool.displayName) tool"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.toolInputPreview.map { "\(summary): \($0)" } ?? summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .permissionRequest:
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            enqueueClaudeRequest(for: payload, from: clientID)

        case .postToolUse:
            let settled = settleClaudeInteraction(for: payload)
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)
            pendingClaudeToolContexts.removeValue(forKey: payload.permissionCorrelationKey)

            // After TaskCreate completes, update the temporary ID with the real task_id from the response
            if payload.toolName == "TaskCreate",
               let toolUseID = payload.toolUseID,
               let pending = pendingTaskCreations.removeValue(forKey: toolUseID) {
                replaceTaskID(
                    sessionID: payload.sessionID,
                    tempID: pending.tempID,
                    response: payload.toolResponse
                )
            }

            let summary = {
                if payload.toolName == "AskUserQuestion" {
                    return "\(payload.resolvedAgentTool.displayName) captured your answers."
                }

                if let preview = payload.toolResponsePreview,
                   let toolName = payload.toolName {
                    return "\(toolName) finished: \(preview)"
                }

                if let toolName = payload.toolName {
                    return "\(toolName) finished."
                }

                return payload.implicitStartSummary
            }()

            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            if settled { presentPendingClaudeInteraction(sessionID: payload.sessionID) }
            send(.response(.acknowledged), to: clientID)

        case .postToolUseFailure:
            // An interrupt ends the turn, and with it every call that waits.
            let settled = payload.isInterrupt == true
                ? removeClaudeInteractions(sessionID: payload.sessionID) { $0.payload.agentID == nil }
                : settleClaudeInteraction(for: payload)
            if payload.isInterrupt == true { endedTurns.insert(payload.sessionID) }
            // "Running" leaves the card of a subagent that still waits in place.
            let isOver = payload.isInterrupt == true && pendingClaudeInteractions[payload.sessionID] == nil
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)
            pendingClaudeToolContexts.removeValue(forKey: payload.permissionCorrelationKey)

            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.error ?? "\(payload.resolvedAgentTool.displayName) tool failed.",
                        phase: isOver ? .completed : .running,
                        timestamp: .now
                    )
                )
            )
            if settled || payload.isInterrupt == true { presentPendingClaudeInteraction(sessionID: payload.sessionID) }
            send(.response(.acknowledged), to: clientID)

        case .permissionDenied:
            let settled = settleClaudeInteraction(for: payload)
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            // One refused call does not end the turn: the model is told and
            // keeps working. Stop, StopFailure or SessionEnd settles it.
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.error ?? "\(payload.resolvedAgentTool.displayName) permission was denied.",
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            if settled { presentPendingClaudeInteraction(sessionID: payload.sessionID) }
            send(.response(.acknowledged), to: clientID)

        case .notification:
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .completed
            let notificationPhase: SessionPhase
            // kxisland: Claude itself is idle, but a subagent's request may wait.
            if payload.isIdleNotification, pendingClaudeInteractions[payload.sessionID] == nil {
                notificationPhase = .completed
            } else {
                // Notifications are informational — never escalate phase to running.
                notificationPhase = currentPhase
            }

            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.notificationPreview ?? payload.implicitStartSummary,
                        phase: notificationPhase,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stop:
            // Background subagents outlive the turn, and so do their requests.
            removeClaudeInteractions(sessionID: payload.sessionID) { $0.payload.agentID == nil }
            endedTurns.insert(payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            // Turn is complete — all subagents from this turn must be finished.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "\(payload.resolvedAgentTool.displayName) completed the turn.",
                        timestamp: .now,
                        isInterrupt: payload.isInterrupt,
                        requestStillWaits: pendingClaudeInteractions[payload.sessionID] != nil ? true : nil
                    )
                )
            )
            presentPendingClaudeInteraction(sessionID: payload.sessionID)
            send(.response(.acknowledged), to: clientID)

        case .stopFailure:
            // Background subagents outlive the turn, and so do their requests.
            removeClaudeInteractions(sessionID: payload.sessionID) { $0.payload.agentID == nil }
            endedTurns.insert(payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            // Turn failed — all subagents from this turn must be finished.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.error ?? payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "\(payload.resolvedAgentTool.displayName) failed to finish the turn.",
                        timestamp: .now,
                        isInterrupt: payload.isInterrupt,
                        requestStillWaits: pendingClaudeInteractions[payload.sessionID] != nil ? true : nil
                    )
                )
            )
            presentPendingClaudeInteraction(sessionID: payload.sessionID)
            send(.response(.acknowledged), to: clientID)

        case .subagentStart:
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            if let agentID = payload.agentID {
                let desc = pendingAgentDescriptions.removeValue(forKey: payload.sessionID)
                addSubagent(
                    ClaudeSubagentInfo(
                        agentID: agentID,
                        agentType: payload.agentType,
                        taskDescription: desc,
                        startedAt: .now
                    ),
                    toSession: payload.sessionID
                )
            }

            let summary = payload.agentType.map { "Started \($0) subagent." } ?? "Started \(payload.resolvedAgentTool.displayName) subagent."
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .subagentStop:
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            let sessionWasAlreadyCompleted = endedTurns.contains(payload.sessionID)
                || localState.session(id: payload.sessionID)?.phase == .completed
            if !sessionWasAlreadyCompleted {
                synchronizeClaudeMetadata(for: payload)
            }

            if let agentID = payload.agentID {
                removeSubagent(agentID: agentID, fromSession: payload.sessionID)
                if removeClaudeInteractions(sessionID: payload.sessionID, where: { $0.payload.agentID == agentID }) {
                    presentPendingClaudeInteraction(sessionID: payload.sessionID)
                }
            }

            if sessionWasAlreadyCompleted {
                send(.response(.acknowledged), to: clientID)
                return
            }

            let summary = payload.lastAssistantMessage ?? payload.assistantMessagePreview
                ?? payload.agentType.map { "Finished \($0) subagent." }
                ?? "Finished \(payload.resolvedAgentTool.displayName) subagent."
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preCompact:
            ensureClaudeSessionExists(for: payload)
            // "auto" happens inside a turn, which goes on afterwards; after
            // "/compact" no Stop comes. Without a trigger, go by the phase.
            let isInTurn = payload.trigger.map { $0 == "auto" }
                ?? (localState.session(id: payload.sessionID)?.phase != .completed)
            phaseAfterCompaction[payload.sessionID] = isInTurn ? .running : .completed
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: "\(payload.resolvedAgentTool.displayName) is compacting the conversation.",
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            removeClaudeInteractions(sessionID: payload.sessionID) { _ in true }
            ensureClaudeSessionExists(for: payload)
            synchronizeClaudeJumpTarget(for: payload)
            synchronizeClaudeMetadata(for: payload)

            // Session is ending — clean up any lingering subagents.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: "\(payload.resolvedAgentTool.displayName) session ended.",
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func handleOpenCodeHook(_ payload: OpenCodeHookPayload, from clientID: UUID) {
        switch payload.hookEventName {
        case .sessionStart:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            if hasSession(id: payload.sessionID) {
                synchronizeOpenCodeJumpTarget(for: payload)
                synchronizeOpenCodeMetadata(for: payload)
                emit(
                    .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: payload.sessionID,
                            summary: payload.implicitStartSummary,
                            phase: .running,
                            timestamp: .now
                        )
                    )
                )
                send(.response(.acknowledged), to: clientID)
                return
            }
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: payload.sessionTitle,
                        tool: .openCode,
                        origin: .live,
                        initialPhase: .running,
                        summary: payload.implicitStartSummary,
                        timestamp: .now,
                        jumpTarget: openCodeJumpTarget(for: payload),
                        openCodeMetadata: payload.defaultOpenCodeMetadata.isEmpty ? nil : payload.defaultOpenCodeMetadata
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.promptPreview.map { "Prompt: \($0)" } ?? payload.implicitStartSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)
            let summary = payload.toolName.map { "Running \($0)" } ?? "Running OpenCode tool"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.toolInputPreview.map { "\(summary): \($0)" } ?? summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .postToolUse:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)
            let summary = payload.toolName.map { "\($0) finished." } ?? "OpenCode tool finished."
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .permissionRequest:
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)

            let request = PermissionRequest(
                title: payload.permissionTitle ?? payload.toolName.map { "Allow \($0)" } ?? "Allow OpenCode tool",
                summary: payload.permissionDescription ?? "OpenCode needs permission to continue.",
                affectedPath: payload.toolInputPreview ?? payload.cwd,
                primaryActionTitle: "Allow",
                secondaryActionTitle: "Deny",
                toolName: payload.toolName
            )
            emit(
                .permissionRequested(
                    PermissionRequested(
                        sessionID: payload.sessionID,
                        request: request,
                        timestamp: .now
                    )
                )
            )

            pendingOpenCodeInteractions[payload.sessionID] = PendingOpenCodeInteraction(
                clientID: clientID,
                kind: .permission(payload),
                requestID: request.id
            )

        case .questionAsked:
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)

            let prompt = payload.questionPrompt
            emit(
                .questionAsked(
                    QuestionAsked(
                        sessionID: payload.sessionID,
                        prompt: prompt,
                        timestamp: .now
                    )
                )
            )

            pendingOpenCodeInteractions[payload.sessionID] = PendingOpenCodeInteraction(
                clientID: clientID,
                kind: .question(payload),
                requestID: prompt.id
            )

        case .stop:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "OpenCode completed the turn.",
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            clearStaleOpenCodeInteractionIfNeeded(for: payload.sessionID)
            ensureOpenCodeSessionExists(for: payload)
            synchronizeOpenCodeJumpTarget(for: payload)
            synchronizeOpenCodeMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: "OpenCode session ended.",
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func handlePiHook(_ payload: PiHookPayload, from clientID: UUID) {
        let displayName = payload.agent.tool.displayName

        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    piSessionStarted(for: payload, initialPhase: .completed)
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .heartbeat:
            if localState.session(id: payload.sessionID)?.isSessionEnded == true {
                send(.response(.acknowledged), to: clientID)
                return
            }
            ensurePiSessionExists(for: payload, initialPhase: .completed)
            emit(
                .sessionHeartbeat(
                    SessionHeartbeat(
                        sessionID: payload.sessionID,
                        timestamp: .now,
                        recoverySession: piSessionStarted(
                            for: payload,
                            initialPhase: .completed
                        )
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            ensurePiSessionExists(for: payload)
            synchronizePiJumpTarget(for: payload)
            synchronizePiMetadata(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.promptPreview.map { "Prompt: \($0)" } ?? payload.implicitStartSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensurePiSessionExists(for: payload)
            synchronizePiJumpTarget(for: payload)
            synchronizePiMetadata(for: payload)
            let summary = payload.toolName.map { "Running \($0)" } ?? "Running \(displayName) tool"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.toolInputPreview.map { "\(summary): \($0)" } ?? summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .postToolUse:
            ensurePiSessionExists(for: payload)
            synchronizePiJumpTarget(for: payload)
            synchronizePiMetadata(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.toolName.map { "\($0) finished." } ?? "\(displayName) tool finished.",
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stop:
            ensurePiSessionExists(for: payload)
            synchronizePiJumpTarget(for: payload)
            synchronizePiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.assistantMessagePreview
                            ?? "\(displayName) completed the turn.",
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            ensurePiSessionExists(for: payload)
            synchronizePiJumpTarget(for: payload)
            synchronizePiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: "\(displayName) session ended.",
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    /// Dispatches a Cursor hook payload to the appropriate handler based on
    /// the hook event name, managing session lifecycle, metadata, and
    /// permission directives.
    private func handleCursorHook(_ payload: CursorHookPayload, from clientID: UUID) {
        switch payload.hookEventName {
        case .beforeSubmitPrompt:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let promptSummary = payload.promptPreview
                ?? localState.session(id: payload.sessionID)?.cursorMetadata?.initialUserPrompt
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: promptSummary.map { "Prompt: \($0)" } ?? payload.implicitStartSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .beforeShellExecution:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let shellSummary = payload.commandPreview.map { "Running: \($0)" } ?? "Running shell command"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: shellSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.cursorHookDirective(CursorHookDirective(permission: .allow))), to: clientID)

        case .beforeMCPExecution:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let mcpSummary = payload.toolName.map { "Calling \($0)" } ?? "Calling MCP tool"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: mcpSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.cursorHookDirective(CursorHookDirective(permission: .allow))), to: clientID)

        case .beforeReadFile:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let summary = payload.filePath.map { "Reading \($0)" } ?? "Reading a file"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .afterFileEdit:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let summary = payload.filePath.map { "Edited \($0)" } ?? "Cursor edited a file"
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: summary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stop:
            clearStaleCursorInteractionIfNeeded(for: payload.sessionID)
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let stopSummary: String
            switch payload.status {
            case "error":
                stopSummary = "Cursor encountered an error."
            case "aborted":
                stopSummary = "Cursor task was aborted."
            default:
                stopSummary = "Cursor completed the turn."
            }
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: stopSummary,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func handleGrokHook(_ payload: GrokHookPayload, from clientID: UUID) {
        // SessionStart always re-opens; every other event ignores ended sessions
        // so late hooks cannot rewrite phase/summary after SessionEnd.
        if payload.hookEventName != .sessionStart,
           localState.session(id: payload.sessionID)?.isSessionEnded == true {
            send(.response(.acknowledged), to: clientID)
            return
        }

        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: payload.sessionTitle,
                        tool: .grokBuild,
                        origin: .live,
                        initialPhase: .completed,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        jumpTarget: payload.defaultJumpTarget
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            // Fire-and-forget: Grok fails open without a decision on stdout.
            send(.response(.acknowledged), to: clientID)

        // PermissionDenied fires for both a user Reject (a StopCancelled with
        // permission_rejected follows) and a configured PolicyDeny rule (the
        // model is told the tool was skipped and keeps working), so it must
        // not settle the turn on its own.
        case .postToolUse, .subagentStart, .subagentStop, .preCompact, .postCompact, .permissionDenied:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .running
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: currentPhase == .completed ? .completed : .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .notification:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .running
            if payload.isIdlePromptNotification {
                // `idle_prompt` is Grok's backstop for turns that reported none
                // of the Stop-family events: settle a still-running session.
                // Once already completed, leave the Stop summary untouched.
                if currentPhase != .completed {
                    emit(
                        .sessionCompleted(
                            SessionCompleted(
                                sessionID: payload.sessionID,
                                summary: payload.implicitSummary,
                                timestamp: .now
                            )
                        )
                    )
                }
            } else {
                emit(
                    .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: payload.sessionID,
                            summary: payload.implicitSummary,
                            phase: currentPhase == .completed ? .completed : .running,
                            timestamp: .now
                        )
                    )
                )
            }
            send(.response(.acknowledged), to: clientID)

        case .postToolUseFailure, .stopFailure:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .completed,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stop:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            // Ignore observe-only session-end Stop fires (reason != end_turn).
            if payload.isGenuineTurnStop {
                emit(
                    .sessionCompleted(
                        SessionCompleted(
                            sessionID: payload.sessionID,
                            summary: payload.implicitSummary,
                            timestamp: .now
                        )
                    )
                )
            }
            send(.response(.acknowledged), to: clientID)

        case .stopCancelled:
            // Fires *instead of* Stop when a turn ends without completing
            // (user interrupt, declined permission, --max-turns, no-progress
            // bail-out). Settle the turn like a genuine Stop. A cancellation
            // the user caused is flagged as an interrupt so the island does
            // not pop for something they just did; a runtime bail-out
            // (`cancelledBy == "runtime"`, e.g. max turns) is worth surfacing.
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: payload.isUserInitiatedCancellation
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            ensureGrokSessionExists(for: payload)
            synchronizeGrokJumpTarget(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    /// Ensures a Grok session row exists for non-`SessionStart` events.
    ///
    /// Policy: if a session with this ID already exists — including after
    /// `SessionEnd` — do **not** recreate it from tool/prompt/stop events.
    /// Only `SessionStart` (which always emits `sessionStarted`) may re-open
    /// an ended session. This prevents late hooks or process-liveness churn
    /// from resurrecting terminated sessions.
    private func ensureGrokSessionExists(for payload: GrokHookPayload) {
        if localState.session(id: payload.sessionID) != nil {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .grokBuild,
                    origin: .live,
                    initialPhase: .completed,
                    summary: payload.implicitSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget
                )
            )
        )
    }

    private func synchronizeGrokJumpTarget(for payload: GrokHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: payload.defaultJumpTarget,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func handleGeminiHook(_ payload: GeminiHookPayload, from clientID: UUID) {
        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: payload.sessionTitle,
                        tool: .geminiCLI,
                        origin: .live,
                        initialPhase: .completed,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        jumpTarget: payload.defaultJumpTarget,
                        geminiMetadata: payload.defaultGeminiMetadata.isEmpty ? nil : payload.defaultGeminiMetadata
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .beforeAgent:
            ensureGeminiSessionExists(for: payload)
            synchronizeGeminiJumpTarget(for: payload)
            synchronizeGeminiMetadata(for: payload)
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .afterAgent:
            ensureGeminiSessionExists(for: payload)
            synchronizeGeminiJumpTarget(for: payload)
            synchronizeGeminiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            ensureGeminiSessionExists(for: payload)
            synchronizeGeminiJumpTarget(for: payload)
            synchronizeGeminiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.reason.map { "Gemini CLI session ended: \($0)." } ?? payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .notification:
            ensureGeminiSessionExists(for: payload)
            synchronizeGeminiJumpTarget(for: payload)
            synchronizeGeminiMetadata(for: payload)

            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .completed
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.notificationSummary,
                        phase: currentPhase,
                        timestamp: .now
                    )
                )
            )

            send(.response(.acknowledged), to: clientID)
        }
    }

    private func handleHermesHook(_ payload: HermesHookPayload, from clientID: UUID) {
        ensureHermesSessionExists(for: payload)

        switch payload.hookEventName {
        case .onSessionStart:
            // ensureHermesSessionExists already created the session with the
            // start summary; mark it running for the first turn.
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .postLLMCall:
            emit(
                .hermesSessionMetadataUpdated(
                    HermesSessionMetadataUpdated(
                        sessionID: payload.sessionID,
                        hermesMetadata: payload.defaultHermesMetadata,
                        jumpTarget: nil,
                        timestamp: .now
                    )
                )
            )
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .subagentStop:
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .onSessionEnd:
            // Hermes fires on_session_end at the end of every run_conversation
            // call (every turn), not just when the session truly exits. Passing
            // isSessionEnd here would evict the row and its completion card
            // almost immediately after they appear. Process monitoring owns
            // hook-managed session lifecycle, so this event is treated as a
            // normal completion, not a real session end.
            //
            // post_llm_call already emitted a sessionCompleted with the
            // assistant response as the summary.  Re-emitting here would
            // overwrite that summary with a generic "Hermes session ended"
            // message, and — because the second sessionCompleted carries a
            // later timestamp — the AppModel's wasAlreadyCompleted guard
            // does not suppress the notification surface for it.  The user
            // sees a second, redundant notch card pop for the same turn.
            // Skip the redundant emit when the session is already completed;
            // keep it as a fallback for turns where post_llm_call did not
            // fire (e.g. interrupted or errored turns).
            if localState.session(id: payload.sessionID)?.phase == .completed {
                send(.response(.acknowledged), to: clientID)
                return
            }

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .preToolCall:
            // Human-in-the-loop: the clarify tool blocks the turn until the
            // user answers, so surface it as an interactive question card.
            if let prompt = payload.hitlQuestionPrompt {
                emit(
                    .questionAsked(
                        QuestionAsked(
                            sessionID: payload.sessionID,
                            prompt: prompt,
                            timestamp: .now
                        )
                    )
                )
            } else {
                emit(
                    .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: payload.sessionID,
                            summary: payload.implicitSummary,
                            phase: .running,
                            timestamp: .now
                        )
                    )
                )
            }
            send(.response(.acknowledged), to: clientID)

        case .preApprovalRequest:
            if let request = payload.hitlPermissionRequest {
                emit(
                    .permissionRequested(
                        PermissionRequested(
                            sessionID: payload.sessionID,
                            request: request,
                            timestamp: .now
                        )
                    )
                )
            }
            send(.response(.acknowledged), to: clientID)

        case .preAPIRequest:
            // Carries the turn's user prompt at the moment the turn starts,
            // so the headline fills in immediately instead of waiting for
            // post_llm_call. Don't pass jumpTarget here: the session already
            // has one from on_session_start, and withRuntimeContext runs the
            // focused-terminal locator on every hook event — if the user
            // switched focus since session start, passing the new target would
            // overwrite the original and break the jump action.
            emit(
                .hermesSessionMetadataUpdated(
                    HermesSessionMetadataUpdated(
                        sessionID: payload.sessionID,
                        hermesMetadata: payload.defaultHermesMetadata,
                        jumpTarget: nil,
                        timestamp: .now
                    )
                )
            )
            emit(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        phase: .running,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func ensureHermesSessionExists(for payload: HermesHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .hermes,
                    origin: .live,
                    initialPhase: .running,
                    summary: payload.implicitSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    hermesMetadata: payload.defaultHermesMetadata
                )
            )
        )
    }

    private func ensureGeminiSessionExists(for payload: GeminiHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .geminiCLI,
                    origin: .live,
                    initialPhase: .completed,
                    summary: payload.hookEventName == .notification ? payload.notificationSummary : payload.implicitSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    geminiMetadata: payload.defaultGeminiMetadata.isEmpty ? nil : payload.defaultGeminiMetadata
                )
            )
        )
    }

    private func synchronizeGeminiJumpTarget(for payload: GeminiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: payload.defaultJumpTarget,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func synchronizeGeminiMetadata(for payload: GeminiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let update = payload.defaultGeminiMetadata
        let merged = GeminiSessionMetadata(
            transcriptPath: update.transcriptPath ?? existingSession.geminiMetadata?.transcriptPath,
            initialUserPrompt: existingSession.geminiMetadata?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existingSession.geminiMetadata?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existingSession.geminiMetadata?.lastAssistantMessage,
            lastAssistantMessageBody: update.lastAssistantMessageBody ?? existingSession.geminiMetadata?.lastAssistantMessageBody
        )
        guard !merged.isEmpty else {
            return
        }

        guard existingSession.geminiMetadata != merged else {
            return
        }

        emit(
            .geminiSessionMetadataUpdated(
                GeminiSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    geminiMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }

    private func clearStaleCursorInteractionIfNeeded(for sessionID: String) {
        guard pendingCursorInteractions.removeValue(forKey: sessionID) != nil else {
            return
        }

        emit(
            .actionableStateResolved(
                ActionableStateResolved(
                    sessionID: sessionID,
                    summary: "Approval was handled outside Open Island.",
                    timestamp: .now
                )
            )
        )
    }

    /// Creates a Cursor session if one does not already exist for the given
    /// conversation, or re-creates it if the previous session was marked as
    /// ended (e.g. after a staleness timeout).
    private func ensureCursorSessionExists(for payload: CursorHookPayload) {
        if let existing = localState.session(id: payload.sessionID), !existing.isSessionEnded {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .cursor,
                    origin: .live,
                    initialPhase: .running,
                    summary: payload.implicitStartSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    cursorMetadata: payload.defaultCursorMetadata.isEmpty ? nil : payload.defaultCursorMetadata
                )
            )
        )
    }

    private func synchronizeCursorJumpTarget(for payload: CursorHookPayload) {
        let newTarget = payload.defaultJumpTarget
        guard let existing = localState.session(id: payload.sessionID)?.jumpTarget,
              existing != newTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: newTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func synchronizeCursorMetadata(for payload: CursorHookPayload) {
        let existing = localState.session(id: payload.sessionID)?.cursorMetadata
        let update = payload.defaultCursorMetadata
        let clearToolState = payload.hookEventName == .stop

        let resolvedTranscriptPath = update.transcriptPath ?? existing?.transcriptPath

        var initialPrompt = existing?.initialUserPrompt ?? update.initialUserPrompt
        if initialPrompt == nil, let transcriptPath = resolvedTranscriptPath {
            initialPrompt = CursorTranscriptReader.initialUserPrompt(at: transcriptPath)
        }

        let merged = CursorSessionMetadata(
            conversationId: update.conversationId ?? existing?.conversationId,
            generationId: update.generationId ?? existing?.generationId,
            workspaceRoots: update.workspaceRoots ?? existing?.workspaceRoots,
            initialUserPrompt: initialPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt ?? initialPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: clearToolState ? nil : (update.currentTool ?? existing?.currentTool),
            currentToolInputPreview: clearToolState ? nil : (update.currentToolInputPreview ?? existing?.currentToolInputPreview),
            currentCommandPreview: clearToolState ? nil : (update.currentCommandPreview ?? existing?.currentCommandPreview),
            model: update.model ?? existing?.model,
            transcriptPath: resolvedTranscriptPath
        )

        guard existing != merged else { return }

        emit(
            .cursorSessionMetadataUpdated(
                CursorSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    cursorMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }

    private func clearStaleOpenCodeInteractionIfNeeded(for sessionID: String) {
        guard pendingOpenCodeInteractions.removeValue(forKey: sessionID) != nil else {
            return
        }

        emit(
            .actionableStateResolved(
                ActionableStateResolved(
                    sessionID: sessionID,
                    summary: "Approval was handled outside Open Island.",
                    timestamp: .now
                )
            )
        )
    }

    private func ensureOpenCodeSessionExists(for payload: OpenCodeHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .openCode,
                    origin: .live,
                    initialPhase: .running,
                    summary: payload.implicitStartSummary,
                    timestamp: .now,
                    jumpTarget: openCodeJumpTarget(for: payload),
                    openCodeMetadata: payload.defaultOpenCodeMetadata.isEmpty ? nil : payload.defaultOpenCodeMetadata
                )
            )
        )
    }

    private func synchronizeOpenCodeJumpTarget(for payload: OpenCodeHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        var jumpTarget = openCodeJumpTarget(for: payload, existingTarget: existingSession.jumpTarget)

        if jumpTarget.terminalApp != "OpenCode.app",
           jumpTarget.terminalSessionID == nil,
           let existingID = existingSession.jumpTarget?.terminalSessionID,
           !existingID.isEmpty {
            jumpTarget.terminalSessionID = existingID
        }

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func openCodeJumpTarget(
        for payload: OpenCodeHookPayload,
        existingTarget: JumpTarget? = nil
    ) -> JumpTarget {
        var jumpTarget = payload.defaultJumpTarget
        guard jumpTarget.terminalApp == "OpenCode.app" else {
            return jumpTarget
        }

        if payload.cwd == ".", let existingTarget {
            jumpTarget.workspaceName = existingTarget.workspaceName
            jumpTarget.workingDirectory = existingTarget.workingDirectory
        }
        jumpTarget.terminalSessionID = nil
        jumpTarget.terminalTTY = nil
        jumpTarget.tmuxTarget = nil
        jumpTarget.tmuxSocketPath = nil
        jumpTarget.warpPaneUUID = nil
        return jumpTarget
    }

    private func synchronizeOpenCodeMetadata(for payload: OpenCodeHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let mergedMetadata = mergedOpenCodeMetadata(
            existing: existingSession.openCodeMetadata,
            update: payload.defaultOpenCodeMetadata,
            hookEventName: payload.hookEventName
        )
        guard !mergedMetadata.isEmpty else {
            return
        }

        guard existingSession.openCodeMetadata != mergedMetadata else {
            return
        }

        emit(
            .openCodeSessionMetadataUpdated(
                OpenCodeSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    openCodeMetadata: mergedMetadata,
                    timestamp: .now
                )
            )
        )
    }

    private func mergedOpenCodeMetadata(
        existing: OpenCodeSessionMetadata?,
        update: OpenCodeSessionMetadata,
        hookEventName: OpenCodeHookEventName
    ) -> OpenCodeSessionMetadata {
        OpenCodeSessionMetadata(
            initialUserPrompt: existing?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: mergedOpenCodeCurrentTool(
                existing: existing?.currentTool,
                update: update.currentTool,
                hookEventName: hookEventName
            ),
            currentToolInputPreview: mergedOpenCodeCurrentToolInputPreview(
                existing: existing?.currentToolInputPreview,
                update: update.currentToolInputPreview,
                hookEventName: hookEventName
            ),
            model: update.model ?? existing?.model
        )
    }

    private func mergedOpenCodeCurrentTool(
        existing: String?,
        update: String?,
        hookEventName: OpenCodeHookEventName
    ) -> String? {
        if let update {
            return update
        }

        switch hookEventName {
        case .postToolUse, .stop, .sessionEnd:
            return nil
        case .sessionStart, .userPromptSubmit, .preToolUse, .permissionRequest, .questionAsked:
            return existing
        }
    }

    private func mergedOpenCodeCurrentToolInputPreview(
        existing: String?,
        update: String?,
        hookEventName: OpenCodeHookEventName
    ) -> String? {
        if let update {
            return update
        }

        switch hookEventName {
        case .postToolUse, .stop, .sessionEnd:
            return nil
        case .sessionStart, .userPromptSubmit, .preToolUse, .permissionRequest, .questionAsked:
            return existing
        }
    }

    private func piSessionStarted(
        for payload: PiHookPayload,
        initialPhase: SessionPhase
    ) -> SessionStarted {
        SessionStarted(
            sessionID: payload.sessionID,
            title: payload.sessionTitle,
            tool: payload.agent.tool,
            origin: .live,
            initialPhase: initialPhase,
            summary: payload.implicitStartSummary,
            timestamp: .now,
            jumpTarget: payload.defaultJumpTarget,
            piMetadata: payload.defaultPiMetadata.isEmpty ? nil : payload.defaultPiMetadata
        )
    }

    private func ensurePiSessionExists(
        for payload: PiHookPayload,
        initialPhase: SessionPhase = .running
    ) {
        guard !hasSession(id: payload.sessionID) else { return }
        emit(
            .sessionStarted(
                piSessionStarted(for: payload, initialPhase: initialPhase)
            )
        )
    }

    private func synchronizePiJumpTarget(for payload: PiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: payload.defaultJumpTarget,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func synchronizePiMetadata(for payload: PiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else { return }
        let existing = existingSession.piMetadata
        let update = payload.defaultPiMetadata
        let clearsTool = payload.hookEventName == .postToolUse
            || payload.hookEventName == .stop
            || payload.hookEventName == .sessionEnd
        let merged = PiSessionMetadata.merged(
            existing: existing,
            update: update,
            clearsCurrentTool: clearsTool
        )
        guard !merged.isEmpty, existing != merged else { return }
        emit(
            .piSessionMetadataUpdated(
                PiSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    piMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }

    private func resolvePendingOpenCodeInteraction(
        sessionID: String,
        resolution: PermissionResolution
    ) {
        guard let pendingInteraction = pendingOpenCodeInteractions.removeValue(forKey: sessionID) else {
            return
        }

        let directive: OpenCodeHookDirective
        let summary: String
        let phase: SessionPhase

        switch (pendingInteraction.kind, resolution) {
        case let (.permission(payload), .allowOnce):
            directive = .allow
            summary = payload.toolName.map { "Permission approved for \($0)." } ?? "Permission approved."
            phase = .running

        case let (.permission(_), .deny(message, _)):
            directive = .deny(reason: message ?? "Permission denied in Open Island.")
            summary = message ?? "Permission denied in Open Island."
            phase = .completed

        case (.question, .allowOnce):
            directive = .allow
            summary = "OpenCode's question was answered."
            phase = .running

        case let (.question(_), .deny(message, _)):
            directive = .deny(reason: message ?? "Declined to answer.")
            summary = message ?? "Declined to answer."
            phase = .completed
        }

        emit(
            phase == .completed
                ? .sessionCompleted(
                    SessionCompleted(
                        sessionID: sessionID,
                        summary: summary,
                        timestamp: .now
                    )
                )
                : .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: sessionID,
                        summary: summary,
                        phase: phase,
                        timestamp: .now
                    )
                )
        )

        send(.response(.openCodeHookDirective(directive)), to: pendingInteraction.clientID)
    }

    private func resolvePendingOpenCodeQuestion(
        sessionID: String,
        response: QuestionPromptResponse
    ) {
        guard let pendingInteraction = pendingOpenCodeInteractions.removeValue(forKey: sessionID) else {
            return
        }

        let answerText = response.rawAnswer ?? response.displaySummary
        let summary = answerText.isEmpty
            ? "Answered OpenCode's question."
            : "Answered: \(answerText)"

        emit(
            .activityUpdated(
                SessionActivityUpdated(
                    sessionID: sessionID,
                    summary: summary,
                    phase: .running,
                    timestamp: .now
                )
            )
        )

        send(
            .response(.openCodeHookDirective(.answer(text: answerText))),
            to: pendingInteraction.clientID
        )
    }

    /// Remembers which tool call has this input: PermissionRequest does not say.
    private func rememberClaudeToolContext(for payload: ClaudeHookPayload) {
        pendingClaudeToolContexts[payload.permissionCorrelationKey] = PendingClaudeToolContext(
            sessionID: payload.sessionID,
            toolUseID: payload.toolUseID,
            toolName: payload.toolName,
            toolInput: payload.toolInput
        )
    }

    /// kxisland: a PermissionRequest hook: a question for AskUserQuestion, else
    /// an approval. The hook waits until it is settled.
    private func enqueueClaudeRequest(for payload: ClaudeHookPayload, from clientID: UUID) {
        // kxisland: WorkBuddy documents no way to answer its questions from a
        // hook, and shows them only once the hook is over.
        if payload.resolvedAgentTool == .workbuddy, payload.toolName == "AskUserQuestion" {
            send(.response(.acknowledged), to: clientID)
            return
        }
        let toolUseID = claudeToolUseID(for: payload)
        let kind: PendingClaudeInteraction.Kind
        if let prompt = payload.questionPrompt {
            kind = .question(payload, prompt)
        } else {
            kind = .permission(payload, PermissionRequest(
                title: payload.permissionRequestTitle,
                summary: payload.permissionRequestSummary,
                affectedPath: payload.permissionAffectedPath,
                primaryActionTitle: "Allow Once",
                secondaryActionTitle: "Deny",
                toolName: payload.toolName,
                toolUseID: toolUseID,
                suggestedUpdates: payload.permissionSuggestions ?? []
            ))
        }
        enqueueClaudeInteraction(PendingClaudeInteraction(clientID: clientID, kind: kind, toolUseID: toolUseID))
    }

    private func ensureSessionExists(for payload: CodexHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(codexSessionStarted(for: payload))
    }

    private func codexSessionStarted(for payload: CodexHookPayload) -> AgentEvent {
        .sessionStarted(
            SessionStarted(
                sessionID: payload.sessionID,
                title: payload.sessionTitle,
                tool: .codex,
                origin: .live,
                summary: payload.implicitStartSummary,
                timestamp: .now,
                jumpTarget: payload.defaultJumpTarget,
                codexMetadata: payload.defaultCodexMetadata.isEmpty ? nil : payload.defaultCodexMetadata
            )
        )
    }

    private func synchronizeJumpTarget(for payload: CodexHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: payload.defaultJumpTarget,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func toolStarted(_ tool: RunningTool, sessionID: String) {
        toolEnded(key: tool.key, sessionID: sessionID)
        runningTools[sessionID, default: []].append(tool)
    }

    private func toolEnded(key: String, sessionID: String) {
        runningTools[sessionID]?.removeAll { $0.key == key }
        if runningTools[sessionID]?.isEmpty == true { runningTools[sessionID] = nil }
    }

    private func toolKey(for payload: CodexHookPayload) -> String {
        payload.toolUseID ?? "\(payload.toolName ?? "")|\(payload.commandText ?? "")"
    }

    private func toolKey(for payload: ClaudeHookPayload) -> String {
        claudeToolUseID(for: payload) ?? payload.permissionCorrelationKey
    }

    private func trackTools(for payload: CodexHookPayload) {
        switch payload.hookEventName {
        case .preToolUse:
            toolStarted(RunningTool(key: toolKey(for: payload), name: payload.toolName, preview: payload.commandPreview), sessionID: payload.sessionID)
        case .postToolUse:
            toolEnded(key: toolKey(for: payload), sessionID: payload.sessionID)
        case .userPromptSubmit, .stop:
            runningTools[payload.sessionID] = nil
        case .sessionStart, .permissionRequest:
            break
        }
    }

    private func trackTools(for payload: ClaudeHookPayload) {
        switch payload.hookEventName {
        case .preToolUse:
            toolStarted(RunningTool(key: toolKey(for: payload), name: payload.toolName, preview: payload.toolInputPreview), sessionID: payload.sessionID)
        case .postToolUseFailure where payload.isInterrupt == true:
            // An interrupt ends the turn, and with it every call.
            runningTools[payload.sessionID] = nil
        case .postToolUse, .postToolUseFailure, .permissionDenied:
            toolEnded(key: toolKey(for: payload), sessionID: payload.sessionID)
        case .userPromptSubmit, .stop, .stopFailure, .sessionEnd:
            runningTools[payload.sessionID] = nil
        case .sessionStart, .permissionRequest, .notification, .subagentStart, .subagentStop, .preCompact:
            break
        }
    }

    private func synchronizeCodexMetadata(for payload: CodexHookPayload) {
        trackTools(for: payload)
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let mergedMetadata = mergedCodexMetadata(
            existing: existingSession.codexMetadata,
            update: payload.defaultCodexMetadata,
            running: runningTools[payload.sessionID]?.last,
            hookEventName: payload.hookEventName
        )
        guard !mergedMetadata.isEmpty else {
            return
        }

        guard existingSession.codexMetadata != mergedMetadata else {
            return
        }

        emit(
            .sessionMetadataUpdated(
                SessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    codexMetadata: mergedMetadata,
                    timestamp: .now
                )
            )
        )
    }

    private func ensureClaudeSessionExists(for payload: ClaudeHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(claudeSessionStarted(for: payload))
    }

    private func claudeSessionStarted(for payload: ClaudeHookPayload) -> AgentEvent {
        .sessionStarted(
            SessionStarted(
                sessionID: payload.sessionID,
                title: payload.sessionTitle,
                tool: payload.resolvedAgentTool,
                origin: .live,
                initialPhase: .completed,
                summary: payload.implicitStartSummary,
                timestamp: .now,
                jumpTarget: payload.defaultJumpTarget,
                claudeMetadata: payload.defaultClaudeMetadata.isEmpty ? nil : payload.defaultClaudeMetadata,
                isRemote: payload.remote == true
            )
        )
    }

    /// Merges an incoming jumpTarget with the session's existing one so
    /// that expensive-to-resolve fields are not silently cleared by a
    /// later hook that failed to re-resolve them.
    ///
    /// Two fields fall into this category:
    ///
    /// 1. `terminalSessionID` — only SessionStart hooks actually query
    ///    Ghostty's focused-terminal locator (subsequent hooks leave it
    ///    nil to avoid stamping the wrong terminal if the user has
    ///    since switched tabs). Without preservation, every non-start
    ///    hook would overwrite a correctly-resolved session id with
    ///    nil. Preservation has been in place since the Ghostty jump
    ///    feature landed.
    ///
    /// 2. `warpPaneUUID` — resolved via a SQLite + process-tree walk
    ///    at hook time. Legitimate transient failures (pgrep race,
    ///    SQLite lock contention, Warp mid-startup) make the resolver
    ///    return nil. Without preservation, the first such transient
    ///    failure after a successful resolve would permanently drop
    ///    the mapping for the rest of the session, demoting precision
    ///    jump to bare activation until the NEXT lucky hook.
    ///
    /// Both are "resolved fields": the hook either succeeds at
    /// finding them or reports nil. nil does NOT mean "absence is the
    /// ground truth" — it means "this invocation could not determine
    /// the value, prefer the last known good one".
    static func mergeJumpTargetPreservingExistingResolvedFields(
        incoming: JumpTarget,
        existing: JumpTarget?
    ) -> JumpTarget {
        var merged = incoming
        if merged.terminalSessionID == nil,
           let existingID = existing?.terminalSessionID,
           !existingID.isEmpty {
            merged.terminalSessionID = existingID
        }
        if merged.warpPaneUUID == nil,
           let existingUUID = existing?.warpPaneUUID,
           !existingUUID.isEmpty {
            merged.warpPaneUUID = existingUUID
        }
        // kxisland: a WorkBuddy event that does not say its folder.
        if merged.workingDirectory == nil, let existing, let directory = existing.workingDirectory {
            merged.workingDirectory = directory
            merged.workspaceName = existing.workspaceName
        }
        return merged
    }

    private func synchronizeClaudeJumpTarget(for payload: ClaudeHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: payload.defaultJumpTarget,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        // kxisland: started by an event that does not say the folder (WorkBuddy's
        // SessionStart), a session is named by the first one that does.
        let isFolderNew = existingSession.jumpTarget?.workingDirectory == nil && !payload.cwd.isEmpty

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: jumpTarget,
                    title: isFolderNew ? payload.sessionTitle : nil,
                    timestamp: .now
                )
            )
        )
    }

    private func synchronizeClaudeMetadata(for payload: ClaudeHookPayload) {
        trackTools(for: payload)
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let mergedMetadata = mergedClaudeMetadata(
            existing: existingSession.claudeMetadata,
            update: payload.defaultClaudeMetadata,
            running: runningTools[payload.sessionID]?.last,
            hookEventName: payload.hookEventName
        )
        guard !mergedMetadata.isEmpty else {
            return
        }

        guard existingSession.claudeMetadata != mergedMetadata else {
            return
        }

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    claudeMetadata: mergedMetadata,
                    timestamp: .now
                )
            )
        )
    }

    private func mergedCodexMetadata(
        existing: CodexSessionMetadata?,
        update: CodexSessionMetadata,
        running: RunningTool?,
        hookEventName: CodexHookEventName
    ) -> CodexSessionMetadata {
        CodexSessionMetadata(
            transcriptPath: update.transcriptPath ?? existing?.transcriptPath,
            initialUserPrompt: existing?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: mergedCurrentTool(
                existing: existing?.currentTool,
                update: update.currentTool,
                running: running?.name,
                hookEventName: hookEventName
            ),
            currentCommandPreview: mergedCurrentCommandPreview(
                existing: existing?.currentCommandPreview,
                update: update.currentCommandPreview,
                running: running?.preview,
                hookEventName: hookEventName
            ),
            turnID: update.turnID ?? existing?.turnID
        )
    }

    private func mergedCurrentTool(
        existing: String?,
        update: String?,
        running: String?,
        hookEventName: CodexHookEventName
    ) -> String? {
        switch hookEventName {
        // kxisland: these name the tool as well, but it is over. Another may still run.
        case .userPromptSubmit, .postToolUse, .stop:
            return running
        case .sessionStart, .preToolUse, .permissionRequest:
            return update ?? existing
        }
    }

    private func mergedClaudeMetadata(
        existing: ClaudeSessionMetadata?,
        update: ClaudeSessionMetadata,
        running: RunningTool?,
        hookEventName: ClaudeHookEventName
    ) -> ClaudeSessionMetadata {
        ClaudeSessionMetadata(
            transcriptPath: update.transcriptPath ?? existing?.transcriptPath,
            initialUserPrompt: existing?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: mergedClaudeCurrentTool(
                existing: existing?.currentTool,
                update: update.currentTool,
                running: running?.name,
                hookEventName: hookEventName
            ),
            currentToolInputPreview: mergedClaudeCurrentToolInputPreview(
                existing: existing?.currentToolInputPreview,
                update: update.currentToolInputPreview,
                running: running?.preview,
                hookEventName: hookEventName
            ),
            model: update.model ?? existing?.model,
            startupSource: update.startupSource ?? existing?.startupSource,
            permissionMode: update.permissionMode ?? existing?.permissionMode,
            agentID: hookEventName.isSubagentLifecycle
                ? existing?.agentID
                : update.agentID ?? existing?.agentID,
            agentType: hookEventName.isSubagentLifecycle
                ? existing?.agentType
                : update.agentType ?? existing?.agentType,
            worktreeBranch: update.worktreeBranch ?? existing?.worktreeBranch,
            activeSubagents: existing?.activeSubagents ?? [],
            activeTasks: existing?.activeTasks ?? []
        )
    }

    private func addSubagent(_ subagent: ClaudeSubagentInfo, toSession sessionID: String) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return
        }

        metadata.activeSubagents.removeAll { $0.agentID == subagent.agentID }
        metadata.activeSubagents.append(subagent)

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )
    }

    private func removeSubagent(agentID: String, fromSession sessionID: String) {
        removeSubagents(agentIDs: [agentID], fromSession: sessionID)
    }

    private func removeSubagents(agentIDs: Set<String>, fromSession sessionID: String) {
        guard !agentIDs.isEmpty else { return }
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return
        }

        let previousCount = metadata.activeSubagents.count
        metadata.activeSubagents.removeAll { agentIDs.contains($0.agentID) }
        guard metadata.activeSubagents.count != previousCount else {
            return
        }

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )
    }

    private func reconcileCompletedClaudeSubagents(for payload: ClaudeHookPayload) {
        let notifications = readNewClaudeTaskNotifications(
            sessionID: payload.sessionID,
            transcriptPath: payload.transcriptPath
        )
        let completedAgentIDs = Set(notifications.compactMap(\.taskID))
        removeSubagents(agentIDs: completedAgentIDs, fromSession: payload.sessionID)
    }

    private func readNewClaudeTaskNotifications(
        sessionID: String,
        transcriptPath: String?
    ) -> [ClaudeTaskNotification] {
        guard let transcriptPath,
              !transcriptPath.isEmpty,
              let fileSize = fileSize(atPath: transcriptPath) else {
            return []
        }

        guard var cursor = claudeTranscriptCursors[sessionID],
              cursor.transcriptPath == transcriptPath else {
            claudeTranscriptCursors[sessionID] = ClaudeTranscriptCursor(
                transcriptPath: transcriptPath,
                readOffset: fileSize
            )
            return []
        }

        if fileSize < cursor.readOffset {
            cursor.readOffset = fileSize
            cursor.pendingLines.reset()
            claudeTranscriptCursors[sessionID] = cursor
            return []
        }

        guard fileSize > cursor.readOffset,
              let fileHandle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: transcriptPath)) else {
            return []
        }
        defer { try? fileHandle.close() }

        do {
            try fileHandle.seek(toOffset: cursor.readOffset)
        } catch {
            cursor.readOffset = fileSize
            cursor.pendingLines.reset()
            claudeTranscriptCursors[sessionID] = cursor
            return []
        }

        var bytesRead: UInt64 = 0
        var notifications: [ClaudeTaskNotification] = []
        while let chunk = try? fileHandle.read(upToCount: 64 * 1_024),
              !chunk.isEmpty {
            bytesRead += UInt64(chunk.count)
            // The hook waits for this: skip the JSON parse of lines without a notification.
            for line in cursor.pendingLines.append(chunk) where line.containsBytes(ClaudeTaskNotificationParser.marker) {
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    continue
                }
                notifications.append(
                    contentsOf: ClaudeTaskNotificationParser.terminalNotifications(in: object)
                )
            }
        }
        cursor.readOffset += bytesRead

        claudeTranscriptCursors[sessionID] = cursor
        return notifications
    }

    private func fileSize(atPath path: String) -> UInt64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else {
            return nil
        }
        return size.uint64Value
    }

    /// Removes subagents that have been inactive for too long.
    /// Called on each hook event from the parent session as a fallback
    /// in case `SubagentStop` was never received (e.g. hook connection dropped).
    private static let subagentStaleTimeout: TimeInterval = 3 * 60  // 3 minutes

    private func cleanUpStaleSubagents(forSession sessionID: String) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              !metadata.activeSubagents.isEmpty else {
            return
        }

        let now = Date.now
        let before = metadata.activeSubagents.count
        metadata.activeSubagents.removeAll { sub in
            guard let started = sub.startedAt else { return false }
            return now.timeIntervalSince(started) > Self.subagentStaleTimeout
        }

        guard metadata.activeSubagents.count != before else { return }

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )
    }

    /// Drops cached preToolUse/Agent/TaskCreate context for a session.
    ///
    /// Normal pre→post pairs self-clean at `postToolUse`. When Claude
    /// is interrupted between pre and post (Ctrl-C, crash, network drop)
    /// the entries would otherwise pin large `toolInput` payloads in
    /// memory until the app restarts. Called on `.stop` / `.stopFailure`
    /// / `.sessionEnd`, by which point any in-flight tool for this
    /// session is provably dead.
    private func dropPendingClaudeContexts(forSession sessionID: String) {
        pendingClaudeToolContexts = pendingClaudeToolContexts.filter { _, context in
            context.sessionID != sessionID
        }
        pendingTaskCreations = pendingTaskCreations.filter { _, pending in
            pending.sessionID != sessionID
        }
        pendingAgentDescriptions.removeValue(forKey: sessionID)
        phaseAfterCompaction.removeValue(forKey: sessionID)
    }

    struct PendingClaudeStateSnapshot: Sendable, Equatable {
        let toolContextCount: Int
        let agentDescriptionCount: Int
        let taskCreationCount: Int

        var totalCount: Int {
            toolContextCount + agentDescriptionCount + taskCreationCount
        }
    }

    /// Test-only accessor for verifying pending-context cleanup. Goes
    /// through the bridge's serial queue so the read is consistent.
    func pendingClaudeStateSnapshotForTests() -> PendingClaudeStateSnapshot {
        queue.sync {
            PendingClaudeStateSnapshot(
                toolContextCount: pendingClaudeToolContexts.count,
                agentDescriptionCount: pendingAgentDescriptions.count,
                taskCreationCount: pendingTaskCreations.count
            )
        }
    }

    /// Test-only accessor for the bridge's local session state after hook events.
    /// Reuses the `queueKey` guard from `stop()` so a caller already on the
    /// bridge queue reads directly instead of deadlocking in `queue.sync`.
    func sessionStateSnapshotForTests() -> SessionState {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return localState
        }
        return queue.sync { localState }
    }

    /// Clears all active subagents from the session.
    /// Called when the session's turn ends (`stop`, `stopFailure`, `sessionEnd`)
    /// to ensure no stale subagent indicators linger.
    private func clearAllActiveSubagents(fromSession sessionID: String) {
        claudeTranscriptCursors.removeValue(forKey: sessionID)
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              !metadata.activeSubagents.isEmpty else {
            return
        }

        metadata.activeSubagents.removeAll()

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )
    }

    /// Returns the temporary task ID if a task was created, nil otherwise.
    @discardableResult
    private func updateTask(
        from input: [String: ClaudeHookJSONValue],
        toolName: String,
        sessionID: String
    ) -> String? {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return nil
        }

        var createdID: String?

        if toolName == "TaskCreate" {
            guard case let .string(title) = input["subject"] ?? input["description"] else { return nil }
            let id = (input["id"]).flatMap { if case let .string(s) = $0 { s } else { nil } }
                ?? UUID().uuidString
            let statusStr = (input["status"]).flatMap { if case let .string(s) = $0 { s } else { nil } }
            let status = statusStr.flatMap { ClaudeTaskInfo.Status(rawValue: $0) } ?? .pending
            metadata.activeTasks.append(ClaudeTaskInfo(id: id, title: title, status: status))
            createdID = id
        } else if toolName == "TaskUpdate" {
            // Claude Code sends "taskId" (camelCase) in TaskUpdate tool_input
            let taskId: String? = (input["taskId"] ?? input["task_id"] ?? input["id"]).flatMap {
                if case let .string(s) = $0 { s } else { nil }
            }
            guard let taskId else { return nil }
            if let idx = metadata.activeTasks.firstIndex(where: { $0.id == taskId }) {
                if let statusStr = (input["status"]).flatMap({ if case let .string(s) = $0 { s } else { nil } }),
                   let status = ClaudeTaskInfo.Status(rawValue: statusStr) {
                    metadata.activeTasks[idx].status = status
                }
            }
        }

        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )

        return createdID
    }

    /// Replace a temporary task ID with the real ID from the TaskCreate tool response.
    private func replaceTaskID(
        sessionID: String,
        tempID: String,
        response: ClaudeHookJSONValue?
    ) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              let idx = metadata.activeTasks.firstIndex(where: { $0.id == tempID }) else {
            return
        }

        // Try to extract the real task ID from the tool response.
        // Actual response format: {"task": {"id": "7", "subject": "..."}}
        let realID: String? = {
            switch response {
            case let .object(obj):
                // Primary: nested under "task" object — {"task": {"id": "7"}}
                if case let .object(taskObj) = obj["task"],
                   let idVal = taskObj["id"] ?? taskObj["taskId"] {
                    if case let .string(s) = idVal { return s }
                    if case let .number(n) = idVal { return String(Int(n)) }
                }
                // Fallback: top-level "taskId", "task_id", "id"
                return (obj["taskId"] ?? obj["task_id"] ?? obj["id"]).flatMap {
                    if case let .string(s) = $0 { s } else { nil }
                }
            case let .string(s):
                // Fallback for string responses like "Task #7 created successfully"
                if let idRange = s.range(of: #"(?<=Task #)\S+"#, options: .regularExpression) {
                    return String(s[idRange])
                }
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            default:
                return nil
            }
        }()

        guard let realID, !realID.isEmpty else { return }

        metadata.activeTasks[idx].id = realID
        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(
                    sessionID: sessionID,
                    claudeMetadata: metadata,
                    timestamp: .now
                )
            )
        )
    }

    private func mergedClaudeCurrentTool(
        existing: String?,
        update: String?,
        running: String?,
        hookEventName: ClaudeHookEventName
    ) -> String? {
        switch hookEventName {
        // kxisland: these name the tool as well, but it is over. Another may still run.
        case .userPromptSubmit, .postToolUse, .postToolUseFailure, .permissionDenied, .stop, .stopFailure, .sessionEnd:
            return running
        case .sessionStart, .preToolUse, .permissionRequest, .notification, .subagentStart, .subagentStop, .preCompact:
            return update ?? existing
        }
    }

    private func mergedClaudeCurrentToolInputPreview(
        existing: String?,
        update: String?,
        running: String?,
        hookEventName: ClaudeHookEventName
    ) -> String? {
        switch hookEventName {
        // kxisland: these name the tool as well, but it is over. Another may still run.
        case .userPromptSubmit, .postToolUse, .postToolUseFailure, .permissionDenied, .stop, .stopFailure, .sessionEnd:
            return running
        case .sessionStart, .preToolUse, .permissionRequest, .notification, .subagentStart, .subagentStop, .preCompact:
            return update ?? existing
        }
    }

    private func mergedCurrentCommandPreview(
        existing: String?,
        update: String?,
        running: String?,
        hookEventName: CodexHookEventName
    ) -> String? {
        switch hookEventName {
        // kxisland: these name the tool as well, but it is over. Another may still run.
        case .userPromptSubmit, .postToolUse, .stop:
            return running
        case .sessionStart, .preToolUse, .permissionRequest:
            return update ?? existing
        }
    }

    private func resolvePendingApproval(sessionID: String, resolution: PermissionResolution) {
        guard let pendingApproval = pendingApprovals[sessionID]?.first else {
            return
        }
        let remaining = Array(pendingApprovals[sessionID, default: []].dropFirst())
        pendingApprovals[sessionID] = remaining.isEmpty ? nil : remaining
        // A denied call never runs, so nothing else says that it is over.
        if case .deny = resolution { toolEnded(key: toolKey(for: pendingApproval.payload), sessionID: sessionID) }

        let response: BridgeResponse
        switch (pendingApproval.hookEventName, resolution) {
        case (.preToolUse, .allowOnce):
            response = .acknowledged
        case let (.preToolUse, .deny(message, _)):
            response = .codexHookDirective(.deny(reason: message ?? "Permission denied in Open Island."))
        case (.permissionRequest, .allowOnce):
            response = .codexHookDirective(.permissionRequest(.allow))
        case let (.permissionRequest, .deny(message, _)):
            response = .codexHookDirective(
                .permissionRequest(.deny(message: message ?? "Permission denied in Open Island."))
            )
        case (.sessionStart, _), (.postToolUse, _), (.userPromptSubmit, _), (.stop, _):
            assertionFailure("Unexpected Codex hook waiting for permission.")
            response = .acknowledged
        }

        send(.response(response), to: pendingApproval.clientID)
    }

    private func resolvePendingClaudeInteraction(
        sessionID: String,
        resolution: PermissionResolution
    ) {
        guard let pendingInteraction = popClaudeInteraction(sessionID: sessionID) else {
            return
        }

        // A denied call never runs, so nothing else says that it is over.
        if case .deny = resolution { toolEnded(key: toolKey(for: pendingInteraction.payload), sessionID: sessionID) }

        let directive: ClaudeHookDirective
        let summary: String
        let phase: SessionPhase

        switch (pendingInteraction.kind, resolution) {
        case let (.permission(payload, _), .allowOnce(updatedInput, updatedPermissions)):
            // kxisland: WorkBuddy takes any input sent back as a rewritten one.
            let finalInput = updatedInput ?? (payload.resolvedAgentTool == .workbuddy ? nil : payload.toolInput)
            directive = .permissionRequest(
                .allow(updatedInput: finalInput, updatedPermissions: updatedPermissions)
            )
            summary = payload.toolName.map { "Permission approved for \($0)." } ?? "Permission approved."
            phase = .running

        case let (.permission, .deny(message, interrupt)):
            directive = .permissionRequest(
                .deny(message: message ?? "Permission denied in Open Island.", interrupt: interrupt)
            )
            summary = message ?? "Permission denied in Open Island."
            // Only a deny with interrupt ends the turn; otherwise Claude goes on.
            phase = interrupt ? .completed : .running

        case let (.question(payload, _), .allowOnce(updatedInput, updatedPermissions)):
            let finalInput = updatedInput ?? payload.toolInput
            directive = .permissionRequest(
                .allow(updatedInput: finalInput, updatedPermissions: updatedPermissions)
            )
            summary = "\(payload.resolvedAgentTool.displayName)'s questions were answered."
            phase = .running

        case let (.question(payload, _), .deny(message, interrupt)):
            let fallback = "Declined to answer \(payload.resolvedAgentTool.displayName)'s questions."
            directive = .permissionRequest(
                .deny(message: message ?? fallback, interrupt: interrupt)
            )
            summary = message ?? fallback
            phase = interrupt ? .completed : .running
        }

        emit(
            phase == .completed
                ? .sessionCompleted(
                    SessionCompleted(
                        sessionID: sessionID,
                        summary: summary,
                        timestamp: .now
                    )
                )
                : .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: sessionID,
                        summary: summary,
                        phase: phaseWithoutRequest(sessionID: sessionID),
                        timestamp: .now
                    )
                )
        )

        send(.response(.claudeHookDirective(directive)), to: pendingInteraction.clientID)
        presentPendingClaudeInteraction(sessionID: sessionID)
    }

    /// kxisland: takes the shown request off the session's queue.
    private func popClaudeInteraction(sessionID: String) -> PendingClaudeInteraction? {
        guard var waiting = pendingClaudeInteractions[sessionID], !waiting.isEmpty else { return nil }
        let first = waiting.removeFirst()
        pendingClaudeInteractions[sessionID] = waiting.isEmpty ? nil : waiting
        return first
    }

    private func resolvePendingClaudeQuestion(
        sessionID: String,
        response: QuestionPromptResponse
    ) {
        guard case let .question(payload, prompt)? = pendingClaudeInteractions[sessionID]?.first?.kind,
              let pendingInteraction = popClaudeInteraction(sessionID: sessionID) else {
            return
        }

        let updatedInput = mergedClaudeQuestionInput(
            payload: payload,
            prompt: prompt,
            response: response
        )
        let summary = response.displaySummary.isEmpty
            ? "Answered \(payload.resolvedAgentTool.displayName)'s questions."
            : "Answered: \(response.displaySummary)"

        emit(
            .activityUpdated(
                SessionActivityUpdated(
                    sessionID: sessionID,
                    summary: summary,
                    phase: phaseWithoutRequest(sessionID: sessionID),
                    timestamp: .now
                )
            )
        )

        send(
            .response(
                .claudeHookDirective(
                    .permissionRequest(.allow(updatedInput: updatedInput))
                )
            ),
            to: pendingInteraction.clientID
        )
        presentPendingClaudeInteraction(sessionID: sessionID)
    }

    private func claudeToolUseID(for payload: ClaudeHookPayload) -> String? {
        payload.toolUseID ?? pendingClaudeToolContexts[payload.permissionCorrelationKey]?.toolUseID
    }

    private func mergedClaudeQuestionInput(
        payload: ClaudeHookPayload,
        prompt: QuestionPrompt,
        response: QuestionPromptResponse
    ) -> ClaudeHookJSONValue {
        let fallbackQuestion = prompt.questions.first?.question

        var answers = response.answers
        if answers.isEmpty,
           let rawAnswer = response.rawAnswer,
           !rawAnswer.isEmpty,
           let fallbackQuestion {
            answers[fallbackQuestion] = rawAnswer
        }

        var annotationsObject: [String: ClaudeHookJSONValue] = [:]
        for key in response.annotations.keys.sorted() {
            guard let annotation = response.annotations[key] else {
                continue
            }

            var object: [String: ClaudeHookJSONValue] = [:]
            if let preview = annotation.preview, !preview.isEmpty {
                object["preview"] = .string(preview)
            }
            if let notes = annotation.notes, !notes.isEmpty {
                object["notes"] = .string(notes)
            }
            if !object.isEmpty {
                annotationsObject[key] = .object(object)
            }
        }

        guard case let .object(existingObject) = payload.toolInput else {
            return .object([
                "answers": .object(answers.mapValues { .string($0) }),
                "annotations": .object(annotationsObject),
            ])
        }

        var updatedObject = existingObject
        updatedObject["answers"] = .object(answers.mapValues { .string($0) })
        if !annotationsObject.isEmpty {
            updatedObject["annotations"] = .object(annotationsObject)
        }

        return .object(updatedObject)
    }

    private func emit(_ event: AgentEvent) {
        localState.apply(event)
        broadcast([.event(event)])
    }

    private func hasSession(id: String) -> Bool {
        localState.session(id: id) != nil || localState.session(id: id) != nil
    }

    private func send(_ envelope: BridgeEnvelope, to clientID: UUID) {
        guard let client = clients[clientID] else {
            return
        }

        do {
            let data = try BridgeCodec.encodeLine(envelope)
            try writeAll(data, to: client.fileDescriptor)
        } catch {
            removeClient(clientID)
        }
    }

    /// Observers only: a waiting hook has no use for events, and one that is
    /// suspended would fill its socket and hold up the bridge.
    private func broadcast(_ envelopes: [BridgeEnvelope]) {
        let clientIDs = clients.values.filter { $0.role == .observer }.map(\.id)

        for clientID in clientIDs {
            for envelope in envelopes {
                send(envelope, to: clientID)
            }
        }
    }

    private func removeClient(_ clientID: UUID) {
        guard let client = clients.removeValue(forKey: clientID) else {
            return
        }

        for sessionID in Array(pendingApprovals.keys) {
            guard pendingApprovals[sessionID]?.contains(where: { $0.clientID == clientID }) == true else { continue }
            removeCodexApprovals(sessionID: sessionID, summary: "Hook process disconnected.") { $0.clientID == clientID }
            presentPendingCodexApproval(sessionID: sessionID)
        }

        for sessionID in Array(pendingClaudeInteractions.keys)
        where removeClaudeInteractions(sessionID: sessionID, summary: "Hook process disconnected.", where: { $0.clientID == clientID }) {
            presentPendingClaudeInteraction(sessionID: sessionID)
        }

        let pendingOpenCodeSessionIDs = pendingOpenCodeInteractions.compactMap { entry -> String? in
            let (sessionID, pendingInteraction) = entry
            return pendingInteraction.clientID == clientID ? sessionID : nil
        }

        for sessionID in pendingOpenCodeSessionIDs {
            pendingOpenCodeInteractions.removeValue(forKey: sessionID)
            emit(
                .actionableStateResolved(
                    ActionableStateResolved(
                        sessionID: sessionID,
                        summary: "Plugin process disconnected.",
                        timestamp: .now
                    )
                )
            )
        }

        let pendingCursorSessionIDs = pendingCursorInteractions.compactMap { entry -> String? in
            let (sessionID, pendingInteraction) = entry
            return pendingInteraction.clientID == clientID ? sessionID : nil
        }

        for sessionID in pendingCursorSessionIDs {
            pendingCursorInteractions.removeValue(forKey: sessionID)
            emit(
                .actionableStateResolved(
                    ActionableStateResolved(
                        sessionID: sessionID,
                        summary: "Hook process disconnected.",
                        timestamp: .now
                    )
                )
            )
        }

        client.readSource.cancel()
    }
}

private extension ClaudeHookEventName {
    var isSubagentLifecycle: Bool {
        self == .subagentStart || self == .subagentStop
    }
}
