//
//  BuddySkinStore.swift
//  boringNotch
//
//  kxisland: the skins earned on this Mac, and the one the notch buddy wears.
//  Lives in UserDefaults with the other kxisland settings.
//

import Combine
import Foundation

@MainActor
final class BuddySkinStore: ObservableObject {
    static let shared = BuddySkinStore()
    static let sinceKey = "kxisland.buddySkinsSince"
    static let ownedKey = "kxisland.buddySkins"
    static let seenKey = "kxisland.buddySkinsSeen"
    static let wornKey = "kxisland.buddySkin"

    @Published private(set) var wardrobe: BuddyWardrobe
    @Published private(set) var worn = BuddySkin.monster
    /// New skins the shop has not shown yet.
    @Published private(set) var hasUnseen = false

    /// Only of skins whose clips are in the app.
    private let repertoires: [BuddySkin: BuddyRepertoire]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, repertoire: (BuddySkin) -> BuddyRepertoire? = BuddyRepertoire.bundled) {
        self.defaults = defaults
        repertoires = Dictionary(uniqueKeysWithValues: BuddySkin.allCases.compactMap { skin in repertoire(skin).map { (skin, $0) } })
        wardrobe = BuddyWardrobe(since: defaults.object(forKey: Self.sinceKey) as? Date, ids: defaults.stringArray(forKey: Self.ownedKey) ?? [])
        if let chosen = defaults.string(forKey: Self.wornKey).flatMap(BuddySkin.init(rawValue:)), canWear(chosen) { worn = chosen }
        refreshUnseen()
    }

    var repertoire: BuddyRepertoire { repertoire(of: worn) }
    func repertoire(of skin: BuddySkin) -> BuddyRepertoire { repertoires[skin] ?? .monster }
    func isReady(_ skin: BuddySkin) -> Bool { repertoires[skin] != nil }
    func canWear(_ skin: BuddySkin) -> Bool { wardrobe.has(skin) && isReady(skin) }

    func wear(_ skin: BuddySkin) {
        guard skin != worn, canWear(skin) else { return }
        worn = skin
        defaults.set(skin.rawValue, forKey: Self.wornKey)
    }

    /// The buddy stands in the notch.
    func begin(now: Date = Date()) { change { $0.begin(now) } }

    /// Asked often; returns the skins just given.
    @discardableResult
    func collect(now: Date = Date()) -> [BuddySkin] { change { $0.collect(now) } }

    /// The shop is on screen. Writes only what changes: see `BuddyMedalStore.markSeen`.
    func markSeen() {
        guard hasUnseen else { return }
        defaults.set(wardrobe.ids, forKey: Self.seenKey)
        refreshUnseen()
    }

    private func change<Result>(_ action: (inout BuddyWardrobe) -> Result) -> Result {
        var next = wardrobe
        let result = action(&next)
        guard next != wardrobe else { return result }
        if next.since != wardrobe.since { defaults.set(next.since, forKey: Self.sinceKey) }
        if next.ids != wardrobe.ids { defaults.set(next.ids, forKey: Self.ownedKey) }
        wardrobe = next
        refreshUnseen()
        return result
    }

    private func refreshUnseen() {
        let next = !Set(wardrobe.ids).isSubset(of: defaults.stringArray(forKey: Self.seenKey) ?? [])
        if hasUnseen != next { hasUnseen = next }
    }

    #if DEBUG
    /// The buddy has been there since then; nil: never, and everything is forgotten.
    func reset(since: Date?) {
        for key in [Self.sinceKey, Self.ownedKey, Self.seenKey, Self.wornKey] { defaults.removeObject(forKey: key) }
        if let since { defaults.set(since, forKey: Self.sinceKey) }
        worn = .monster
        wardrobe = BuddyWardrobe(since: since)
        refreshUnseen()
    }
    #endif
}
