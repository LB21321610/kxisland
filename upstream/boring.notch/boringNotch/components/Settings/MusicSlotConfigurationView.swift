//
//  MusicSlotConfigurationView.swift
//  boringNotch
//
//  Created by Alexander on 2025-11-17.
//

import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct MusicSlotConfigurationView: View {
    @Default(.musicControlSlots) private var musicControlSlots
    @ObservedObject private var musicManager = MusicManager.shared
    @State private var targetedSlot: Int?
    @State private var isOverTrash = false

    private let fixedSlotCount: Int = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                playerRow
                trash
            }
            Text("Drag a button onto the player, or click it to use the first empty place. Drag inside the player to change the order.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            palette
            HStack {
                Spacer()
                Button("Reset to Defaults") {
                    withAnimation(SettingsMotion.select) {
                        musicControlSlots = MusicControlButton.defaultLayout
                    }
                }
            }
        }
        .onAppear {
            ensureSlotCapacity(fixedSlotCount)
        }
    }

    /// The five places, on black as they are in the player.
    private var playerRow: some View {
        HStack(spacing: 4) {
            ForEach(0..<fixedSlotCount, id: \.self) { index in
                let slot = slotValue(at: index)
                if slot != .none {
                    slotPreview(for: slot, index: index)
                        .onDrag { NSItemProvider(object: NSString(string: "slot:\(index)")) }
                        .onDrop(of: [UTType.plainText.identifier], isTargeted: targeted(index)) { handleDrop($0, toIndex: index) }
                        .help(Text(L(slot.label)))
                } else {
                    // empty slot: allow drops but do not allow dragging
                    slotPreview(for: slot, index: index)
                        .onDrop(of: [UTType.plainText.identifier], isTargeted: targeted(index)) { handleDrop($0, toIndex: index) }
                        .help(Text(L(slot.label)))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 60)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black))
        .environment(\.colorScheme, .dark)
    }

    private var trash: some View {
        Image(systemName: "trash")
            .font(.system(size: 14))
            .foregroundStyle(isOverTrash ? Color.red : .secondary)
            .frame(width: 60, height: 60)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isOverTrash ? Color.red : Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .onDrop(of: [UTType.plainText.identifier], isTargeted: $isOverTrash) { handleDropOnTrash($0) }
            .help(Text("Clear slot"))
            .accessibilityLabel(Text("Clear slot"))
    }

    private var palette: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(MusicControlButton.pickerOptions, id: \.self) { control in
                let isUsed = musicControlSlots.contains(control)
                // Not a Button: on macOS a button keeps the drag to itself.
                VStack(spacing: 5) {
                    Image(systemName: control.iconName)
                        .font(.system(size: control.prefersLargeScale ? 16 : 13, weight: .medium))
                        .frame(height: 18)
                    Text(L(control.label))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .opacity(isUsed ? 0.4 : 1)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.05)))
                .contentShape(RoundedRectangle(cornerRadius: 9))
                .onDrag { NSItemProvider(object: NSString(string: "control:\(control.rawValue)")) }
                .simultaneousGesture(TapGesture().onEnded { add(control) })
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { add(control) }
            }
        }
    }

    private func add(_ control: MusicControlButton) {
        withAnimation(SettingsMotion.select) {
            updateSlot(control, at: musicControlSlots.firstIndex(of: .none) ?? 0)
        }
    }

    private func slotPreview(for slot: MusicControlButton, index: Int) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.white.opacity(targetedSlot == index ? 0.2 : 0))
            if slot != .none {
                Image(systemName: slot.iconName)
                    .font(.system(size: slot.prefersLargeScale ? 20 : 15, weight: .medium))
                    .foregroundStyle(previewIconColor(for: slot))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 28, height: 28)
            }
        }
        .frame(width: 46, height: 46)
        .contentShape(RoundedRectangle(cornerRadius: 9))
    }

    private func targeted(_ index: Int) -> Binding<Bool> {
        Binding { targetedSlot == index } set: { over in
            if over { targetedSlot = index } else if targetedSlot == index { targetedSlot = nil }
        }
    }

    private func previewIconColor(for slot: MusicControlButton) -> Color {
        switch slot {
        case .shuffle:
            return musicManager.isShuffled ? .red : .primary
        case .repeatMode:
            return musicManager.repeatMode != .off ? .red : .primary
        case .favorite:
            return musicManager.isFavoriteTrack ? .red : .primary
        case .playPause:
            return .primary
        default:
            return .primary
        }
    }

    private func ensureSlotCapacity(_ target: Int) {
        guard target > musicControlSlots.count else { return }
        let missing = target - musicControlSlots.count
        musicControlSlots.append(contentsOf: Array(repeating: .none, count: missing))
    }

    private func slotValue(at index: Int) -> MusicControlButton {
        guard musicControlSlots.indices.contains(index) else { return .none }
        return musicControlSlots[index]
    }

    private func handleDrop(_ providers: [NSItemProvider], toIndex: Int) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: NSString.self) {
                provider.loadObject(ofClass: NSString.self) { item, error in
                    // item may be an NSString (which conforms to NSItemProviderReading) or other reading type
                    if let nsstring = item as? NSString {
                        let raw = nsstring as String
                        DispatchQueue.main.async {
                            processDropString(raw, toIndex: toIndex)
                        }
                    } else if let str = item as? String {
                        DispatchQueue.main.async {
                            processDropString(str, toIndex: toIndex)
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    private func handleDropOnTrash(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.canLoadObject(ofClass: NSString.self) {
                provider.loadObject(ofClass: NSString.self) { item, error in
                    if let nsstring = item as? NSString {
                        let raw = nsstring as String
                        DispatchQueue.main.async {
                            if raw.hasPrefix("slot:") {
                                // parse source slot index and clear it
                                let from = Int(raw.replacingOccurrences(of: "slot:", with: "")) ?? -1
                                guard from >= 0 && from < fixedSlotCount else { return }
                                var slots = musicControlSlots
                                if from < slots.count {
                                    slots[from] = .none
                                    musicControlSlots = slots
                                }
                            }
                        }
                    } else if let str = item as? String {
                        DispatchQueue.main.async {
                            if str.hasPrefix("slot:") {
                                let from = Int(str.replacingOccurrences(of: "slot:", with: "")) ?? -1
                                guard from >= 0 && from < fixedSlotCount else { return }
                                var slots = musicControlSlots
                                if from < slots.count {
                                    slots[from] = .none
                                    musicControlSlots = slots
                                }
                            }
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    private func processDropString(_ raw: String, toIndex: Int) {
        if raw.hasPrefix("slot:") {
            let from = Int(raw.replacingOccurrences(of: "slot:", with: "")) ?? -1
            guard from >= 0 && from < fixedSlotCount else { return }
            var slots = musicControlSlots
            if from < slots.count && toIndex < slots.count {
                slots.swapAt(from, toIndex)
                musicControlSlots = slots
            }
        } else if raw.hasPrefix("control:") {
            let val = raw.replacingOccurrences(of: "control:", with: "")
            if let control = MusicControlButton(rawValue: val) {
                // If this control already exists in another slot, clear that original slot
                var slots = musicControlSlots
                if let existing = slots.firstIndex(of: control), existing != toIndex {
                    slots[existing] = .none
                    musicControlSlots = slots
                }

                updateSlot(control, at: toIndex)
            }
        }
    }

    private func updateSlot(_ value: MusicControlButton, at index: Int) {
        var slots = musicControlSlots
        if index >= slots.count {
            slots.append(contentsOf: Array(repeating: .none, count: index - slots.count + 1))
        }
        slots[index] = value
        musicControlSlots = slots
    }
}
