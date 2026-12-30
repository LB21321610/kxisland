import Foundation
import Testing
@testable import OpenIslandCore

/// kxisland: a session's current tool is the one that runs now. The events that
/// end a tool name it as well, and must not leave it behind: the notch tells
/// waiting for a command from thinking by it.
struct CurrentToolTests {
    @Test(arguments: [ClaudeHookEventName.postToolUse, .postToolUseFailure, .permissionDenied])
    func claudeToolIsOver(ending: ClaudeHookEventName) throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        func tool(after event: ClaudeHookEventName, _ command: String = "swift build") throws -> [String?] {
            _ = try BridgeCommandClient(socketURL: socketURL).send(.processClaudeHook(ClaudeHookPayload(
                cwd: "/tmp/worktree",
                hookEventName: event,
                sessionID: "claude-current-tool",
                transcriptPath: "/tmp/worktree/transcript.jsonl",
                toolName: "Bash",
                toolInput: .object(["command": .string(command)]),
                toolUseID: "tool-\(command)"
            )))
            let metadata = server.sessionStateSnapshotForTests().session(id: "claude-current-tool")?.claudeMetadata
            return [metadata?.currentTool, metadata?.currentToolInputPreview]
        }

        #expect(try tool(after: .preToolUse) == ["Bash", "swift build"])
        #expect(try tool(after: ending) == [nil, nil])
        #expect(try tool(after: .preToolUse, "swift test") == ["Bash", "swift test"])
    }

    @Test
    func claudeToolsInParallel() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        func tool(after event: ClaudeHookEventName, _ name: String? = nil, interrupt: Bool? = nil) throws -> String? {
            _ = try BridgeCommandClient(socketURL: socketURL).send(.processClaudeHook(ClaudeHookPayload(
                cwd: "/tmp/worktree",
                hookEventName: event,
                sessionID: "claude-parallel",
                transcriptPath: "/tmp/worktree/transcript.jsonl",
                toolName: name,
                toolUseID: name.map { "tool-\($0)" },
                isInterrupt: interrupt
            )))
            return server.sessionStateSnapshotForTests().session(id: "claude-parallel")?.claudeMetadata?.currentTool
        }

        #expect(try tool(after: .preToolUse, "Bash") == "Bash")
        #expect(try tool(after: .preToolUse, "Read") == "Read")
        #expect(try tool(after: .postToolUse, "Read") == "Bash")
        #expect(try tool(after: .postToolUse, "Bash") == nil)
        // An interrupt ends all of them.
        #expect(try tool(after: .preToolUse, "Bash") == "Bash")
        #expect(try tool(after: .preToolUse, "Read") == "Read")
        #expect(try tool(after: .postToolUseFailure, "Read", interrupt: true) == nil)
        // Broken off without a word: the next prompt starts afresh.
        #expect(try tool(after: .preToolUse, "Bash") == "Bash")
        #expect(try tool(after: .userPromptSubmit) == nil)
        #expect(try tool(after: .preToolUse, "Read") == "Read")
        #expect(try tool(after: .postToolUse, "Read") == nil)
    }

    @Test
    func codexToolIsOver() throws {
        let socketURL = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        _ = try BridgeCommandClient(socketURL: socketURL).send(.processCodexHook(CodexHookPayload(
            cwd: "/tmp/worktree",
            hookEventName: .postToolUse,
            model: "gpt-5-codex",
            permissionMode: .default,
            sessionID: "codex-current-tool",
            transcriptPath: "/tmp/worktree/rollout.jsonl",
            toolName: "Bash",
            toolUseID: "tool-1"
        )))
        let session = try #require(server.sessionStateSnapshotForTests().session(id: "codex-current-tool"))
        #expect(session.currentToolName == nil)
    }
}
