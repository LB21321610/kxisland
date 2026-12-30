//
//  NotchTabLayout.swift
//  boringNotch
//
//  kxisland: which tabs the open notch shows, and in what order. Foundation
//  only, so it can be tested on its own.
//
//  To add a tab: a case here (its place in the list is its default place), its
//  view, title and icon in NotchTabsModel.swift, and the view itself in
//  ContentView's switch. The tab bar, Settings and its preview follow.
//

import Foundation

enum NotchTab: String, CaseIterable, Identifiable {
    case home, shelf, claude, usage, weather, sports

    var id: String { rawValue }

    /// Home stays: the notch goes back to it when it closes.
    var canHide: Bool { self != .home }

    /// Saved as shown rather than hidden. It was off by default until kx.23, so
    /// tabs arranged before then have it off unless it was turned on.
    var savesShown: Bool { self == .sports }
}

/// Order and hidden tabs are saved apart, both as IDs. A tab the saved order
/// does not know (added by an update) therefore shows, at the end; IDs this
/// version does not know (saved by a newer one) are kept as they are. Scores
/// is saved the other way round (`savesShown`), and shows until tabs are saved.
struct NotchTabLayout: Equatable {
    /// Every known tab once, plus unknown IDs in their saved places.
    private var orderIDs: [String]
    private var hiddenIDs: Set<String>
    private var shownIDs: Set<String>
    /// The shelf has its own switch, which also turns off dropping files.
    private let shelfIsOn: Bool

    init(order: String?, hidden: String?, shown: String? = nil, shelfIsOn: Bool) {
        var seen = Set<String>()
        orderIDs = (Self.ids(order) + NotchTab.allCases.map(\.rawValue)).filter { seen.insert($0).inserted }
        hiddenIDs = Set(Self.ids(hidden))
        shownIDs = Set(shown.map(Self.ids) ?? NotchTab.allCases.filter(\.savesShown).map(\.rawValue))
        self.shelfIsOn = shelfIsOn
    }

    private static func ids(_ text: String?) -> [String] {
        (text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var orderText: String { orderIDs.joined(separator: ",") }
    var hiddenText: String { hiddenIDs.sorted().joined(separator: ",") }
    var shownText: String { shownIDs.sorted().joined(separator: ",") }

    /// Every tab, hidden ones in their place.
    var order: [NotchTab] { orderIDs.compactMap(NotchTab.init(rawValue:)) }
    var visible: [NotchTab] { order.filter(isShown) }

    func isShown(_ tab: NotchTab) -> Bool {
        switch tab {
        case .home: return true
        case .shelf: return shelfIsOn
        default: return tab.savesShown ? shownIDs.contains(tab.rawValue) : !hiddenIDs.contains(tab.rawValue)
        }
    }

    /// Home and the shelf are not decided here (see `isShown`).
    mutating func setShown(_ tab: NotchTab, _ shown: Bool) {
        guard tab.canHide, tab != .shelf else { return }
        if tab.savesShown {
            if shown { shownIDs.insert(tab.rawValue) } else { shownIDs.remove(tab.rawValue) }
        } else {
            if shown { hiddenIDs.remove(tab.rawValue) } else { hiddenIDs.insert(tab.rawValue) }
        }
    }

    /// `index` counts in `order`; out of range means first or last.
    mutating func move(_ tab: NotchTab, to index: Int) {
        var tabs = order
        guard let from = tabs.firstIndex(of: tab) else { return }
        tabs.remove(at: from)
        tabs.insert(tab, at: min(max(index, 0), tabs.count))
        var next = tabs.makeIterator()
        orderIDs = orderIDs.map { NotchTab(rawValue: $0) == nil ? $0 : next.next()?.rawValue ?? $0 }
    }
}
