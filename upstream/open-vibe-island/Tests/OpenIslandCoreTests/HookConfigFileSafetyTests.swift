import Foundation
import Testing
@testable import OpenIslandCore

/// kxisland: installing and uninstalling hooks must not damage the user's own
/// configuration files.
struct HookConfigFileSafetyTests {
    // MARK: Codex `[features]`

    /// Every way to write the features table that Codex reads, with hooks off.
    private static let hooksOff: [String] = [
        "[features] # mine\nhooks = false\n",
        "[features]\r\nhooks = false\r\n",
        "[ features ]\nhooks = false\n",
        "[\"features\"]\n\"hooks\" = false\n",
        "[features]\n'hooks' = false # off\n",
        "features.hooks = false\n[tui]\nx = 1\n",
        "features = { hooks = false }\n[tui]\nx = 1\n",
        "features = { goals = true, hooks = false, apps = true }\n",
        "features = {\n  goals = true,\n  hooks = false,\n}\n",
    ]

    @Test(arguments: hooksOff)
    func hooksAreTurnedOnWhereTheUserTurnedThemOff(config: String) throws {
        let mutation = try CodexHookInstaller.enableCodexHooksFeature(in: config)
        #expect(mutation.contents == config.replacingOccurrences(of: "hooks = false", with: "hooks = true")
            .replacingOccurrences(of: "hooks\" = false", with: "hooks\" = true")
            .replacingOccurrences(of: "hooks' = false", with: "hooks' = true"))
        #expect(mutation.changed)
        #expect(mutation.featureEnabledByInstaller)
        #expect(!CodexHookInstaller.isCodexHooksFeatureEnabled(in: config))
        #expect(CodexHookInstaller.isCodexHooksFeatureEnabled(in: mutation.contents))

