//
//  OnboardingTypes.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The six first-run screens, in order. The raw values are analytics
/// vocabulary and accessibility identifier suffixes: do not rename them.
enum OnboardingScreen: String, CaseIterable {
    case welcome, whatItDoes, howItWorks, allowAccess, notifications, subscribe

    /// Position in the flow, 0...5.
    var order: Int {
        switch self {
        case .welcome: 0
        case .whatItDoes: 1
        case .howItWorks: 2
        case .allowAccess: 3
        case .notifications: 4
        case .subscribe: 5
        }
    }
}

/// The buttons that advance the flow. The raw values are analytics
/// vocabulary: do not rename them.
enum OnboardingButton: String {
    case `continue`
    case enableNotifications
    case skip
    case subscribeNow
    case tryItFirst
}
