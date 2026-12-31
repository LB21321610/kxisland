import Foundation

/// kxisland: the folder Codex keeps its configuration and sessions in.
public enum CodexConfigDirectory {
    /// `CODEX_HOME`, as Codex itself reads it, or `~/.codex`.
    public static func resolved(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let custom = environment["CODEX_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
    }
}
