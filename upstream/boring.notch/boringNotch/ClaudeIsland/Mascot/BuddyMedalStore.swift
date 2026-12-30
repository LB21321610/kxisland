//
//  BuddyMedalStore.swift
//  boringNotch
//
//  kxisland: medals earned on this Mac, and whether the collection has been
//  opened since the last new one. Lives in UserDefaults with the other
//  kxisland settings.
//

import Combine
import Foundation

@MainActor
final class BuddyMedalStore: ObservableObject {
    static let shared = BuddyMedalStore()
    static let earnedKey = "kxisland.buddyMedals"
    static let seenKey = "kxisland.buddyMedalsSeen"

    @Published private(set) var book: BuddyMedalBook
    /// New medals the collection page has not shown yet.
    @Published private(set) var hasUnseen = false

    private var seen: Set<String>
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        book = BuddyMedalBook(ids: defaults.stringArray(forKey: Self.earnedKey) ?? [])
        seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        save()
        refreshUnseen()
    }

    /// A listed act finished in the real notch. Returns the medals just earned.
    @discardableResult
    func sawLive(_ act: BuddyAct) -> [BuddyMedal] {
        var next = book
        let gained = next.saw(act)
        guard !gained.isEmpty else { return [] }
        book = next
        save()
        refreshUnseen()
        return gained
    }

    /// The collection is on screen: the unread mark can go.
    /// Writing UserDefaults posts a change notification, and the medal board
    /// reports visibility from `updateNSView`. A write that changes nothing
    /// would refresh SwiftUI, which would mark seen again, forever.
    func markSeen() {
        let next = Set(book.ids)
        guard next != seen else { return }
        seen = next
        defaults.set(Array(seen).sorted(), forKey: Self.seenKey)
        refreshUnseen()
    }

    /// The board stays reachable while the buddy is hidden, if anything was earned.
    var showsBoard: Bool { Self.collectionIsReachable || !book.ids.isEmpty }

    nonisolated static var collectionIsReachable: Bool {
        (UserDefaults.standard.object(forKey: "showNotHumanFace") as? Bool ?? true) // on by default, see Constants
            || !(UserDefaults.standard.stringArray(forKey: earnedKey) ?? []).isEmpty
    }

    #if DEBUG
    func reset() {
        book = BuddyMedalBook()
        seen = []
        defaults.removeObject(forKey: Self.earnedKey)
        defaults.removeObject(forKey: Self.seenKey)
        refreshUnseen()
    }
    #endif

    private func save() {
        let ids = book.persistedIDs
        guard defaults.stringArray(forKey: Self.earnedKey) != ids else { return }
        defaults.set(ids, forKey: Self.earnedKey)
    }

    private func refreshUnseen() {
        let next = BuddyMedalRules.hasUnseen(earned: book.ids, seen: Array(seen))
        guard hasUnseen != next else { return }
        hasUnseen = next
    }
}
