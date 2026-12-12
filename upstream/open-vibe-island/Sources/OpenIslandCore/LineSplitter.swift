import Foundation

/// Cuts a stream of chunks into newline-terminated lines. Every byte is
/// searched once and the leftover is moved once per chunk, so long lines (tool
/// output, pasted images) cost no more than short ones.
struct LineSplitter: Sendable {
    /// What follows the last newline so far.
    private(set) var remainder = Data()

    /// The lines `chunk` completes, without their newline; empty lines are left out.
    mutating func append(_ chunk: Data) -> [Data] {
        // `remainder` holds no newline: only the new chunk needs a search.
        let searchFrom = remainder.count
        remainder.append(chunk)
        var lines: [Data] = []
        var lineStart = 0
        remainder.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var position = searchFrom
            while position < buffer.count,
                  let found = memchr(base + position, 0x0A, buffer.count - position) {
                let newline = base.distance(to: UnsafeRawPointer(found))
                if newline > lineStart {
                    lines.append(Data(bytes: base + lineStart, count: newline - lineStart))
                }
                lineStart = newline + 1
                position = lineStart
            }
        }
        if lineStart > 0 {
            remainder = remainder.subdata(in: lineStart..<remainder.count)
        }
        return lines
    }

    mutating func reset() {
        remainder = Data()
    }
}

extension Data {
    func containsBytes(_ needle: Data) -> Bool {
        withUnsafeBytes { bytes in
            needle.withUnsafeBytes { pattern in
                guard let base = bytes.baseAddress, let start = pattern.baseAddress else { return pattern.isEmpty }
                return memmem(base, bytes.count, start, pattern.count) != nil
            }
        }
    }
}
