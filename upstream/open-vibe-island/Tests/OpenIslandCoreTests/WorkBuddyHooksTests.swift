import Foundation
import Testing
@testable import OpenIslandCore

/// kxisland: what WorkBuddy's documentation shows of its hook input, and its settings file.
struct WorkBuddyHooksTests {
    private func decode(_ json: String, environment: [String: String] = [:], hostApp: String? = nil) throws -> ClaudeHookPayload {
        let data = WorkBuddyHookInput.completed(Data(json.utf8), environment: environment, hostApp: hostApp)
        return try JSONDecoder().decode(ClaudeHookPayload.self, from: data)
    }

    @Test
    func stopWithoutDirectoryIsRead() throws {
        let stop = """
        {"session_id":"abc123","transcript_path":"/Users/x/.workbuddy/projects/p/abc123.jsonl",
         "permission_mode":"default","hook_event_name":"Stop","generation_id":"a1b2","stop_hook_active":true}
        """
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ClaudeHookPayload.self, from: Data(stop.utf8)) }
        #expect(try decode(stop).cwd == "") // not a guess: the bridge keeps what it knows
        #expect(try decode(stop, environment: ["CODEBUDDY_PROJECT_DIR": "/tmp/project"]).cwd == "/tmp/project")
        #expect(try decode(stop).permissionMode == .default)
    }

    @Test
    func whatWorkBuddySendsIsKept() throws {
        let payload = try decode("""
        {"session_id":"s","cwd":"/tmp/own","permission_mode":"somethingNew","hook_event_name":"PreToolUse",
         "tool_name":"Write","tool_input":{"file_path":"/a/b.txt","content":"x"}}
        """, environment: ["CODEBUDDY_PROJECT_DIR": "/tmp/project"])
        #expect(payload.cwd == "/tmp/own")
        #expect(payload.permissionMode == nil)
        #expect(payload.toolName == "Write")
    }

    /// As WorkBuddy AI 5.13.4 builds it (generateRuleSuggestions).
    @Test
    func permissionRequestWithItsOwnSuggestionsIsRead() throws {
        let request = """
        {"session_id":"s","cwd":"/tmp/own","permission_mode":"work","hook_event_name":"PermissionRequest","tool_use_id":"c1",
         "tool_name":"Write","tool_input":{"file_path":"/a/b.txt","content":"x"},"permission_suggestions":[
          {"rule":{"toolName":"Write"},"behavior":"allow","destination":"session","label":"Allow Write for this session"},
          {"rule":{"toolName":"Write","ruleContent":"/a/b.txt"},"behavior":"allow","destination":"localSettings","label":"Always allow"}]}
        """
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ClaudeHookPayload.self, from: Data(request.utf8)) }
        let payload = try decode(request)
        #expect(payload.hookEventName == .permissionRequest)
        #expect(payload.toolUseID == "c1")
        #expect(payload.permissionSuggestions == nil)
    }

    /// Opened from a terminal, WorkBuddy hands on that terminal's TERM_PROGRAM.
    @Test
    func theHostAppIsNotReadFromTheEnvironment() throws {
        func host(_ folder: String, _ hostApp: String?) throws -> String? {
            let json = #"{"session_id":"s","cwd":"/tmp/own","transcript_path":"/Users/x/\#(folder)/projects/p/s.jsonl","hook_event_name":"Stop"}"#
            return try decode(json, hostApp: hostApp).withRuntimeContext(
                environment: ["TERM_PROGRAM": "ghostty"], currentTTYProvider: { nil },
                terminalLocatorProvider: { _ in (sessionID: nil, tty: nil, title: nil) }
            ).terminalApp
        }
        #expect(try host(".workbuddy-ai", "WorkBuddy AI") == "WorkBuddy AI")
        #expect(try host(".workbuddy-ai", nil) == "WorkBuddy AI")
        #expect(try host(".workbuddy", nil) == "WorkBuddy")
    }

    @Test
    func brokenInputIsLeftAlone() {
        let data = Data("not json".utf8)
        #expect(WorkBuddyHookInput.completed(data, environment: [:]) == data)
    }

    @Test
    func installingKeepsOtherSettingsAndUninstallingRestoresThem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("workbuddy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent(".workbuddy")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = directory.appendingPathComponent("settings.json")
        let own = #"{"sandbox":{"enabled":true},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        try Data(own.utf8).write(to: settings)
        let helper = root.appendingPathComponent("OpenIslandHooks")
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        func read() throws -> NSDictionary {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary)
        }
        let before = try read()

        let manager = ClaudeHookInstallationManager(
            claudeDirectory: directory, managedHooksBinaryURL: root.appendingPathComponent("bin/OpenIslandHooks"), hookSource: "workbuddy"
        )
        #expect(try manager.install(hooksBinaryURL: helper).managedHooksPresent)
        let installed = String(decoding: try Data(contentsOf: settings), as: UTF8.self)
        #expect(installed.contains("--source workbuddy"))
        #expect(installed.contains("say done"))
        #expect(installed.contains("sandbox"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("settings.json.backup.") })

        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try read() == before)

        // Also when the record of the installation is gone.
        try manager.install(hooksBinaryURL: helper)
        try FileManager.default.removeItem(at: directory.appendingPathComponent(ClaudeHookInstallerManifest.fileName))
        #expect(try manager.status().managedHooksPresent)
        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try read() == before)
    }
}
