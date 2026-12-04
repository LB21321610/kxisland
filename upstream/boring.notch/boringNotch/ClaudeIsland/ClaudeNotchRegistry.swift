//
//  ClaudeNotchRegistry.swift
//  boringNotch
//
//  kxisland: weak registry of every BoringViewModel, so Claude code can open
//  or close the notch on the selected screen without reaching into AppDelegate.
//

import Defaults
import Foundation

@MainActor
final class ClaudeNotchRegistry {
    static let shared = ClaudeNotchRegistry()

    private final class WeakBox {
        weak var value: BoringViewModel?
        init(_ value: BoringViewModel) { self.value = value }
    }

    private var boxes: [WeakBox] = []

    private init() {}

    nonisolated static func register(_ viewModel: BoringViewModel) {
        Task { @MainActor in shared.add(viewModel) }
    }

    private func add(_ viewModel: BoringViewModel) {
        boxes.removeAll { $0.value == nil || $0.value === viewModel }
        boxes.append(WeakBox(viewModel))
    }

    var viewModels: [BoringViewModel] { boxes.compactMap(\.value) }

    /// The view model of the notch on the user's selected screen.
    var selectedViewModel: BoringViewModel? {
        let models = viewModels
        let selected = BoringViewCoordinator.shared.selectedScreenUUID
        if let match = models.first(where: { $0.screenUUID == selected }) {
            return match
        }
        return models.first(where: { $0.screenUUID != nil }) ?? models.first
    }
}
