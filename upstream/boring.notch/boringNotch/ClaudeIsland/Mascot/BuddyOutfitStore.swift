//
//  BuddyOutfitStore.swift
//  boringNotch
//
//  kxisland: the days spent with the buddy on this Mac, and what the little
//  monster has on. Lives in UserDefaults with the other kxisland settings.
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
    @Published private(set) var outfit: [BuddySlot: BuddyPiece] = [:]
    /// New pieces that Settings has not shown yet.
    @Published private(set) var hasUnseen = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        days = BuddyDays(count: defaults.integer(forKey: Self.daysKey), last: defaults.string(forKey: Self.lastDayKey))
        for piece in (defaults.stringArray(forKey: Self.outfitKey) ?? []).compactMap(BuddyPiece.init(rawValue:)) where days.has(piece) { outfit[piece.slot] = piece }
        refreshUnseen()
    }

    /// The buddy is out, and somebody is there. Asked often; returns what this day brings.
    @discardableResult
    func checkIn(now: Date = Date()) -> [BuddyPiece] {
        var next = days
        let isNew = next.checkIn(now)
        guard next != days else { return [] }
        let given = next.owned.filter { !days.has($0) }
        days = next
        defaults.set(next.count, forKey: Self.daysKey)
        defaults.set(next.last, forKey: Self.lastDayKey)
        refreshUnseen()
        return isNew ? given : []
    }

    func wears(_ piece: BuddyPiece) -> Bool { outfit[piece.slot] == piece }

    /// Puts it on, in place of what is there, or takes it off.
    func toggle(_ piece: BuddyPiece) {
        guard days.has(piece) else { return }
        outfit[piece.slot] = wears(piece) ? nil : piece
        defaults.set(outfit.values.map(\.rawValue).sorted(), forKey: Self.outfitKey)
    }

    /// The pieces are on screen. Writes only what changes: see `BuddyMedalStore.markSeen`.
    func markSeen() {
        guard hasUnseen else { return }
        defaults.set(days.owned.map(\.rawValue), forKey: Self.seenKey)
        refreshUnseen()
    }

    private func refreshUnseen() {
        let next = !Set(days.owned.map(\.rawValue)).isSubset(of: defaults.stringArray(forKey: Self.seenKey) ?? [])
        if hasUnseen != next { hasUnseen = next }
    }

    #if DEBUG
    /// As if it had been around for so many days, the last one today; 0: everything is forgotten.
    func reset(days count: Int) {
        for key in [Self.daysKey, Self.lastDayKey, Self.outfitKey, Self.seenKey] { defaults.removeObject(forKey: key) }
        outfit = [:]
        days = BuddyDays(count: count - 1)
        refreshUnseen()
        if count > 0 { checkIn() }
    }
    #endif
}
