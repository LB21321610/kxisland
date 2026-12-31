import Darwin
import Foundation
import Testing
@testable import OpenIslandCore

/// kxisland: requests that wait for the user, across parallel tool calls,
/// subagents, reconnects and hooks that stop reading.
struct ApprovalQueueTests {
    /// What an observer (the app) sees, folded into a `SessionState`.
    private final class Observer: @unchecked Sendable {
        private let client: LocalBridgeClient
        private let lock = NSLock()
        private var folded = SessionState()
        private var completed = 0
        private var seen: [AgentSession] = []
        private var task: Task<Void, Never>?

        init(_ socketURL: URL) async throws {
            client = LocalBridgeClient(socketURL: socketURL)
            let stream = try client.connect()
            task = Task { [weak self] in
                do { for try await event in stream { self?.apply(event) } } catch {}
            }
            try await client.send(.registerClient(role: .observer))
        }

        deinit {
            task?.cancel()
            client.disconnect()
        }

        private func apply(_ event: AgentEvent) {
            lock.withLock {
                folded.apply(event)
                if case .sessionCompleted = event { completed += 1 }
                seen += folded.sessions.filter { $0.id == "s" }
            }
        }

        var state: SessionState { lock.withLock { folded } }
        var completions: Int { lock.withLock { completed } }
        /// Session "s" after every event so far.
        var history: [AgentSession] { lock.withLock { seen } }

        func disconnect() { client.disconnect() }

        /// Answers like the app: its own state first, then the bridge.
        func resolve(_ server: BridgeServer, _ id: String, _ requestID: UUID, _ resolution: PermissionResolution = .allowOnce()) {
            lock.withLock {
                if folded.session(id: id)?.permissionRequest?.id == requestID {
                    folded.resolvePermission(sessionID: id, resolution: resolution)
                }
            }
            server.resolvePermission(sessionID: id, requestID: requestID, resolution: resolution)
        }

        /// The session once `condition` holds, or a failed test after 5 s.
        @discardableResult
        func wait(_ id: String, _ condition: (AgentSession) -> Bool) async throws -> AgentSession {
            for _ in 0..<500 {
                if let session = state.session(id: id), condition(session) { return session }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Timed out; last state \(String(describing: state.session(id: id)))")
            throw CancellationError()
        }

        func waitForCommand(_ id: String, _ command: String) async throws -> UUID {
            let session = try await wait(id) { $0.permissionRequest?.affectedPath == command }
            return try #require(session.permissionRequest?.id)
        }
    }

