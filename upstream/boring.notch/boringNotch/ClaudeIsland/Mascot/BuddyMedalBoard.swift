//
//  BuddyMedalBoard.swift
//  boringNotch
//
//  kxisland: the honor-medal collection on Settings > Appearance. Locked
//  medals keep their names hidden and show how to earn them.
//

import AppKit
import SwiftUI

struct BuddyMedalBoard: View {
    @ObservedObject private var store = BuddyMedalStore.shared
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Buddy medals")
                    .font(.system(size: 13, weight: .semibold))
                if store.hasUnseen {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(Text("New medals"))
                }
                Spacer(minLength: 0)
                Text(progressLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text("A medal is earned the first time the notch buddy finishes that act in the real notch. Previews do not count. Later, unlocking one will make it clap.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("With Reduce Motion on, the buddy plays no acts and earns no medals. Music and work medals need Stay on. Weather, days and most Mac medals need React on. Dizzy needs Follow the pointer.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(BuddyMedalClass.allCases, id: \.self) { medalClass in
                classBlock(medalClass)
            }

            rareRow(.grand, title: "The whole collection", hint: "Earn every class medal.")
        }
        .padding(.vertical, 8)
        .settingsAnchor("Buddy medals")
        .background(BuddyMedalBoardVisibility { store.markSeen() })
        .onChange(of: navigator.target) { _, target in
            if target == "Buddy medals" { store.markSeen() }
        }
    }

    private var progressLabel: String {
        let singles = BuddyMedal.allCases.filter { !$0.isRare }
        let got = singles.filter(store.book.has).count
        return "\(got)/\(singles.count)"
    }

    private func classBlock(_ medalClass: BuddyMedalClass) -> some View {
        let progress = store.book.progress(of: medalClass)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(LocalizedStringKey(medalClass.title))
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(progress.got)/\(progress.total)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(medalClass.acts, id: \.self) { act in
                    if let medal = BuddyMedalBook.medal(for: act) {
                        medalCell(medal, title: "buddy.act.\(act.rawValue)", hint: "medal.hint.\(act.rawValue)")
                    }
                }
            }
            rareRow(medalClass.medal, title: medalClass.setTitle, hint: "Earn every medal in this class.")
        }
    }

    private func medalCell(_ medal: BuddyMedal, title: String, hint: String) -> some View {
        let earned = store.book.has(medal)
        return VStack(spacing: 4) {
            BuddyMedalArt(medal: medal, earned: earned, side: 56, title: title, hint: hint)
            Text(earned ? LocalizedStringKey(title) : "???")
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Text(LocalizedStringKey(earned ? "Earned" : hint))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 26)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(earned ? 0.06 : 0.03)))
        .accessibilityElement(children: .combine)
    }

    private func rareRow(_ medal: BuddyMedal, title: String, hint: String) -> some View {
        let earned = store.book.has(medal)
        return HStack(spacing: 10) {
            BuddyMedalArt(medal: medal, earned: earned, side: 64, title: title, hint: hint)
            VStack(alignment: .leading, spacing: 2) {
                Text(earned ? LocalizedStringKey(title) : "???")
                    .font(.system(size: 12, weight: .medium))
                Text(LocalizedStringKey(earned ? "Earned" : hint))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

}

/// Appearance uses a non-lazy stack, so appearing is not the same as being on screen.
private struct BuddyMedalBoardVisibility: NSViewRepresentable {
    var onVisible: () -> Void

    func makeNSView(context: Context) -> NSView { Probe(onVisible: onVisible) }
    func updateNSView(_ view: NSView, context: Context) {
        (view as? Probe)?.onVisible = onVisible
        (view as? Probe)?.report()
    }

    final class Probe: NSView {
        var onVisible: () -> Void
        private var boundsObserver: NSObjectProtocol?

        init(onVisible: @escaping () -> Void) {
            self.onVisible = onVisible
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
            boundsObserver = nil
            guard let clip = enclosingScrollView?.contentView else { return report() }
            clip.postsBoundsChangedNotifications = true
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in self?.report() }
            report()
        }

        override func layout() {
            super.layout()
            report()
        }

        func report() {
            guard visibleRect.height > 24 else { return }
            onVisible()
        }

        deinit {
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        }
    }
}
