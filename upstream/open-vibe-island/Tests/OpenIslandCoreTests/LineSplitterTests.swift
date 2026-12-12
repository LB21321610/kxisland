import Foundation
import Testing
@testable import OpenIslandCore

struct LineSplitterTests {
    /// Any chunking gives the same lines as splitting the whole text.
    @Test
    func chunkSizeDoesNotChangeTheLines() {
        let text = "first\n\nsecond é 中文\r\nthird line, longer than a chunk\n\n\ntail without newline"
        let data = Data(text.utf8)
        let expected = data.split(separator: 0x0A).dropLast().map { Data($0) }

        for size in [1, 2, 3, 7, 16, 1_000] {
            var splitter = LineSplitter()
            var lines: [Data] = []
            for start in stride(from: 0, to: data.count, by: size) {
                lines += splitter.append(data[start..<min(start + size, data.count)])
            }
            #expect(lines == expected)
            #expect(splitter.remainder == Data("tail without newline".utf8))
        }
    }

    @Test
    func emptyInputAndReset() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data()).isEmpty)
        #expect(splitter.append(Data("abc".utf8)).isEmpty)
        splitter.reset()
        #expect(splitter.append(Data("d\n".utf8)) == [Data("d".utf8)])
        #expect(splitter.remainder.isEmpty)
    }
}
