//
//  OnboardingTypes.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The first-run screens, in order. The `savings...` screens are the savings path (1.3.15): they show only inside
/// the hard paywall branch, see `OnboardingFlow.paywallDue`, and each variant shows its own of them
/// (`afterSavings`). The raw values are analytics
/// vocabulary and accessibility identifier suffixes: do not rename them.
/// `walkthrough` shows only when the library holds 3 or more videos.
enum OnboardingScreen: String, CaseIterable {
    case welcome, whatItDoes, howItWorks, allowAccess, walkthrough, notifications, subscribe
    case savingsPay, savingsGoal, savingsAmount, savingsChat, savingsPile

    /// Position in the flow. The last screen of the two variants (`savingsChat`, `savingsPile`) has the same one.
    var order: Int {
        switch self {
        case .welcome: 0
        case .whatItDoes: 1
        case .howItWorks: 2
        case .allowAccess: 3
        case .walkthrough: 4
        case .notifications: 5
        case .subscribe: 6
        case .savingsPay: 7
        case .savingsGoal: 8
        case .savingsAmount: 9
        case .savingsChat, .savingsPile: 10
        }
    }

    var isSavingsPath: Bool { order >= OnboardingScreen.savingsPay.order }

    /// The screen after `screen` on the savings path of `variant`. Nil: the price screen comes next.
    static func afterSavings(_ screen: OnboardingScreen, variant: SavingsVariant) -> OnboardingScreen? {
        switch screen {
        case .savingsPay: .savingsGoal
        case .savingsGoal: variant == .chat ? .savingsChat : .savingsAmount
        case .savingsAmount: .savingsPile
        case .savingsChat, .savingsPile: nil
        case .welcome, .whatItDoes, .howItWorks, .allowAccess, .walkthrough, .notifications, .subscribe: nil
        }
    }
}

/// The two savings paths under test (1.3.15). `chat`: screens 1, 2, the chat. `pile`: screens 1, 2, 3, the pile.
/// The raw values are analytics words and the saved word: never rename them.
enum SavingsVariant: String, CaseIterable, Sendable { case chat, pile }

/// The buttons that advance the flow. The raw values are analytics
/// vocabulary: do not rename them. `subscribeNow` and `tryItFirst` belong to
/// the old "Keep the best" screen; no screen shows them now, and the flow
/// ignores them.
enum OnboardingButton: String {
    case `continue`
    case enableNotifications
    case skip
    case subscribeNow
    case tryItFirst
}
