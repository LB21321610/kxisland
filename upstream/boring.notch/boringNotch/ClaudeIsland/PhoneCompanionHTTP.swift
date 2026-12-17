//
//  PhoneCompanionHTTP.swift
//  boringNotch
//
//  kxisland: the little HTTP/1.1 and WebSocket (RFC 6455) parsing the phone
//  server needs. Foundation + CryptoKit only (testable with `swiftc`).
//  Only GET; one request per connection (`Connection: close`) unless it is
//  the WebSocket upgrade. WebSocket: no extensions, no fragmented messages,
//  client frames must be masked, at most 64 KB.
//

import CryptoKit
import Foundation

struct PhoneCompanionHTTPRequest: Equatable {
    let method: String
    let path: String
    /// Header names in lower case.
    let headers: [String: String]

    static let maxHeaderBytes = 8 * 1024

    enum ParseResult: Equatable {
        case needMore
        case request(PhoneCompanionHTTPRequest, consumed: Int)
        case invalid
    }

    static func parse(_ data: Data) -> ParseResult {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeaderBytes ? .invalid : .needMore
        }
        guard end.lowerBound <= maxHeaderBytes,
              let text = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return .invalid }
            // A repeated Host is an attack, not a mistake.
            if name == "host", headers[name] != nil { return .invalid }
            headers[name] = headers[name].map { $0 + ", " + value } ?? value
        }
        let request = PhoneCompanionHTTPRequest(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers)
        return .request(request, consumed: end.upperBound - data.startIndex)
    }

    /// Path without the query.
    var route: String {
        String(path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    }

    var isWebSocketUpgrade: Bool {
        (headers["upgrade"]?.lowercased() == "websocket")
            && (headers["connection"]?.lowercased().contains("upgrade") ?? false)
            && headers["sec-websocket-version"] == "13"
            && headers["sec-websocket-key"] != nil
    }
}

enum PhoneCompanionHTTPResponse {
    static func make(status: Int, reason: String, headers: [(String, String)] = [], body: Data = Data()) -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        var all = headers
        all.append(("Content-Length", String(body.count)))
        all.append(("Connection", "close"))
        all.append(("Cache-Control", "no-store"))
        all.append(("X-Content-Type-Options", "nosniff"))
        all.append(("Referrer-Policy", "no-referrer"))
        for (name, value) in all { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }

    static func text(_ status: Int, _ reason: String) -> Data {
        make(status: status, reason: reason, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data("\(status) \(reason)\n".utf8))
    }

    static func webSocketAccept(key: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        return Data(digest).base64EncodedString()
    }

    static func webSocketUpgrade(key: String) -> Data {
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(webSocketAccept(key: key))\r\n\r\n"
        return Data(head.utf8)
    }
}

enum PhoneCompanionWebSocket {
    static let maxPayload = 64 * 1024

    enum Opcode: UInt8 {
        case continuation = 0x0, text = 0x1, binary = 0x2, close = 0x8, ping = 0x9, pong = 0xA
    }

    struct Frame: Equatable {
        let opcode: Opcode
        let payload: Data
    }

    enum ParseResult: Equatable {
        case needMore
        case frame(Frame, consumed: Int)
        /// Protocol error: close the connection.
        case invalid
    }

    /// One client → server frame (masked, unfragmented).
    static func parse(_ data: Data) -> ParseResult {
        let bytes = [UInt8](data.prefix(14))
        guard bytes.count >= 2 else { return .needMore }
        let fin = bytes[0] & 0x80 != 0
        guard bytes[0] & 0x70 == 0, let opcode = Opcode(rawValue: bytes[0] & 0x0F) else { return .invalid }
        guard fin, opcode != .continuation else { return .invalid }
        guard bytes[1] & 0x80 != 0 else { return .invalid } // clients must mask
        var length = UInt64(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return .needMore }
            length = UInt64(bytes[2]) << 8 | UInt64(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return .needMore }
            length = bytes[2..<10].reduce(0) { $0 << 8 | UInt64($1) }
            offset = 10
        }
        if opcode.rawValue >= 0x8, length > 125 { return .invalid }
        guard length <= UInt64(maxPayload) else { return .invalid }
        let total = offset + 4 + Int(length)
        guard data.count >= total else { return .needMore }
        let start = data.startIndex
        let mask = [UInt8](data[(start + offset)..<(start + offset + 4)])
        var payload = [UInt8](data[(start + offset + 4)..<(start + total)])
        for i in 0..<payload.count { payload[i] ^= mask[i & 3] }
        return .frame(Frame(opcode: opcode, payload: Data(payload)), consumed: total)
    }

    /// One server → client frame (unmasked).
    static func encode(_ opcode: Opcode, _ payload: Data) -> Data {
        var head: [UInt8] = [0x80 | opcode.rawValue]
        if payload.count < 126 {
            head.append(UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            head += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        } else {
            head.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { head.append(UInt8((UInt64(payload.count) >> UInt64(shift)) & 0xFF)) }
        }
        return Data(head) + payload
    }
}
