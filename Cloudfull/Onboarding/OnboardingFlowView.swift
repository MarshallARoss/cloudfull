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
/// drift slower behind it (parallax). With Reduce Motion it is a cross-fade
/// and the clouds do not move.
///
/// The sky counts forward moves (`skyMoves`). A move is a change to a screen
/// of higher order than the last screen shown (`lastShown`). A nil screen (the
/// sky alone), a backward change (replay start, privacy reset) and the first
/// screen after a nil start change nothing. See `drifts(from:to:)`.
///
/// Each screen's buttons report the screen they belong to, so a tap on the
/// outgoing view is recognised as stale by whoever owns the flow state.
struct OnboardingFlowView: View {
    let screen: OnboardingScreen?
    let isBusy: Bool
    /// The slide into the current screen has not finished (the walk-through's Skip waits).
    let isTransitioning: Bool
    let isCompact: Bool
    /// The person already has access (a subscription, a purchase, legacy):
    /// the last button says "Continue" instead of "The money part".
    let alreadyPaid: Bool
    /// The video count is slow: show a spinner on the sky.
    let showsSpinner: Bool
    let onButton: (OnboardingButton, OnboardingScreen) -> Void
    let onSlideFinished: (OnboardingScreen?) -> Void
    /// Reports from the walk-through screen.
    let onWalkthrough: (WalkthroughReport) -> Void
    /// The numbers screen (1.3.12): the offer to show (nil: the screen has nothing to show), the selected years
    /// (1, 5 or 10) and the tap on a year. The button goes through `onButton` as `.startSaving`.
    let savingsOffer: SavingsOffer?
    let savingsYears: Int
    let onSavingsYears: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What is on screen now. It follows `screen` inside an animation.
    @State private var displayed: OnboardingScreen?
    /// The number of forward moves so far. It drives `SkyBackground`.
    @State private var skyMoves = 0
    /// The last non-nil screen the flow moved to.
    @State private var lastShown: OnboardingScreen?

    /// True when a change of the flow's screen drifts the sky: the new screen
    /// is not nil, and a last screen is known and has a lower order.
    static func drifts(from last: OnboardingScreen?, to new: OnboardingScreen?) -> Bool {
        guard let new, let last else { return false }
        return new.order > last.order
    }

    /// The sky bookkeeping for one change of the flow's screen. A nil screen
    /// changes nothing. Any other screen becomes the last one shown, and it
    /// adds one move when it drifts.
    static func advance(last: OnboardingScreen?, moves: Int, to new: OnboardingScreen?)
        -> (last: OnboardingScreen?, moves: Int) {
        guard let new else { return (last, moves) }
        return (new, drifts(from: last, to: new) ? moves + 1 : moves)
    }

    init(screen: OnboardingScreen?, isBusy: Bool, isTransitioning: Bool = false, isCompact: Bool,
         alreadyPaid: Bool = false,
         showsSpinner: Bool = false,
         onButton: @escaping (OnboardingButton, OnboardingScreen) -> Void,
         onSlideFinished: @escaping (OnboardingScreen?) -> Void,
         onWalkthrough: @escaping (WalkthroughReport) -> Void,
         savingsOffer: SavingsOffer? = nil,
         savingsYears: Int = 5,
         onSavingsYears: @escaping (Int) -> Void = { _ in }) {
        self.savingsOffer = savingsOffer
        self.savingsYears = savingsYears
        self.onSavingsYears = onSavingsYears
        self.screen = screen
        self.isBusy = isBusy
        self.isTransitioning = isTransitioning
        self.isCompact = isCompact
        self.alreadyPaid = alreadyPaid
        self.showsSpinner = showsSpinner
        self.onButton = onButton
        self.onSlideFinished = onSlideFinished
        self.onWalkthrough = onWalkthrough
        _displayed = State(initialValue: screen)
        _lastShown = State(initialValue: screen)
    }

    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity))
    }

    var body: some View {
        ZStack {
            SkyBackground(step: skyMoves, drifts: !reduceMotion)
            ZStack {
                if let displayed {
                    screenView(displayed)
                        .id(displayed)
                        .allowsHitTesting(displayed == screen)
                        .transition(slide)
                }
            }
            if showsSpinner, displayed == nil {
                ProgressView()
                    .controlSize(.large)
                    .accessibilityLabel("Loading")
                    .transition(.opacity)
            }
        }
        .environment(\.onboardingCompact, isCompact)
        .onChange(of: screen) { _, new in
            let step = Self.advance(last: lastShown, moves: skyMoves, to: new)
            lastShown = step.last
            skyMoves = step.moves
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
        case .walkthrough: WalkthroughScreen(isBusy: isBusy, isTransitioning: isTransitioning, onButton: tap, onEvent: onWalkthrough)
        case .notifications: DailyCleanUpScreen(isBusy: isBusy, onButton: tap)
        case .subscribe: SubscribeOrTryScreen(isBusy: isBusy, alreadyPaid: alreadyPaid, onButton: tap)
        case .savings:
            if let savingsOffer {
                SavingsScreen(offer: savingsOffer, years: savingsYears, isBusy: isBusy, onYears: onSavingsYears, onButton: tap)
            }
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
                           onSlideFinished: { _ in },
                           onWalkthrough: { _ in })
    }
}

#Preview("Flow, tap Continue to travel across the sky") { OnboardingFlowPreview() }
#endif
