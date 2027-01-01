//
//  BuddyOutfitStore.swift
//  boringNotch
//
//  kxisland: the days spent with the buddy on this Mac, and what each skin
//  has on. Lives in UserDefaults with the other kxisland settings.
//

import Combine
import Foundation

@MainActor
final class BuddyOutfitStore: ObservableObject {
    static let shared = BuddyOutfitStore()
    static let daysKey = "kxisland.buddyDays"
    static let lastDayKey = "kxisland.buddyLastDay"
    static let outfitKey = "kxisland.buddyOutfit"
    static let seenKey = "kxisland.buddyOutfitSeen"

    @Published private(set) var days: BuddyDays
    /// Every skin keeps its own on while another one is worn.
    @Published private(set) var outfits: [BuddySkin: [BuddySlot: BuddyPiece]] = [:]
    /// New pieces that Settings has not shown yet.
    @Published private(set) var unseen: Set<BuddyPiece> = []

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        days = BuddyDays(count: defaults.integer(forKey: Self.daysKey), last: defaults.string(forKey: Self.lastDayKey))
        for piece in (defaults.stringArray(forKey: Self.outfitKey) ?? []).compactMap(BuddyPiece.init(rawValue:)) where days.has(piece) { outfits[piece.skin, default: [:]][piece.slot] = piece }
        refreshUnseen()
    }

    /// The buddy is out, and somebody is there. Asked often; returns what this day brings.
    @discardableResult
    func checkIn(now: Date = Date()) -> [BuddyPiece] {
        var next = days
        let isNew = next.checkIn(now)
        guard next != days else { return [] }
        let given = BuddyPiece.allCases.filter { next.has($0) && !days.has($0) }
        days = next
        defaults.set(next.count, forKey: Self.daysKey)
        defaults.set(next.last, forKey: Self.lastDayKey)
        refreshUnseen()
        return isNew ? given : []
    }

    func outfit(of skin: BuddySkin) -> [BuddySlot: BuddyPiece] { outfits[skin] ?? [:] }
    func wears(_ piece: BuddyPiece) -> Bool { outfit(of: piece.skin)[piece.slot] == piece }
    func hasUnseen(of skin: BuddySkin) -> Bool { unseen.contains { $0.skin == skin } }

    /// Puts it on, in place of what is there, or takes it off.
    func toggle(_ piece: BuddyPiece) {
        guard days.has(piece) else { return }
        outfits[piece.skin, default: [:]][piece.slot] = wears(piece) ? nil : piece
        defaults.set(outfits.values.flatMap(\.values).map(\.rawValue).sorted(), forKey: Self.outfitKey)
    }

    /// The pieces of this skin are on screen. Writes only what changes: see `BuddyMedalStore.markSeen`.
    func markSeen(_ skin: BuddySkin) {
        guard hasUnseen(of: skin) else { return }
        defaults.set(BuddyPiece.allCases.filter { days.has($0) && ($0.skin == skin || !unseen.contains($0)) }.map(\.rawValue), forKey: Self.seenKey)
        refreshUnseen()
    }

    private func refreshUnseen() {
        let seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? []), next = Set(BuddyPiece.allCases.filter { days.has($0) && !seen.contains($0.rawValue) })
        if unseen != next { unseen = next }
    }

    #if DEBUG
    /// As if it had been around for so many days, the last one today; 0: everything is forgotten.
    func reset(days count: Int) {
        for key in [Self.daysKey, Self.lastDayKey, Self.outfitKey, Self.seenKey] { defaults.removeObject(forKey: key) }
        outfits = [:]
        days = BuddyDays(count: count - 1)
        refreshUnseen()
        if count > 0 { checkIn() }
    }
    #endif
}
