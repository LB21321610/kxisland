import Foundation

/// kxisland: the hook flags in Codex's config.toml, and the edits the installer
/// makes to them. Codex refuses a config that defines `features` or a key in it
/// twice, so this reads the whole file the way TOML does and throws
/// `CodexHookInstallerError.unsupportedConfig` for anything it does not
/// understand. Everything else in the file stays as it is, byte for byte.
struct CodexConfigTOML {
    private struct Entry {
        var path: [String]
        /// The last part of the key, as written.
        var name: Range<Int>
        var value: Range<Int>
        /// What to delete with the entry: its line, or its part of an inline table.
        var whole: Range<Int>
    }

    /// The one place where `features` is defined.
    private enum Features {
        case missing
        /// `[features]`; new keys go in at `end`.
        case table(header: Range<Int>, end: Int)
        /// `features.x = …` at the top of the file.
        case dotted(end: Int)
        /// `features = { … }`; `open` is right after the brace.
        case inline(open: Int, isEmpty: Bool)
    }

    private static let table = "features"
    private static let flags = Set([CodexHooksFeatureFlagKey.current, .legacy].map(\.rawValue))

    private var bytes: [UInt8]
    private var entries: [Entry] = []
    private var features = Features.missing

    init(_ contents: String) throws {
        bytes = Array(contents.utf8)
        try parse()
    }

    var contents: String { String(decoding: bytes, as: UTF8.self) }

    /// `nil` when the flag is not set.
    func flag(_ key: CodexHooksFeatureFlagKey) -> Bool? {
        entry(key).map { text($0.value) == "true" }
    }

    mutating func set(_ key: CodexHooksFeatureFlagKey, to value: Bool = true) throws {
        if let entry = entry(key) {
            return try replace(entry.value, with: "\(value)")
        }
        let line = "\(key.rawValue) = \(value)"
        switch features {
        case let .table(_, end):
            try insertLine(line, at: end)
        case let .dotted(end):
            try insertLine("\(Self.table).\(line)", at: end)
        case let .inline(open, isEmpty):
            try replace(open..<open, with: isEmpty ? " \(line) " : " \(line),")
        case .missing:
            try insertLine("[\(Self.table)]\(newline)\(line)", at: bytes.count)
        }
    }

    mutating func rename(_ key: CodexHooksFeatureFlagKey, to newKey: CodexHooksFeatureFlagKey) throws {
        guard let entry = entry(key) else { return }
        try replace(entry.name, with: newKey.rawValue)
    }

    mutating func remove(_ key: CodexHooksFeatureFlagKey) throws {
        guard let entry = entry(key) else { return }
        try replace(entry.whole, with: "")
    }

    /// Removes a `[features]` that has no keys left, when it is written the way
    /// `set` writes it, with the blank line after it.
    mutating func removeEmptyTable() throws {
        guard case let .table(header, end) = features, end == header.upperBound,
              text(header).trimmingCharacters(in: .newlines) == "[\(Self.table)]" else {
            return
        }
        var range = header
        for blank in ["\r\n", "\n"] where bytes[range.upperBound...].starts(with: blank.utf8) {
            range = range.lowerBound..<(range.upperBound + blank.utf8.count)
            break
        }
        try replace(range, with: "")
    }

    // MARK: Editing

    private func entry(_ key: CodexHooksFeatureFlagKey) -> Entry? {
        entries.first { $0.path == [Self.table, key.rawValue] }
    }

    private func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    private var newline: String {
        guard let index = bytes.firstIndex(of: UInt8(ascii: "\n")), index > 0,
              bytes[index - 1] == UInt8(ascii: "\r") else {
            return "\n"
        }
        return "\r\n"
    }

    private mutating func insertLine(_ line: String, at index: Int) throws {
        let startsLine = index == 0 || bytes[index - 1] == UInt8(ascii: "\n")
        try replace(index..<index, with: (startsLine ? "" : newline) + line + newline)
    }

    /// Reads the result again, so a wrong edit is thrown out rather than written.
    private mutating func replace(_ range: Range<Int>, with text: String) throws {
        bytes.replaceSubrange(range, with: text.utf8)
        try parse()
    }

    // MARK: Reading

    private mutating func parse() throws {
        var reader = Reader(bytes: bytes)
        entries = []
        features = .missing
        var definitions = 0
        var table: [String] = []

        while try reader.skipToStatement() {
            let start = reader.index
            if reader.take("[") {
                let isArray = reader.take("[")
                reader.skipSpaces()
                table = try reader.key().path
                guard reader.take("]"), !isArray || reader.take("]") else { throw reader.error }
                try reader.endLine()
                if table == [Self.table] {
                    guard !isArray else { throw reader.error }
                    definitions += 1
                    features = .table(header: start..<reader.index, end: reader.index)
                }
                // `[features.hooks]`: not a flag.
                if table.count > 1, table[0] == Self.table, Self.flags.contains(table[1]) { throw reader.error }
                continue
            }

            let key = try reader.key()
            guard reader.take("=") else { throw reader.error }
            reader.skipSpaces()
            let value = try reader.value()
            try reader.endLine()
            let path = table + key.path
            guard path[0] == Self.table else { continue }

            if path.count == 1 {
                guard let inline = value.inlineTable else { throw reader.error }
                definitions += 1
                features = .inline(open: value.range.lowerBound + 1, isEmpty: inline.isEmpty)
                for (index, item) in inline.enumerated() {
                    // With the comma after it, or, for the last one, before it.
                    let whole = if index + 1 < inline.count {
                        item.start..<inline[index + 1].start
                    } else {
                        (index > 0 ? inline[index - 1].value.upperBound : item.start)..<item.value.upperBound
                    }
                    entries.append(Entry(path: path + item.path, name: item.name, value: item.value, whole: whole))
                }
                continue
            }

            entries.append(Entry(path: path, name: key.name, value: value.range, whole: start..<reader.index))
            if table.isEmpty {
                if case .dotted = features {} else { definitions += 1 }
                features = .dotted(end: reader.index)
            } else if table == [Self.table], case let .table(header, _) = features {
                features = .table(header: header, end: reader.index)
            }
        }

        guard definitions <= 1 else { throw reader.error }
        for flag in Self.flags {
            let found = entries.filter { $0.path.count > 1 && $0.path[1] == flag }
            guard found.count <= 1,
                  found.allSatisfy({ $0.path.count == 2 && ["true", "false"].contains(text($0.value)) }) else {
                throw reader.error
            }
        }
    }
}

