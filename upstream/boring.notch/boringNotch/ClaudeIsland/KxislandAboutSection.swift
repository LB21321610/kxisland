//
//  KxislandAboutSection.swift
//  boringNotch
//
//  kxisland: Settings > About. Says how this build was made, marks the
//  features made for kxisland itself, and links each source repository
//  (this project and the two apps it combines).
//

import SwiftUI

struct KxislandAboutSection: View {
    private struct Repository: Identifiable {
        let name: String
        let detail: LocalizedStringKey
        let url: URL
        var id: String { url.absoluteString }
    }

    private let repositories: [Repository] = [
        Repository(name: "kxisland", detail: "This app",
                   url: URL(string: "https://github.com/LB21321610/kxisland")!),
        Repository(name: "Boring Notch", detail: "Notch, music, calendar, shelf, HUD",
                   url: URL(string: "https://github.com/TheBoredTeam/boring.notch")!),
        Repository(name: "Open Island", detail: "Claude Code hooks and cards",
                   url: URL(string: "https://github.com/Octane0411/open-vibe-island")!),
    ]

    /// Features made for kxisland itself: neither Boring Notch nor Open Island has them.
    private let newFeatures: [LocalizedStringKey] = [
        "Claude indicator in the closed notch, next to music when it plays",
        "Claude quota bar: 5-hour and weekly limits left, and time until each resets",
        "Usage tab: both limits, extra usage, and estimated Claude Code cost",
        "Weather tab: now, the next 8 hours and the next 5 days",
        "iPhone and Bluetooth device battery, with a notice when a device connects or runs low",
        "Automatic updates from this project's GitHub Releases",
        "Chinese / English interface",
    ]

    var body: some View {
        Section {
            Text(verbatim: "Boring Notch kx version")
                .font(.headline)
            Text("Made with Claude. It combines Boring Notch and Open Island into one notch app: music, calendar, shelf and HUD come from Boring Notch; the Claude permission, question and finished cards come from Open Island.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("New features I made")
                        .font(.subheadline.weight(.semibold))
                    Text("NEW")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(Color.effectiveAccent))
                }
                ForEach(newFeatures.indices, id: \.self) { index in
                    Label {
                        Text(newFeatures[index])
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "sparkle")
                            .foregroundStyle(Color.effectiveAccent)
                    }
                }
            }
            HStack(spacing: 12) {
                ForEach(repositories) { repository in
                    Button {
                        NSWorkspace.shared.open(repository.url)
                    } label: {
                        VStack(spacing: 5) {
                            Image("Github")
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 18)
                            Text(verbatim: repository.name)
                                .font(.callout.weight(.semibold))
                            Text(repository.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(repository.url.absoluteString)
                }
            }
        } header: {
            Text("About this version")
        } footer: {
            Text("All three are GPL-3.0. Click a repository to open it on GitHub.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
