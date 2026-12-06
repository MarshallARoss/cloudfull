//
//  OnboardingFlowView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The sky plus the current screen, with the move "across the sky" between
/// screens: the next screen arrives from the side while the cloud silhouettes
/// drift slower behind it (parallax). With Reduce Motion it is a cross-fade.
///
/// Each screen's buttons report the screen they belong to, so a tap on the
/// outgoing view is recognised as stale by whoever owns the flow state.
struct OnboardingFlowView: View {
    let screen: OnboardingScreen?
    let isBusy: Bool
    let isCompact: Bool
    let onButton: (OnboardingButton, OnboardingScreen) -> Void
    let onSlideFinished: (OnboardingScreen?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What is on screen now. It follows `screen` inside an animation.
    @State private var displayed: OnboardingScreen?

    init(screen: OnboardingScreen?, isBusy: Bool, isCompact: Bool,
         onButton: @escaping (OnboardingButton, OnboardingScreen) -> Void,
         onSlideFinished: @escaping (OnboardingScreen?) -> Void) {
        self.screen = screen
        self.isBusy = isBusy
        self.isCompact = isCompact
        self.onButton = onButton
        self.onSlideFinished = onSlideFinished
        _displayed = State(initialValue: screen)
    }

    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity))
    }

    var body: some View {
        ZStack {
            SkyBackground(step: displayed?.order ?? 0, drifts: !reduceMotion)
            ZStack {
                if let displayed {
                    screenView(displayed)
                        .id(displayed)
                        .allowsHitTesting(displayed == screen)
                        .transition(slide)
                }
            }
        }
        .environment(\.onboardingCompact, isCompact)
        .onChange(of: screen) { _, new in
            let animation: Animation = reduceMotion
                ? .easeInOut(duration: 0.25) : .smooth(duration: 0.5)
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                displayed = new
            } completion: {
                onSlideFinished(new)
            }
        }
    }

    @ViewBuilder
    private func screenView(_ s: OnboardingScreen) -> some View {
        let tap: (OnboardingButton) -> Void = { onButton($0, s) }
        switch s {
        case .welcome: WelcomeScreen(isBusy: isBusy, onButton: tap)
        case .whatItDoes: WhatItDoesScreen(isBusy: isBusy, onButton: tap)
        case .howItWorks: HowItWorksScreen(isBusy: isBusy, onButton: tap)
        case .allowAccess: AllowAccessScreen(isBusy: isBusy, onButton: tap)
        case .notifications: DailyCleanUpScreen(isBusy: isBusy, onButton: tap)
        case .subscribe: SubscribeOrTryScreen(isBusy: isBusy, onButton: tap)
        }
    }
}

#if DEBUG
private struct OnboardingFlowPreview: View {
    @State private var screen: OnboardingScreen? = .welcome
    var body: some View {
        OnboardingFlowView(screen: screen, isBusy: false, isCompact: false,
                           onButton: { _, from in
                               let all = OnboardingScreen.allCases
                               screen = all.indices.contains(from.order + 1) ? all[from.order + 1] : .welcome
                           },
                           onSlideFinished: { _ in })
    }
}

#Preview("Flow, tap Continue to travel across the sky") { OnboardingFlowPreview() }
#endif
