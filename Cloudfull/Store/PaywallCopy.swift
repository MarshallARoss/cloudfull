//
//  PaywallCopy.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// Every string here is owner copy. The English text is the catalog key in
/// `Localizable.xcstrings`; a changed word needs a new catalog entry. In a
/// value that `String(format:)` fills (the ones whose comment names `%@`
/// slots), a literal percent sign must be written `%%`, and every slot must stay.
enum PaywallCopy {

    // MARK: - Paywall body

    static let title = String(localized: "Purchase Cloudfull")
    /// The hard paywall's title (1.3.3, owner's words). One line.
    static let hardTitle = String(localized: "Try & Buy Cloudfull")
    static let body = String(localized: "Subscribe or buy to delete, keep, share, organize, shrink videos, and more.")

    // MARK: - Product wording

    /// The small label above each card's price, and the word after it.
    static let monthlyEyebrow = String(localized: "Monthly")
    static let monthlyPeriod = String(localized: "per month")
    static let lifetimeEyebrow = String(localized: "Lifetime")
    static let lifetimePeriod = String(localized: "one payment")
    /// The purchase buttons inside the cards. The price sits above them,
    /// bigger, so neither says "free".
    static let subscribeButton = String(localized: "Subscribe")
    /// Lifetime is one text line above the trial button (1.3.3): the price, then the tappable words.
    /// One localizable sentence, so a translation can move either part.
    static func lifetimeSentence(price: String, buyNow: String) -> String {
        String(localized: "Lifetime: \(price) one payment. \(buyNow)")
    }
    /// The part of the line before `lifetimeBuyNow`, with a `%@` slot for the price.
    static var lifetimeLine: String { lifetimeSentence(price: "%@", buyNow: "") }
    /// The tappable, underlined word (same weight as the line) at the end of the lifetime line.
    static let lifetimeBuyNow = String(localized: "Buy now")
    /// While the lifetime product has not loaded.
    static let lifetimePricePlaceholder = "—"

    // MARK: - 1.3.3 trial wording (the trial length and the price always come from the product)

    // One full sentence per unit, so a translation can agree and reorder. The catalog holds the plurals.

