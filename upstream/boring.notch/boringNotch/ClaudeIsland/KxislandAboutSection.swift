//
//  KxislandAboutSection.swift
//  boringNotch
//
//  kxisland: Settings > About. Says how this build was made and links each
//  source repository (this project and the two apps it combines).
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

    var body: some View {
        Section {
            Text(verbatim: "Boring Notch kx version")
                .font(.headline)
            Text("This version was made with Claude. It combines Boring Notch and Open Island into one notch app and adds: Claude permission, question and finished cards in the notch; a Claude indicator in the closed notch; a Claude usage bar next to music; and a Chinese / English interface.")
                .fixedSize(horizontal: false, vertical: true)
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
