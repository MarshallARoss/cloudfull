//
//  PaywallCopy.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Every string here is owner copy. The English text is the catalog key in
/// `Localizable.xcstrings`; a changed word needs a new catalog entry. In a
/// value that `String(format:)` fills (the ones whose comment names `%@`
/// slots), a literal percent sign must be written `%%`, and every slot must stay.
enum PaywallCopy {

    // MARK: - Paywall body

    /// The price screen's title. One line.
    static let hardTitle = String(localized: "Buy Cloudfull")
    static let body = String(localized: "Buy once to delete, keep, share, organize, shrink videos, and more.")

    // MARK: - The one-time price

    /// The small label above the price (the style draws it in capitals).
    static let oneTimeEyebrow = String(localized: "One time")
    /// "$9.99 once".
    static func priceOnce(_ price: String) -> String { String(localized: "\(price) once") }
    /// The pay button.
    static func payOnce(_ price: String) -> String { String(localized: "Pay \(price) once") }
    /// Under the price.
    static let onceCaption = String(localized: "One payment. No subscription. Thanks for supporting a small business.")
    /// While the product has not loaded.
    static let pricePlaceholder = "—"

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

    static let settingsStatusNone = String(localized: "Buy once to keep, delete, share, shrink, and more.")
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

    static let settingsRowUnlock = String(localized: "Unlock Cloudfull…")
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

}
