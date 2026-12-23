import Foundation
import Testing
@testable import OpenIslandCore

struct ManagedHooksBinaryTests {
    private func withFiles(_ body: (_ source: URL, _ installed: URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bin = directory.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source")
        try Data("new".utf8).write(to: source)
        try body(source, bin.appendingPathComponent(ManagedHooksBinary.binaryName))
    }

    private func names(nextTo installed: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path)
    }

    @Test
    func updateReplacesAnOldCopy() throws {
        try withFiles { source, installed in
            try Data("old".utf8).write(to: installed)
            let updated = try ManagedHooksBinary.updateIfNeeded(from: source, to: installed)
            #expect(updated)
            #expect(try Data(contentsOf: installed) == Data("new".utf8))
            #expect(FileManager.default.isExecutableFile(atPath: installed.path))
            #expect(try names(nextTo: installed) == [ManagedHooksBinary.binaryName])
            let again = try ManagedHooksBinary.updateIfNeeded(from: source, to: installed)
            #expect(!again)
        }
    }

    /// No hooks were installed: an app launch must not put the helper there.
    @Test
    func updateDoesNotInstall() throws {
        try withFiles { source, installed in
            let updated = try ManagedHooksBinary.updateIfNeeded(from: source, to: installed)
            #expect(!updated)
            let files = try names(nextTo: installed)
            #expect(files.isEmpty)
        }
    }

    @Test
    func failedUpdateKeepsTheOldCopy() throws {
        try withFiles { source, installed in
            // A folder with something in it cannot be renamed over.
            let content = installed.appendingPathComponent("file")
            try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: content)
            #expect(throws: (any Error).self) { try ManagedHooksBinary.install(from: source, to: installed) }
            #expect(try Data(contentsOf: content) == Data("old".utf8))
            #expect(try names(nextTo: installed) == [ManagedHooksBinary.binaryName])
        }
    }
}
