//
//  NotchTabsModel.swift
//  boringNotch
//
//  kxisland: the open notch's tabs as the user arranged them (Settings >
//  Appearance). Follows the saved settings, and leaves a tab that was just
//  turned off. Hiding a tab hides its button only: Claude's cards, the usage
//  gauges and the weather alerts have their own switches.
//

import Combine
import Defaults
import Foundation
import SwiftUI

extension NotchTab {
    var view: NotchViews {
        switch self {
        case .home: return .home
        case .shelf: return .shelf
        case .claude: return .claude
        case .usage: return .usage
        case .weather: return .weather
        case .sports: return .sports
        }
    }

    /// Key in Localizable.xcstrings.
    var title: String {
        switch self {
        case .home: return "Home"
        case .shelf: return "Shelf"
        case .claude: return "Claude"
        case .usage: return "Usage"
        case .weather: return "Weather"
        case .sports: return "Scores"
        }
    }

    /// The tab's picture, as large as a symbol of this font size: Claude's own mark, a symbol for the others.
    @ViewBuilder func icon(size: CGFloat) -> some View {
        if let symbol {
            Image(systemName: symbol).font(.system(size: size))
        } else {
            Image("AIIcons/claude", label: Text(verbatim: "Claude")).resizable().scaledToFit().frame(width: size * 1.1, height: size * 1.1)
        }
    }

    private var symbol: String? {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "tray.fill"
        case .claude: return nil
        case .usage: return "gauge.with.dots.needle.67percent"
        case .weather: return "cloud.sun.fill"
        case .sports: return "sportscourt.fill"
        }
    }
}

enum NotchTabSettings {
    static let orderKey = "kxisland.notchTabs.order"
    static let hiddenKey = "kxisland.notchTabs.hidden"
    /// Tabs saved as shown (Scores), see `NotchTab.savesShown`.
    static let shownKey = "kxisland.notchTabs.shown"

    static var layout: NotchTabLayout {
        let defaults = UserDefaults.standard
        return NotchTabLayout(order: defaults.string(forKey: orderKey), hidden: defaults.string(forKey: hiddenKey),
                              shown: defaults.string(forKey: shownKey),
                              shelfIsOn: Defaults[.boringShelf])
    }
}

@MainActor
final class NotchTabsModel: ObservableObject {
    static let shared = NotchTabsModel()

    @Published private(set) var layout = NotchTabSettings.layout

    private let coordinator = BoringViewCoordinator.shared
    /// The last view on screen that was not a hidden tab: where a visit to the
    /// hidden Claude tab (its "finished" line) started.
    private var lastReachable: NotchViews = .home
    private var viewCancellable: AnyCancellable?
    private var settingsObserver: NSObjectProtocol?

    private init() {
        viewCancellable = coordinator.$currentView.sink { [weak self] view in
            guard let self, self.isReachable(view) else { return }
            self.lastReachable = view
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { NotchTabsModel.shared.settingsDidChange() }
        }
    }

    // MARK: - Settings

    func setShown(_ tab: NotchTab, _ shown: Bool) {
        if tab == .shelf {
            Defaults[.boringShelf] = shown
        } else {
            var layout = NotchTabSettings.layout
            layout.setShown(tab, shown)
            UserDefaults.standard.set(layout.hiddenText, forKey: NotchTabSettings.hiddenKey)
            UserDefaults.standard.set(layout.shownText, forKey: NotchTabSettings.shownKey)
        }
        settingsDidChange()
    }

    func move(_ tab: NotchTab, to index: Int) {
        var layout = NotchTabSettings.layout
        layout.move(tab, to: index)
        UserDefaults.standard.set(layout.orderText, forKey: NotchTabSettings.orderKey)
        settingsDidChange()
    }

    private func settingsDidChange() {
        let new = NotchTabSettings.layout
        guard new != layout else { return }
        let old = layout
        layout = new
        ClaudeIslandModel.logger.info("tabs: \(new.visible.map(\.rawValue).joined(separator: ","), privacy: .public)")

        // The tab on screen was turned off. A view opened while its tab was
        // already off stays, and so does a card that popped out.
        guard let tab = NotchTab.allCases.first(where: { $0.view == coordinator.currentView }),
              old.isShown(tab), !new.isShown(tab) else { return }
        if tab == .claude, ClaudePopoutController.shared.presentation != nil { return }
        withAnimation(.smooth) { coordinator.currentView = .home }
    }

    // MARK: - Where to go back to

    /// False for a hidden tab. The devices page is not a tab: always true.
    private func isReachable(_ view: NotchViews) -> Bool {
        NotchTab.allCases.first { $0.view == view }.map(layout.isShown) ?? true
    }

    /// `view`, or Home when its tab is off.
    func resolved(_ view: NotchViews) -> NotchViews {
        isReachable(view) ? view : .home
    }

    /// What "Remember last tab" keeps when the notch closes on `view`.
    func remembered(_ view: NotchViews) -> NotchViews {
        isReachable(view) ? view : resolved(lastReachable)
    }
}
