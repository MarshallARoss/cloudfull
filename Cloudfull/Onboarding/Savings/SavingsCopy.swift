//
//  SavingsCopy.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The words of the savings path (1.3.15). Amounts are never strings in the catalog: `SavingsOffer` makes them.
/// A `\n` is a forced break that a language may move. The app uses the default bundle; a test passes the bundle of one
/// language, so every screen can be drawn and checked in every language in one run.
struct SavingsCopy: Sendable {
    var bundle: Bundle = .main
    var locale: Locale = .current

    /// "87 GB". The number is grouped by the phone's locale ("2,450 GB").
    static func gb(_ gigabytes: Int) -> String { String(localized: "\(gigabytes.formatted()) GB") }

    // Screen 1.
    func payHeadline(_ year: String) -> String {
        String(localized: "It looks like\nyou’re going\nto pay Apple\n\(year) for iCloud\nthis year.",
               bundle: bundle, locale: locale)
    }
    var yikes: String { String(localized: "Yikes", bundle: bundle, locale: locale) }

    // Screen 2.
    var everyDay: String { String(localized: "Using Cloudfull\nevery day", bundle: bundle, locale: locale) }
    func fromPlan(_ month: String) -> String {
        String(localized: "can get you from the\n\(month)/month iCloud plan", bundle: bundle, locale: locale)
    }
    func toPlan(_ month: String) -> String {
        String(localized: "down to the\n\(month)/month iCloud plan", bundle: bundle, locale: locale)
    }
    var today: String { String(localized: "Today", bundle: bundle, locale: locale) }
    var goal: String { String(localized: "Goal", bundle: bundle, locale: locale) }
    var showSavings: String { String(localized: "Show me the savings", bundle: bundle, locale: locale) }
    /// VoiceOver reads screen 2 as one sentence.
    func goalSpoken(from: String, to: String) -> String {
        String(localized: "Using Cloudfull every day can get you from the \(from) a month iCloud plan down to the \(to) a month iCloud plan.",
               bundle: bundle, locale: locale)
    }

    // Screen 3 (pile only).
    var thatsSaving: String { String(localized: "That’s a savings of", bundle: bundle, locale: locale) }
    var everyYear: String { String(localized: "every year", bundle: bundle, locale: locale) }
    var whatICloudCosts: String { String(localized: "What does iCloud cost?", bundle: bundle, locale: locale) }
    func savingSpoken(_ saving: String) -> String {
        String(localized: "That’s a savings of \(saving) every year.", bundle: bundle, locale: locale)
    }

    // The chat.
    var whatCost: String { String(localized: "What does it cost?", bundle: bundle, locale: locale) }
    var canSave: String { String(localized: "Cloudfull can save you", bundle: bundle, locale: locale) }
    func savingEveryYear(_ saving: String) -> String {
        String(localized: "\(saving) every year", bundle: bundle, locale: locale)
    }
    var whatCharge: String { String(localized: "What does Apple\ncharge you?", bundle: bundle, locale: locale) }
    func everyMonth(_ month: String) -> String {
        String(localized: "\(month) every month", bundle: bundle, locale: locale)
    }
    func onlyPrice(_ price: String) -> String {
        String(localized: "Cloudfull is only \(price)", bundle: bundle, locale: locale)
    }
    var oneTime: String { String(localized: "one time", bundle: bundle, locale: locale) }
    func canSaveSpoken(_ saving: String) -> String {
        String(localized: "Cloudfull can save you \(saving) every year.", bundle: bundle, locale: locale)
    }
    func oneTimeSpoken(_ price: String) -> String {
        String(localized: "Cloudfull is only \(price) one time.", bundle: bundle, locale: locale)
    }

    // The pile.
    var appleCharges: String { String(localized: "Apple charges\nyou 12 times\na year.", bundle: bundle, locale: locale) }
    var weCharge: String { String(localized: "We charge you\nonly one time.", bundle: bundle, locale: locale) }
    func appleSpoken(month: String, year: String) -> String {
        String(localized: "Apple charges you 12 times a year: \(month) every month, \(year) in a year.",
               bundle: bundle, locale: locale)
    }
    func weChargeSpoken(_ price: String) -> String {
        String(localized: "We charge you only one time: \(price).", bundle: bundle, locale: locale)
    }

    var letsDoIt: String { String(localized: "Let’s do it", bundle: bundle, locale: locale) }
}
