//
//  MusicControllerSelectionView.swift
//  boringNotch
//
//  Created by Alexander on 2025-06-23.
//

import SwiftUI
import Defaults


struct MusicControllerSelectionView: View {
    var onPick: () -> Void = {} // kxisland: the character reacts
    let onContinue: () -> Void

    @Default(.mediaController) var mediaController
    
    private var availableMediaControllers: [MediaControllerType] {
        if MusicManager.shared.isNowPlayingDeprecated {
            return MediaControllerType.allCases.filter { $0 != .nowPlaying }
        } else {
            return MediaControllerType.allCases
        }
    }
    
    @State private var selectedMediaController: MediaControllerType = Defaults[.mediaController]
    
    var body: some View {
        // kxisland: white on blue, smaller, with the character standing on the title.
        VStack(spacing: 8) {
            Text("Choose a Music Source")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 134)

            Text("Select the music source you want to use. You can change this later in the app settings.")
                .multilineTextAlignment(.center)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(availableMediaControllers) { controller in
                        Button {
                            guard self.selectedMediaController != controller else { return }
                            self.selectedMediaController = controller
                            onPick()
                        } label: {
                            ControllerOptionView(
                                controller: controller,
                                isSelected: self.selectedMediaController == controller
                            )
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottomLeading) {
                            // Over the row's button, in the room the row leaves for it.
                            if controller == .youtubeMusic, let url = URL(string: "https://github.com/pear-devs/pear-desktop") {
                                Link(destination: url) { ControllerOptionView.linkLabel }
                                    .foregroundStyle(.white.opacity(0.85))
                                    .padding(.leading, 44)
                                    .padding(.bottom, 8)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize)

//            Spacer()

            Button("Continue", action: {
                self.mediaController = self.selectedMediaController
                NotificationCenter.default.post(
                    name: Notification.Name.mediaControllerChanged,
                    object: nil
                )
                onContinue()
            })
                .buttonStyle(OnboardingButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ControllerOptionView: View {
    let controller: MediaControllerType
    let isSelected: Bool

    static var linkLabel: some View {
        Text("View on GitHub: pear-devs/pear-desktop")
            .font(.system(size: 11))
            .underline()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.5))
                .frame(width: 20)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isSelected)

            VStack(alignment: .leading, spacing: 2) {
                Text(controller.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                Text(L(controller.description))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                
                if controller == .youtubeMusic {
                    Self.linkLabel.hidden()
                }
            }
            
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.24 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(isSelected ? 0.95 : 0.2), lineWidth: 1.5)
        )
        .contentShape(Rectangle())
    }
}


extension MediaControllerType {
    var description: String {
        switch self {
        case .nowPlaying:
            return "Works with most media apps, including browsers, to detect what's playing. Note: This may be removed in a future macOS version."
        case .spotify:
            return "Connects directly to the Spotify app."
        case .appleMusic:
            return "Connects directly to the Apple Music app."
        case .youtubeMusic:
            return "Requires a third-party client with API plugin enabled."
        }
    }
}

#Preview {
    MusicControllerSelectionView(onContinue: {})
        .frame(width: 400, height: 600)
        .background(OnboardingBackdrop())
}
