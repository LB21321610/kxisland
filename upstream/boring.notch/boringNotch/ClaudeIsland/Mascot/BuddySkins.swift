//
//  BuddySkins.swift
//  boringNotch
//
//  kxisland: who the notch buddy can be, how a skin is earned, and what it can
//  do. The little monster is there from the start; the little fish is a gift for keeping
//  it in the notch for a day. Reasons and poses are the same for every skin
//  (BuddyActs.swift), the clips are its own, and an act it has no clip for is
//  left out. Plain values and pure functions (Foundation only), so they are
//  tested outside the app: tools/dev/buddy-tests/run.sh.
//

import Foundation

enum BuddySkin: String, CaseIterable {
    case monster, gem

    /// Given this long after the buddy first stood in the notch; nil: there from the start.
    var giftAfter: TimeInterval? {
        switch self {
        case .monster: nil
        case .gem: 24 * 3600
        }
    }

    var title: String {
        switch self {
        case .monster: "Little monster"
        case .gem: "Little fish"
        }
    }

    /// Its files are named `<prefix><pose, act or reel>`, on the same canvas and with the feet in the same place.
    var prefix: String { self == .monster ? "buddy_" : rawValue + "_" }

    /// What it calls an act, in Localizable: the same reason, but a show of its own.
    func title(of act: BuddyAct) -> String {
        self == .gem && Self.renamed.contains(act) ? "buddy.act.gem.\(act.rawValue)" : "buddy.act.\(act.rawValue)"
    }

    /// The little fish does something else here than the little monster.
    static let renamed: Set<BuddyAct> = [.pant, .gum, .fly, .dance, .lift, .cheer, .wave, .flag, .alarm, .heat, .fireworks, .rainBolt,
                                         .tuneGuitar, .tuneSing, .tuneRecord, .workCoffee]

    /// In the shop.
    var picture: String { "skin_" + rawValue }

    func url(_ name: String, _ type: String) -> URL? { Bundle.main.url(forResource: prefix + name, withExtension: type) }
}

/// One skin takes the place of another: the old one pulls the new one in from beyond the notch and is flung off to the right; the new one
/// stumbles, and stands. Every skin has a clip for either side, so that any two fit: swap_way.py says who is where.
/// Both begin at the same moment, and as standing.
enum BuddySwap: String, CaseIterable {
    case out = "swap_out", `in` = "swap_in"

    var length: TimeInterval { self == .out ? 2.2 : 3.2 }
    /// The new one comes out of nothing between these, in points of the canvas from its left.
    static let mist = 92.0...110.0
}

/// The acts a skin has clips for, and how long they are.
struct BuddyRepertoire: Equatable {
    private let lengths: [BuddyAct: TimeInterval]

    /// Only the little fish has clips for these.
    static let singers: Set<BuddyAct> = [.goldfish, .highNote, .toss, .oops, .drink, .teapot, .beam]
    static let monster = BuddyRepertoire(lengths: Dictionary(uniqueKeysWithValues: BuddyAct.allCases.filter { !singers.contains($0) }.map { ($0, $0.length) }))

    init(lengths: [BuddyAct: TimeInterval]) { self.lengths = lengths }

    /// `<prefix>skin.json`: {"lengths": {"pant": 2.0, …}}. A skin can be worn once it has this file.
    init?(json: Data) {
        struct File: Decodable { let lengths: [String: TimeInterval] }
        guard let file = try? JSONDecoder().decode(File.self, from: json) else { return nil }
        lengths = Dictionary(uniqueKeysWithValues: file.lengths.compactMap { name, length in BuddyAct(rawValue: name).map { ($0, length) } })
    }

    static func bundled(_ skin: BuddySkin) -> BuddyRepertoire? {
        if skin == .monster { return .monster }
        return skin.url("skin", "json").flatMap { try? Data(contentsOf: $0) }.flatMap(BuddyRepertoire.init(json:))
    }

    var acts: Set<BuddyAct> { Set(lengths.keys) }
    func has(_ act: BuddyAct) -> Bool { lengths[act] != nil }
    func length(of act: BuddyAct) -> TimeInterval { lengths[act] ?? act.length }

    /// What no skin can do without: the ways between the poses, the celebration, and something to do in each pose.
    var missing: Set<BuddyAct> {
        var needed: Set<BuddyAct> = [.cheer]
        for from in BuddyPose.allCases {
            for to in BuddyPose.allCases where to != from { needed.formUnion(from.way(to: to)) }
            let own = BuddyAct.allCases.filter { $0.start == from && $0.end == from && $0 != .cheer }
            if !own.contains(where: has) { needed.formUnion(own) }
        }
        return needed.subtracting(acts)
    }
}

/// Which skins are owned, and since when the next ones are being earned.
struct BuddyWardrobe: Equatable {
    /// When the buddy first stood in the notch. Time goes on while the app is closed.
    private(set) var since: Date?
    private var gifts: Set<BuddySkin>

    init(since: Date? = nil, ids: [String] = []) {
        self.since = since
        gifts = Set(ids.compactMap(BuddySkin.init(rawValue:))).filter { $0.giftAfter != nil }
    }

    var ids: [String] { gifts.map(\.rawValue).sorted() }

    func has(_ skin: BuddySkin) -> Bool { skin.giftAfter == nil || gifts.contains(skin) }

    /// Seconds until it is given; nil: owned, or the time has not begun.
    func wait(for skin: BuddySkin, now: Date) -> TimeInterval? {
        guard !has(skin), let since, let after = skin.giftAfter else { return nil }
        return min(max(0, since.addingTimeInterval(after).timeIntervalSince(now)), after)
    }

    mutating func begin(_ now: Date) { if since == nil { since = now } }

    /// The skins that are due now. Once given, a skin stays.
    mutating func collect(_ now: Date) -> [BuddySkin] {
        // The clock was set back: the wait never gets longer than it was at the start.
        if let since, since > now { self.since = now }
        let due = BuddySkin.allCases.filter { wait(for: $0, now: now) == 0 }
        gifts.formUnion(due)
        return due
    }
}

/// The wait as the shop shows it: whole hours, or minutes in the last one, rounded up.
enum BuddySkinWait: Equatable {
    case hours(Int), minutes(Int)

    init(_ seconds: TimeInterval) {
        self = seconds > 3600 ? .hours(Int((seconds / 3600).rounded(.up))) : .minutes(max(1, Int((seconds / 60).rounded(.up))))
    }
}
