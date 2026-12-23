//
//  OnboardingView.swift
//  boringNotch
//
//  Created by Alexander on 2025-06-23.
//

import SwiftUI

// kxisland: the camera, calendar, reminders and accessibility steps are gone;
// every permission is asked from Settings > Get started, where this window ends.
enum OnboardingStep {
    case welcome
    case musicPermission
    case finished
}

// kxisland: the pages only. The 3D character is a view above this one and licks
// the next page into view; KxislandOnboarding owns the window, the character and the steps.
struct OnboardingView: View {
    @ObservedObject var model: KxislandOnboarding

    var body: some View {
        ZStack {
            OnboardingPage(step: model.step, model: model)
                .id(model.step)
                .transition(.opacity)
                .allowsHitTesting(model.nextStep == nil)

            if let next = model.nextStep {
                TimelineView(.animation) { _ in
                    OnboardingPage(step: next, model: model)
                        .mask(alignment: .bottom) {
                            Rectangle()
                                .frame(height: KxislandOnboarding.windowSize.height * (1 - model.lickEdge))
                        }
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: KxislandOnboarding.windowSize.width, height: KxislandOnboarding.windowSize.height)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

/// One page with its background, without the character.
struct OnboardingPage: View {
    let step: OnboardingStep
    let model: KxislandOnboarding

    var body: some View {
        ZStack {
            OnboardingBackdrop()
            switch step {
            case .welcome:
                WelcomeView { model.go(to: .musicPermission) }
            case .musicPermission:
                MusicControllerSelectionView(
                    onPick: model.musicSourcePicked,
                    onContinue: {
                        KxislandOnboarding.markSeen()
                        model.go(to: .finished)
                    }
                )
            case .finished:
                OnboardingFinishView(
                    onFinish: { model.finish(openSettings: false) },
                    onOpenSettings: { model.finish(openSettings: true) }
                )
            }
        }
        .frame(width: KxislandOnboarding.windowSize.width, height: KxislandOnboarding.windowSize.height)
    }
}

/// Blue, so that the black character stands out.
struct OnboardingBackdrop: View {
    static let top = Color(red: 70 / 255, green: 170 / 255, blue: 250 / 255)
    static let bottom = Color(red: 28 / 255, green: 120 / 255, blue: 226 / 255)

    var body: some View {
        LinearGradient(colors: [Self.top, Self.bottom], startPoint: .top, endPoint: .bottom)
    }
}

struct OnboardingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(red: 24 / 255, green: 98 / 255, blue: 200 / 255))
            .padding(.horizontal, 22)
            .frame(minWidth: 124, minHeight: 32)
            .background(Capsule().fill(.white))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}