        let again = try CodexHookInstaller.enableCodexHooksFeature(in: mutation.contents)
        #expect(again.contents == mutation.contents)
        #expect(!again.changed)
        #expect(!again.featureEnabledByInstaller)
    }

    /// Before, with hooks on, and what is left after they are turned off again.
    private static let hooksMissing: [(String, String, String)] = [
        ("", "[features]\nhooks = true\n", ""),
        ("model = \"m\"", "model = \"m\"\n[features]\nhooks = true\n", "model = \"m\"\n"),
        ("model = \"m\"\r\n", "model = \"m\"\r\n[features]\r\nhooks = true\r\n", "model = \"m\"\r\n"),
        ("[features] # mine\ngoals = true\n", "[features] # mine\ngoals = true\nhooks = true\n", "[features] # mine\ngoals = true\n"),
        ("[features]\r\ngoals = true\r\n", "[features]\r\ngoals = true\r\nhooks = true\r\n", "[features]\r\ngoals = true\r\n"),
        // The next header has a comment, too.
        (
            "[features]\ngoals = true\n\n[tui] # next\nhooks = false\n",
            "[features]\ngoals = true\nhooks = true\n\n[tui] # next\nhooks = false\n",
            "[features]\ngoals = true\n\n[tui] # next\nhooks = false\n"
        ),
        (
            "features.goals = true\nmodel = \"m\"\n[tui]\nx = 1\n",
            "features.goals = true\nfeatures.hooks = true\nmodel = \"m\"\n[tui]\nx = 1\n",
            "features.goals = true\nmodel = \"m\"\n[tui]\nx = 1\n"
        ),
        ("features = { goals = true }\n", "features = { hooks = true, goals = true }\n", "features = { goals = true }\n"),
        ("features = {}\n", "features = { hooks = true }\n", "features = {  }\n"),
        // Text and lists that only look like the table.
        (
            "note = \"\"\"\n[features]\nhooks = true\n\"\"\"\nlist = [\n  [\"features\"], # ]\n]\n",
            "note = \"\"\"\n[features]\nhooks = true\n\"\"\"\nlist = [\n  [\"features\"], # ]\n]\n[features]\nhooks = true\n",
            "note = \"\"\"\n[features]\nhooks = true\n\"\"\"\nlist = [\n  [\"features\"], # ]\n]\n"
        ),
        // A table inside features does not define features itself.
        (
            "[features.code_mode]\nenabled = true\n",
            "[features.code_mode]\nenabled = true\n[features]\nhooks = true\n",
            "[features.code_mode]\nenabled = true\n"
        ),
    ]

    @Test(arguments: hooksMissing)
    func hooksAreAddedToTheTableThatIsThereAndRemovedAgain(before: String, on: String, after: String) throws {
        let enabled = try CodexHookInstaller.enableCodexHooksFeature(in: before)
        #expect(enabled.contents == on)
        #expect(enabled.featureEnabledByInstaller)
        let disabled = try CodexHookInstaller.disableCodexHooksFeatureIfManaged(in: enabled.contents)
        #expect(disabled.contents == after)
        #expect(disabled.changed)
    }

    @Test(arguments: [
        ("[features] # c\r\ncodex_hooks = true\r\n", "[features] # c\r\nhooks = true\r\n"),
        ("features = { codex_hooks = true, goals = true }\n", "features = { hooks = true, goals = true }\n"),
        ("features = { hooks = true, codex_hooks = true }\n", "features = { hooks = true }\n"),
        ("features.codex_hooks = true\nfeatures.hooks = true\n", "features.hooks = true\n"),
    ])
    func oldFlagIsReplacedInEveryForm(before: String, after: String) throws {
        let mutation = try CodexHookInstaller.enableCodexHooksFeature(in: before)
        #expect(mutation.contents == after)
        #expect(!mutation.featureEnabledByInstaller)
    }

    private static let notUnderstood: [String] = [
        "[features]\nhooks = false\n[features]\ngoals = true\n",
        "features.goals = true\n[features]\nhooks = false\n",
        "[[features]]\nhooks = false\n",
        "[features]\nhooks = \"on\"\n",
        "[features]\nhooks = false\n\"hooks\" = false\n",
        "[features.hooks]\nenabled = false\n",
        "features = true\n",
        "[features\nhooks = false\n",
        "note = \"\"\"\n[features]\n",
        "[features]\nhooks\n",
    ]

    @Test(arguments: notUnderstood)
    func configThatIsNotUnderstoodIsRefused(config: String) {
        #expect(throws: CodexHookInstallerError.self) {
            _ = try CodexHookInstaller.enableCodexHooksFeature(in: config)
        }
        #expect(throws: CodexHookInstallerError.self) {
            _ = try CodexHookInstaller.disableCodexHooksFeatureIfManaged(in: config)
        }
    }

    @Test
    func installingLeavesEveryFileAloneWhenConfigIsNotUnderstood() throws {
        let home = try Home()
        defer { home.remove() }
        let config = "[[features]]\nhooks = false\n"
        try home.write(config, to: "agent/config.toml")
        #expect(throws: CodexHookInstallerError.self) { try home.codex.install(hooksBinaryURL: home.helper) }
        #expect(try home.read("agent/config.toml") == config)
        #expect(try home.names(in: "agent") == ["config.toml"])
        #expect(!home.exists("bin"))
    }

    @Test
    func uninstallingLeavesEveryFileAloneWhenConfigIsNotUnderstood() throws {
        let home = try Home()
        defer { home.remove() }
        try home.codex.install(hooksBinaryURL: home.helper)
        let config = "[[features]]\nhooks = false\n"
        try home.write(config, to: "agent/config.toml")
        let hooks = try home.read("agent/hooks.json")
        let names = try home.names(in: "agent")
        #expect(throws: CodexHookInstallerError.self) { try home.codex.uninstall() }
        #expect(try home.read("agent/config.toml") == config)
        #expect(try home.read("agent/hooks.json") == hooks)
        #expect(try home.names(in: "agent") == names)
    }

    // MARK: Links

    private static let ownHook = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#

    @Test
    func claudeSettingsThatAreALinkStayALink() throws {
        let home = try Home()
        defer { home.remove() }
        try home.link("settings.json", contents: Self.ownHook)

        try home.claude.install(hooksBinaryURL: home.helper)
        try home.expectLink("settings.json")
        #expect(try home.read("dotfiles/settings.json").contains("--source claude"))
        try home.expectBackup(of: "settings.json", contents: Self.ownHook)

        try home.removeBackups()
        let installed = try home.read("dotfiles/settings.json")
        #expect(try !home.claude.uninstall().managedHooksPresent)
        try home.expectLink("settings.json")
        #expect(try !home.read("dotfiles/settings.json").contains("--source claude"))
        #expect(try home.read("dotfiles/settings.json").contains("say done"))
        try home.expectBackup(of: "settings.json", contents: installed)
    }

    @Test
    func codexFilesThatAreLinksStayLinks() throws {
        let home = try Home()
        defer { home.remove() }
        try home.link("hooks.json", contents: Self.ownHook)
        try home.link("config.toml", contents: "model = \"m\"\n")

        try home.codex.install(hooksBinaryURL: home.helper)
        try home.expectLink("hooks.json")
        try home.expectLink("config.toml")
        #expect(try home.read("dotfiles/hooks.json").contains("OpenIslandHooks"))
        #expect(try home.read("dotfiles/config.toml") == "model = \"m\"\n[features]\nhooks = true\n")
        try home.expectBackup(of: "hooks.json", contents: Self.ownHook)
        try home.expectBackup(of: "config.toml", contents: "model = \"m\"\n")

        // Codex keeps its flag while other hooks remain: leave only ours.
        try home.write(#"{}"#, to: "dotfiles/hooks.json")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.write(#"{"hookCommand":\#(home.quotedCommand),"enabledCodexHooksFeature":true,"installedAt":"2026-12-31T00:00:00Z"}"#, to: "agent/open-island-install.json")
        try home.removeBackups()
        try home.codex.uninstall()
        try home.expectLink("hooks.json")
        try home.expectLink("config.toml")
        #expect(try home.read("dotfiles/hooks.json") == "{}\n")
        #expect(try home.read("dotfiles/config.toml") == "model = \"m\"\n")
        try home.expectBackup(of: "config.toml", contents: "model = \"m\"\n[features]\nhooks = true\n")
    }

    @Test
    func statusLineSettingsThatAreALinkStayALink() throws {
        let home = try Home()
        defer { home.remove() }
        try home.link("settings.json", contents: #"{"theme":"dark"}"#)

        try home.statusLine.install()
        try home.expectLink("settings.json")
        #expect(try home.read("dotfiles/settings.json").contains("open-island-statusline"))
        try home.expectBackup(of: "settings.json", contents: #"{"theme":"dark"}"#)

        try home.removeBackups()
        try home.statusLine.uninstall()
        try home.expectLink("settings.json")
        #expect(try !home.read("dotfiles/settings.json").contains("statusLine"))

        let custom = #"{"statusLine":{"type":"command","command":"echo mine"}}"#
        try home.write(custom, to: "dotfiles/settings.json")
        try home.removeBackups()
        try home.statusLine.installAsWrapper()
        try home.expectLink("settings.json")
        #expect(try home.read("dotfiles/settings.json").contains("open-island-statusline"))
        try home.expectBackup(of: "settings.json", contents: custom)
    }

    /// A dotfiles folder that itself uses links, and one whose file is not there yet.
    @Test
    func linksToLinksAndToMissingFilesAreFollowed() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write("{}", to: "shared/claude.json")
        try home.makeLink("dotfiles/settings.json", to: "../shared/claude.json")
        try home.makeLink("agent/settings.json", to: "../dotfiles/settings.json")
        try home.makeLink("agent/hooks.json", to: "../dotfiles/hooks.json")
        try home.makeLink("dotfiles/hooks.json", to: "../shared/codex.json")

        try home.claude.install(hooksBinaryURL: home.helper)
        try home.codex.install(hooksBinaryURL: home.helper)
        for name in ["settings.json", "hooks.json"] {
            #expect(try home.isLink("agent/\(name)"))
            #expect(try home.isLink("dotfiles/\(name)"))
        }
        #expect(try home.read("shared/claude.json").contains("--source claude"))
        #expect(try home.read("shared/codex.json").contains("OpenIslandHooks"))
    }

    /// Settings that held only the hooks: an ordinary file goes away, a linked one is emptied.
    @Test
    func linkedSettingsLeftEmptyAreNotDeleted() throws {
        let home = try Home()
        defer { home.remove() }
        try home.link("settings.json", contents: "{}")
        try home.claude.install(hooksBinaryURL: home.helper)
        try home.claude.uninstall()
        try home.expectLink("settings.json")
        #expect(try home.read("dotfiles/settings.json") == "{}\n")
    }

    // MARK: Files that cannot be read

    @Test
    func claudeSettingsThatCannotBeReadAreKept() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(Self.ownHook, to: "agent/settings.json")
        try home.setMode(0o000, "agent/settings.json")
        #expect(throws: (any Error).self) { try home.claude.status() }
        #expect(throws: (any Error).self) { try home.claude.uninstall() }
        #expect(throws: (any Error).self) { try home.claude.install(hooksBinaryURL: home.helper) }
        #expect(try home.names(in: "agent") == ["settings.json"])
        try home.setMode(0o600, "agent/settings.json")
        #expect(try home.read("agent/settings.json") == Self.ownHook)
    }

    @Test(arguments: ["hooks.json", "config.toml"])
    func codexFilesThatCannotBeReadAreKept(name: String) throws {
        let home = try Home()
        defer { home.remove() }
        try home.codex.install(hooksBinaryURL: home.helper)
        let names = try home.names(in: "agent")
        let contents = try ["hooks.json", "config.toml"].map { try home.read("agent/\($0)") }
        try home.setMode(0o000, "agent/\(name)")
        #expect(throws: (any Error).self) { try home.codex.status() }
        #expect(throws: (any Error).self) { try home.codex.uninstall() }
        #expect(throws: (any Error).self) { try home.codex.install(hooksBinaryURL: home.helper) }
        #expect(try home.names(in: "agent") == names)
        try home.setMode(0o600, "agent/\(name)")
        #expect(try ["hooks.json", "config.toml"].map { try home.read("agent/\($0)") } == contents)
    }

    @Test
    func codexConfigThatIsNotUTF8IsKept() throws {
        let home = try Home()
        defer { home.remove() }
        let config = Data([0x23, 0x20, 0xE9, 0x0A]) // "# é" in Latin-1
        let url = home.url("agent/config.toml")
        try config.write(to: url)
        #expect(throws: (any Error).self) { try home.codex.install(hooksBinaryURL: home.helper) }
        #expect(try Data(contentsOf: url) == config)
        #expect(try home.names(in: "agent") == ["config.toml"])
    }

    @Test
    func missingFilesStillCountAsNotInstalled() throws {
        let home = try Home()
        defer { home.remove() }
        #expect(try !home.claude.status().managedHooksPresent)
        #expect(try !home.claude.uninstall().managedHooksPresent)
        #expect(try !home.codex.status().managedHooksPresent)
        #expect(try !home.codex.uninstall().managedHooksPresent)
        #expect(try home.names(in: "agent").isEmpty)
    }

    // MARK: Uninstalling the Codex hooks

    @Test
    func codexHooksAreRemovedWithoutTheInstallRecord() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(Self.ownHook, to: "agent/hooks.json")
        try home.codex.install(hooksBinaryURL: home.helper)
        try FileManager.default.removeItem(at: home.url("agent/open-island-install.json"))
        #expect(try home.codex.status().managedHooksPresent)

        #expect(try !home.codex.uninstall().managedHooksPresent)
        #expect(try !home.read("agent/hooks.json").contains("OpenIslandHooks"))
        #expect(try home.read("agent/hooks.json").contains("say done"))
    }

    /// The user's config.toml, which has to be the same again after an uninstall.
    private static let codexConfigs: [String] = [
        "model = \"m\"\n",
        "[features]\ngoals = true\n",
        "[features] # mine\nhooks = false # off\ngoals = true\n",
        "features = { goals = true, hooks = false }\n",
        "[features]\nhooks = true\n",
    ]

    @Test(arguments: codexConfigs, [1, 3])
    func codexConfigIsAsBeforeAfterAnUninstall(config: String, installs: Int) throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(config, to: "agent/config.toml")
        for _ in 0..<installs { try home.codex.install(hooksBinaryURL: home.helper) }
        #expect(try home.codex.status().featureFlagEnabled)
        try home.codex.uninstall()
        #expect(try home.read("agent/config.toml") == config)
    }

    /// Otherwise the hooks the user had turned off would start to run.
    @Test
    func codexHooksTheUserTurnedOffAreOffAgainWhenOtherHooksRemain() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(Self.ownHook, to: "agent/hooks.json")
        try home.write("[features]\nhooks = false\n", to: "agent/config.toml")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.codex.uninstall()
        #expect(try home.read("agent/hooks.json").contains("say done"))
        #expect(try home.read("agent/config.toml") == "[features]\nhooks = false\n")
    }

    @Test(arguments: [false, true])
    func codexHooksTurnedOffAfterTheInstallStayOff(reinstalled: Bool) throws {
        let home = try Home()
        defer { home.remove() }
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.write("[features]\nhooks = false\n", to: "agent/config.toml")
        if reinstalled { try home.codex.install(hooksBinaryURL: home.helper) }
        try home.codex.uninstall()
        #expect(try home.read("agent/config.toml") == "[features]\nhooks = false\n")
    }

    /// Records from before the user's own value was kept in them.
    @Test
    func olderCodexInstallRecordIsStillUsed() throws {
        let home = try Home()
        defer { home.remove() }
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.write(#"{"hookCommand":\#(home.quotedCommand),"enabledCodexHooksFeature":true,"installedAt":"2026-12-01T00:00:00Z"}"#, to: "agent/open-island-install.json")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.codex.uninstall()
        #expect(try home.read("agent/config.toml") == "")
    }

    @Test
    func damagedCodexInstallRecordIsReplacedByAnInstall() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write("{", to: "agent/open-island-install.json")
        #expect(try home.codex.install(hooksBinaryURL: home.helper).managedHooksPresent)
        #expect(try !home.codex.uninstall().managedHooksPresent)
    }

    /// docs/hooks.md: PreToolUse and PostToolUse can be added by hand.
    @Test
    func codexHooksAddedByHandAreFoundAndRemoved() throws {
        let home = try Home()
        defer { home.remove() }
        try home.codex.install(hooksBinaryURL: home.helper)
        let own = #"{"type":"command","command":\#(home.quotedCommand)}"#
        let other = #"{"type":"command","command":"say done"}"#
        try home.write(
            #"{"hooks":{"PreToolUse":[{"hooks":[\#(own),\#(other)]}],"PostToolUse":[{"hooks":[\#(own)]}],"SessionEnd":[{"matcher":"mine","hooks":[]}]}}"#,
            to: "agent/hooks.json"
        )
        #expect(try home.codex.status().managedHooksPresent)

        #expect(try !home.codex.uninstall().managedHooksPresent)
        let hooks = try home.read("agent/hooks.json")
        #expect(!hooks.contains("OpenIslandHooks"))
        #expect(!hooks.contains("PostToolUse"))
        #expect(hooks.contains("say done"))
        #expect(hooks.contains("mine"))
    }

    @Test
    func otherContentsOfCodexHooksFileAreKept() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(#"{"description":"mine"}"#, to: "agent/hooks.json")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.codex.uninstall()
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: home.url("agent/hooks.json"))) as? [String: String]
        #expect(root == ["description": "mine"])
        // No hooks are left, so the flag goes, too.
        #expect(try home.read("agent/config.toml") == "")
    }

    // MARK: Backups

    /// Two changes within a second: the first backup is the only copy of the user's own file.
    @Test
    func aSecondBackupDoesNotReplaceTheFirst() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(Self.ownHook, to: "agent/settings.json")
        try home.claude.install(hooksBinaryURL: home.helper)
        try home.statusLine.install()
        try home.claude.uninstall()
        try home.expectBackups(of: "settings.json", count: 3, including: Self.ownHook)

        try home.write(Self.ownHook, to: "agent/hooks.json")
        try home.write("model = \"m\"\n", to: "agent/config.toml")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.codex.uninstall()
        try home.expectBackups(of: "hooks.json", count: 2, including: Self.ownHook)
        try home.write("model = \"n\"\n", to: "agent/config.toml")
        try home.codex.install(hooksBinaryURL: home.helper)
        try home.expectBackups(of: "config.toml", count: 2, including: "model = \"m\"\n")
    }

    // MARK: Which hooks are ours

    @Test
    func anEmptyGroupOfTheUserIsNotAnInstallation() throws {
        let home = try Home()
        defer { home.remove() }
        try home.write(#"{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[]}]}}"#, to: "agent/settings.json")
        #expect(try !home.claude.status().managedHooksPresent)
        #expect(try !home.workBuddy.status().managedHooksPresent)
        #expect(try home.claude.install(hooksBinaryURL: home.helper).managedHooksPresent)
    }

    /// Settings moved from a Mac with another user name.
    @Test
    func workBuddyHooksWithAnotherPathAreReplacedAndRemoved() throws {
        let home = try Home()
        defer { home.remove() }
        let old = "'/Users/old/Library/Application Support/OpenIsland/bin/OpenIslandHooks' --source"
        try home.write(
            #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\#(old) workbuddy"},{"type":"command","command":"\#(old) claude"}]}]}}"#,
            to: "agent/settings.json"
        )
        let before = try home.read("agent/settings.json")
        #expect(try home.workBuddy.status().managedHooksPresent)
        try home.workBuddy.install(hooksBinaryURL: home.helper)
        let installed = try home.commands(in: "agent/settings.json")
        #expect(installed.count == 2)
        #expect(!installed.contains("\(old) workbuddy"))
        // Another agent's hook is not WorkBuddy's to replace or remove.
        #expect(installed.contains("\(old) claude"))
        #expect(try !home.workBuddy.uninstall().managedHooksPresent)
        #expect(try home.commands(in: "agent/settings.json") == ["\(old) claude"])

        // The other way round, and without a record or a helper to go by.
        try home.write(before, to: "agent/settings.json")
        #expect(try !home.claude.uninstall().managedHooksPresent)
        #expect(try home.commands(in: "agent/settings.json") == ["\(old) workbuddy"])
    }

    // MARK: Codex's folder

    @Test
    func codexHomeIsWhereCodexLooks() {
        let usual = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        #expect(CodexConfigDirectory.resolved(environment: [:]) == usual)
        #expect(CodexConfigDirectory.resolved(environment: ["CODEX_HOME": ""]) == usual)
        #expect(CodexConfigDirectory.resolved(environment: ["CODEX_HOME": "/tmp/my codex"]).path == "/tmp/my codex")
    }
}

