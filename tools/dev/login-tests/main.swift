import Foundation

var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
    if got == want { passed += 1 } else { failed += 1; print("FAIL line \(line): \(what)\n  got  \(got)\n  want \(want)") }
}

let files = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
func write(_ text: String, _ path: String, mode: Int = 0o600) {
    let file = root.appendingPathComponent(path)
    try! files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: file)
    try! files.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
}

// The account name of the Keychain item.
expect(ClaudeCodeLookup.keychainAccount(environment: ["USER": "leon"]), "leon", "$USER")
expect(ClaudeCodeLookup.keychainAccount(environment: ["USER": ""]), NSUserName(), "an empty $USER")
expect(ClaudeCodeLookup.keychainAccount(environment: [:]), NSUserName(), "no $USER")

// A login kept in a file.
write("{}", "with-file/.claude/.credentials.json")
write("{}", "elsewhere/.credentials.json")
write("{}", "without-file/.claude/settings.json")
func hasFile(_ home: String, _ environment: [String: String] = [:]) -> Bool {
    ClaudeCodeLookup.hasCredentialsFile(environment: environment, home: root.appendingPathComponent(home))
}
expect(hasFile("with-file"), true, "the login file in ~/.claude")
expect(hasFile("without-file"), false, "no login file")
expect(hasFile("without-file", ["CLAUDE_CONFIG_DIR": root.path + "/elsewhere"]), true, "the login file in CLAUDE_CONFIG_DIR")
expect(hasFile("with-file", ["CLAUDE_CONFIG_DIR": root.path + "/without-file"]), false, "CLAUDE_CONFIG_DIR replaces ~/.claude")

// `claude` on the PATH of the user's shell.
write("#!/bin/sh\n", "npm/bin/claude", mode: 0o755)
let claude = root.path + "/npm/bin/claude"
let addsPath = "export PATH=\"\(root.path)/npm/bin:$PATH\"\n"
func find(_ home: String) -> String? {
    let home = root.appendingPathComponent(home)
    let environment = ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    return ClaudeCodeLookup.findInShell(environment: environment, home: home)
}
write(addsPath, "zprofile/.zprofile")
expect(find("zprofile"), claude, "PATH set in .zprofile")
write(addsPath, "zshrc/.zshrc")
expect(find("zshrc"), claude, "PATH set in .zshrc")
write("echo Welcome\nalias claude='claude --verbose'\n\(addsPath)", "noisy/.zshrc")
write("echo /bye\n", "noisy/.zlogout")
expect(find("noisy"), claude, "startup files that print, and an alias")
write("", "none/.zshrc")
expect(find("none"), nil, "no claude anywhere")
write("sleep 30\n", "slow/.zshrc")
let begun = Date()
expect(find("slow"), nil, "a .zshrc that hangs")
expect(Date().timeIntervalSince(begun) < 6, true, "a .zshrc that hangs is given up on")

// CLAUDE_CONFIG_DIR as the user's shell sets it.
let custom = root.path + "/custom claude"
let setsDirectory = "export CLAUDE_CONFIG_DIR='\(custom)'\n"
func directory(_ home: String, shell: String? = nil, _ variable: String = "CLAUDE_CONFIG_DIR") -> String? {
    let home = root.appendingPathComponent(home)
    var environment = ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    environment["SHELL"] = shell
    return ClaudeCodeLookup.directoriesInShell(environment: environment, home: home)[variable]?.path
}
write(setsDirectory, "dir-zshrc/.zshrc")
expect(directory("dir-zshrc"), custom, "set in .zshrc")
write(setsDirectory, "dir-zprofile/.zprofile")
expect(directory("dir-zprofile"), custom, "set in .zprofile")
write("export CLAUDE_CONFIG_DIR=/old\n", "dir-both/.zprofile")
write(setsDirectory, "dir-both/.zshrc")
expect(directory("dir-both"), custom, "set twice: the later file wins, as in a terminal")
write(setsDirectory, "dir-bash/.bash_profile")
expect(directory("dir-bash", shell: "/bin/bash"), custom, "set for bash")
write("echo Welcome\n\(setsDirectory)", "dir-noisy/.zshrc")
write("echo /bye\n", "dir-noisy/.zlogout")
expect(directory("dir-noisy"), custom, "startup files that print")
write("CLAUDE_CONFIG_DIR=/tmp\n", "dir-private/.zshrc")
expect(directory("dir-private"), nil, "not exported: Claude Code does not see it")
write("export CLAUDE_CONFIG_DIR=\n", "dir-empty/.zshrc")
expect(directory("dir-empty"), nil, "set to nothing")
expect(directory("none"), nil, "not set")
write("export CODEX_HOME='\(custom)/codex'\n", "codex-only/.zshrc")
expect(directory("codex-only", "CODEX_HOME"), custom + "/codex", "Codex's folder")
expect(directory("codex-only"), nil, "Codex's folder is not Claude Code's")
write("export CODEX_HOME=/codex\n\(setsDirectory)", "dir-two/.zshrc")
expect([directory("dir-two"), directory("dir-two", "CODEX_HOME")], [custom, "/codex"], "both set")
write(setsDirectory, "dir-slow/.zprofile")
write("sleep 30\n", "dir-slow/.zshrc")
let asked = Date()
expect(directory("dir-slow"), custom, "a .zshrc that hangs: without it")
expect(Date().timeIntervalSince(asked) < 6, true, "a .zshrc that hangs is given up on")

