//
//  BuddySkinShop.swift
//  boringNotch
//
//  kxisland: the skin shop on Settings > Appearance. Nothing costs money: a skin
//  is given for keeping the buddy around, and the shop shows how long that still
//  takes. A skin whose clips are not in the app yet can be owned, but not worn.
//

import SwiftUI

struct BuddySkinShop: View {
    @ObservedObject private var store = BuddySkinStore.shared
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Skin shop")
                    .font(.system(size: 13, weight: .semibold))
                SettingsBadge("Experimental")
                if store.hasUnseen {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(Text("New skin"))
                }
                Spacer(minLength: 0)
                Text(verbatim: "\(BuddySkin.allCases.filter(store.wardrobe.has).count)/\(BuddySkin.allCases.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text("Skins are free. Keep the buddy around and it gives them to you. Every skin has animations of its own.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TimelineView(.periodic(from: .now, by: 20)) { context in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(BuddySkin.allCases, id: \.self) { card($0, now: context.date) }
                }
                // The buddy may be away from the notch while this is open.
                .onChange(of: context.date) { _, now in store.collect(now: now) }
            }
        }
        .padding(.vertical, 8)
        .settingsAnchor("Skin shop")
        .onAppear { store.collect() }
        .background(BuddyMedalBoardVisibility { store.markSeen() })
        .onChange(of: navigator.target) { _, target in
            if target == "Skin shop" { store.markSeen() }
        }
    }

    private func card(_ skin: BuddySkin, now: Date) -> some View {
        let isOwned = store.wardrobe.has(skin), isWorn = store.worn == skin
        return VStack(spacing: 8) {
            Image(nsImage: Bundle.main.image(forResource: skin.picture) ?? NSImage())
                .resizable()
                .scaledToFit()
                .frame(width: 88, height: 88)
                .saturation(isOwned ? 1 : 0)
                .opacity(isOwned ? 1 : 0.45)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                if !isOwned { Image(systemName: "lock.fill").font(.system(size: 9)).accessibilityLabel(Text("Locked")) }
                Text(LocalizedStringKey(skin.title)).font(.system(size: 12, weight: .semibold))
            }
            status(skin, now: now)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(minHeight: 30)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(isOwned ? 0.06 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 1.5).opacity(isWorn ? 1 : 0))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isWorn ? .isSelected : [])
    }

    @ViewBuilder
    private func status(_ skin: BuddySkin, now: Date) -> some View {
        if store.worn == skin {
            Label("Wearing", systemImage: "checkmark")
        } else if store.canWear(skin) {
            Button("Wear") { store.wear(skin) }
                .controlSize(.small)
        } else if store.wardrobe.has(skin) {
            Text("It is yours. Its animations are still in the making.")
        } else if let wait = store.wardrobe.wait(for: skin, now: now), let whole = skin.giftAfter {
            VStack(spacing: 5) {
                switch BuddySkinWait(wait) {
                case let .hours(hours): Text("Yours in \(hours) h")
                case let .minutes(minutes): Text("Yours in \(minutes) min")
                }
                ProgressView(value: whole - wait, total: whole)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(maxWidth: 110)
                    .accessibilityHidden(true)
            }
        } else {
            Text("Yours a day after the buddy first stands in the notch.")
        }
    }
}