/// A temporary home: `agent` stands for ~/.claude or ~/.codex, `dotfiles` for
/// the folder its links point into.
private struct Home {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("hook-config-\(UUID().uuidString)")
    private let files = FileManager.default

    init() throws {
        for name in ["agent", "dotfiles", "shared", "build"] {
            try files.createDirectory(at: url(name), withIntermediateDirectories: true)
        }
        try write("#!/bin/sh\n", to: "build/OpenIslandHooks")
        try setMode(0o755, "build/OpenIslandHooks")
    }

    var helper: URL { url("build/OpenIslandHooks") }
    private var installedHelper: URL { url("bin/OpenIslandHooks") }
    var quotedCommand: String { "\"\(CodexHookInstaller.hookCommand(for: installedHelper.standardizedFileURL.path))\"" }

    var claude: ClaudeHookInstallationManager {
        ClaudeHookInstallationManager(claudeDirectory: url("agent"), managedHooksBinaryURL: installedHelper)
    }
    var workBuddy: ClaudeHookInstallationManager {
        ClaudeHookInstallationManager(claudeDirectory: url("agent"), managedHooksBinaryURL: installedHelper, hookSource: "workbuddy")
    }
    var codex: CodexHookInstallationManager {
        CodexHookInstallationManager(codexDirectory: url("agent"), managedHooksBinaryURL: installedHelper, featureKeyProvider: { .current })
    }
    var statusLine: ClaudeStatusLineInstallationManager {
        ClaudeStatusLineInstallationManager(
            claudeDirectory: url("agent"), scriptDirectoryURL: url("scripts"), legacyScriptDirectoryURL: url("old-scripts")
        )
    }