/// Finds where the keys and values of a TOML file start and end.
private struct Reader {
    struct Key {
        var path: [String]
        var name: Range<Int>
    }

    struct Item {
        var path: [String]
        var start: Int
        var name: Range<Int>
        var value: Range<Int>
    }

    struct Value {
        var range: Range<Int>
        var inlineTable: [Item]?
    }

    let bytes: [UInt8]
    var index = 0

    var error: CodexHookInstallerError { .unsupportedConfig }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    private func at(_ text: StaticString) -> Bool {
        bytes[index...].starts(with: UnsafeBufferPointer(start: text.utf8Start, count: text.utf8CodeUnitCount))
    }

    mutating func take(_ text: StaticString) -> Bool {
        guard at(text) else { return false }
        index += text.utf8CodeUnitCount
        return true
    }

    mutating func skipSpaces() {
        while take(" ") || take("\t") {}
    }

    private mutating func skipComment() {
        guard at("#") else { return }
        while index < bytes.count, !at("\n"), !at("\r\n") { index += 1 }
    }

    private mutating func skipBlank() {
        repeat {
            skipSpaces()
            skipComment()
        } while take("\n") || take("\r\n")
    }

    /// Moves to the next header or key; false at the end of the file.
    mutating func skipToStatement() throws -> Bool {
        skipBlank()
        return index < bytes.count
    }

    /// Nothing but a comment may follow on the line; moves past its end.
    mutating func endLine() throws {
        skipSpaces()
        skipComment()
        guard index == bytes.count || take("\n") || take("\r\n") else { throw error }
    }

    /// `a."b".'c'`, with the spaces after it.
    mutating func key() throws -> Key {
        var path: [String] = []
        while true {
            let start = index
            if at("\"") || at("'") {
                try string()
                path.append(try unquoted(start..<index))
            } else {
                while let byte = current, isBareKeyByte(byte) { index += 1 }
                guard index > start else { throw error }
                path.append(String(decoding: bytes[start..<index], as: UTF8.self))
            }
            let name = start..<index
            skipSpaces()
            guard take(".") else { return Key(path: path, name: name) }
            skipSpaces()
        }
    }

    private func isBareKeyByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "-"):
            true
        default:
            false
        }
    }

    private func unquoted(_ range: Range<Int>) throws -> String {
        let quoted = bytes[range]
        guard quoted.first == UInt8(ascii: "\""), quoted.contains(UInt8(ascii: "\\")) else {
            return String(decoding: quoted.dropFirst().dropLast(), as: UTF8.self)
        }
        // The escapes are JSON's, apart from rare ones that are refused here.
        guard let text = try? JSONDecoder().decode(String.self, from: Data(quoted)) else { throw error }
        return text
    }

    /// A string on one line.
    private mutating func string() throws {
        let isBasic = at("\"")
        index += 1
        while let byte = current, byte != UInt8(ascii: "\n") {
            index += 1
            if byte == UInt8(ascii: isBasic ? "\"" : "'") { return }
            if isBasic, byte == UInt8(ascii: "\\") { index += 1 }
        }
        throw error
    }

    /// A string between `"""` or `'''`, which may end in up to two more quotes.
    private mutating func longString(_ quotes: StaticString, quote: StaticString) throws {
        index += 3
        while index < bytes.count {
            if take(quotes) {
                _ = take(quote) && take(quote)
                return
            }
            index += at("\\") && quote.utf8Start.pointee == UInt8(ascii: "\"") ? 2 : 1
        }
        throw error
    }

    mutating func value() throws -> Value {
        let start = index
        var inlineTable: [Item]?
        if at("\"\"\"") {
            try longString("\"\"\"", quote: "\"")
        } else if at("'''") {
            try longString("'''", quote: "'")
        } else if at("\"") || at("'") {
            try string()
        } else if take("[") {
            try list(until: "]") { _ = try $0.value() }
        } else if take("{") {
            var items: [Item] = []
            try list(until: "}") { reader in
                let start = reader.index
                let key = try reader.key()
                guard reader.take("=") else { throw reader.error }
                reader.skipSpaces()
                items.append(Item(path: key.path, start: start, name: key.name, value: try reader.value().range))
            }
            inlineTable = items
        } else {
            // A number, a date (which may contain a space) or a boolean.
            while let byte = current, !",]}#\r\n".utf8.contains(byte) { index += 1 }
            while index > start, bytes[index - 1] == UInt8(ascii: " ") || bytes[index - 1] == UInt8(ascii: "\t") { index -= 1 }
            guard index > start else { throw error }
        }
        return Value(range: start..<index, inlineTable: inlineTable)
    }

    private mutating func list(until end: StaticString, element: (inout Reader) throws -> Void) throws {
        skipBlank()
        while !take(end) {
            try element(&self)
            skipBlank()
            guard take(",") || at(end) else { throw error }
            skipBlank()
        }
    }
}
