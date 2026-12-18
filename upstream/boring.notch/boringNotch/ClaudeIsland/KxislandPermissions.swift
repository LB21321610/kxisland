//
//  KxislandPermissions.swift
//  boringNotch
//
//  kxisland: what macOS has allowed this app, and how to ask for each, for
//  Settings > Get started (the one place that asks). Nothing here asks on its
//  own: every request starts from a button.
//
//  System audio recording has no public status call. Its status and request
//  use the TCC SPI (`TCCAccessPreflight` / `TCCAccessRequest`, loaded with
//  dlopen, the way Apple's own AudioCap sample does); if the symbols are
//  missing the row falls back to what the music bars report.
//

import AppKit
import ApplicationServices
import AVFoundation
import CoreBluetooth
import CoreLocation
import EventKit
import os

enum KxislandPermissionState: Equatable {
    case granted
    /// macOS has not asked yet: the button shows the system dialog.
    case notAsked
    /// Said no (or turned off in System Settings): the button opens System Settings.
    case denied
    /// For automation: the app is not running, so macOS can't ask or tell, and
    /// no earlier answer is known.
    case appNotRunning
    /// macOS gives no answer (no camera, SPI missing).
    case unknown
}

@MainActor
final class KxislandPermissions: ObservableObject {
    static let shared = KxislandPermissions()
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kxisland", category: "ClaudeIsland")

    @Published private(set) var accessibility: KxislandPermissionState = .unknown
    @Published private(set) var audioCapture: KxislandPermissionState = .unknown
    @Published private(set) var camera: KxislandPermissionState = .unknown
    @Published private(set) var calendar: KxislandPermissionState = .unknown
    @Published private(set) var reminders: KxislandPermissionState = .unknown
    @Published private(set) var location: KxislandPermissionState = .unknown
    @Published private(set) var bluetooth: KxislandPermissionState = .unknown
    @Published private(set) var automation: [String: KxislandPermissionState] = [:]
    @Published private(set) var hasCamera = true
    @Published private(set) var busy: Set<String> = []

    /// The AX dialog is shown only once per app; after that the button opens System Settings.
    private static let askedAccessibilityKey = "kxisland.getStarted.askedAccessibility"

    /// Players macOS allowed, kept because a player that is not running can't
    /// be checked: the row must not ask again after a restart.
    private static let automationGrantedKey = "kxisland.getStarted.automationGranted"

    private var bluetoothAsker: BluetoothAsker?

    private init() {
        for bundleID in UserDefaults.standard.stringArray(forKey: Self.automationGrantedKey) ?? [] {
            automation[bundleID] = .granted
        }
    }

    // MARK: Status

    func refresh() {
        accessibility = AXIsProcessTrusted()
            ? .granted
            : (UserDefaults.standard.bool(forKey: Self.askedAccessibilityKey) ? .denied : .notAsked)
        audioCapture = Self.audioCaptureState()
        hasCamera = AVCaptureDevice.default(for: .video) != nil
        camera = hasCamera ? Self.state(AVCaptureDevice.authorizationStatus(for: .video)) : .unknown
        calendar = Self.state(EKEventStore.authorizationStatus(for: .event))
        reminders = Self.state(EKEventStore.authorizationStatus(for: .reminder))
        location = Self.state(WeatherLocationProvider.shared.authorization)
        bluetooth = Self.state(CBManager.authorization)
        refreshAutomation()
    }

    /// Players whose status check has not returned yet. The check can hang
    /// (seen with Spotify 1.2 on macOS 26: AEDeterminePermissionToAutomateTarget
    /// never returned, also from a bare test tool), so a stuck one is not asked
    /// again and its row keeps its last state.
    private var automationChecks: Set<String> = []