    func url(_ path: String) -> URL { root.appendingPathComponent(path) }
    func remove() { try? files.removeItem(at: root) }
    func exists(_ path: String) -> Bool { files.fileExists(atPath: url(path).path) }
    func read(_ path: String) throws -> String { String(decoding: try Data(contentsOf: url(path)), as: UTF8.self) }
    func write(_ contents: String, to path: String) throws { try Data(contents.utf8).write(to: url(path)) }
    func names(in path: String) throws -> [String] { try files.contentsOfDirectory(atPath: url(path).path).sorted() }
    /// The commands of the Stop hooks.
    func commands(in path: String) throws -> [String] {
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url(path))) as? [String: Any]
        let groups = (root?["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
    }
    func setMode(_ mode: Int, _ path: String) throws {
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: url(path).path)
    }

    func makeLink(_ path: String, to destination: String) throws {
        try files.createSymbolicLink(atPath: url(path).path, withDestinationPath: destination)
    }
    func isLink(_ path: String) throws -> Bool {
        try files.attributesOfItem(atPath: url(path).path)[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// `agent/<name>` as a link to a private file in `dotfiles`.
    func link(_ name: String, contents: String) throws {
        try write(contents, to: "dotfiles/\(name)")
        try setMode(0o600, "dotfiles/\(name)")
        try makeLink("agent/\(name)", to: "../dotfiles/\(name)")
    }
    func expectLink(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(try isLink("agent/\(name)"), sourceLocation: sourceLocation)
        let mode = try files.attributesOfItem(atPath: url("dotfiles/\(name)").path)[.posixPermissions] as? Int
        #expect(mode == 0o600, sourceLocation: sourceLocation)
    }

    private func backups(of name: String) throws -> [String] {
        try names(in: "agent").filter { $0.hasPrefix("\(name).backup.") }
    }
    /// The backup is next to the link, and is a private file with the contents from before.
    func expectBackup(of name: String, contents: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let backup = try "agent/" + #require(backups(of: name).first, sourceLocation: sourceLocation)
        #expect(try !isLink(backup), sourceLocation: sourceLocation)
        #expect(try read(backup) == contents, sourceLocation: sourceLocation)
        let mode = try files.attributesOfItem(atPath: url(backup).path)[.posixPermissions] as? Int
        #expect(mode == 0o600, sourceLocation: sourceLocation)
    }
    func expectBackups(of name: String, count: Int, including contents: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let backups = try backups(of: name).map { try read("agent/\($0)") }
        #expect(backups.count == count, sourceLocation: sourceLocation)
        #expect(backups.contains(contents), sourceLocation: sourceLocation)
    }
    func removeBackups() throws {
        for name in try names(in: "agent") where name.contains(".backup.") {
            try files.removeItem(at: url("agent/\(name)"))
        }
    }
}