    /// The big bold part of the monthly line: "7 days free".
    static func trialPrimary(value: Int, unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .day: return String(localized: "\(value) days free")
        case .week: return String(localized: "\(value * 7) days free")
        case .month: return String(localized: "\(value) months free")
        case .year: return String(localized: "\(value) years free")
        @unknown default: return String(localized: "\(value) free")
        }
    }

    /// The bold line of the Apple-safe layout (the price stays the biggest text on the card,
    /// App Review guideline 3.1.2).
    static func trialSafeLine(value: Int, unit: Product.SubscriptionPeriod.Unit, price: String) -> String {
        switch unit {
        case .day: return String(localized: "\(value) days free, then \(price) a month.")
        case .week: return String(localized: "\(value * 7) days free, then \(price) a month.")
        case .month: return String(localized: "\(value) months free, then \(price) a month.")
        case .year: return String(localized: "\(value) years free, then \(price) a month.")
        @unknown default: return String(localized: "\(value) free, then \(price) a month.")
        }
    }

    /// The monthly button when the person can take the trial.
    static func trialButton(value: Int, unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .day: return String(localized: "Start \(value)-day free trial")
        case .week: return String(localized: "Start \(value * 7)-day free trial")
        case .month: return String(localized: "Start \(value)-month free trial")
        case .year: return String(localized: "Start \(value)-year free trial")
        @unknown default: return String(localized: "Start \(value) free trial")
        }
    }

    /// The monthly price line with a trial: "7 days free then $1 / month".
    static func trialPriceLine(trial: String, price: String) -> String {
        String(localized: "\(trial) then \(price) / month")
    }

    /// The monthly price line without a trial: "$1 / month".
    static func monthlyPriceLine(price: String) -> String {
        String(localized: "\(price) / month")
    }

    /// What follows the price in `monthlyPriceLine`.
    static var perMonthSuffix: String { monthlyPriceLine(price: "") }

    /// Under the monthly line, left aligned, on every paywall (owner's words, 2026-12-18).
    static let monthlyCaption = String(localized: "Cancel or purchase anytime. Your subscription funds updates and new features. Thanks for supporting a small business.")

    // MARK: - Terms footnote


    // MARK: - Cancel-trial prompt (after a lifetime purchase while a trial auto-renews)

    static let cancelTrialPrompt = String(localized: "You own Cloudfull now. Your monthly plan still renews until you cancel it.")
    static let cancelTrialButton = String(localized: "Cancel my plan")

    // MARK: - Payment issue banner

    static let paymentIssue = String(localized: "Your last payment did not go through.")

    // MARK: - Dead-end states (hide the ProductViews, show a Try again button)

    static let deadEndProductsFailed = String(localized: "The App Store did not answer.")
    static let deadEndPaymentsOff = String(localized: "Purchases are turned off on this iPhone.")
    static let deadEndAskToBuyPending = String(localized: "Waiting for approval.")
    static let tryAgain = String(localized: "Try again")

    // MARK: - Support

    static let support = String(localized: "Questions about Cloudfull or pricing? Message me.")

    // MARK: - Restore outcomes

    static let restoreRestored = String(localized: "Welcome back. You are unlocked.")
    static let restoreNothingFound = String(localized: "No purchase found for this Apple ID.")
    static let restoreFailed = String(localized: "Could not reach the App Store.")

    // MARK: - Settings status row

    static let settingsStatusNone = String(localized: "Subscribe or buy to keep, delete, share, shrink, and more.")
    static let settingsStatusUnknown = String(localized: "Checking your purchase…")
    /// Takes one `%@`: the trial's end date.
    static let settingsStatusTrial = String(localized: "Free trial · ends %@")
    /// Takes one `%@`: the next renewal date.
    static let settingsStatusMonthlyRenews = String(localized: "Monthly · renews %@")
    /// Takes one `%@`: the date the subscription ends.
    static let settingsStatusMonthlyCancelled = String(localized: "Monthly · cancelled, ends %@")
    static let settingsStatusLifetime = String(localized: "Lifetime")
    static let settingsStatusLegacy = String(localized: "Unlocked. Thanks for buying early.")
    static let settingsStatusPaymentWarning = String(localized: "Payment problem. Check Manage subscription.")
    static let settingsStatusLifetimeStillRenewing = String(localized: "Your monthly plan still renews. Cancel it to stop the charge.")

    // MARK: - Settings rows

    static let settingsRowManageSubscription = String(localized: "Manage subscription")
    static let settingsRowBuyLifetime = String(localized: "Buy Lifetime instead…")
    static let settingsRowRestore = String(localized: "Restore Purchases")
    static let settingsRowTerms = String(localized: "Terms of Use")
    /// The header of the Settings section that holds the status row.
    static let settingsSectionHeader = String(localized: "Subscription")

    // MARK: - Added beyond the brief's key list
    //
    // Two generic alert strings the brief's key list did not name, but a
    // compiling alert needs: a dismiss button for the purchase-failed
    // alert and the restore alert (each a single button, same as the
    // cancel-trial alert's own single `cancelTrialButton`), and the
    // purchase-failed alert's own message. All three are still owner
    // copy.

    /// The purchase-failed alert's message, shown for `.unverified` and
    /// `.failed` outcomes.
    static let purchaseFailedAlert = String(localized: "The purchase did not go through.")
    /// A generic acknowledge/dismiss button, reused by the
    /// purchase-failed alert and the restore alert (both in
    /// `PaywallView`) and the restore alert in `SettingsView`.
    static let alertOK = String(localized: "OK")
    /// The three short `Link` labels in `PaywallView`'s own links row.
    /// `terms` above is the longer footnote paragraph; these are the
    /// one- or two-word link texts next to it.
    static let termsLinkLabel = String(localized: "Terms")
    static let privacyLinkLabel = String(localized: "Privacy")
    static let supportLinkLabel = String(localized: "Message Marshall")
    /// The website support page, in the footer link row.
    static let supportPageLinkLabel = String(localized: "Support")

    // MARK: - Message-me sheet (1.3.12)

    /// The headline of the small sheet after a cancelled trial sheet. The two buttons reuse `supportLinkLabel` and the trial button title.
    static let messageSheetTitle = String(localized: "Message me")
    static let messageSheetBody = String(localized: "Ask about pricing and other options to get Cloudfull.")

    // MARK: - The free month sheet (the month plan message)

    static let freeMonthTitle = String(localized: "Your first month is free")
    static func freeMonthBody(price: String) -> String { String(localized: "Then \(price) a month. Cancel anytime.") }
    static let freeMonthStart = String(localized: "Start my free month")
    static let freeMonthNotNow = String(localized: "Not now")

    // MARK: - Per-source action line

}