    private func refreshAutomation() {
        for player in Self.players where player.isInstalled {
            let bundleID = player.bundleID
            guard player.isRunning else {
                setAutomation(bundleID, .appNotRunning)
                continue
            }
            guard !automationChecks.contains(bundleID) else { continue }
            automationChecks.insert(bundleID)
            Thread.detachNewThread {
                let state = Self.automationState(bundleID: bundleID, ask: false)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let permissions = KxislandPermissions.shared
                        permissions.automationChecks.remove(bundleID)
                        permissions.setAutomation(bundleID, state)
                    }
                }
            }
        }
    }

    private func setAutomation(_ bundleID: String, _ state: KxislandPermissionState) {
        // No answer (not running, or the check failed) says nothing about the
        // permission: keep what macOS or requestAutomation said before.
        let known = automation[bundleID]
        if state == .unknown, let known, known != .appNotRunning { return }
        if state == .appNotRunning, known == .granted || known == .denied { return }
        guard known != state else { return }
        automation[bundleID] = state
        let granted = automation.filter { $0.value == .granted }.keys.sorted()
        UserDefaults.standard.set(granted, forKey: Self.automationGrantedKey)
    }

    // MARK: Requests

    func requestAccessibility() {
        if accessibility == .denied { return Self.openPrivacy("Privacy_Accessibility") }
        UserDefaults.standard.set(true, forKey: Self.askedAccessibilityKey)
        Self.logger.notice("get started: asking for accessibility")
        Task {
            _ = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
            refresh()
        }
    }

    func requestAudioCapture() {
        if audioCapture == .denied { return Self.openPrivacy("Privacy_ScreenCapture") }
        guard let request = TCCSPI.request else { return Self.openPrivacy("Privacy_ScreenCapture") }
        Self.logger.notice("get started: asking for system audio recording")
        request(TCCSPI.audioCaptureService, nil) { granted in
            DispatchQueue.main.async {
                Self.logger.notice("get started: system audio recording granted=\(granted, privacy: .public)")
                KxislandPermissions.shared.refresh()
            }
        }
    }

    func requestCamera() {
        if camera == .denied { return Self.openPrivacy("Privacy_Camera") }
        Self.logger.notice("get started: asking for camera")
        AVCaptureDevice.requestAccess(for: .video) { _ in
            DispatchQueue.main.async {
                WebcamManager.shared.checkAndRequestVideoAuthorization()
                KxislandPermissions.shared.refresh()
            }
        }
    }

    func requestCalendar() {
        if calendar == .denied { return Self.openPrivacy("Privacy_Calendars") }
        Self.logger.notice("get started: asking for calendar")
        Task {
            // Asks when not determined, then loads the calendars.
            await CalendarManager.shared.checkCalendarAuthorization()
            refresh()
        }
    }

    func requestReminders() {
        if reminders == .denied { return Self.openPrivacy("Privacy_Reminders") }
        Self.logger.notice("get started: asking for reminders")
        Task {
            await CalendarManager.shared.checkReminderAuthorization()
            refresh()
        }
    }

    func requestLocation() {
        let provider = WeatherLocationProvider.shared
        if location == .denied || !provider.servicesEnabled {
            NSWorkspace.shared.open(WeatherLocationProvider.privacySettingsURL)
            return
        }
        Self.logger.notice("get started: asking for location")
        provider.requestAuthorization()
    }

    func requestBluetooth() {
        if bluetooth == .denied { return Self.openPrivacy("Privacy_Bluetooth") }
        Self.logger.notice("get started: asking for Bluetooth")
        // Creating a central manager is what shows the dialog. It is dropped
        // once macOS has answered; Settings > Devices makes its own.
        bluetoothAsker = BluetoothAsker { [weak self] in
            self?.bluetoothAsker = nil
            self?.refresh()
        }
    }

    /// Automation can only be asked while the player runs: start it hidden if
    /// needed, then send it one harmless Apple event ("get player state"),
    /// which shows the macOS dialog the first time. The answer to that event
    /// is the status (the status call itself can hang, see above).
    func requestAutomation(_ player: Player) {
        let wasDenied = automation[player.bundleID] == .denied
        // Turned on in System Settings since? Only a running player can tell.
        if wasDenied, !player.isRunning { return Self.openPrivacy("Privacy_Automation") }
        guard !busy.contains(player.bundleID) else { return }
        busy.insert(player.bundleID)
        Self.logger.notice("get started: asking to control \(player.bundleID, privacy: .public)")
        Task {
            if !player.isRunning, let url = player.url {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.hides = true
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                // Give it a moment to answer Apple events.
                for _ in 0..<20 where !player.isRunning {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                try? await Task.sleep(for: .seconds(1))
            }
            let bundleID = player.bundleID
            let result: KxislandPermissionState
            do {
                try await AppleScriptHelper.executeVoid("""
                    with timeout of 120 seconds
                        tell application id "\(bundleID)" to get player state
                    end timeout
                    """)
                result = .granted
            } catch {
                let code = (error as NSError).userInfo[NSAppleScript.errorNumber] as? Int
                result = code == Int(errAEEventNotPermitted) ? .denied : .unknown
                Self.logger.notice("get started: control \(bundleID, privacy: .public) error \(code ?? 0, privacy: .public)")
            }
            Self.logger.notice("get started: control \(bundleID, privacy: .public) -> \(String(describing: result), privacy: .public)")
            busy.remove(bundleID)
            if result != .unknown { setAutomation(bundleID, result) }
            if wasDenied, result != .granted { Self.openPrivacy("Privacy_Automation") }
        }
    }

    // MARK: Players

    struct Player: Identifiable, Sendable {
        let bundleID: String
        let name: String
        var id: String { bundleID }

        var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
        var isInstalled: Bool { url != nil }
        var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    }

    /// The players kxisland sends Apple events to (play/pause, volume, lyrics).
    static let players: [Player] = [
        Player(bundleID: "com.apple.Music", name: "Music"),
        Player(bundleID: "com.spotify.client", name: "Spotify"),
    ]

    // MARK: Helpers

    static func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func state(_ status: AVAuthorizationStatus) -> KxislandPermissionState {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        @unknown default: return .unknown
        }
    }

    private static func state(_ status: EKAuthorizationStatus) -> KxislandPermissionState {
        switch status {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        // Write-only is not enough to show events: ask again in System Settings.
        case .denied, .restricted, .writeOnly: return .denied
        @unknown default: return .unknown
        }
    }

    private static func state(_ status: CLAuthorizationStatus) -> KxislandPermissionState {
        if WeatherLocationProvider.allows(status) { return .granted }
        switch status {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        default: return .unknown
        }
    }

    private static func state(_ status: CBManagerAuthorization) -> KxislandPermissionState {
        switch status {
        case .allowedAlways: return .granted
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        @unknown default: return .unknown
        }
    }

    private static func audioCaptureState() -> KxislandPermissionState {
        guard let preflight = TCCSPI.preflight else { return .unknown }
        switch preflight(TCCSPI.audioCaptureService, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .notAsked
        }
    }

    /// Blocks while macOS shows its dialog when `ask` is true: call off the main thread.
    nonisolated static func automationState(bundleID: String, ask: Bool) -> KxislandPermissionState {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(procNotFound): return .appNotRunning
        default: return .unknown
        }
    }
}

// MARK: - TCC SPI (system audio recording)

private enum TCCSPI {
    typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    static let audioCaptureService = "kTCCServiceAudioCapture" as CFString

    private static let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static let preflight: Preflight? = {
        guard let handle, let symbol = dlsym(handle, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    static let request: Request? = {
        guard let handle, let symbol = dlsym(handle, "TCCAccessRequest") else { return nil }
        return unsafeBitCast(symbol, to: Request.self)
    }()
}

// MARK: - Bluetooth dialog

private final class BluetoothAsker: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private let done: @MainActor () -> Void

    init(done: @escaping @MainActor () -> Void) {
        self.done = done
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Called once macOS knows the answer (right away if it already did).
        guard CBManager.authorization != .notDetermined else { return }
        MainActor.assumeIsolated { done() }
    }
}
