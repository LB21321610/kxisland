//
//  SportsAlertModel.swift
//  boringNotch
//
//  kxisland: score alerts. When the game is the one in the closed notch, its
//  score lights up in place. Otherwise a line slides out under the camera, in
//  the row the other lines use: devices first, then usage, weather, scores and
//  last "Claude finished". A line that has waited a minute is dropped: by then
//  it is no longer news. A newer one about the same game replaces it.
//

import AppKit
import Combine
import SwiftUI

struct SportsAlertItem: Identifiable, Equatable {
    let id = UUID()
    let news: SportsNews
    let createdAt: Date
}

@MainActor
final class SportsAlertModel: ObservableObject {
    static let shared = SportsAlertModel()

    static let bannerSeconds: TimeInterval = 3.5
    static let expiry: TimeInterval = 60

    /// The line being shown.
    @Published private(set) var current: SportsAlertItem?

    private var queue: [SportsAlertItem] = []
    private var hideTask: Task<Void, Never>?
    private var retryScheduled = false
    private var cancellables: Set<AnyCancellable> = []

    private init() {}

    /// A line is waiting that could show as soon as the row is free.
    var hasWaitingLine: Bool { !queue.isEmpty }

    func start() {
        guard cancellables.isEmpty else { return }
        let coordinator = BoringViewCoordinator.shared
        coordinator.$sneakPeek
            .combineLatest(coordinator.$expandingView, coordinator.$helloAnimationRunning)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.pump() }
            .store(in: &cancellables)
    }

    func tell(_ news: SportsNews) {
        ClaudeIslandModel.logger.notice("sports: news \(String(describing: news.kind), privacy: .public) \(news.game.id, privacy: .public) \(news.game.sides.map { $0.score ?? "-" }.joined(separator: ":"), privacy: .public)")
        // Already in front of the user.
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.notchState == .open, BoringViewCoordinator.shared.currentView == .sports { return }
        queue.removeAll { $0.news.game.id == news.game.id }
        queue.append(SportsAlertItem(news: news, createdAt: Date()))
        pump()
    }

    func clear() {
        queue.removeAll()
        hideTask?.cancel()
        current = nil
    }

    /// The line was clicked: that game's detail, also while the tab is off.
    func open(in vm: BoringViewModel) {
        guard let item = current else { return }
        hideTask?.cancel()
        current = nil
        SportsModel.shared.open(item.news.game, in: vm)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.pump() }
    }

    private func isInClosedNotch(_ item: SportsAlertItem) -> Bool {
        guard let vm = ClaudeNotchRegistry.shared.selectedViewModel, SportsClosedModel.shared.isShowing(in: vm) else { return false }
        // The volume bar can take the first row too.
        if BoringViewCoordinator.shared.isInlineHUDShowing { return false }
        return SportsClosedModel.shared.shown?.game.id == item.news.game.id
    }

    private var isBlocked: Bool {
        let coordinator = BoringViewCoordinator.shared
        if coordinator.sneakPeek.show || (coordinator.expandingView.show && coordinator.expandingView.type == .battery) { return true }
        if coordinator.helloAnimationRunning { return true }
        // Lines that go first, showing or waiting.
        if DeviceBatteryModel.shared.banner != nil || DeviceBatteryModel.shared.hasWaitingBanner { return true }
        if ClaudeQuotaAlertModel.shared.current != nil || ClaudeQuotaAlertModel.shared.hasWaitingLine { return true }
        if WeatherAlertModel.shared.current != nil || WeatherAlertModel.shared.hasWaitingLine { return true }
        if ClaudeCompletionLineModel.shared.current != nil { return true }
        if let vm = ClaudeNotchRegistry.shared.selectedViewModel, vm.hideOnClosed || vm.notchState == .open { return true }
        return false
    }

    private func pump() {
        guard !queue.isEmpty else { return }
        let now = Date()
        queue.removeAll { now.timeIntervalSince($0.createdAt) > Self.expiry }
        // In place: needs no row, so it waits for no other line.
        while let index = queue.firstIndex(where: isInClosedNotch) {
            let item = queue.remove(at: index)
            ClaudeIslandModel.logger.notice("sports: highlight \(item.news.game.id, privacy: .public)")
            SportsClosedModel.shared.highlight(item.news)
        }
        guard !queue.isEmpty, current == nil else { return }
        if isBlocked {
            guard !retryScheduled else { return }
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.retryScheduled = false
                self?.pump()
            }
            return
        }
        let next = queue.removeFirst()
        current = next
        ClaudeIslandModel.logger.notice("sports: line \(SportsText.news(next.news), privacy: .public) \(next.news.game.id, privacy: .public)")
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.bannerSeconds))
            guard !Task.isCancelled, let self else { return }
            self.current = nil
            try? await Task.sleep(for: .milliseconds(400))
            self.pump()
        }
    }

    #if DEBUG
    var debugState: String { "current=\(current?.news.game.id ?? "-") queue=\(queue.map(\.news.game.id))" }
    #endif
}

// MARK: - Line under the camera

struct SportsAlertBanner: View {
    let item: SportsAlertItem
    @EnvironmentObject var vm: BoringViewModel
    @State private var bounce = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var scorer: Int? {
        if case let .score(side) = item.news.kind { return side }
        return nil
    }

    var body: some View {
        let game = item.news.game
        HStack(spacing: 6) {
            Image(systemName: SportsStyle.symbol(game.sport))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .symbolEffect(.bounce, value: bounce)
            if game.sides.count == 2 {
                HStack(spacing: 4) {
                    name(game, 0)
                    Text(verbatim: "\(game.sides[0].score ?? "0")–\(game.sides[1].score ?? "0")")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                    name(game, 1)
                }
                .fixedSize()
                .layoutPriority(1)
            }
            Spacer(minLength: 4)
            Text(verbatim: SportsText.news(item.news))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
        // Ideal width 0: the row takes the width of the first row instead of widening the notch.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: 18)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .onTapGesture { SportsAlertModel.shared.open(in: vm) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { bounce += 1 }
        }
    }

    private func name(_ game: SportsGame, _ index: Int) -> some View {
        Text(verbatim: game.sides[index].abbreviation)
            .font(.system(size: 12, weight: scorer == index ? .bold : .semibold))
            .foregroundStyle(scorer == index ? SportsStyle.colour(game.sides[index]) : .white.opacity(scorer == nil ? 0.9 : 0.6))
            .lineLimit(1)
    }
}
