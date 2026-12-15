//
//  OnboardingTypes.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The seven first-run screens, in order. The raw values are analytics
/// vocabulary and accessibility identifier suffixes: do not rename them.
/// `walkthrough` shows only when the library holds 3 or more videos.
enum OnboardingScreen: String, CaseIterable {
    case welcome, whatItDoes, howItWorks, allowAccess, walkthrough, notifications, subscribe

    /// Position in the flow, 0...6.
    var order: Int {
        switch self {
        case .welcome: 0
        case .whatItDoes: 1
        case .howItWorks: 2
        case .allowAccess: 3
        case .walkthrough: 4
        case .notifications: 5
        case .subscribe: 6
        }
    }
}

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