// The folders that get the hooks.
write("{}", "custom claude/settings.json")
let usual = root.appendingPathComponent("without-file/.claude"), missing = root.appendingPathComponent("none/.claude")
let other = URL(fileURLWithPath: custom), link = root.appendingPathComponent("link")
try! files.createSymbolicLink(at: link, withDestinationURL: other)
func folders(_ base: URL, _ shell: URL?) -> [String] { ClaudeCodeLookup.configDirectories(base: base, shell: shell).map(\.path) }
expect(folders(usual, nil), [usual.path], "nothing set")
expect(folders(missing, nil), [missing.path], "nothing set, Claude Code not used yet")
expect(folders(usual, other), [usual.path, custom], "both in use: the desktop app does not see the shell's")
expect(folders(missing, other), [custom], "only the shell's in use")
expect(folders(other, other), [custom], "the app sees the same variable")
expect(folders(link, other), [link.path], "a link to the same folder")

// The folders with Claude Code's transcripts.
func projects(_ home: String, variable: String? = nil, shell: String? = nil) -> [String] {
    ClaudeCodeLookup.projectFolders(
        environment: variable.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:], home: root.appendingPathComponent(home),
        shell: shell.map { URL(fileURLWithPath: $0) }
    ).map { $0.path.replacingOccurrences(of: root.path + "/", with: "") }
}
write("", "p/.claude/projects/x/1.jsonl")
write("", "p/custom/projects/x/2.jsonl")
let mine = root.path + "/p/custom"
expect(projects("p"), ["p/.claude/projects"], "nothing set")
expect(projects("p", shell: mine), ["p/.claude/projects", "p/custom/projects"], "set in the shell")
expect(projects("p", variable: mine), ["p/.claude/projects", "p/custom/projects"], "set for apps")
expect(projects("p", variable: mine, shell: mine + "/"), ["p/.claude/projects", "p/custom/projects"], "set for both")
expect(projects("p", variable: ""), ["p/.claude/projects"], "set to nothing")
write("", "q/.claude/settings.json")
try! files.createSymbolicLink(at: root.appendingPathComponent("q/.claude/projects"), withDestinationURL: URL(fileURLWithPath: mine + "/projects"))
expect(projects("q", shell: mine), ["p/custom/projects"], "a link to the same transcripts: once, where they really are")

// Codex's folders, the one a terminal uses first.
func codex(_ home: String, variable: String? = nil, shell: String? = nil) -> [String] {
    ClaudeCodeLookup.codexHomes(
        environment: variable.map { ["CODEX_HOME": $0] } ?? [:], home: root.appendingPathComponent(home),
        shell: shell.map { URL(fileURLWithPath: $0) }
    ).map { $0.path.replacingOccurrences(of: root.path + "/", with: "") }
}
write("", "c/.codex/config.toml")
write("", "c/work/config.toml")
let work = root.path + "/c/work"
expect(codex("c"), ["c/.codex"], "Codex: nothing set")
expect(codex("c", shell: work), ["c/work", "c/.codex"], "Codex: set in the shell")
expect(codex("c", variable: work), ["c/work", "c/.codex"], "Codex: set for apps")
expect(codex("c", variable: work, shell: work + "/"), ["c/work", "c/.codex"], "Codex: set for both")
expect(codex("c", shell: root.path + "/c/.codex"), ["c/.codex"], "Codex: set to the usual folder")
write("", "d/.gitkeep")
try! files.createSymbolicLink(at: root.appendingPathComponent("d/.codex"), withDestinationURL: URL(fileURLWithPath: work))
expect(codex("d", shell: work), ["c/work"], "Codex: a link to the same folder")

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
