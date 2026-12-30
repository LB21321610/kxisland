//
//  BuddyMedals.swift
//  boringNotch
//
//  kxisland: honor medals for the notch buddy. A medal is earned the first time
//  a listed act finishes in the real notch. Completing a class awards a rare
//  medal; completing every class awards the grand one. Plain values and pure
//  functions (Foundation only), so they are tested outside the app:
//  tools/dev/buddy-tests/run.sh.
//
//  Unlock shows are kept apart from earning: the first version only flashes.
//  Later a clap, then a bigger show for a class, then one for the whole set.
//

import Foundation

/// The six classes on the collection page.
enum BuddyMedalClass: String, CaseIterable {
    case anytime, weather, days, mac, music, work

    var medal: BuddyMedal {
        switch self {
        case .anytime: .setAnytime
        case .weather: .setWeather
        case .days: .setDays
        case .mac: .setMac
        case .music: .setMusic
        case .work: .setWork
        }
    }

    /// Acts that award a medal in this class. Transitions and everyday acts do not.
    var acts: [BuddyAct] {
        switch self {
        case .anytime: [.fly, .yoyo, .lift, .bungee, .fish]
        case .weather: [.rainDrink, .rainBolt, .snowCatch, .snowHeap, .cold, .heat, .wind]
        case .days: [.fireworks, .santa]
        case .mac: [.dizzy, .lowBattery, .music, .flag, .alarm]
        case .music: [.tuneRecord]
        case .work: [.workSweat, .workSmoke]
        }
    }

    var title: String {
        switch self {
        case .anytime: "Any time"
        case .weather: "Weather"
        case .days: "Days"
        case .mac: "Your Mac"
        case .music: "While music plays"
        case .work: "While Claude works"
        }
    }

    var setTitle: String {
        switch self {
        case .anytime: "All any-time medals"
        case .weather: "All weather medals"
        case .days: "All day medals"
        case .mac: "All Mac medals"
        case .music: "All music medals"
        case .work: "All work medals"
        }
    }
}

/// One collectible. Single medals share the act's raw value.
enum BuddyMedal: String, CaseIterable {
    case fly, yoyo, lift, bungee, fish
    case rainDrink = "rain_drink", rainBolt = "rain_bolt", snowCatch = "snow_catch", snowHeap = "snow_heap"
    case cold, heat, wind
    case fireworks, santa
    case dizzy, lowBattery = "lowbat", music, flag, alarm
    case tuneRecord = "tune_record"
    case workSweat = "work_sweat", workSmoke = "work_smoke"
    case setAnytime = "set.anytime", setWeather = "set.weather", setDays = "set.days"
    case setMac = "set.mac", setMusic = "set.music", setWork = "set.work"
    case grand

    var act: BuddyAct? { BuddyAct(rawValue: rawValue) }

    var medalClass: BuddyMedalClass? {
        BuddyMedalClass.allCases.first { $0.acts.contains { $0.rawValue == rawValue } }
    }

    var isRare: Bool { rawValue.hasPrefix("set.") || self == .grand }

    /// The layers of its picture, `<name>.heic`. Single medals of a class share a badge.
    private var badge: String { medalClass?.rawValue ?? rawValue.replacingOccurrences(of: ".", with: "_") }
    var badgePicture: String { "medal_base_" + badge }
    /// Only class medals and the grand one have a ribbon.
    var ribbonPicture: String { "medal_ribbon_" + badge }
    /// For the large one: the badge's side, and which way its surface faces (a PNG).
    var edgePicture: String { "medal_edge_" + badge }
    var normalsPicture: String { "medal_normal_" + badge }
    var figurePicture: String { "medal_" + rawValue.replacingOccurrences(of: ".", with: "_") }

    /// What the later unlock show will use. The first version only flashes.
    var unlockTier: BuddyMedalUnlockTier {
        if self == .grand { return .grand }
        if isRare { return .set }
        return .single
    }
}

/// How loud an unlock will be, once the clips exist.
enum BuddyMedalUnlockTier: Int, Comparable {
    case single = 1, set = 2, grand = 3

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Several medals at once: only the highest show plays.
    static func highest(in medals: [BuddyMedal]) -> BuddyMedalUnlockTier? {
        medals.map(\.unlockTier).max()
    }
}

/// When a finished clip may award a medal, and whether the collection is unread.
enum BuddyMedalRules {
    /// Live, visible, awarding playback that actually played through.
    static func shouldAward(playedThrough: Bool, live: Bool, seen: Bool, awardsMedals: Bool) -> Bool {
        playedThrough && live && seen && awardsMedals
    }

    static func hasUnseen(earned: [String], seen: [String]) -> Bool {
        !Set(earned).isSubset(of: Set(seen))
    }
}

/// What has been earned, and what finishing an act would add.
struct BuddyMedalBook: Equatable {
    private(set) var earned: Set<BuddyMedal>

    init(earned: Set<BuddyMedal> = []) {
        self.earned = earned
        _ = awardSets()
    }

    init(ids: [String]) {
        earned = Set(ids.compactMap(BuddyMedal.init(rawValue:)))
        _ = awardSets()
    }

    /// Singles only: class and grand medals are derived on load.
    var persistedIDs: [String] { earned.filter { !$0.isRare }.map(\.rawValue).sorted() }

    var ids: [String] { earned.map(\.rawValue).sorted() }

    func has(_ medal: BuddyMedal) -> Bool { earned.contains(medal) }

    func progress(of medalClass: BuddyMedalClass) -> (got: Int, total: Int) {
        let medals = medalClass.acts.compactMap { Self.medal(for: $0) }
        return (medals.filter(earned.contains).count, medals.count)
    }

    /// The medal this act awards, if the act is on a class list; in headphones the same as without.
    static func medal(for act: BuddyAct) -> BuddyMedal? {
        let act = act.plain
        guard BuddyMedalClass.allCases.contains(where: { $0.acts.contains(act) }) else { return nil }
        return BuddyMedal(rawValue: act.rawValue)
    }

    /// Records a finished live act. Unlock shows must not call this.
    mutating func saw(_ act: BuddyAct) -> [BuddyMedal] {
        guard let medal = Self.medal(for: act), earned.insert(medal).inserted else { return [] }
        var gained = [medal]
        gained.append(contentsOf: awardSets())
        return gained
    }

    /// Class and grand medals that the current singles now complete.
    @discardableResult
    mutating func awardSets() -> [BuddyMedal] {
        var gained: [BuddyMedal] = []
        for medalClass in BuddyMedalClass.allCases {
            let need = medalClass.acts.compactMap { Self.medal(for: $0) }
            if need.allSatisfy(earned.contains), earned.insert(medalClass.medal).inserted {
                gained.append(medalClass.medal)
            }
        }
        let sets = BuddyMedalClass.allCases.map(\.medal)
        if sets.allSatisfy(earned.contains), earned.insert(.grand).inserted {
            gained.append(.grand)
        }
        return gained
    }
}
