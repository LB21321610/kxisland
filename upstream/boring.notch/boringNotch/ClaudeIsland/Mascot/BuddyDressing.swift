//
//  BuddyDressing.swift
//  boringNotch
//
//  kxisland: dressing the skin that is worn, on Settings > Appearance. What is
//  owned goes on at a click, here and in the notch, one piece in each slot. What
//  is not yet given can be tried on, only in the mirror. Nothing costs money.
//  A skin without pieces has empty places, which cannot be picked.
//

import SwiftUI

struct BuddyDressing: View {
    @ObservedObject private var store = BuddyOutfitStore.shared
    @ObservedObject private var skins = BuddySkinStore.shared
    @ObservedObject private var navigator = SettingsNavigator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Not given yet, one in each slot, the last one picked at the end; only the mirror shows them.
    @State private var trials: [BuddyPiece] = []

    /// Of the skin that is worn.
    private var pieces: [BuddyPiece] { skins.worn.pieces }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Dress up")
                    .font(.system(size: 13, weight: .semibold))
                SettingsBadge("Experimental")
                if store.hasUnseen, !pieces.isEmpty {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(Text("Something new to wear"))
                }
                Spacer(minLength: 0)
                if !pieces.isEmpty {
                    Text(verbatim: "\(store.days.owned.count)/\(pieces.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Text("Every day the buddy is out while you use your Mac counts, and some days bring something to wear. Skip a day and you lose nothing.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 10) {
                    mirror
                    status
                }
                .frame(width: 200)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(BuddySlot.allCases, id: \.self, content: rack)
                }
            }
        }
        .padding(.vertical, 8)
        .settingsAnchor("Dress up")
        .background(BuddyMedalBoardVisibility(onVisible: markSeen))
        .onChange(of: navigator.target) { _, target in
            if target == "Dress up" { markSeen() }
        }
        .onChange(of: store.days) { _, days in
            trials.removeAll(where: days.has)
        }
        .onChange(of: skins.worn) { trials = [] }
    }

    /// Only what is on show: the other skin's new pieces stay new.
    private func markSeen() {
        if !pieces.isEmpty { store.markSeen() }
    }

    // MARK: The mirror

    /// What it has on here, glasses under the hat.
    private var shown: [BuddyPiece] {
        [.face, .head].compactMap { slot in trials.first { $0.slot == slot } ?? store.outfit[slot] }.filter(pieces.contains)
    }

    private var mirror: some View {
        ZStack {
            figure
            ForEach(shown, id: \.self) { piece in
                picture(piece.picture)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: -26).combined(with: .opacity), removal: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black))
        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.45), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview"))
        .accessibilityValue(Text(verbatim: shown.map { L($0.title) }.joined(separator: ", ")))
    }

    /// Every skin stands in the same place, with room for a hat.
    @ViewBuilder
    private var figure: some View {
        switch skins.worn {
        case .monster:
            picture("shop_monster")
        case .gem:
            picture("shop_monster")
                .hidden()
                .overlay(alignment: .bottom) {
                    Image(nsImage: Bundle.main.image(forResource: skins.worn.picture) ?? NSImage())
                        .resizable()
                        .scaledToFit()
                        .padding(.top, 14)
                }
        }
    }

    private func picture(_ name: String) -> some View {
        Image(nsImage: BuddySkin.monster.url(name, "png").flatMap(NSImage.init(contentsOf:)) ?? NSImage())
            .resizable()
            .scaledToFit()
    }

    @ViewBuilder
    private var status: some View {
        VStack(spacing: 5) {
            Text("Day \(store.days.count) together")
                .font(.system(size: 12, weight: .semibold))
            Group {
                if pieces.isEmpty {
                    Text("Outfits of its own are still being designed.")
                } else if let trial = trials.last {
                    Text("Just trying: \(L(trial.title)). Yours in \(store.days.wait(for: trial)) d")
                } else if let next = store.days.next {
                    Text("Next: \(L(next.title)), in \(store.days.wait(for: next)) d")
                } else {
                    Text("Everything here is yours.")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if store.days.next != nil, !pieces.isEmpty {
                ProgressView(value: store.days.progress)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(maxWidth: 130)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: The pieces

    private func rack(_ slot: BuddySlot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(slot.title))
                .font(.system(size: 12, weight: .semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], alignment: .leading, spacing: 8) {
                if pieces.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in emptyCell }
                } else {
                    ForEach(pieces.filter { $0.slot == slot }, id: \.self, content: cell)
                }
            }
        }
    }

    /// The place of a piece to come.
    private var emptyCell: some View {
        VStack(spacing: 4) {
            Image(systemName: "questionmark")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
            Text("Being designed")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .padding(.horizontal, 4)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private func cell(_ piece: BuddyPiece) -> some View {
        let isOwned = store.days.has(piece), isOn = shown.contains(piece)
        return Button { pick(piece) } label: {
            VStack(spacing: 4) {
                picture(piece.icon)
                    .frame(width: 46, height: 46)
                    .opacity(isOwned ? 1 : 0.5)
                Text(LocalizedStringKey(piece.title))
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 3) {
                    if isOwned {
                        if isOn { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)) }
                        Text(isOn ? "Wearing" : "Yours")
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 8))
                        Text("Day \(piece.day)")
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(isOwned && isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(isOwned ? 0.06 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: isOwned ? [] : [4, 3])).opacity(isOn ? 1 : 0))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(piece.title)))
        .accessibilityValue(isOwned ? Text(isOn ? "Wearing" : "Yours") : Text("Locked"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pick(_ piece: BuddyPiece) {
        // Whatever is being tried on in its place goes; what is under it stays.
        let tried = trials.first { $0.slot == piece.slot }
        trials.removeAll { $0.slot == piece.slot }
        if !store.days.has(piece) {
            if tried != piece { trials.append(piece) }
        } else if tried == nil || !store.wears(piece) {
            store.toggle(piece)
        }
    }
}
