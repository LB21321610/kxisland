//
//  BoringViewCoordinator.swift
//  boringNotch
//
//  Created by Alexander on 2024-11-20.
//

import AppKit
import Combine
import Defaults
import SwiftUI

enum SneakContentType {
    case brightness
    case volume
    case backlight
    case music
    case mic
    case battery
    case download
}

struct sneakPeek {
    var show: Bool = false
    var type: SneakContentType = .music
    var value: CGFloat = 0
    var icon: String = ""
}

struct SharedSneakPeek: Codable {
    var show: Bool
    var type: String
    var value: String
    var icon: String
}

enum BrowserType {
    case chromium
    case safari
}

struct ExpandedItem {
    var show: Bool = false
    var type: SneakContentType = .battery
    var value: CGFloat = 0
    var browser: BrowserType = .chromium
}

@MainActor
class BoringViewCoordinator: ObservableObject {
    static let shared = BoringViewCoordinator()

    @Published var currentView: NotchViews = .home {
        didSet { if currentView != .shelf { tabBeforeDrag = nil } } // kxisland: left the shelf a drag had opened
    }
    @Published var helloAnimationRunning: Bool = false
    private var sneakPeekDispatch: DispatchWorkItem?
    private var expandingViewDispatch: DispatchWorkItem?
    private var hudEnableTask: Task<Void, Never>?

    @AppStorage("firstLaunch") var firstLaunch: Bool = true
    /// kxisland: the opening plays or the first-launch pages are not done. The
    /// Home tab is still empty, so nothing the user does opens the notch.
    var isBeforeFirstUse: Bool { firstLaunch || helloAnimationRunning }
    @AppStorage("showWhatsNew") var showWhatsNew: Bool = true
    @AppStorage("musicLiveActivityEnabled") var musicLiveActivityEnabled: Bool = true
    @AppStorage("currentMicStatus") var currentMicStatus: Bool = true

    @AppStorage("alwaysShowTabs") var alwaysShowTabs: Bool = true {
        didSet {
            if !alwaysShowTabs {
                openLastTabByDefault = false
                if ShelfStateViewModel.shared.isEmpty || !Defaults[.openShelfByDefault] || !Defaults[.boringShelf] { // kxisland: shelf off
                    currentView = .home
                }
            }
        }
    }

    @AppStorage("openLastTabByDefault") var openLastTabByDefault: Bool = false {
        didSet {
            if openLastTabByDefault {
                alwaysShowTabs = true
            }
        }
    }
    
    @Default(.hudReplacement) var hudReplacement: Bool
    
    // Legacy storage for migration
    @AppStorage("preferred_screen_name") private var legacyPreferredScreenName: String?
    
    // New UUID-based storage
    @AppStorage("preferred_screen_uuid") var preferredScreenUUID: String? {
        didSet {
            if let uuid = preferredScreenUUID {
                selectedScreenUUID = uuid
            }
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    @Published var selectedScreenUUID: String = NSScreen.main?.displayUUID ?? ""

    @Published var optionKeyPressed: Bool = true
    private var accessibilityObserver: Any?
    private var hudReplacementCancellable: AnyCancellable?

    private init() {
        // Perform migration from name-based to UUID-based storage
        if preferredScreenUUID == nil, let legacyName = legacyPreferredScreenName {
            // Try to find screen by name and migrate to UUID
            if let screen = NSScreen.screens.first(where: { $0.localizedName == legacyName }),
               let uuid = screen.displayUUID {
                preferredScreenUUID = uuid
                NSLog("✅ Migrated display preference from name '\(legacyName)' to UUID '\(uuid)'")
            } else {
                // Fallback to main screen if legacy screen not found
                preferredScreenUUID = NSScreen.main?.displayUUID
                NSLog("⚠️ Could not find display named '\(legacyName)', falling back to main screen")
            }
            // Clear legacy value after migration
            legacyPreferredScreenName = nil
        } else if preferredScreenUUID == nil {
            // No legacy value, use main screen
            preferredScreenUUID = NSScreen.main?.displayUUID
        }
        
        selectedScreenUUID = preferredScreenUUID ?? NSScreen.main?.displayUUID ?? ""
        // Observe changes to accessibility authorization and react accordingly
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.accessibilityAuthorizationChanged,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                if Defaults[.hudReplacement] {
                    await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                }
            }
        }

        // Observe changes to hudReplacement
        hudReplacementCancellable = Defaults.publisher(.hudReplacement)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }

                    self.hudEnableTask?.cancel()
                    self.hudEnableTask = nil

                    if change.newValue {
                        self.hudEnableTask = Task { @MainActor in
                            let granted = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                            if Task.isCancelled { return }

                            if granted {
                                await MediaKeyInterceptor.shared.start()
                            } else {
                                Defaults[.hudReplacement] = false
                            }
                        }
                    } else {
                        MediaKeyInterceptor.shared.stop()
                    }
                }
            }

        Task { @MainActor in
            helloAnimationRunning = firstLaunch

            if Defaults[.hudReplacement] {
                let authorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
                if !authorized {
                    Defaults[.hudReplacement] = false
                } else {
                    await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                }
            }
        }
    }
    
    @objc func sneakPeekEvent(_ notification: Notification) {
        let decoder = JSONDecoder()
        if let decodedData = try? decoder.decode(
            SharedSneakPeek.self, from: notification.userInfo?.first?.value as! Data)
        {
            let contentType =
                decodedData.type == "brightness"
                ? SneakContentType.brightness
                : decodedData.type == "volume"
                    ? SneakContentType.volume
                    : decodedData.type == "backlight"
                        ? SneakContentType.backlight
                        : decodedData.type == "mic"
                            ? SneakContentType.mic : SneakContentType.brightness

            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            let value = CGFloat((formatter.number(from: decodedData.value) ?? 0.0).floatValue)
            let icon = decodedData.icon

            print("Decoded: \(decodedData), Parsed value: \(value)")

            toggleSneakPeek(status: decodedData.show, type: contentType, value: value, icon: icon)

        } else {
            print("Failed to decode JSON data")
        }
    }

    func toggleSneakPeek(
        status: Bool, type: SneakContentType, duration: TimeInterval = 1.5, value: CGFloat = 0,
        icon: String = ""
    ) {
        sneakPeekDuration = duration
        if type != .music {
            // close()
            if !Defaults[.hudReplacement] {
                return
            }
        }
        Task { @MainActor in
            withAnimation(.smooth) {
                self.sneakPeek = .init(show: status, type: type, value: value, icon: icon)
            }
        }

        if type == .mic {
            currentMicStatus = value == 1
        }
    }

    private var sneakPeekDuration: TimeInterval = 1.5
    private var sneakPeekTask: Task<Void, Never>?

    // Helper function to manage sneakPeek timer using Swift Concurrency
    private func scheduleSneakPeekHide(after duration: TimeInterval) {
        sneakPeekTask?.cancel()

        sneakPeekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self = self, !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation {
                    self.toggleSneakPeek(status: false, type: .music)
                    self.sneakPeekDuration = 1.5
                }
            }
        }
    }

    @Published var sneakPeek: sneakPeek = .init() {
        didSet {
            if sneakPeek.show {
                scheduleSneakPeekHide(after: sneakPeekDuration)
            } else {
                sneakPeekTask?.cancel()
            }
        }
    }

    func toggleExpandingView(
        status: Bool,
        type: SneakContentType,
        value: CGFloat = 0,
        browser: BrowserType = .chromium
    ) {
        Task { @MainActor in
            // kxisland: while it shows, the closed notch hides its other rows; not for a row that is not drawn.
            if status, !self.drawsExpandedRow(type) { return }
            withAnimation(.smooth) {
                self.expandingView = .init(show: status, type: type, value: value, browser: browser)
            }
        }
    }

    /// kxisland: ContentView's own tests for the charging notice and the music row.
    private func drawsExpandedRow(_ type: SneakContentType) -> Bool {
        switch type {
        case .battery: return Defaults[.showPowerStatusNotifications]
        case .music: return musicLiveActivityEnabled && (MusicManager.shared.isPlaying || !MusicManager.shared.isPlayerIdle)
        default: return true
        }
    }

    private var expandingViewTask: Task<Void, Never>?

    @Published var expandingView: ExpandedItem = .init() {
        didSet {
            if expandingView.show {
                expandingViewTask?.cancel()
                let duration: TimeInterval = (expandingView.type == .download ? 2 : 3)
                let currentType = expandingView.type
                expandingViewTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(duration))
                    guard let self = self, !Task.isCancelled else { return }
                    self.toggleExpandingView(status: false, type: currentType)
                }
            } else {
                expandingViewTask?.cancel()
            }
        }
    }
    
    func showEmpty() {
        currentView = .home
    }

    // MARK: - kxisland: the tab after the notch closes

    /// Opened again within this time, the notch is still on the tab it closed on.
    private static let keepsTabFor: Duration = .seconds(10)
    private var tabResetTask: Task<Void, Never>?
    private var lastClosedAt: ContinuousClock.Instant?

    /// The tab a card or a drag takes the place of for a while.
    struct ReplacedTab {
        fileprivate let view: NotchViews
        /// When the notch had closed on it; nil when the notch was open.
        fileprivate let closedAt: ContinuousClock.Instant?
    }

    /// Set while the shelf shows only because something was dragged to the notch.
    private var tabBeforeDrag: ReplacedTab?

    /// Where the notch opens when no tab is kept: the shelf if it contains
    /// files and the user enables openShelfByDefault, otherwise Home.
    private var firstView: NotchViews {
        Defaults[.boringShelf] && !ShelfStateViewModel.shared.isEmpty && Defaults[.openShelfByDefault] ? .shelf : .home
    }

    /// "Remember last tab" is on, and no files on the shelf come first.
    private var remembersTab: Bool { openLastTabByDefault && firstView == .home }

    func replacedTab(notchIsOpen: Bool) -> ReplacedTab {
        ReplacedTab(view: currentView, closedAt: notchIsOpen ? nil : lastClosedAt)
    }

    /// The tab to go back to: the replaced one, unless its time ran out meanwhile.
    func view(for tab: ReplacedTab) -> NotchViews {
        guard let closedAt = tab.closedAt, !remembersTab else { return tab.view }
        return closedAt.duration(to: .now) < Self.keepsTabFor ? tab.view : firstView
    }

    /// Something is dragged to the notch. Call before opening it.
    func showShelfForDrag(notchIsOpen: Bool) {
        guard currentView != .shelf else { return }
        let tab = replacedTab(notchIsOpen: notchIsOpen)
        currentView = .shelf
        tabBeforeDrag = tab
    }

    /// Something was dropped: the shelf is now the tab in use.
    func dropped() { tabBeforeDrag = nil }

    /// Nothing was dropped: back to the tab the shelf took the place of.
    func dragLeft() {
        if let tab = tabBeforeDrag { currentView = view(for: tab) }
        tabBeforeDrag = nil
    }

    func notchClosed() {
        tabResetTask?.cancel()
        dragLeft()
        lastClosedAt = .now
        currentView = NotchTabsModel.shared.remembered(currentView) // not a tab that is off
        tabResetTask = Task { [weak self] in
            try? await Task.sleep(for: Self.keepsTabFor)
            // Open again, here or on another display: its next close starts over.
            guard let self, !Task.isCancelled, !self.remembersTab,
                  !ClaudeNotchRegistry.shared.viewModels.contains(where: { $0.notchState == .open }) else { return }
            self.currentView = self.firstView
        }
    }
}
