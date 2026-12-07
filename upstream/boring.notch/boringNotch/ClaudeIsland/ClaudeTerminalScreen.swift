//
//  ClaudeTerminalScreen.swift
//  boringNotch
//
//  kxisland: a minimal terminal screen for reading what Claude Code shows in
//  the pseudo-terminal of ClaudeCodeUsageProbe. Claude Code redraws by moving
//  the cursor, so stripping escape codes would mix old and new frames; this
//  replays the output onto a grid instead (as CodexBar's ClaudeStatusProbe
//  does). Only what Claude Code's TUI uses is handled: CR, LF, BS, cursor
//  movement (CSI A B C D G H f d), erase (CSI J K), scroll region (CSI r),
//  save / restore (ESC 7 / 8) and the alternate screen (CSI ? 1049 h / l, treated as
//  a clear). Everything else is ignored. In memory only, never logged.
//

import Foundation

struct ClaudeTerminalScreen {
    let rows: Int
    let columns: Int
    private var grid: [[Character]]
    private var row = 0
    private var column = 0
    private var saved = (row: 0, column: 0)
    private var scrollTop = 0
    private var scrollBottom: Int
    /// Bytes of an escape sequence or UTF-8 character split across chunks.
    private var pending: [UInt8] = []

    init(rows: Int, columns: Int) {
        self.rows = rows
        self.columns = columns
        grid = Array(repeating: Array(repeating: " ", count: columns), count: rows)
        scrollBottom = rows - 1
    }

    /// The screen's lines, trailing spaces removed.
    var lines: [String] {
        grid.map { line in
            var text = String(line)
            while text.last == " " { text.removeLast() }
            return text
        }
    }

    /// The whole screen without whitespace, lowercased (for phrase matching).
    var compactText: String {
        String(grid.joined().filter { !$0.isWhitespace }).lowercased()
    }

    mutating func clear() {
        grid = Array(repeating: Array(repeating: " ", count: columns), count: rows)
        row = 0
        column = 0
    }

    mutating func feed(_ chunk: [UInt8]) {
        let bytes = pending + chunk
        pending = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x1B {
                guard let length = escapeLength(bytes, from: index) else {
                    pending = Array(bytes[index...])
                    return
                }
                handleEscape(Array(bytes[index..<index + length]))
                index += length
                continue
            }
            switch byte {
            case 0x0D: column = 0
            case 0x0A: lineFeed()
            case 0x08: column = max(0, column - 1)
            case 0x00..<0x20, 0x7F: break
            default:
                let length = utf8Length(byte)
                guard index + length <= bytes.count else {
                    pending = Array(bytes[index...])
                    return
                }
                let scalarBytes = bytes[index..<index + length]
                let text = String(decoding: scalarBytes, as: UTF8.self)
                for character in text { put(character) }
                index += length
                continue
            }
            index += 1
        }
    }

    // MARK: - Private

    private func utf8Length(_ lead: UInt8) -> Int {
        switch lead {
        case 0xF0...0xF7: return 4
        case 0xE0...0xEF: return 3
        case 0xC0...0xDF: return 2
        default: return 1
        }
    }

    /// Length of the escape sequence at `start`, or nil when it is incomplete.
    private func escapeLength(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start + 1 < bytes.count else { return nil }
        let kind = bytes[start + 1]
        switch kind {
        case UInt8(ascii: "["):
            var index = start + 2
            while index < bytes.count {
                if (0x40...0x7E).contains(bytes[index]) { return index - start + 1 }
                index += 1
            }
            return nil
        case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"):
            // Up to BEL or ESC \.
            var index = start + 2
            while index < bytes.count {
                if bytes[index] == 0x07 { return index - start + 1 }
                if bytes[index] == 0x1B {
                    guard index + 1 < bytes.count else { return nil }
                    return index - start + 2
                }
                index += 1
            }
            return nil
        case UInt8(ascii: "("), UInt8(ascii: ")"):
            return start + 2 < bytes.count ? 3 : nil
        default:
            return 2
        }
    }

    private mutating func handleEscape(_ sequence: [UInt8]) {
        guard sequence.count >= 2 else { return }
        switch sequence[1] {
        case UInt8(ascii: "7"): saved = (row, column)
        case UInt8(ascii: "8"): (row, column) = saved
        case UInt8(ascii: "["): handleCSI(sequence)
        default: break
        }
    }

    private mutating func handleCSI(_ sequence: [UInt8]) {
        guard let final = sequence.last else { return }
        let body = String(decoding: sequence.dropFirst(2).dropLast(), as: UTF8.self)
        if body.hasPrefix("?") {
            // Alternate screen on or off: start from a blank screen.
            if body.contains("1049") || body.contains("47"), final == UInt8(ascii: "h") || final == UInt8(ascii: "l") {
                clear()
            }
            return
        }
        let numbers = body.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let first = numbers.first ?? 0
        let count = max(1, first)
        switch final {
        case UInt8(ascii: "A"): row = max(row >= scrollTop ? scrollTop : 0, row - count)
        case UInt8(ascii: "B"): row = min(row <= scrollBottom ? scrollBottom : rows - 1, row + count)
        case UInt8(ascii: "C"): column = min(columns - 1, column + count)
        case UInt8(ascii: "D"): column = max(0, column - count)
        case UInt8(ascii: "G"): column = min(columns - 1, count - 1)
        case UInt8(ascii: "d"): row = min(rows - 1, count - 1)
        case UInt8(ascii: "H"), UInt8(ascii: "f"):
            row = min(rows - 1, max(1, first) - 1)
            column = min(columns - 1, max(1, numbers.count > 1 ? numbers[1] : 1) - 1)
        case UInt8(ascii: "K"):
            let range: Range<Int>
            switch first {
            case 1: range = 0..<min(columns, column + 1)
            case 2: range = 0..<columns
            default: range = min(column, columns)..<columns
            }
            for index in range { grid[row][index] = " " }
        case UInt8(ascii: "J"):
            switch first {
            case 2, 3:
                grid = Array(repeating: Array(repeating: " ", count: columns), count: rows)
            case 1:
                for line in 0..<row { grid[line] = Array(repeating: " ", count: columns) }
                for index in 0..<min(columns, column + 1) { grid[row][index] = " " }
            default:
                for index in min(column, columns)..<columns { grid[row][index] = " " }
                for line in (row + 1)..<rows { grid[line] = Array(repeating: " ", count: columns) }
            }
        case UInt8(ascii: "r"):
            let top = max(1, first) - 1
            let bottom = (numbers.count > 1 && numbers[1] > 0 ? numbers[1] : rows) - 1
            if top < bottom, bottom < rows {
                scrollTop = top
                scrollBottom = bottom
            } else {
                scrollTop = 0
                scrollBottom = rows - 1
            }
            row = 0
            column = 0
        default:
            break
        }
    }

    private mutating func put(_ character: Character) {
        if column >= columns {
            column = 0
            lineFeed()
        }
        grid[row][column] = character
        column += 1
    }

    private mutating func lineFeed() {
        if row == scrollBottom {
            grid.remove(at: scrollTop)
            grid.insert(Array(repeating: " ", count: columns), at: scrollBottom)
        } else {
            row = min(row + 1, rows - 1)
        }
    }
}
