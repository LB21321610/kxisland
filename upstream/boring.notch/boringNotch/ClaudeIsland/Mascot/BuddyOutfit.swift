//
//  BuddyOutfit.swift
//  boringNotch
//
//  kxisland: what the little monster can put on, and the days it is given for.
//  A day counts when the buddy has been out while somebody was at the Mac; days
//  add up, they need not follow each other. Plain values and pure functions
//  (Foundation only), so they are tested outside the app:
//  tools/dev/buddy-tests/run.sh.
//

import Foundation

/// One piece can be worn in each.
enum BuddySlot: String, CaseIterable {
    case head, face

    var title: String {
        switch self {
        case .head: "Hats"
        case .face: "Glasses"
        }
    }
}

/// In the order they are given.
enum BuddyPiece: String, CaseIterable {
    case cap, round, straw, heart, propeller, star, crown

    var slot: BuddySlot {
        switch self {
        case .cap, .straw, .propeller, .crown: .head
        case .round, .heart, .star: .face
        }
    }

    /// Given on this day together.
    var day: Int {
        switch self {
        case .cap: 1
        case .round: 3
        case .straw: 7
        case .heart: 14
        case .propeller: 30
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
        }
    }

    /// In every way it can be turned (BuddyOutfitFigure.swift).
    var views: String { "wear_" + rawValue }
    /// Large, for Settings: on the standing monster (`shop_monster`), and by itself.
    var picture: String { "shop_" + rawValue }
    var icon: String { "shop_" + rawValue + "_alone" }
}

extension BuddySkin {
    /// What it can wear; empty: its own pieces are still being designed.
    var pieces: [BuddyPiece] {
        switch self {
        case .monster: BuddyPiece.allCases
        case .gem: []
        }
    }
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
    var owned: [BuddyPiece] { BuddyPiece.allCases.filter(has) }
    var next: BuddyPiece? { BuddyPiece.allCases.first { !has($0) } }
    /// How far it is from the last piece to the next, 0 … 1.
    var progress: Double {
        guard let next else { return 1 }
        let from = owned.last?.day ?? 0
        return Double(count - from) / Double(next.day - from)
    }
}
