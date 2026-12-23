//
//  OnboardingFinishView.swift
//  boringNotch
//
//  Created by Alexander on 2025-06-23.
//


import SwiftUI

struct OnboardingFinishView: View {
    let onFinish: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        // kxisland: the upper half is left to the character (MascotStageView).
        VStack(spacing: 10) {
            Text("Almost There!") // kxisland: was "You're All Set!"
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)

            // kxisland: permissions are asked in Settings > Get started, not in this window.
            Text("One more step: Settings > Get started asks macOS for what the notch needs (Claude, music, calendar and more). You can go back to it at any time.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 36)

            Spacer(minLength: 8)

            Button(action: onOpenSettings) {
                Label("Open Get started", systemImage: "checklist")
            }
            .buttonStyle(OnboardingButtonStyle())
            .keyboardShortcut(.defaultAction)

            Button("Later", action: onFinish)
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .padding(6)
                .contentShape(Rectangle())
        }
        .padding(.top, 372)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    OnboardingFinishView(onFinish: { }, onOpenSettings: { })
        .frame(width: 400, height: 600)
        .background(OnboardingBackdrop())
}
