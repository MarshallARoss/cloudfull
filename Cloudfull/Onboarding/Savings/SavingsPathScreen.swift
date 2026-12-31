//
//  SavingsPathScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// One screen of the savings path: its words, its picture and its one button. Its motion runs once, when the screen has
/// settled after the slide; the button works from the start. With Reduce Motion or VoiceOver on, everything is there at
/// once.
struct SavingsPathScreen: View {
    let screen: OnboardingScreen
    let offer: SavingsOffer
    let isBusy: Bool
    /// The slide into this screen has ended.
    var isSettled: Bool = true
    var words = SavingsCopy()
    let onButton: (OnboardingButton) -> Void

    @Environment(\.savingsMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var started = false

    /// The final state of the screen shows: always without motion, else once the motion started.
    private var shown: Bool { started || !motion || reduceMotion || voiceOver }

    private var chatFollow: SavingsChatScreen.Follow {
        if voiceOver { return .none }
        return reduceMotion || !motion ? .jump : .bubbles
    }

    var body: some View {
        SavingsScaffold(screen: screen, buttonTitle: Self.buttonTitle(screen, words: words), isBusy: isBusy,
                        onButton: onButton) { area, scroll in
            switch screen {
            case .savingsPay: SavingsPayScreen(offer: offer, words: words, area: area)
            case .savingsGoal: SavingsGoalScreen(offer: offer, words: words, area: area, shown: shown)
            case .savingsAmount: SavingsAmountScreen(offer: offer, words: words, area: area)
            case .savingsChat:
                SavingsChatScreen(offer: offer, words: words, area: area, shown: shown, follow: chatFollow,
                                  scroll: scroll)
            case .savingsPile: SavingsPileScreen(offer: offer, words: words, area: area, shown: shown)
            case .welcome, .whatItDoes, .howItWorks, .allowAccess, .walkthrough, .notifications, .subscribe: EmptyView()
            }
        }
        .onChange(of: isSettled, initial: true) { _, settled in
            if settled { started = true }
        }
    }

    static func buttonTitle(_ screen: OnboardingScreen, words: SavingsCopy) -> String {
        switch screen {
        case .savingsPay: words.yikes
        case .savingsGoal: words.showSavings
        case .savingsAmount: words.whatICloudCosts
        default: words.letsDoIt
        }
    }
}
