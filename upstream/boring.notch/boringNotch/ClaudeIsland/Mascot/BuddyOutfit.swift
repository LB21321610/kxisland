//
//  BuddyOutfit.swift
//  boringNotch
//
//  kxisland: what the notch buddy can put on, each skin its own, and the days it is given for.
//  A day counts when the buddy has been out while somebody was at the Mac; days
//  add up, they need not follow each other. Plain values and pure functions
//  (Foundation only), so they are tested outside the app:
//  tools/dev/buddy-tests/run.sh.
//

import Foundation

/// One piece can be worn in each.
enum BuddySlot: String, CaseIterable {
    case head, face

    /// The little fish has more than hats for it.
    func title(of skin: BuddySkin) -> String {
        switch self {
        case .head: skin == .gem ? "Headwear" : "Hats"
        case .face: "Glasses"
        }
    }
}

/// Of every skin in the order they are given.
enum BuddyPiece: String, CaseIterable {
    case cap, round, straw, heart, propeller, star, crown
    // Of the little fish.
    case mirror, thorns, snake, veil, quill

    var skin: BuddySkin {
        switch self {
        case .cap, .round, .straw, .heart, .propeller, .star, .crown: .monster
        case .mirror, .thorns, .snake, .veil, .quill: .gem
        }
    }

    var slot: BuddySlot {
        switch self {
        case .cap, .straw, .propeller, .crown, .thorns, .snake, .veil, .quill: .head
        case .round, .heart, .star, .mirror: .face
        }
    }

    /// Given on this day together.
    var day: Int {
        switch self {
        case .cap, .mirror: 1
        case .round, .thorns: 3
        case .straw, .snake: 7
        case .heart, .veil: 14
        case .propeller, .quill: 30
        case .star: 60
        case .crown: 100
        }
    }

    var title: String {
        switch self {
        case .cap: "Baseball cap"
        case .round: "Round glasses"
        case .straw: "Straw hat"
        case .heart: "Heart glasses"
        case .propeller: "Propeller hat"
        case .star: "Star glasses"
        case .crown: "Crown"
        case .mirror: "Mirrored sunglasses"
        case .thorns: "Thorn crown"
        case .snake: "Golden snake"
        case .veil: "Ash veil"
        case .quill: "Quill hat"
        }
    }

    /// In every way it can be turned (BuddyOutfitFigure.swift).
    var views: String { "wear_" + rawValue }
    /// Large, for Settings: on the skin as it stands (`BuddySkin.model`), and by itself.
    var picture: String { "shop_" + rawValue }
    var icon: String { "shop_" + rawValue + "_alone" }
}

extension BuddySkin {
    /// What it can wear.
    var pieces: [BuddyPiece] { BuddyPiece.allCases.filter { $0.skin == self } }
    /// As it stands, large, for Settings.
    var model: String { self == .monster ? "shop_monster" : "shop_singer" }
}

/// The days it has been kept company.
struct BuddyDays: Equatable {
    private(set) var count: Int
    /// The last one that counted, "2026-12-31".
    private(set) var last: String?

    init(count: Int = 0, last: String? = nil) {
        self.count = max(0, count)
        self.last = last
    }

    /// True when a new day has begun.
    mutating func checkIn(_ now: Date, in zone: TimeZone = .current) -> Bool {
        let day = Self.name(of: now, in: zone)
        guard day != last else { return false }
        // The clock was set back, or it flew west: this day is not counted twice, and the next one counts again.
        let isNew = last.map { day > $0 } ?? true
        last = day
        if isNew { count += 1 }
        return isNew
    }

    private static func name(of date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    func has(_ piece: BuddyPiece) -> Bool { count >= piece.day }
    /// Days until it is given; 0: owned.
    func wait(for piece: BuddyPiece) -> Int { max(0, piece.day - count) }
    func owned(of skin: BuddySkin) -> [BuddyPiece] { skin.pieces.filter(has) }
    func next(of skin: BuddySkin) -> BuddyPiece? { skin.pieces.first { !has($0) } }
    /// How far it is from the last piece to the next, 0 … 1.
    func progress(of skin: BuddySkin) -> Double {
        guard let next = next(of: skin) else { return 1 }
        let from = owned(of: skin).last?.day ?? 0
        return Double(count - from) / Double(next.day - from)
    }
}
