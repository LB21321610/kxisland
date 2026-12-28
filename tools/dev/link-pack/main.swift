// See run.sh.
import Foundation

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}
func read(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
    return data
}
func password(_ path: String) -> String {
    let text = String(decoding: read(path), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.count >= 20 else { fail("the password must have 20 characters or more: the sealed file is public") }
    return text
}
func opened(_ sealed: String, _ passwordFile: String) -> SportsLinkPack {
    guard let pack = SportsLinkPack.open(read(sealed), password: password(passwordFile)) else { fail("does not open with this password") }
    return pack
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.dropFirst().first {
case "seal" where arguments.count == 4:
    let pack: SportsLinkPack
    do { pack = try JSONDecoder().decode(SportsLinkPack.self, from: read(arguments[2])) } catch { fail("\(error)") }
    if !FileManager.default.fileExists(atPath: arguments[3]) {
        // No 0/o, 1/l/i: it is read out and typed by hand.
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let text = (0..<4).map { _ in String((0..<5).map { _ in letters.randomElement()! }) }.joined(separator: "-")
        guard FileManager.default.createFile(atPath: arguments[3], contents: Data((text + "\n").utf8),
                                             attributes: [.posixPermissions: 0o600]) else { fail("cannot write \(arguments[3])") }
    }
    guard let sealed = pack.sealed(password: password(arguments[3])) else { fail("cannot seal") }
    do { try sealed.write(to: URL(fileURLWithPath: arguments[0])) } catch { fail("\(error)") }
    guard opened(arguments[0], arguments[3]) == pack else { fail("the sealed rules differ") }
    print("sealed: \(sealed.count) bytes, opens with the password")
case "open" where arguments.count == 3:
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try! encoder.encode(opened(arguments[0], arguments[2])), as: UTF8.self))
case "rows" where arguments.count == 4:
    let pack = opened(arguments[0], arguments[2])
    let rows = pack.matches(String(decoding: read(arguments[3]), as: UTF8.self))
    for row in rows { print(row.start.formatted(.iso8601), row.league, row.home, row.away, pack.pageURL(row.id)?.absoluteString ?? "-") }
    print("\(rows.count) rows")
default:
    fail("usage: see run.sh")
}
