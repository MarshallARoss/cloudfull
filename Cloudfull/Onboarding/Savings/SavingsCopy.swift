//
//  SavingsCopy.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The words of the savings path (1.3.15). Amounts are never strings in the catalog: `SavingsOffer` makes them.
/// A `\n` is a forced break that a language may move.
enum SavingsCopy {
    /// "87 GB". The number is grouped by the phone's locale ("2,450 GB").
    static func gb(_ gigabytes: Int) -> String { String(localized: "\(gigabytes.formatted()) GB") }

    // Screen 1.
    static func payHeadline(_ year: String) -> String {
        String(localized: "It looks like\nyou’re going\nto pay Apple\n\(year) for iCloud\nthis year.")
    }
    static var yikes: String { String(localized: "Yikes") }

    // Screen 2.
    static var everyDay: String { String(localized: "Using Cloudfull\nevery day") }
    static func fromPlan(_ month: String) -> String { String(localized: "can get you from the\n\(month)/month plan") }
    static func toPlan(_ month: String) -> String { String(localized: "down to the\n\(month)/month plan") }
    static var today: String { String(localized: "Today") }
    static var goal: String { String(localized: "Goal") }
    static var showSavings: String { String(localized: "Show me the savings") }

    // Screen 3 (pile only).
    static var thatsSaving: String { String(localized: "That’s a savings of") }
    static var everyYear: String { String(localized: "every year") }
    static var whatCost: String { String(localized: "What does it cost?") }

    // The chat.
    static var canSave: String { String(localized: "Cloudfull can save you") }
    static func savingEveryYear(_ saving: String) -> String { String(localized: "\(saving) every year") }
    static var whatCharge: String { String(localized: "What does Apple\ncharge you?") }
    static func everyMonth(_ month: String) -> String { String(localized: "\(month) every month") }
    static var oneTime: String { String(localized: "one time") }

    // The pile.
    static var appleCharges: String { String(localized: "Apple charges\nyou 12 times\na year.") }
    static var weCharge: String { String(localized: "We charge you\nonly one time.") }

    static var letsDoIt: String { String(localized: "Let’s do it") }
}