    private func withServer(_ body: (BridgeServer, URL) async throws -> Void) async throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }
        try await body(server, socketURL)
    }

    /// A hook process: connected until it gets its answer.
    private func hook(_ command: BridgeCommand, _ socketURL: URL) -> Task<BridgeResponse?, Error> {
        Task {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(with: Result { try BridgeCommandClient(socketURL: socketURL).send(command, timeout: 10) })
                }
            }
        }
    }

    private func claude(
        _ event: ClaudeHookEventName, _ command: String? = nil, id: String = "s", agent: String? = nil, use: String? = nil
    ) -> BridgeCommand {
        .processClaudeHook(ClaudeHookPayload(
            cwd: "/tmp/worktree", hookEventName: event, sessionID: id, agentID: agent,
            toolName: command == nil ? nil : "Bash",
            toolInput: command.map { .object(["command": .string($0)]) },
            toolUseID: use
        ))
    }

    private func codex(
        _ event: CodexHookEventName, _ command: String? = nil, id: String = "s", turn: String? = nil, agent: String? = nil,
        log: String? = nil
    ) -> BridgeCommand {
        .processCodexHook(CodexHookPayload(
            cwd: "/tmp/worktree", hookEventName: event, model: "gpt-5-codex", permissionMode: .default,
            sessionID: id, agentID: agent, transcriptPath: log, turnID: turn, toolName: command == nil ? nil : "Bash",
            toolInput: command.map { CodexHookToolInput(command: $0) }
        ))
    }

    private func isAllowed(_ response: BridgeResponse?) -> Bool {
        if case .claudeHookDirective(.permissionRequest(.allow)) = response { return true }
        return response == .codexHookDirective(.permissionRequest(.allow))
    }

    // MARK: Parallel calls

    @Test
    func anotherToolFinishingLeavesTheWaitingRequest() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.preToolUse, "curl x", use: "waits"), url).value
            let waiting = hook(claude(.permissionRequest, "curl x"), url)
            let id = try await observer.waitForCommand("s", "curl x")

            _ = try await hook(claude(.postToolUse, "ls", use: "other"), url).value
            _ = try await hook(claude(.postToolUseFailure, "cat", use: "third"), url).value
            #expect(observer.state.session(id: "s")?.permissionRequest?.id == id)

            observer.resolve(server, "s", id)
            #expect(isAllowed(try await waiting.value))
        }
    }

    @Test
    func finishingTheWaitingToolElsewhereReleasesItsHook() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.preToolUse, "curl x", use: "waits"), url).value
            let waiting = hook(claude(.permissionRequest, "curl x"), url)
            _ = try await observer.waitForCommand("s", "curl x")
            _ = try await hook(claude(.postToolUse, "curl x", use: "waits"), url).value
            #expect(try await waiting.value == .acknowledged)
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .running }
        }
    }

    @Test(arguments: [false, true])
    func parallelRequestsAreShownOneAfterTheOther(isCodex: Bool) async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            func request(_ command: String) -> BridgeCommand {
                isCodex ? codex(.permissionRequest, command) : claude(.permissionRequest, command)
            }
            let first = hook(request("echo A"), url)
            let firstID = try await observer.waitForCommand("s", "echo A")
            let second = hook(request("echo B"), url)
            try await Task.sleep(for: .milliseconds(100))
            #expect(observer.state.session(id: "s")?.permissionRequest?.id == firstID)

            observer.resolve(server, "s", firstID)
            #expect(isAllowed(try await first.value))
            let secondID = try await observer.waitForCommand("s", "echo B")
            // A second click on the first card must not reach the second request.
            server.resolvePermission(sessionID: "s", requestID: firstID, resolution: .deny(message: "stale"))
            observer.resolve(server, "s", secondID)
            #expect(isAllowed(try await second.value))
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .running }
        }
    }

    @Test
    func handingBackToCodexShowsTheNextRequest() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            let first = hook(codex(.permissionRequest, "echo A"), url)
            let firstID = try await observer.waitForCommand("s", "echo A")
            let second = hook(codex(.permissionRequest, "echo B"), url)
            try await Task.sleep(for: .milliseconds(100))
            server.releaseCodexApproval(sessionID: "s", requestID: firstID)
            server.releaseCodexApproval(sessionID: "s", requestID: firstID)
            #expect(try await first.value == .acknowledged)
            let secondID = try await observer.waitForCommand("s", "echo B")
            observer.resolve(server, "s", secondID)
            #expect(isAllowed(try await second.value))
        }
    }

    /// WorkBuddy, like Codex, asks by itself only once its hook is over.
    @Test
    func handingBackToWorkBuddyShowsTheNextRequest() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            let first = hook(workBuddy("Bash", ["command": .string("echo A")]), url)
            let firstID = try await observer.waitForCommand("s", "echo A")
            #expect(observer.state.session(id: "s")?.tool == .workbuddy)
            let second = hook(workBuddy("Bash", ["command": .string("echo B")]), url)
            try await Task.sleep(for: .milliseconds(100))
            server.releaseClaudeRequest(sessionID: "s", requestID: firstID)
            server.releaseClaudeRequest(sessionID: "s", requestID: firstID)
            #expect(try await first.value == .acknowledged)
            let secondID = try await observer.waitForCommand("s", "echo B")
            observer.resolve(server, "s", secondID)
            // Any input sent back counts as rewritten: none is.
            #expect(try await second.value == .claudeHookDirective(.permissionRequest(.allow())))
        }
    }

    @Test
    func workBuddyAsksItsQuestionsItself() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            let question = hook(workBuddy("AskUserQuestion", ["questions": .array([.object([
                "question": .string("Which?"), "header": .string("Pick"), "multiSelect": .boolean(false),
                "options": .array([.object(["label": .string("A"), "description": .string("")])]),
            ])])]), url)
            #expect(try await question.value == .acknowledged)
            try await observer.wait("s") { $0.questionPrompt == nil && $0.permissionRequest == nil }
        }
    }

    /// An event that does not say the folder must not lose the known one.
    @Test
    func workBuddyKeepsItsFolder() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            func send(_ event: ClaudeHookEventName, _ cwd: String) async throws {
                var payload = ClaudeHookPayload(cwd: cwd, hookEventName: event, sessionID: "s")
                payload.hookSource = "workbuddy"
                _ = try await hook(.processClaudeHook(payload), url).value
            }
            func isKnown(_ session: AgentSession) -> Bool {
                session.title == "WorkBuddy · project" && session.jumpTarget?.workingDirectory == "/tmp/project"
                    && session.jumpTarget?.workspaceName == "project"
            }
            try await send(.userPromptSubmit, "/tmp/project")
            try await send(.stop, "")
            #expect(isKnown(try await observer.wait("s") { $0.phase == .completed }))
            try await send(.sessionStart, "")
            #expect(isKnown(try await observer.wait("s") { $0.summary.hasPrefix("Started") }))
        }
    }

    /// Its SessionStart, the first event, does not say the folder; the prompt after it does.
    @Test
    func workBuddyIsNamedOnceItsFolderIsKnown() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            func send(_ event: ClaudeHookEventName, _ cwd: String) async throws {
                var payload = ClaudeHookPayload(cwd: cwd, hookEventName: event, sessionID: "s")
                payload.hookSource = "workbuddy"
                _ = try await hook(.processClaudeHook(payload), url).value
            }
            try await send(.sessionStart, "")
            #expect(try await observer.wait("s") { _ in true }.title == "WorkBuddy · Workspace")
            try await send(.userPromptSubmit, "/tmp/project")
            let session = try await observer.wait("s") { $0.phase == .running }
            #expect(session.title == "WorkBuddy · project")
            #expect(session.jumpTarget?.workspaceName == "project")
            // Named once: moving to another folder does not rename a task.
            try await send(.preToolUse, "/tmp/project/sub")
            #expect(try await observer.wait("s") { $0.jumpTarget?.workingDirectory == "/tmp/project/sub" }.title == "WorkBuddy · project")
        }
    }

    private func workBuddy(_ tool: String, _ input: [String: ClaudeHookJSONValue]) -> BridgeCommand {
        var payload = ClaudeHookPayload(
            cwd: "/tmp/worktree", hookEventName: .permissionRequest, sessionID: "s", toolName: tool, toolInput: .object(input)
        )
        payload.hookSource = "workbuddy"
        return .processClaudeHook(payload)
    }

    @Test(arguments: [false, true])
    func theEndOfTheTurnReleasesEveryRequest(isCodex: Bool) async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            let hooks = ["echo A", "echo B"].map {
                hook(isCodex ? codex(.permissionRequest, $0) : claude(.permissionRequest, $0), url)
            }
            try await observer.wait("s") { $0.permissionRequest != nil }
            try await Task.sleep(for: .milliseconds(100))
            _ = try await hook(isCodex ? codex(.stop) : claude(.stop), url).value
            for hook in hooks { #expect(try await hook.value == .acknowledged) }
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .completed }
        }
    }

    /// Codex runs no Stop hook for an interrupted turn, and the next may already wait.
    @Test
    func anInterruptedCodexTurnReleasesOnlyItsOwnRequests() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(codex(.userPromptSubmit, turn: "A"), url).value
            let old = hook(codex(.permissionRequest, "echo A", turn: "A"), url)
            _ = try await observer.waitForCommand("s", "echo A")
            _ = try await hook(codex(.userPromptSubmit, turn: "B"), url).value
            let new = hook(codex(.permissionRequest, "echo B", turn: "B"), url)
            try await Task.sleep(for: .milliseconds(100))

            server.endCodexTurn(sessionID: "s", turnID: "A")
            #expect(try await old.value == .acknowledged)
            let id = try await observer.waitForCommand("s", "echo B")

            // Told of A once more: B still waits.
            server.endCodexTurn(sessionID: "s", turnID: "A")
            try await Task.sleep(for: .milliseconds(100))
            #expect(observer.state.session(id: "s")?.permissionRequest?.id == id)
            observer.resolve(server, "s", id)
            #expect(isAllowed(try await new.value))
        }
    }

    @Test
    func theCurrentCodexTurnIsTheOneOfTheLastPrompt() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            _ = try await hook(codex(.userPromptSubmit, turn: "A"), url).value
            try await observer.wait("s") { $0.codexMetadata?.turnID == "A" }
            _ = try await hook(codex(.userPromptSubmit, turn: "B"), url).value
            // A subagent shares the session but has turns of its own.
            _ = try await hook(codex(.userPromptSubmit, turn: "sub", agent: "agent-1"), url).value
            _ = try await hook(codex(.postToolUse, "ls", turn: "sub", agent: "agent-1"), url).value
            _ = try await hook(codex(.stop, id: "marker"), url).value
            try await observer.wait("marker") { $0.phase == .completed }

            let metadata = try #require(observer.state.session(id: "s")?.codexMetadata)
            #expect(metadata.turnID == "B")
            #expect(metadata.mayBeInTurn("B"))
            #expect(!metadata.mayBeInTurn("A"))
            #expect(metadata.mayBeInTurn(nil))
            #expect(CodexSessionMetadata().mayBeInTurn("A"))
        }
    }

    /// Not every turn starts with a prompt: Codex goes on by itself, for example when a subagent reports.
    @Test
    func aCodexRequestAlsoTellsWhichTurnItIs() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(codex(.userPromptSubmit, turn: "A"), url).value
            _ = try await hook(codex(.stop, turn: "A"), url).value
            let waiting = hook(codex(.permissionRequest, "make", turn: "B"), url)
            let id = try await observer.waitForCommand("s", "make")
            #expect(observer.state.session(id: "s")?.codexMetadata?.turnID == "B")
            observer.resolve(server, "s", id)
            #expect(isAllowed(try await waiting.value))
        }
    }

    // MARK: Subagents

    /// Its hooks name its own log and turn; the session is the main agent's.
    @Test
    func aCodexSubagentLeavesLogAndTurnOfTheSessionAlone() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(codex(.userPromptSubmit, turn: "A", log: "/tmp/main.jsonl"), url).value
            let waiting = hook(codex(.permissionRequest, "make", turn: "sub", agent: "agent-1", log: "/tmp/sub.jsonl"), url)
            let id = try await observer.waitForCommand("s", "make")
            let session = try #require(observer.state.session(id: "s"))
            #expect(session.codexMetadata?.transcriptPath == "/tmp/main.jsonl")
            #expect(session.codexMetadata?.turnID == "A")
            #expect(session.permissionRequest?.agentID == "agent-1")
            observer.resolve(server, "s", id)
            #expect(isAllowed(try await waiting.value))

            let own = hook(codex(.permissionRequest, "ls", turn: "A", log: "/tmp/main.jsonl"), url)
            let ownID = try await observer.waitForCommand("s", "ls")
            #expect(observer.state.session(id: "s")?.permissionRequest?.agentID == nil)
            observer.resolve(server, "s", ownID)
            #expect(isAllowed(try await own.value))
        }
    }

    @Test
    func subagentRequestIsShownAndOutlivesTheParentsTurn() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.userPromptSubmit), url).value
            let waiting = hook(claude(.permissionRequest, "make", agent: "agent-1"), url)
            let id = try await observer.waitForCommand("s", "make")
            // The parent's own calls and the end of its turn do not settle it.
            _ = try await hook(claude(.postToolUse, "make"), url).value
            _ = try await hook(claude(.stop), url).value
            while observer.completions == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(try await observer.waitForCommand("s", "make") == id)

            observer.resolve(server, "s", id)
            #expect(isAllowed(try await waiting.value))
        }
    }

    @Test
    func subagentToolEventsAreStillNotSessionActivity() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.stop), url).value
            _ = try await hook(claude(.preToolUse, "ls", agent: "agent-1", use: "u"), url).value
            _ = try await hook(claude(.postToolUse, "ls", agent: "agent-1", use: "u"), url).value
            _ = try await hook(claude(.stop, id: "marker"), url).value
            try await observer.wait("marker") { $0.phase == .completed }
            #expect(observer.state.session(id: "s")?.phase == .completed)
        }
    }

    /// A subagent's request does not end with the main agent's turn, and the
    /// session is not at work again because it is answered.
    @Test(arguments: [false, true], [PermissionResolution.allowOnce(), .deny(message: "no")])
    func answeringASubagentAfterTheTurnLeavesTheSessionFinished(isCodex: Bool, resolution: PermissionResolution) async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            func send(_ event: String) async throws {
                let command = switch event {
                case "prompt": isCodex ? codex(.userPromptSubmit, turn: "A") : claude(.userPromptSubmit)
                default: isCodex ? codex(.stop, turn: "A") : claude(.stop)
                }
                _ = try await hook(command, url).value
            }
            func request(_ command: String, _ agent: String?) -> Task<BridgeResponse?, Error> {
                hook(isCodex ? codex(.permissionRequest, command, turn: agent ?? "A", agent: agent)
                    : claude(.permissionRequest, command, agent: agent), url)
            }
            try await send("prompt")
            let waiting = request("make", "agent-1")
            let id = try await observer.waitForCommand("s", "make")
            let own = request("ls", nil)
            try await Task.sleep(for: .milliseconds(100))
            try await send("stop")
            // The main agent's own request is over, the subagent's is not.
            #expect(try await own.value == .acknowledged)
            while observer.completions == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(try await observer.waitForCommand("s", "make") == id)

            observer.resolve(server, "s", id, resolution)
            let answer = try await waiting.value
            #expect(answer != .acknowledged)
            #expect(isAllowed(answer) == resolution.isApproved)
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .completed }
            if !isCodex {
                _ = try await hook(.processClaudeHook(ClaudeHookPayload(
                    cwd: "/tmp/worktree", hookEventName: .subagentStop, sessionID: "s", agentID: "agent-1"
                )), url).value
            }
            _ = try await hook(claude(.stop, id: "marker"), url).value
            // The session finished once, then the marker.
            while observer.completions < 2 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(observer.state.session(id: "marker")?.phase == .completed)
            #expect(observer.state.session(id: "s")?.phase == .completed)
            #expect(observer.completions == 2)

            // The next turn is at work again, also after a subagent's request.
            try await send("prompt")
            let next = request("make 2", "agent-2")
            observer.resolve(server, "s", try await observer.waitForCommand("s", "make 2"))
            #expect(isAllowed(try await next.value))
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .running }
        }
    }

    /// Its hook goes away without an answer: the subagent was stopped, or answered in the terminal.
    @Test
    func aSubagentThatGoesAwayAfterTheTurnLeavesTheSessionFinished() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.userPromptSubmit), url).value
            _ = try await hook(claude(.stop), url).value
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            try withUnixSocketAddress(path: url.path) { address, length in
                #expect(connect(fd, address, length) == 0)
            }
            try writeAll(try BridgeCodec.encodeLine(.command(claude(.permissionRequest, "make", agent: "agent-1"))), to: fd)
            _ = try await observer.waitForCommand("s", "make")
            close(fd)
            try await observer.wait("s") { $0.permissionRequest == nil }
            #expect(observer.state.session(id: "s")?.phase == .completed)
        }
    }

    /// The card stays as it is: taken away for a moment, it would lose what is
    /// typed in it and its place among the waiting ones.
    @Test(arguments: [ClaudeHookEventName.stop, .stopFailure, .postToolUseFailure])
    func theEndOfTheTurnLeavesTheSubagentsCardInPlace(ending: ClaudeHookEventName) async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            _ = try await hook(claude(.userPromptSubmit), url).value
            let waiting = hook(claude(.permissionRequest, "make", agent: "agent-1"), url)
            let id = try await observer.waitForCommand("s", "make")
            let shown = try #require(observer.state.session(id: "s")?.attentionSince)
            let before = observer.history.count

            _ = try await hook(.processClaudeHook(ClaudeHookPayload(
                cwd: "/tmp/worktree", hookEventName: ending, sessionID: "s", isInterrupt: ending == .postToolUseFailure ? true : nil
            )), url).value
            _ = try await hook(claude(.stop, id: "marker"), url).value
            try await observer.wait("marker") { $0.phase == .completed }

            let since = observer.history.dropFirst(before)
            #expect(!since.isEmpty)
            #expect(since.allSatisfy { $0.permissionRequest?.id == id && $0.phase == .waitingForApproval && $0.attentionSince == shown })
            observer.resolve(server, "s", id)
            #expect(isAllowed(try await waiting.value))
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .completed }
        }
    }

    // MARK: Answers name their request

    /// Over the socket too: the queue has moved on when the click arrives.
    @Test
    func aSocketAnswerDoesNotReachTheNextRequest() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            let first = hook(claude(.permissionRequest, "ls"), url)
            let firstID = try await observer.waitForCommand("s", "ls")
            let second = hook(claude(.permissionRequest, "rm -rf build"), url)
            try await Task.sleep(for: .milliseconds(100))
            server.releaseClaudeRequest(sessionID: "s", requestID: firstID)
            #expect(try await first.value == .acknowledged)
            let secondID = try await observer.waitForCommand("s", "rm -rf build")

            let late = BridgeCommand.resolvePermission(sessionID: "s", requestID: firstID, resolution: .allowOnce())
            #expect(try await hook(late, url).value == .acknowledged)
            let answer = BridgeCommand.resolvePermission(sessionID: "s", requestID: secondID, resolution: .deny(message: "no"))
            #expect(try await hook(answer, url).value == .acknowledged)
            #expect(try await second.value == .claudeHookDirective(.permissionRequest(.deny(message: "no"))))
        }
    }

    @Test
    func anAnswerToAnotherOpenCodeRequestIsIgnored() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            let waiting = hook(.processOpenCodeHook(OpenCodeHookPayload(
                hookEventName: .permissionRequest, sessionID: "s", cwd: "/tmp/worktree", toolName: "Bash", toolInput: "make"
            )), url)
            let id = try await observer.waitForCommand("s", "make")
            server.resolvePermission(sessionID: "s", requestID: UUID(), resolution: .allowOnce())
            observer.resolve(server, "s", id, .deny(message: "no"))
            #expect(try await waiting.value == .openCodeHookDirective(.deny(reason: "no")))
        }
    }

    // MARK: Codex refusal

    @Test
    func refusingACodexRequestKeepsTheTurnRunning() async throws {
        try await withServer { server, url in
            let observer = try await Observer(url)
            let waiting = hook(codex(.permissionRequest, "rm x"), url)
            let id = try await observer.waitForCommand("s", "rm x")
            observer.resolve(server, "s", id, .deny(message: "no"))
            #expect(try await waiting.value == .codexHookDirective(.permissionRequest(.deny(message: "no"))))
            try await observer.wait("s") { $0.permissionRequest == nil && $0.phase == .running }
            #expect(observer.completions == 0)
            _ = try await hook(codex(.stop), url).value
            try await observer.wait("s") { $0.phase == .completed }
            #expect(observer.completions == 1)
        }
    }

    // MARK: Connections

    @Test
    func anObserverThatReconnectsSeesWaitingRequests() async throws {
        try await withServer { server, url in
            let first = try await Observer(url)
            first.disconnect()
            let claudeHook = hook(claude(.permissionRequest, "make", id: "c"), url)
            let codexHook = hook(codex(.permissionRequest, "make", id: "x"), url)
            try await Task.sleep(for: .milliseconds(200))
            // The app pushes what it knows, which lacks both sessions.
            server.updateStateSnapshot(SessionState())

            let second = try await Observer(url)
            let claudeID = try await second.waitForCommand("c", "make")
            let codexID = try await second.waitForCommand("x", "make")
            #expect(second.state.session(id: "x")?.tool == .codex)
            second.resolve(server, "c", claudeID)
            second.resolve(server, "x", codexID)
            #expect(isAllowed(try await claudeHook.value))
            #expect(isAllowed(try await codexHook.value))
        }
    }

    @Test
    func aHookThatStopsReadingDoesNotHoldUpTheBridge() async throws {
        try await withServer { _, url in
            let observer = try await Observer(url)
            // Sends its request, then never reads (like a suspended process).
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(fd) }
            try withUnixSocketAddress(path: url.path) { address, length in
                #expect(connect(fd, address, length) == 0)
            }
            try writeAll(try BridgeCodec.encodeLine(.command(claude(.permissionRequest, "make", id: "stuck"))), to: fd)
            _ = try await observer.waitForCommand("stuck", "make")

            let started = ContinuousClock.now
            for index in 0..<60 {
                _ = try await hook(claude(.postToolUse, "echo \(index) " + String(repeating: "x", count: 400)), url).value
            }
            #expect(started.duration(to: .now) < .seconds(5))
        }
    }

    @Test
    func writingToASocketNobodyReadsGivesUp() throws {
        var fds: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer { fds.forEach { close($0) } }
        try makeSocketNonBlocking(fds[0])
        #expect(throws: BridgeTransportError.self) {
            try writeAll(Data(count: 1 << 20), to: fds[0], stallTimeout: 0.2)
        }
    }

    // MARK: What is shown

    @Test
    func claudeCardShowsTheWholeCommandAndEveryParameter() {
        let command = "echo " + String(repeating: "a", count: 300) + "\nrm -rf build"
        func details(_ tool: String, _ input: ClaudeHookJSONValue?) -> String {
            ClaudeHookPayload(cwd: "/tmp/w", hookEventName: .permissionRequest, sessionID: "s", toolName: tool, toolInput: input)
                .permissionAffectedPath
        }
        #expect(details("Bash", .object(["command": .string(command), "description": .string("Say a")])) == command)
        #expect(details("Bash", .object(["command": .string("ls"), "dangerouslyDisableSandbox": .boolean(true)]))
            == "ls\ndangerouslyDisableSandbox: true")
        #expect(details("Edit", .object(["file_path": .string("/a.txt"), "old_string": .string("x"), "new_string": .string("y\nz")]))
            == "/a.txt\nnew_string:\ny\nz\nold_string: x")
        #expect(details("mcp__db__delete", .object(["ids": .array([.number(1), .number(2)])])) == "ids: [1,2]")
        #expect(details("Tool", nil) == "/tmp/w")
        let long = details("Write", .object(["file_path": .string("/a"), "content": .string(String(repeating: "b", count: 30_000))]))
        #expect(long.hasPrefix("/a\ncontent: bbb"))
        #expect(long.hasSuffix("… (+10012)"))
    }

    @Test
    func codexCardShowsParametersOfToolsWithoutACommand() throws {
        func details(_ input: String) throws -> String {
            let json = #"{"cwd":"/tmp","hook_event_name":"PermissionRequest","model":"m","session_id":"s","tool_name":"mcp__db__delete","tool_input":\#(input)}"#
            return try JSONDecoder().decode(CodexHookPayload.self, from: Data(json.utf8)).permissionRequestAffectedPath
        }
        #expect(try details(#"{"table":"users","id":7}"#) == "id: 7\ntable: users")
        #expect(try details(#"{"command":"ls\nrm x","description":"List"}"#) == "ls\nrm x")
        #expect(try details("{}") == "mcp__db__delete")
    }

    @Test
    func laterEventsDoNotMoveWhenARequestStartedWaiting() {
        let start = Date(timeIntervalSince1970: 1_000)
        let request = PermissionRequest(title: "t", summary: "s", affectedPath: "p")
        var state = SessionState(sessions: [
            AgentSession(id: "s", title: "s", tool: .claudeCode, phase: .running, summary: "", updatedAt: start),
        ])
        state.apply(.permissionRequested(PermissionRequested(sessionID: "s", request: request, timestamp: start)))
        state.apply(.activityUpdated(SessionActivityUpdated(sessionID: "s", summary: "n", phase: .waitingForApproval, timestamp: start + 6)))
        state.apply(.permissionRequested(PermissionRequested(sessionID: "s", request: request, timestamp: start + 9)))
        #expect(state.session(id: "s")?.updatedAt == start + 9)
        #expect(state.session(id: "s")?.attentionSince == start)
    }

    // MARK: Installed or not

    @Test
    func foreignCodexHooksDoNotCountAsInstalled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kx-codex-status-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let hooks = root.appendingPathComponent("hooks.json")
        try Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/bin/true"}]}]}}"#.utf8).write(to: hooks)
        let manager = CodexHookInstallationManager(
            codexDirectory: root,
            managedHooksBinaryURL: root.appendingPathComponent("bin/OpenIslandHooks"),
            featureKeyProvider: { .current }
        )
        #expect(try manager.status().managedHooksPresent == false)
    }
}
