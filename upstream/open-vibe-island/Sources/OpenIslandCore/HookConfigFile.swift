import Foundation

/// kxisland: reads and writes the agent settings the hook installers change.
/// These files belong to the user, who may keep them elsewhere behind a link.
enum HookConfigFile {
    /// `nil` only when there is no file. One that cannot be read is an error:
    /// taken for missing, it would be replaced or deleted.
    static func data(at url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// Like `data(at:)`; a file that is not UTF-8 is an error, too.
    static func text(at url: URL) throws -> String? {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// Replaces the contents, not a link: an atomic write renames a new file
    /// over `url` itself, so it has to go to where the link points.
    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: target(of: url), options: .atomic)
    }

    /// Copies the file to `<file>.backup.<time>` next to it, if there is one.
    /// Never replaces a backup: the one from the same second may be the only
    /// copy of the user's own settings.
    static func backUp(_ url: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            return
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let timestamp = formatter.string(from: .now).replacingOccurrences(of: ":", with: "-")
        let base = url.appendingPathExtension("backup.\(timestamp)")
        var backupURL = base
        var counter = 2
        while fileManager.fileExists(atPath: backupURL.path) {
            backupURL = URL(fileURLWithPath: "\(base.path)-\(counter)")
            counter += 1
        }
        try fileManager.copyItem(at: target(of: url), to: backupURL)
    }

    /// Removes a file nothing is left in. A linked one is emptied instead, or
    /// the link would point nowhere.
    static func removeEmptied(_ url: URL) throws {
        if target(of: url) == url {
            try FileManager.default.removeItem(at: url)
        } else {
            try write(Data("{}\n".utf8), to: url)
        }
    }

    /// The file behind `url`, which is `url` itself when that is not a link.
    /// Unlike `resolvingSymlinksInPath()`, also when the file does not exist yet.
    static func target(of url: URL) -> URL {
        var path = url.path
        // As many links as the system follows (MAXSYMLINKS).
        for _ in 0..<32 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
                break
            }
            if destination.hasPrefix("/") {
                path = destination
            } else {
                // Relative to the folder the link is really in.
                let folder = (path as NSString).deletingLastPathComponent
                path = (realPath(folder) as NSString).appendingPathComponent(destination)
            }
        }
        return path == url.path ? url : URL(fileURLWithPath: path)
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
