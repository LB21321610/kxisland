//
//  ClaudeCompletionLine.swift
//  boringNotch
//
//  kxisland: how the notch says Claude (or Codex) finished a turn. By default a
//  line slides out under the camera instead of the whole notch opening, and
//  nothing shows while the session's own terminal or app is in front (you are
//  already looking at it).
//

import AppKit
import Combine
import OpenIslandCore
import SwiftUI

enum ClaudeCompletionStyle: String, CaseIterable, Identifiable {
    /// A line under the camera; click it to open the Claude tab.
    case line
    /// The notch opens with the finished card (the behaviour before 2026-12-17).
    case card
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return String(localized: "Line under the camera")
        case .card: return String(localized: "Open the notch")
        case .off: return String(localized: "Off")
        }
    }
}

enum ClaudeCompletionSettings {
    static let styleKey = "kxisland.claudeCompletionStyle"
    /// Lines that waited this long (notch open, other lines) are dropped.
    static let lineExpiry: TimeInterval = 30
    static let blockedRetry: TimeInterval = 1

    /// Unset: people who had turned the finished card off stay off; everyone
    /// else gets the line.
    static var style: ClaudeCompletionStyle {
        if let raw = UserDefaults.standard.string(forKey: styleKey),
           let style = ClaudeCompletionStyle(rawValue: raw) {
            return style
        }
        let oldEnabled = UserDefaults.standard.object(forKey: ClaudePopoutSettings.completionEnabledKey) as? Bool ?? true
        return oldEnabled ? .line : .off
    }
}

// MARK: - Is the session's terminal in front?

enum ClaudeSessionFocus {
    /// Bundle ids for the `terminalApp` names Open Island's hooks report
    /// (ClaudeHooks.inferTerminalApp), lowercased.
    private static let bundleIDs: [String: [String]] = [
        "iterm": ["com.googlecode.iterm2"],
        "ghostty": ["com.mitchellh.ghostty"],
        "terminal": ["com.apple.Terminal"],
        "warp": ["dev.warp.Warp-Stable", "dev.warp.Warp"],
        "wezterm": ["com.github.wez.wezterm"],
        "kaku": ["fun.tw93.kaku"],
        "rex": ["com.superlogical.rex"],
        "cmux": ["com.cmuxterm.app"],
        "vs code": ["com.microsoft.VSCode"],
        "vs code insiders": ["com.microsoft.VSCodeInsiders"],
        "cursor": ["com.todesktop.230313mzl4w4u92"],
        "windsurf": ["com.exafunction.windsurf"],
        "trae": ["com.trae.app", "cn.trae.app"],
        "zed": ["dev.zed.Zed"],
        "claude.app": ["com.anthropic.claudefordesktop"],
        "codex.app": ["com.openai.codex"],
        "workbuddy": [WorkBuddyApp.china.bundleID],
        "workbuddy ai": [WorkBuddyApp.global.bundleID],
        "conductor": ["com.conductor.app"],
    ]

    /// Multiplexers do not say which terminal they run in: any terminal counts.
    private static let multiplexers: Set<String> = ["zellij", "tmux"]

    private static let terminalBundleIDs: Set<String> = Set(
        ["iterm", "ghostty", "terminal", "warp", "wezterm", "kaku", "rex", "cmux"]
            .flatMap { bundleIDs[$0] ?? [] }
    )

    /// True when the app the session runs in is the frontmost app.
    static func isFrontmost(terminalApp: String?, frontmost: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) -> Bool {
        guard let terminalApp, let frontmost else { return false }
        let name = terminalApp.lowercased()
        let bundleID = frontmost.bundleIdentifier ?? ""
        if let ids = bundleIDs[name] { return ids.contains(bundleID) }
        if multiplexers.contains(name) { return terminalBundleIDs.contains(bundleID) }
        // JetBrains IDEs and anything else: compare the app's name.
        guard let appName = frontmost.localizedName?.lowercased(), !appName.isEmpty else { return false }
        return appName == name || appName.hasPrefix(name) || name.hasPrefix(appName)
    }
}

// MARK: - The line

@MainActor
final class ClaudeCompletionLineModel: ObservableObject {
    static let shared = ClaudeCompletionLineModel()

    /// The finished turn being shown under the camera.
    @Published private(set) var current: ClaudeCompletionNotice?

    private var queue: [ClaudeCompletionNotice] = []
    private var queuedAt: [UUID: Date] = [:]
    private var hideTask: Task<Void, Never>?
    private var retryScheduled = false

    private init() {}

    func show(_ notice: ClaudeCompletionNotice) {
        // One line per session: a newer turn replaces a waiting one.
        queue.removeAll { $0.sessionID == notice.sessionID }
        queue.append(notice)
        queuedAt[notice.id] = Date()
        pump()
    }

    /// Clicked, or the notch opened on the Claude tab.
    func dismiss() {
        hideTask?.cancel()
        hideTask = nil
        current = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.pump() }
    }

    /// The line was clicked: opens the Claude view, also while its tab is off.
    func open(in vm: BoringViewModel) {
        dismiss()
        BoringViewCoordinator.shared.currentView = .claude
        withAnimation(.spring(response: 0.42, dampingFraction: 0.8)) {
            vm.open()
        }
    }

    /// Another line, a HUD, the Mac's charging notice, or an open / hidden notch.
    private var isBlocked: Bool {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery) {
            return true
        }
        if DeviceBatteryModel.shared.banner != nil
            || ClaudeQuotaAlertModel.shared.current != nil
            || WeatherAlertModel.shared.current != nil
            || SportsAlertModel.shared.current != nil || SportsAlertModel.shared.hasWaitingLine {
            return true
        }
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open {
            return true
        }
        return false
    }

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        let now = Date()
        queue.removeAll { notice in
            let expired = now.timeIntervalSince(queuedAt[notice.id] ?? now) > ClaudeCompletionSettings.lineExpiry
            if expired { queuedAt[notice.id] = nil }
            return expired
        }
        guard !queue.isEmpty else { return }
        if isBlocked {
            guard !retryScheduled else { return }
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + ClaudeCompletionSettings.blockedRetry) { [weak self] in
                self?.retryScheduled = false
                self?.pump()
            }
            return
        }
        let next = queue.removeFirst()
        queuedAt[next.id] = nil
        current = next
        ClaudeIslandModel.logger.notice("completion line: show session=\(next.sessionID, privacy: .public)")
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ClaudePopoutSettings.completionSeconds))
            guard !Task.isCancelled, let self else { return }
            self.current = nil
            try? await Task.sleep(for: .milliseconds(400))
            self.pump()
        }
    }
}

struct ClaudeCompletionBanner: View {
    let notice: ClaudeCompletionNotice
    @EnvironmentObject var vm: BoringViewModel
    @State private var bounce = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { ClaudeIslandStyle.accent }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: bounce)
            Text(verbatim: AgentToolTag.title(notice.title, tool: notice.tool))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
            Spacer(minLength: 4)
            Text("Done")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.horizontal, 6)
        // Ideal width 0: the row takes the width of the first row instead of widening the notch.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 18)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .onTapGesture { ClaudeCompletionLineModel.shared.open(in: vm) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { bounce += 1 }
        }
    }
}
