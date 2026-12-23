//
//  FullscreenMediaDetection.swift
//  boringNotch
//
//  Created by Richard Kunkli on 06/09/2024.
//

import Foundation
import Combine
import Defaults
import MacroVisionKit

@MainActor
final class FullscreenMediaDetector: ObservableObject {
    static let shared = FullscreenMediaDetector()
    
    @Published var fullscreenStatus: [String: Bool] = [:]
    
    private var monitorTask: Task<Void, Never>?
    private var lastSpaces: [MacroVisionKit.FullScreenMonitor.SpaceInfo] = []
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        startMonitoring()
    }
    
    deinit {
        monitorTask?.cancel()
    }
    
    private func startMonitoring() {
        monitorTask = Task { @MainActor in
            let stream = await FullScreenMonitor.shared.spaceChanges()
            for await spaces in stream {
                lastSpaces = spaces
                updateStatus()
            }
        }
        // The answer also depends on what plays and on the setting: both can
        // change while the full screen space stays the same. Received on the
        // main queue, so after the new value is set.
        MusicManager.shared.$bundleIdentifier
            .removeDuplicates()
            .map { _ in () }
            .merge(with: Defaults.publisher(.hideNotchOption, options: []).map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateStatus() }
            .store(in: &cancellables)
    }
    
    private func updateStatus() {
        var newStatus: [String: Bool] = [:]
        
        for space in lastSpaces {
            if let uuid = space.screenUUID {
                let shouldDetect: Bool
                if Defaults[.hideNotchOption] == .nowPlayingOnly {
                    // Nothing has played yet: no app to hide for.
                    shouldDetect = MusicManager.shared.bundleIdentifier.map { space.runningApps.contains($0) } ?? false
                } else {
                    shouldDetect = true
                }
                newStatus[uuid] = shouldDetect
            }
        }
        
        if newStatus != fullscreenStatus { fullscreenStatus = newStatus }
    }
}

