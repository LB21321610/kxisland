//
//  WelcomeView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 2024. 09. 26..
//

import SwiftUI

// kxisland: the upper half is left to the character (MascotStageView).
struct WelcomeView: View {
    var onGetStarted: (() -> Void)? = nil

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 6) {
                Text(verbatim: "Boring Notch kx version")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Welcome")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.85))
                Button {
                    onGetStarted?()
                } label: {
                    Text("Get started")
                }
                .buttonStyle(OnboardingButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)
            }
            .padding(.top, 390)

            Text(verbatim: "kxisland")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

#Preview {
    WelcomeView()
        .frame(width: 400, height: 600)
        .background(OnboardingBackdrop())
}
