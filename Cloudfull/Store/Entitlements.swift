//
//  Entitlements.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Network
import StoreKit
import os

/// What `Transaction.all` says about payment. A trial start is neither. A refunded (revoked)
/// payment is not a payment, but it is remembered so a saved paid record can be cleared when every
/// payment was refunded.
struct PaymentHistory: Equatable {
    /// Any lifetime transaction, or any monthly transaction that is not a free-trial start, and not revoked.
    var hasPayment = false
    /// At least one such transaction exists, and every one of them was the person's own refund.
    var hasRefundedPayment = false
    /// No payment exists, and a Family Sharing transaction was revoked (the sharing ended).
    var hasFamilyEnded = false
    static let empty = PaymentHistory()
}

extension StoreFactsSource {
    func hasEverPaid() async -> Bool { await paymentHistory().hasPayment }
}

/// Everything `Entitlements` needs from StoreKit, behind one protocol so a
/// test can hand it fixtures instead of talking to the real store.
/// `LiveStoreFactsSource` below is the only production implementation.
protocol StoreFactsSource {
    func appTransaction() async -> AppTransactionFacts?
    func currentEntitlements() async -> [EntitlementFact]
    /// Throws when StoreKit could not answer. An empty array is a real answer (never subscribed).
    func subscriptionStatuses(for product: Product) async throws -> [Product.SubscriptionInfo.Status]
    /// Reads `Transaction.all` (on the device, works offline): true when any lifetime transaction
    /// exists, or any monthly transaction that is not a free-trial start. Survives a reinstall and a
    /// new phone, because Apple keeps the history for the Apple ID.
    func paymentHistory() async -> PaymentHistory
    func products() async throws -> [Product]
    var canMakePayments: Bool { get }
    /// `AppStore.sync()`: asks Apple for the user's purchases, and may show
    /// a sign-in sheet. Only `restore()` calls it.
    func sync() async throws
    func isEligibleForIntroOffer(_ product: Product) async -> Bool
    /// The current entitlements that are a free month from an offer code (`noteCodeMonth`'s backstop).
    func codeMonthTransactions() async -> [Transaction]
    /// Every free month from a code of one plan in the history, also an ended and finished one.
    func codeMonths(originalID: UInt64) async -> [Transaction]
}

extension StoreFactsSource {
    func codeMonths(originalID: UInt64) async -> [Transaction] {
        var found: [Transaction] = []
        for await result in Transaction.all {
            guard case .verified(let transaction) = result, transaction.originalID == originalID,
                  StoreProducts.isUnlockProduct(transaction.productID),
                  transaction.offerKind == .codeFree else { continue }
            found.append(transaction)
        }
        return found
    }

    func codeMonthTransactions() async -> [Transaction] {
        var found: [Transaction] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  StoreProducts.isUnlockProduct(transaction.productID),
                  transaction.offerKind == .codeFree else { continue }
            found.append(transaction)
        }
        return found
    }
}

/// Owns the one `Transaction.updates` listener for the whole app (unlock
/// products and tip products both finish here), resolves `Access` from
/// StoreKit facts through `AccessResolver`, and drives the paywall.
///
/// Published state publishes a cached, instantly-correct value at launch,
/// before the first `refresh()` completes — a cold, offline launch should
/// not flash a paywall it cannot yet back up with real facts.
@MainActor
final class Entitlements: ObservableObject {
    static let shared = Entitlements(source: LiveStoreFactsSource())

    /// Where a paywall was raised from. `Usage.paywallShown(_:)` takes
    /// this type directly, so its own event vocabulary never drifts from
    /// this one.
    enum PaywallSource: String, Identifiable {
        case keep, unkeep, delete, share, album, shrink, emptyBin, settings, onboarding
        /// The paywall that "Keep the best" Continue raises for every new person (V4). `onboarding`
        /// keeps its old meaning, the opt-in "Subscribe now".
        case onboardingEnd
        /// The hard paywall (1.3.3), raised on its own when a settled never-paid person has no
        /// other paywall up. New key family: `paywall.shown.hardGate`, `purchase.<product>.from.hardGate`.
        case hardGate
        /// The paywall at the end of the onboarding that a never-paid person sees again at a cold launch.
        /// New key family (`paywall.shown.hardReplay`, `purchase.<product>.from.hardReplay`), so the 1.2
        /// `onboardingEnd` funnel keeps its meaning.
        case hardReplay
        /// The price with the close button that path B of the start test shows each time the app opens, until the first
        /// Empty Bin. New key family: `paywall.shown.eachOpen`, `purchase.<product>.from.eachOpen`.
        case eachOpen
        var id: String { rawValue }
    }

    enum PurchaseOutcome {
        case success
        /// A lifetime purchase succeeded while the monthly subscription is
        /// still set to auto-renew. The caller should offer to cancel it.
        case successCancelTrialPrompt
        case unverified
        case userCancelled
        case pending
        case failed
        /// A Settings Buy Lifetime is already running (a second tap): no message, nothing started.
        case busy
    }

    enum RestoreOutcome {
        case restored
        case nothingFound
        /// The user backed out of the App Store sign-in. Not a result, so
        /// the caller shows nothing.
        case cancelled
        case failed
    }

    @Published private(set) var access: Access = .unknown
    /// The monthly product's own status, chosen from the array
    /// `product.subscription?.status` returns: the entry whose state is
    /// `.subscribed` or `.inGracePeriod`, else the first entry.
    @Published private(set) var subscriptionStatus: Product.SubscriptionInfo.Status?
    /// True when the plan comes only from Family Sharing.
    @Published private(set) var isFamilyPlan = false
    @Published private(set) var products: [Product] = []
    @Published private(set) var isEligibleForTrial = false
    /// False until the first read of the intro-offer eligibility finished. Until then the paywall wording and the
    /// checkout value treat the trial as possible (a new person is the common case), so the text does not flip.
    @Published private(set) var trialEligibilityRead = false
    @Published private(set) var canMakePayments: Bool
    @Published private(set) var isRestoring = false
    @Published private(set) var productsLoadFailed = false
    /// The settled snapshot the hard paywall trusts. It becomes true only at the END of a refresh,
    /// and only after two refreshes in a row each read everything cleanly (a verified app
    /// transaction, the products, the subscription status, the payment history) and each found the
    /// person locked with no paid record. A purchase that arrives late (Family Sharing, another
    /// device, Ask to Buy, an offer code) therefore never meets the hard paywall. Offline, unverified
    /// or slow keeps it false, and the paywall stays soft (fail open).
    @Published private(set) var factsSettled = false
    /// Counts each clean look that found the gate FULL (a current plan). "The money part" ends its wait on it (1.3.5).
    @Published private(set) var fullSettledTick = 0
    /// How many refreshes in a row ended settled, locked and unpaid.
    private var lockedSettledRuns = 0
    private var secondLookTask: Task<Void, Never>?
    private var firstLockedLookAt: Date?
    private var pathRetries = 0
    /// Seconds between the first settled locked refresh and the second one that may settle the gate.
    /// Two refreshes in the same moment (launch plus the first foreground) are one look, not two.
    private let secondLookDelay: TimeInterval
    /// The pause between the two forced looks of `settleNow` (a test sets 0).
    private let forcedLookGap: TimeInterval
    /// True when the network path is satisfied at this moment. StoreKit can answer from the device
    /// cache while offline, so a look counts as clean only with a working path (fail open offline).
    private let isOnline: () -> Bool
    #if DEBUG
    /// The process arguments (the DEBUG `-cloudfull-access=` overrides read them). A test passes its own.
    private let launchArguments: [String]
    #endif
    #if DEBUG
    /// Set by a successful purchase or a restore during any DEBUG override: the override ends for the rest
    /// of this process and the real resolver runs. The next launch with the argument starts as the token again.
    private var overrideEndedByPurchase = false
    /// `-cloudfull-access-flip-to-none-after=<seconds>`: a UI test makes the gate turn HARD while a sheet is open.
    private var flippedToken: String?
    #endif
    /// False until the path monitor delivered its first answer. "No answer yet" is not offline.
    private let pathKnown: () -> Bool
    /// An Ask to Buy purchase is waiting for approval (saved on the phone until access unlocks).
    @Published private(set) var askToBuyPending = false
    /// The date the pending Ask to Buy was seen (saved on the phone). It expires after 48 hours.
    static let askToBuyPendingKey = "store.askToBuyPending.v1"
    static let askToBuyPendingLifetime: TimeInterval = 48 * 3600
    /// The saved "never paid" verdict: written when the gate settles hard, cleared by any look that
    /// finds a payment. It lets a cold launch start the onboarding again at once, before the feed shows.
    /// It is NOT a lock: the paywall at the end of that onboarding uses the live gate.
    static let neverPaidVerdictKey = "store.neverPaidVerdict.v1"
    /// True at launch when a never-paid verdict is saved, or (DEBUG) the launch argument is `-cloudfull-access=none`.
    static func neverPaidVerdictAtLaunch(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
        if arguments.contains(CloudfullApp.accessArgument + "none") { return true }
        #endif
        return defaults.bool(forKey: neverPaidVerdictKey)
    }
    private func saveVerdict() {
        defaults.set(true, forKey: Self.neverPaidVerdictKey)
        if !verdictSaved { verdictSaved = true }
    }
    private func clearVerdict() {
        guard defaults.object(forKey: Self.neverPaidVerdictKey) != nil else { return }
        defaults.removeObject(forKey: Self.neverPaidVerdictKey)
        if verdictSaved { verdictSaved = false }
        paymentFoundTick += 1
    }
    /// Counts each moment a payment was found (a paid record set, or a saved verdict cleared). The view
    /// ends a restarted onboarding when it changes.
    @Published private(set) var paymentFoundTick = 0
    /// The ad event "paywall shown" (Meta View Content) goes once per PERSON, not once per cold launch: the flag
    /// is saved on the phone and set for every paywall source, so the hard cover that comes back at each launch
    /// never inflates the campaign's "Paywall view" count (1.3.5).
    static let adPaywallShownKey = "store.adPaywallShown.v1"
    /// Pure rule plus the write: true the first time only. A second call, a second launch, another source: false.
    static func claimAdPaywallShown(defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: adPaywallShownKey) else { return false }
        defaults.set(true, forKey: adPaywallShownKey)
        return true
    }
    private func sendAdPaywallShownOnce() {
        if Self.claimAdPaywallShown(defaults: defaults) { AdEvents.shared.paywallShown() }
    }
    /// Paid at least once (a paid monthly, lifetime, legacy, or a lapsed paid subscription).
    /// Saved on the phone. It only feeds the analytics reason `lapsed`; the gate reads current access, so a lapsed
    /// payer meets the same hard paywall as anyone with no plan. Cleared only when every payment was refunded.
    @Published private(set) var everPaid = false
    /// The latest monthly status is a free trial that ended with no charge.
    @Published private(set) var trialExpiredUnpaid = false
    /// What the app does about the paywall now. See `AccessGate`.
    /// A saved never-paid verdict (a past settled look). Published so the gate re-reads it.
    @Published private(set) var verdictSaved = false
    var gate: PaywallMode {
        let plain = plainGate
        // Path B of the A/B test: a person who never had a plan stays in until the first Empty Bin.
        if plain == .hardPaywall, hardReason == "neverPaid", !hadPlan, startPathHolds() { return .full }
        return plain
    }
    /// The gate from the store facts alone, without the A/B test.
    var plainGate: PaywallMode {
        AccessGate.decide(access: access, factsSettled: factsSettled, savedNeverPaidVerdict: verdictSaved)
    }
    /// Why a person with no current plan has none.
    private var hardReason: String {
        AccessGate.hardReason(trialExpiredUnpaid: trialExpiredUnpaid, refunded: lastHistory.hasRefundedPayment,
                              familyEnded: lastHistory.hasFamilyEnded, lapsed: everPaid)
    }
    /// A plan or a trial was seen on this phone. Saved, because a trial that ended leaves no payment behind, and
    /// offline nothing else says that there was one.
    private var hadPlan: Bool { defaults.bool(forKey: Self.hadPlanKey) }
    static let hadPlanKey = "store.hadPlan.v1"
    /// True while path B keeps the hard price away (`StartPathStore.holdsHardPrice`).
    private let startPathHolds: @MainActor () -> Bool
    /// True when the price screen that is up has a close button: path B, before the first Empty Bin.
    var paywallCanClose: Bool { paywallRequest != nil && plainGate == .hardPaywall && gate == .full }
    /// What the last payment-history read said (read only for a person who looks locked). For the hard reason.
    private var lastHistory = PaymentHistory.empty
    static let everPaidKey = "store.everPaid.v1"
    private let defaults: UserDefaults
    private var countedFailOpen = false
    /// True once a DEBUG access override ran: it owns `everPaid` in memory for the rest of the process.
    private var overrideActive = false
    /// The fixed DEBUG token of the running override (`none`, `lapsed`, ...), or nil.
    private var overrideToken: String?
    /// The yearly saving ("$24") the onboarding paywall shows as a band under the monthly card (1.3.12). Set ONLY by
    /// `OnboardingFlowStore` for the paywall that "Start saving" raises, and cleared when `paywallRequest` becomes nil.
    /// The band shows only for the sources `onboardingEnd` and `hardReplay`.
    @Published var savingBand: String?
    /// Set when a paywall is raised for a person the gate keeps out; cleared automatically once the gate
    /// lets the person in (a purchase, a restore, a late entitlement), by `clearPaywall()`, or by the close button
    /// that only path B of the A/B test has (`closePaywallByPerson()`).
    @Published private(set) var paywallRequest: PaywallSource? {
        didSet {
            // The numbers screen's band (1.3.12) belongs to one paywall visit: it ends with the request.
            if paywallRequest == nil, savingBand != nil { savingBand = nil }
            if oldValue == nil, paywallRequest != nil { paywallRaisedAt = now() }
            muteFeedWhilePaywallIsUp(wasUp: oldValue != nil, isUp: paywallRequest != nil)
            // The one close hook for paywall timing. `currentCloseOutcome()` picks restored,
            // purchased (done or in flight), unlockedElsewhere, or lost.
            if oldValue != nil, paywallRequest == nil {
                let close = pendingPaywallClose ?? currentCloseOutcome()
                // F4: the end of the onboarding paywall visit, the last one wins.
                if oldValue == .onboardingEnd {
                    Usage.shared.setInstallFact("onboardingPaywallResult", Self.onboardingPaywallResult(close, deadEnds: deadEndsAtClose))
                }
                // A hard cover (or the path B price at an open) that never appeared was never counted as shown, so it
                // has no close to count.
                if !((oldValue == .hardGate || oldValue == .eachOpen) && !hardCoverAppeared) { Usage.shared.paywallClosed(close) }
                hardCoverAppeared = false
                deadEndsThisVisit = []
                pendingPaywallClose = nil
                restoredWhilePaywallUp = false
                purchasedThisVisit = false
                purchaseInFlight = false
            }
        }
    }
    private var pendingPaywallClose: Usage.PaywallClose?
    /// How many `PaywallView`s are on screen (+1 on appear, -1 on disappear). A late disappear from an old
    /// instance cannot mark the live cover gone. `HardCoverGuard` leaves everything alone while it is above 0.
    private var paywallOnScreenCount = 0
    var paywallOnScreen: Bool { paywallOnScreenCount > 0 }
    /// True from the moment the raised hard cover actually appeared until the request clears.
    private var hardCoverAppeared = false
    /// The paywall view appeared. The hard cover's `paywall.shown.hardGate` and the ad event are counted here,
    /// once per raise, so a raise that never reached the screen counts nothing.
    func paywallAppeared() {
        paywallOnScreenCount += 1
        guard let request = paywallRequest, request == .hardGate || request == .eachOpen, !hardCoverAppeared else { return }
        hardCoverAppeared = true
        Usage.shared.paywallShown(request, hardReason: hardReasonNow)
        // The ad event goes once per person: this cover re-raises on its own and at every launch.
        sendAdPaywallShownOnce()
    }
    func paywallDisappeared() { paywallOnScreenCount = max(0, paywallOnScreenCount - 1) }
    /// When the request was last raised. The cover can take several seconds to appear while the app starts
    /// (the feed is loading), so the guard leaves a fresh request alone for 12 s.
    private(set) var paywallRaisedAt: Date?
    /// Seconds since the request was raised, or nil with none.
    var paywallRaisedAgo: TimeInterval? { paywallRaisedAt.map { now().timeIntervalSince($0) } }
    #if DEBUG
    /// How many times the hard cover was raised by `enforceHardGate` in this process (a DEBUG UI probe reads it).
    private(set) var hardRaiseCount = 0
    #endif
    /// The dead ends the paywall showed in this visit (K20, F4). Cleared when a visit starts and ends.
    private var deadEndsThisVisit: Set<Usage.PaywallDeadEnd> = []

    /// F4: the dead ends that are still true at the close. Ask to Buy is sticky for the visit; the other two
    /// count only if they still hold now, so a plan load that worked after Try again is a real close.
    private var deadEndsAtClose: Set<Usage.PaywallDeadEnd> {
        var result: Set<Usage.PaywallDeadEnd> = deadEndsThisVisit.contains(.askToBuyPending) ? [.askToBuyPending] : []
        if productsLoadFailed { result.insert(.productsFailed) }
        if !canMakePayments { result.insert(.paymentsOff) }
        return result
    }

    /// A dead end the open paywall shows. The first time per reason and visit it is counted.
    /// Nothing happens with no paywall up (a late call while the cover goes away).
    func paywallDeadEndShown(_ reason: Usage.PaywallDeadEnd) {
        guard paywallRequest != nil else { return }
        if deadEndsThisVisit.insert(reason).inserted {
            Usage.shared.paywallDeadEnd(reason, source: paywallRequest)
        }
    }

    /// F4. The value of `onboardingPaywallResult` for a visit that ended with `close`. A close with no
    /// way to buy is kept apart from a real close, so the "just closed it" number stays honest.
    static func onboardingPaywallResult(_ close: Usage.PaywallClose, deadEnds: Set<Usage.PaywallDeadEnd>) -> String {
        if close == .dismissed {
            if deadEnds.contains(.askToBuyPending) { return "dismissedPending" }
            if deadEnds.contains(.productsFailed) || deadEnds.contains(.paymentsOff) { return "dismissedNoPlans" }
        }
        return close.rawValue
    }

    /// K23. Maps a purchase error to a fixed word. Anything else, and a missing error, is `other`.
    static func purchaseErrorReason(_ error: Error?) -> String {
        guard let storeKitError = error as? StoreKitError else { return "other" }
        switch storeKitError {
        case .networkError: return "network"
        case .notAvailableInStorefront: return "notAvailableInStorefront"
        case .systemError: return "systemError"
        case .notEntitled: return "notEntitled"
        case .unsupported: return "unsupported"
        default: return "other"
        }
    }

    /// K24. Whose sale a `Transaction.updates` purchase is: Family Sharing, no token, this install's
    /// token, or another install's token (the same buyer on another device).
    static func purchaseOwner(isFamilyShared: Bool, token: UUID?, installToken: UUID) -> String {
        if isFamilyShared { return "familyShared" }
        guard let token else { return "noToken" }
        return token == installToken ? "thisInstall" : "otherInstall"
    }
    /// Set when a restore found the unlock with the paywall up, so the
    /// close that follows counts as `restored`, not `purchased`.
    private var restoredWhilePaywallUp = false
    /// Set when `handlePurchase` got a verified, unrevoked purchase during
    /// this visit. Only then does an unlock close count as `purchased`.
    private var purchasedThisVisit = false
    /// Set by `purchaseStarted` (unlock products, paywall up) and cleared on
    /// every return path of `handlePurchase`. Apple's sheet makes the scene
    /// inactive, and the `.active` refresh after it can unlock and close the
    /// paywall before `handlePurchase` sets `purchasedThisVisit`. A close in
    /// that window is still a purchase.
    private var purchaseInFlight = false
    /// The live monthly plan at the start of a purchase: `nil` for none,
    /// `true` for a trial, `false` for a paid plan (auto-renew on or off).
    private var monthlyAtPurchaseStart: Bool?
    /// How a close that no user action marked is counted. `purchased` needs
    /// a real purchase on this visit (done or still in flight). Any other
    /// unlock (Ask to Buy approval, Family Sharing, offer code, a late
    /// refresh) is `unlockedElsewhere`. A trial found by Restore is
    /// `restored`: `restore()` reports `.restored` for any `.monthly`
    /// access, trial or paid. Still locked means photo access was lost.
    static func closeOutcome(restored: Bool, purchased: Bool, unlocked: Bool) -> Usage.PaywallClose {
        if restored { return .restored }
        guard unlocked else { return .lost }
        return purchased ? .purchased : .unlockedElsewhere
    }
    /// The close outcome for the live state: a purchase done or in flight counts as purchased.
    private func currentCloseOutcome() -> Usage.PaywallClose {
        Self.closeOutcome(restored: restoredWhilePaywallUp, purchased: purchasedThisVisit || purchaseInFlight, unlocked: access.isUnlocked)
    }
    /// What `purchaseStarted` records, for any unlock product.
    private func beginPurchaseAttempt() {
        purchaseInFlight = paywallRequest != nil
        if case .monthly(_, let isTrial, _, _) = access { monthlyAtPurchaseStart = isTrial } else { monthlyAtPurchaseStart = nil }
    }
    /// What every `handlePurchase` path that is not a success does: releases
    /// the paywall hold and the in-flight mark. Also used for the success
    /// return paths, for the in-flight mark.
    private func releasePurchaseAttempt() {
        purchaseFromMessageSheet = false
        holdsPaywallForPrompt = false
        purchaseInFlight = false
        monthlyAtPurchaseStart = nil
    }
    /// The feed's mute value from before the paywall rose, restored when
    /// it drops. `nil` while no paywall is up.
    private var mutedBeforePaywall: Bool?
    /// The video keeps playing under the cover, so the paywall mutes it
    /// (owner, 2026-11-04) and puts the user's own setting back after.
    /// `feed.isMuted` is the `@AppStorage` key every player page reads.
    private func muteFeedWhilePaywallIsUp(wasUp: Bool, isUp: Bool) {
        let defaults = UserDefaults.standard
        if isUp, !wasUp {
            mutedBeforePaywall = defaults.bool(forKey: "feed.isMuted")
            defaults.set(true, forKey: "feed.isMuted")
        } else if !isUp, wasUp, let before = mutedBeforePaywall {
            defaults.set(before, forKey: "feed.isMuted")
            mutedBeforePaywall = nil
        }
    }
    /// True for a verified, currently live subscription — subscribed, in
    /// its grace period, or in billing retry, or one still set to
    /// auto-renew. Independent of `access`: a trial that has not yet
    /// started its first charge still counts here through `willAutoRenew`.
    @Published private(set) var hasLiveSubscription = false

    private let source: StoreFactsSource
    private let now: () -> Date
    private let logger = Logger(subsystem: "com.cloudfull.app", category: "Entitlements")
    private var updatesTask: Task<Void, Never>?
    /// The run `refresh()` is serializing, and whether another call came in
    /// while it ran.
    private var refreshTask: Task<Void, Never>?
    private var refreshAgain = false
    /// The purchase verified in this process and the `Access` it proves.
    /// A floor under every refresh until StoreKit's own facts catch up
    /// with the purchase (the entitlement list, or a stale `.expired`
    /// status, can lag a moment). This record is memory only and is never
    /// saved. The `Access` it applies is cached like any other, so a
    /// relaunch starts from that cached value and then trusts StoreKit.
    private var provenPurchase: (transactionID: UInt64, access: Access)?
    /// The app transaction facts from the most recent `refresh()`. Cached
    /// alongside `access`, and reused by `AccessResolver`'s
    /// never-downgrade rule when a later refresh comes back thin.
    private var lastAppTx: AppTransactionFacts?
    private var loggedInstallFacts = false
    /// True between a lifetime purchase that still has a monthly plan
    /// auto-renewing and the user's answer to the cancel-your-trial
    /// prompt. While true, the unlock does not drop the paywall cover.
    private var holdsPaywallForPrompt = false
    /// The paywall source at the moment the purchase sheet opened, for
    /// `purchase.<kind>.from.<source>` on success.
    private var purchaseSource: PaywallSource?
    /// The running purchase was started from the "Message me" sheet (1.3.12). Set by `purchaseStarted`, cleared at the end.
    private var purchaseFromMessageSheet = false
    /// For the `subscription.ageDays` fact.
    private var monthlyOriginalPurchaseDate: Date?
    /// For the `subscription.autoRenew` fact: Apple's own renewal flag,
    /// or `nil` when it could not be read (offline, products not loaded),
    /// so a canceller is never reported as "will renew" by assumption.
    private var monthlyWillAutoRenew: Bool?
    /// For the `entitlementTier` fact: the product IDs behind the live
    /// monthly and lifetime entitlements, read from the same facts the
    /// resolver reads. `nil` when there is none (or in a DEBUG override).
    private var monthlyProductID: String?
    private var lifetimeProductID: String?
    /// The product ID of the purchase `provenPurchase` proves, used for the
    /// tier while StoreKit's entitlement list still lags behind it.
    private var provenProductID: String?

    /// Also erased by `-cloudfull-reset-deck-state` (`CloudfullApp.init`).
    static let cacheKey = "store.access.v1"

    /// Counts the renewals and refunds `handle(_:)` sees, once for each transaction id.
    private let transactionUsage: TransactionUsage

    /// Writes the install word (`new` or `back`) from the fresh purchase record. A test injects its own.
    private let installKindNote: @MainActor (AppTransactionFacts) -> Void

    /// Where a code month and the charges after it are recorded. A test injects its own.
    private let firstPayment: FirstPayment
    /// `nil` in the app: the ad facade is `AdEvents.shared`. A test injects its own recorder.
    private let testAdEvents: AdEvents?
    private let usage: Usage

    /// Set by the referral code. Runs each time a free month from a code starts or extends a plan here.
    var onCodeMonthStarted: (@MainActor () -> Void)?
    /// Counts the same moments, for `pollAfterRedeem`.
    private var codeMonthTick = 0
    static let countedCodeIDsKey = "referral.countedCodeIDs"
    static let joinedCodeIDsKey = "referral.joinedCodeIDs"
    /// The plans whose history was searched for a code month in this process.
    private var codeMonthLookedUp: Set<UInt64> = []
    private var redeemPollRunning = false
    static let countedCodeIDsCap = 64

    /// Designated initializer, for tests to inject a fake `source`. Use
    /// `Entitlements.shared` everywhere else.
    init(source: StoreFactsSource, now: @escaping () -> Date = Date.init, transactionUsage: TransactionUsage? = nil,
         defaults: UserDefaults = .standard, secondLookDelay: TimeInterval = 30, forcedLookGap: TimeInterval = 5,
         isOnline: @escaping () -> Bool = { NetworkPath.shared.isSatisfied },
         pathKnown: @escaping () -> Bool = { NetworkPath.shared.hasAnswer },
         launchArguments: [String] = ProcessInfo.processInfo.arguments, firstReadCap: TimeInterval = 5,
         startPathHolds: @escaping @MainActor () -> Bool = { StartPathStore.shared.holdsHardPrice },
         installKindNote: @escaping @MainActor (AppTransactionFacts) -> Void = { InstallKind.note($0) },
         firstPayment: FirstPayment? = nil, adEvents: AdEvents? = nil, usage: Usage? = nil) {
        self.firstPayment = firstPayment ?? .shared
        testAdEvents = adEvents
        self.usage = usage ?? .shared
        self.startPathHolds = startPathHolds
        self.installKindNote = installKindNote
        self.firstReadCap = firstReadCap
        #if DEBUG
        self.launchArguments = launchArguments
        #endif
        self.isOnline = isOnline
        self.pathKnown = pathKnown
        self.defaults = defaults
        // 1.3.5 upgrade: a person who already finished the onboarding was counted (or not) by the old once-per-launch
        // rule. Seed the once-per-person flag now, with no send, so 1.3.4 users do not send one extra View Content.
        if defaults.object(forKey: Self.adPaywallShownKey) == nil,
           defaults.string(forKey: OnboardingFlowStore.stageKey) == OnboardingStage.done.rawValue {
            defaults.set(true, forKey: Self.adPaywallShownKey)
        }
        self.secondLookDelay = secondLookDelay
        self.forcedLookGap = forcedLookGap
        everPaid = defaults.bool(forKey: Self.everPaidKey)
        verdictSaved = defaults.bool(forKey: Self.neverPaidVerdictKey)
        if let since = defaults.object(forKey: Self.askToBuyPendingKey) as? Date, now().timeIntervalSince(since) < Self.askToBuyPendingLifetime {
            askToBuyPending = true
        } else {
            defaults.removeObject(forKey: Self.askToBuyPendingKey)   // none, or older than 48 hours
        }
        self.source = source
        self.now = now
        self.transactionUsage = transactionUsage ?? .live
        canMakePayments = source.canMakePayments
        if let cached = Self.loadCache() {
            access = cached.access
            lastAppTx = cached.appTx
        }
        #if DEBUG
        if let raw = launchArguments.first(where: { $0.hasPrefix("-cloudfull-access-flip-to-none-after=") }),
           let seconds = Double(raw.split(separator: "=").last ?? "") {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                self?.flippedToken = "none"
                await self?.refresh()
            }
        }
        #endif
        Task { [weak self, firstReadCap] in
            try? await Task.sleep(nanoseconds: UInt64(firstReadCap * 1_000_000_000))
            self?.markFirstRead()
        }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
        Task { [weak self] in
            await self?.finishUnfinished()
            await self?.refresh()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    // MARK: - Cache

    private struct CachedState: Codable {
        var access: Access
        var appTx: AppTransactionFacts?
    }

    private static func loadCache() -> CachedState? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(CachedState.self, from: data)
    }

    private func saveCache() {
        let state = CachedState(access: access, appTx: lastAppTx)
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.cacheKey)
    }

    // MARK: - Refresh

    /// Re-derives `access` from the facts StoreKit has right now, then
    /// reloads `products` and the subscription-derived state if needed.
    /// Safe to call from anywhere, any number of times; it never shows a
    /// sign-in sheet. Only `restore()`, a user action, calls
    /// `AppTransaction.refresh()`, which can.
    ///
    /// Runs one at a time. A call that arrives while another is in flight
    /// waits for it, then triggers one more run, so an older run can never
    /// apply stale facts after a newer one, and the caller returns only
    /// after a run that started after its call.
    func refresh() async {
        if let running = refreshTask {
            refreshAgain = true
            await running.value
            return
        }
        let task = Task { [self] in
            repeat {
                refreshAgain = false
                await performRefresh()
            } while refreshAgain
            refreshTask = nil   // no suspension since the loop check, so no call can slip in between
        }
        refreshTask = task
        await task.value
    }

    /// True after the first refresh of this process ended: the entitlements were read and applied, so a saved
    /// never-paid verdict a payment voids is already cleared. The restarted onboarding waits for it (1.3.5).
    /// It also turns true `firstReadCap` seconds after launch if the read hangs (slow or no StoreKit answer): the gate
    /// then follows the saved verdict, so a no-plan person is not left in the feed for as long as StoreKit takes.
    @Published private(set) var firstReadDone = false
    private let firstReadCap: TimeInterval

    private func performRefresh() async {
        await readAndApplyFacts()
        markFirstRead()
    }

    private func markFirstRead() { if !firstReadDone { firstReadDone = true } }

    private func readAndApplyFacts() async {
        // Re-read each run: the user can turn Screen Time purchase limits
        // off while the paywall is up, and Try Again must see it.
        if canMakePayments != source.canMakePayments { canMakePayments = source.canMakePayments }
        guard StoreProducts.isOfficialBuild else {
            // A fork never shows the paywall and never talks to the store.
            apply(.fork, cache: false)
            return
        }
        #if DEBUG
        // `real` runs the resolver below against the real StoreKit facts,
        // also in Xcode's StoreKit environment. `auto` (the default) and a
        // fixed value take the early returns here.
        var runRealResolverInXcode = false
        if StoreProducts.isOfficialBuild {
            var token = flippedToken ?? launchArgumentToken() ?? AccessOverride.shared.value.rawValue
            if overrideEndedByPurchase { token = "real" }   // a purchase or restore ended the override
            if debugAccessIsFixed(token) == false, overrideActive {
                // Back from a fixed value to the real facts: the real saved paid record returns.
                overrideActive = false
                overrideToken = nil
                everPaid = defaults.bool(forKey: Self.everPaidKey)
                factsSettled = false
                lockedSettledRuns = 0
            }
            if token == "real" {
                runRealResolverInXcode = true
            } else if let overridden = Self.debugAccess(for: token, now: now()) {
                monthlyProductID = nil
                lifetimeProductID = nil
                provenProductID = nil
                factsSettled = true   // a fixed test value counts as an answer
                lockedSettledRuns = 2
                // A fixed value is a person of its own, not the real owner of this phone: the paid
                // record is exactly `lapsed`, in memory only. The saved record is never read or
                // changed by an overridden run (`apply` with `cache: false` and `noteLapse` skip it).
                overrideActive = true
                overrideToken = token
                everPaid = (token == "lapsed")
                apply(overridden, cache: false)
                await loadProductsIfNeeded()
                await refreshSubscriptionDerivedState()
                return
            }
        }
        #endif

        // Loaded before resolution, not after: a monthly entitlement's
        // grace-period details only come from the loaded product's own
        // subscription status (`enriched(_:)` below), and the resolver
        // needs them to tell a live grace period from a lapsed one.
        await loadProductsIfNeeded()

        // `AppTransaction.shared` never shows a sign-in sheet. An
        // unverified result resolves as the rules say (a cached
        // legacy customer is never downgraded); Restore Purchases
        // is the one place that asks Apple again, with a sign-in if needed.
        let appTx = await source.appTransaction()
        logInstallFactsIfNeeded(appTx)
        // `appTx` was read from StoreKit just now, not from the saved cache
        // (`lastAppTx`), so it can tell the usage log where this copy came from.
        // Compiled in every configuration; a Debug build never reads the
        // resolver (it writes `debug` itself), so the offer changes nothing there.
        if let appTx {
            // The ad gate waits for a late answer when its own first read failed. This fresh result
            // ends that wait. It sends nothing. Never a saved one: an in-place update from
            // TestFlight to the App Store keeps the saved value.
            AdEvents.shared.offerAppTransaction(appTx)
            // Only the word `new` or `back` is kept, once per install, never the Apple date.
            installKindNote(appTx)
            switch appTx.environment {
            case .production: InstallChannelResolver.live.offer("appStore")
            case .sandbox: InstallChannelResolver.live.offer("testFlight")
            case .xcode: InstallChannelResolver.live.offer("debug")
            case .other: break
            }
        }

        #if DEBUG
        // `auto` unlocks a Debug build in Xcode's StoreKit environment and
        // in the sandbox (a Debug build installed on a phone with
        // devicectl reports `.sandbox`). Pick "Real" in Settings › Debug
        // to run the real resolver against sandbox purchases.
        if StoreProducts.isOfficialBuild, !runRealResolverInXcode,
           appTx?.environment == .xcode || appTx?.environment == .sandbox {
            lastAppTx = appTx
            monthlyProductID = nil
            lifetimeProductID = nil
            provenProductID = nil
            apply(.debugUnlocked, cache: false)
            await refreshSubscriptionDerivedState()
            return
        }
        #endif

        let entitlements = await enriched(source.currentEntitlements())
        let monthlyFact = entitlements.first { StoreProducts.isMonthly($0.productID) }
        monthlyOriginalPurchaseDate = monthlyFact?.originalPurchaseDate
        monthlyWillAutoRenew = monthlyFact?.willAutoRenew
        monthlyProductID = entitlements.first { $0.productID.hasPrefix(StoreProducts.monthlyPrefix) && $0.revocationDate == nil }?.productID
        lifetimeProductID = entitlements.first { $0.productID.hasPrefix(StoreProducts.lifetimePrefix) && $0.revocationDate == nil }?.productID
        var resolved = AccessResolver.resolve(
            isOfficial: StoreProducts.isOfficialBuild,
            appTx: appTx,
            entitlements: entitlements,
            cached: access,
            now: now()
        )
        // The floor from a purchase verified in this process. Whether
        // StoreKit has caught up is judged from the facts alone, resolved
        // again with no cache: `resolved` can just echo `access`, which
        // `apply(proven)` already set and saved, and an echo is not
        // coverage. No facts at all (`.unknown`) is not coverage either.
        // Once the fresh facts cover the proof, drop it.
        if let proven = provenPurchase {
            let fresh = AccessResolver.resolve(
                isOfficial: StoreProducts.isOfficialBuild,
                appTx: appTx,
                entitlements: entitlements,
                cached: nil,
                now: now()
            )
            let covered: Bool
            switch proven.access {
            case .lifetime: covered = fresh == .lifetime
            default: covered = fresh.isUnlocked && fresh != .unknown
            }
            if covered { provenPurchase = nil } else { resolved = proven.access }
        }
        lastAppTx = appTx
        let familyOnly = provenPurchase == nil && Self.isFamilyOnly(entitlements)
        // The payment history is read BEFORE `apply`, so the paid record exists by the moment a lapsed
        // payer's access turns locked. `Transaction.all` is on the device: it works offline and after a reinstall.
        // Read only for a person who looks locked: a payer does not wait on `Transaction.all`.
        let history = resolved == .locked ? await source.paymentHistory() : PaymentHistory.empty
        // The history read above can suspend while a purchase finishes in `handlePurchase`. That purchase set
        // `provenPurchase` after the floor check earlier in this run, so `resolved` is stale: apply the floor again,
        // or this run would lock a person who just paid.
        resolved = Self.applyingFloor(resolved, proven: provenPurchase?.access)
        lastHistory = history
        if history.hasPayment, !everPaid {
            setEverPaid()
        } else if !history.hasPayment, history.hasRefundedPayment, everPaid, !overrideActive, isOnline(), pathKnown() {
            // A clean, online read found paid transactions and every one was refunded: a saved paid
            // record is void. Never cleared on an empty or failed read.
            clearEverPaid()
        }
        apply(resolved)
        let familyPlan = familyOnly && (resolved.analyticsKind == .monthly || resolved.analyticsKind == .trial || resolved == .lifetime)
        if isFamilyPlan != familyPlan { isFamilyPlan = familyPlan }
        markFirstRead()   // entitlements read and applied: a void verdict is cleared; the slow status reads below do not wait
        // The backstop for a free month from a code that the listener and the unfinished list did not see.
        if monthlyFact?.isIntroOffer == true {
            for transaction in await source.codeMonthTransactions() { noteCodeMonth(transaction, fromEntitlements: true) }
        }
        await findCodeMonth(behind: entitlements)

        let statusRead = await refreshSubscriptionDerivedState()
        completeRun(appTx: appTx, statusRead: statusRead)
        // The facts below can change without the access kind changing
        // (a cancel in iOS Settings, a day passing), and a cold launch
        // records the session before this first refresh is done. So they
        // are re-recorded after every refresh; `set` is idempotent.
        Usage.shared.accessState(access.analyticsKind, trialDaysLeft: trialDaysLeft, subscriptionAgeDays: subscriptionAgeDays, autoRenew: autoRenew, tier: entitlementTier, inGracePeriod: inGracePeriod)
    }

    /// Pure: there is a plan, and every unrevoked entitlement comes from Family Sharing.
    static func isFamilyOnly(_ entitlements: [EntitlementFact]) -> Bool {
        let live = entitlements.filter { $0.revocationDate == nil }
        return !live.isEmpty && live.allSatisfy(\.isFamilyShared)
    }

    /// A refresh result that says `.locked` or `.unknown` loses to a purchase this process verified (the floor).
    /// Pure, so a test can hand it plain values.
    static func applyingFloor(_ resolved: Access, proven: Access?) -> Access {
        guard let proven, resolved == .locked || resolved == .unknown else { return resolved }
        return proven
    }

    /// `cache: false` for a DEBUG override or `.debugUnlocked`: a fixed
    /// test value must not survive into the next launch as the "cached
    /// state from the store", where the never-downgrade rule could keep
    /// it.
    private func apply(_ newAccess: Access, cache: Bool = true) {
        let changedKind = access.analyticsKind != newAccess.analyticsKind
        // `.unknown` is "no facts yet", not a settled unlock.
        let wasSettledUnlock = access.isUnlocked && access != .unknown
        if access != newAccess { access = newAccess }   // `@Published` fires on every assignment; skip the no-ops
        if newAccess.isUnlocked, newAccess != .unknown { rescueTask?.cancel(); rescueTask = nil }   // the gate is FULL: no rescue looks needed
        if newAccess.isUnlocked, newAccess != .unknown, cache { clearVerdict() }   // a payment: the saved verdict is void
        if newAccess.isUnlocked, newAccess != .unknown, askToBuyPending {
            askToBuyPending = false
            defaults.removeObject(forKey: Self.askToBuyPendingKey)
        }
        if cache, case .monthly = newAccess { defaults.set(true, forKey: Self.hadPlanKey) }
        if AccessGate.provesPayment(newAccess), !everPaid, cache { setEverPaid() }   // `cache: false` is a DEBUG override, never a real payment
        // Once, at the first settled access: an install from before this build that already paid is
        // marked, so the ad event `Paid` never fires for it.
        FirstPayment.shared.seedIfNeeded(access: newAccess)
        // Only the move from locked to unlocked drops the cover. Every
        // `.active` scene runs a refresh, so an unlocked user who opened
        // the paywall from Settings (to buy lifetime) would otherwise lose
        // it on returning from the Terms link or Apple's purchase sheet.
        // The hold keeps the cover up for the cancel-your-trial prompt
        // after a lifetime purchase, or for the restore alert;
        // `clearPaywall()` ends it.
        if newAccess.isUnlocked, newAccess != .unknown, !wasSettledUnlock, !holdsPaywallForPrompt { paywallRequest = nil }
        if changedKind {
            Usage.shared.accessState(newAccess.analyticsKind, trialDaysLeft: trialDaysLeft, subscriptionAgeDays: subscriptionAgeDays, autoRenew: autoRenew, tier: entitlementTier, inGracePeriod: inGracePeriod)
        }
        if cache { saveCache() }
    }

    /// True when no monthly product (neither the new nor the earlier one) is loaded while others are: the monthly
    /// card shows Try Again, and a retry runs at +5 s and on every scene-active refresh. Lifetime stays buyable.
    @Published private(set) var monthlyMissing = false
    private var productRetries = 0
    private var productRetryTask: Task<Void, Never>?

    private func loadProductsIfNeeded() async {
        let haveMonthly = products.contains { StoreProducts.isMonthly($0.id) }
        let haveLifetime = products.contains { StoreProducts.isLifetime($0.id) }
        guard !(haveMonthly && haveLifetime) else { return }
        do {
            let loaded = try await source.products()
            if loaded.isEmpty {
                logger.error("Product.products(for:) returned no unlock products")
                productsLoadFailed = true
            } else {
                products = loaded
                productsLoadFailed = false
            }
        } catch {
            logger.error("Failed to load unlock products: \(error.localizedDescription, privacy: .public)")
            productsLoadFailed = true
        }
        monthlyMissing = !products.isEmpty && !products.contains { StoreProducts.isMonthly($0.id) }
        // A partial load (a plan missing) is retried a few times, so a card that came back late fills in.
        let partial = !products.isEmpty && (monthlyMissing || !products.contains { StoreProducts.isLifetime($0.id) })
        if partial, productRetries < 6, productRetryTask == nil {
            productRetries += 1
            productRetryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                self.productRetryTask = nil
                await self.refresh()
            }
        }
    }

    @discardableResult
    private func refreshSubscriptionDerivedState() async -> Bool {
        guard let monthlyProduct = monthlyStatusProduct else {
            subscriptionStatus = nil
            hasLiveSubscription = false
            isEligibleForTrial = false
            return false   // the plans did not load: not a clean read
        }
        // Read first and on its own: it does not depend on the statuses, so a failed status read still settles it.
        let eligibleNow = await source.isEligibleForIntroOffer(monthlyProduct)
        if isEligibleForTrial != eligibleNow { isEligibleForTrial = eligibleNow }
        if !trialEligibilityRead { trialEligibilityRead = true }
        let statuses: [Product.SubscriptionInfo.Status]
        do { statuses = try await source.subscriptionStatuses(for: monthlyProduct) } catch { return false }
        subscriptionStatus = statuses.first { $0.state == .subscribed || $0.state == .inGracePeriod } ?? statuses.first
        let liveNow = statuses.contains { status in
            if status.state == .subscribed || status.state == .inGracePeriod || status.state == .inBillingRetryPeriod {
                return true
            }
            guard case .verified(let renewalInfo) = status.renewalInfo else { return false }
            return renewalInfo.willAutoRenew
        }
        if hasLiveSubscription != liveNow { hasLiveSubscription = liveNow }
        noteLapse(statuses)
        return true
    }

    /// The end of one refresh: the only place `factsSettled` can become true. See `factsSettled`.
    private func completeRun(appTx: AppTransactionFacts?, statusRead: Bool) {
        let cleanApartFromPath = appTx?.isVerified == true && statusRead && !productsLoadFailed
            && monthlyStatusProduct != nil
        let clean = cleanApartFromPath && isOnline()
        if clean, access == .locked {
            if lockedSettledRuns == 0 || firstLockedLookAt == nil {
                lockedSettledRuns = 1
                firstLockedLookAt = now()
                scheduleSecondLook()
            } else if forceSecondLook || now().timeIntervalSince(firstLockedLookAt ?? now()) >= secondLookDelay {
                lockedSettledRuns += 1
                if !factsSettled { factsSettled = true }
                saveVerdict()
            } else {
                scheduleSecondLook()   // too soon: still the first look
            }
        } else if clean {
            // A current plan: nothing to gate. Any look that finds a current plan clears the saved verdict.
            lockedSettledRuns = 0
            firstLockedLookAt = nil
            if factsSettled { factsSettled = false }
            clearVerdict()
            if plainGate == .full { fullSettledTick += 1 }
        } else if cleanApartFromPath, !pathKnown(), pathRetries < 5 {
            // The path monitor has not answered yet (a cold launch): not offline, not a fail-open count.
            // Look again soon.
            lockedSettledRuns = 0
            firstLockedLookAt = nil
            pathRetries += 1   // at most 5 tries; then the fail-open branch below counts it
            scheduleSecondLook(after: 2)
        } else {
            // Not a clean read: no change to the snapshot, but a person who would meet the hard
            // paywall is counted once as failed open.
            if access == .locked, !factsSettled, !verdictSaved { noteFailOpenIfNeeded() }
            lockedSettledRuns = 0
            firstLockedLookAt = nil
        }
    }

    /// Asked by "The money part" when its wait starts: do the second look now instead of waiting for the
    /// 30 s gap, so the facts settle within seconds. Two clean refreshes back to back.
    func settleNow() async {
        forceSecondLook = true
        await refresh()
        // A gap between the two looks (inside the 10 s money-part wait): an answer that lags a moment is seen.
        try? await Task.sleep(nanoseconds: UInt64(forcedLookGap * 1_000_000_000))
        await refresh()
        forceSecondLook = false
        // A verdict from a forced look gets rescue looks later: a clean read that finds a plan clears it.
        rescueTask?.cancel()
        rescueTask = Task { [weak self] in
            for wait in [30.0, 90.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if Task.isCancelled { return }
                await self?.refresh()
            }
        }
    }
    private var rescueTask: Task<Void, Never>?
    private var forceSecondLook = false

    /// One more look a few seconds after the first settled locked refresh, so entitlements that arrive
    /// late on a new phone are seen before the first hard raise.
    private func scheduleSecondLook(after delay: TimeInterval? = nil) {
        guard secondLookTask == nil else { return }
        let wait = delay ?? secondLookDelay
        secondLookTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000) + 50_000_000)
            guard let self else { return }
            self.secondLookTask = nil
            await self.refresh()
        }
    }

    /// The monthly product to read subscription status and trial eligibility from: the offered one, else any
    /// earlier monthly product that loaded (same subscription group, so the same statuses).
    /// The monthly plan the paywall sells: the new product when it loaded, else the earlier one (a new product can
    /// be missing from the store for a while: not cleared for sale, not reviewed yet). The paywall must never be
    /// left with no way to buy. Only when neither loads does the products-failed dead end show.
    var offeredMonthlyID: String {
        StoreProducts.monthlyFallbackChain.first { id in products.contains { $0.id == id } } ?? StoreProducts.monthly
    }
    /// The lifetime unlock the paywall and Settings sell: the offered one, else the first earlier one that loaded.
    var offeredLifetimeID: String {
        StoreProducts.lifetimeFallbackChain.first { id in products.contains { $0.id == id } } ?? StoreProducts.lifetime
    }

    private var monthlyStatusProduct: Product? {
        products.first(where: { $0.id == offeredMonthlyID }) ?? products.first(where: { StoreProducts.isMonthly($0.id) })
    }

    private func setEverPaid() {
        everPaid = true
        defaults.set(true, forKey: Self.everPaidKey)
    }

    private func clearEverPaid() {
        everPaid = false
        defaults.removeObject(forKey: Self.everPaidKey)
    }

    /// Reads the payment history from the monthly product's own statuses: a subscription that was
    /// paid and lapsed makes `everPaid`; a trial that ended with no charge sets `trialExpiredUnpaid`.
    private func noteLapse(_ statuses: [Product.SubscriptionInfo.Status]) {
        guard !overrideActive else { return }
        guard !statuses.contains(where: { $0.state == .subscribed || $0.state == .inGracePeriod }) else {
            if trialExpiredUnpaid { trialExpiredUnpaid = false }
            return
        }
        var expiredTrial = false
        for status in statuses {
            let latest = status.transaction.unsafePayloadValue
            let isFreeTrial = latest.offerKind.isFreeStart
            let lapse = AccessGate.lapse(state: Self.map(status.state), latestIsFreeTrial: isFreeTrial)
            if lapse.everPaid, !everPaid { setEverPaid() }
            if lapse.trialExpiredUnpaid { expiredTrial = true }
        }
        if expiredTrial { defaults.set(true, forKey: Self.hadPlanKey) }
        if trialExpiredUnpaid != expiredTrial { trialExpiredUnpaid = expiredTrial }
    }

    /// Once per process: the person looks never-paid but this launch has no verified fact, so the
    /// hard paywall did not show. Counted so the report can say how often the gate failed open.
    private func noteFailOpenIfNeeded() {
        guard !countedFailOpen else { return }
        countedFailOpen = true
        Usage.shared.hardGateFailOpen()
    }

    /// Fills in a monthly `EntitlementFact`'s renewal state, grace-period
    /// expiry, and auto-renew flag from the loaded monthly product's own
    /// subscription status — the only place that status is available.
    /// `Transaction.currentEntitlements` alone cannot say whether a
    /// subscription is mid-grace-period; only `Product.SubscriptionInfo.Status`
    /// can.
    private func enriched(_ facts: [EntitlementFact]) async -> [EntitlementFact] {
        guard let monthlyProduct = monthlyStatusProduct else { return facts }
        guard facts.contains(where: { StoreProducts.isMonthly($0.productID) }) else { return facts }
        let statuses = (try? await source.subscriptionStatuses(for: monthlyProduct)) ?? []
        guard let status = statuses.first(where: { $0.state == .subscribed || $0.state == .inGracePeriod }) ?? statuses.first else { return facts }
        return facts.map { fact in
            guard StoreProducts.isMonthly(fact.productID) else { return fact }
            var enrichedFact = fact
            enrichedFact.renewalState = Self.map(status.state)
            if case .verified(let renewalInfo) = status.renewalInfo {
                enrichedFact.willAutoRenew = renewalInfo.willAutoRenew
                enrichedFact.gracePeriodExpiresAt = renewalInfo.gracePeriodExpirationDate
            }
            return enrichedFact
        }
    }

    /// `Product.SubscriptionInfo.RenewalState` is a `RawRepresentable`
    /// struct of static members, not a Swift enum, so this switch takes a
    /// plain `default`, not `@unknown default`.
    private static func map(_ state: Product.SubscriptionInfo.RenewalState) -> RenewalState {
        switch state {
        case .subscribed: return .subscribed
        case .expired: return .expired
        case .inBillingRetryPeriod: return .inBillingRetryPeriod
        case .inGracePeriod: return .inGracePeriod
        case .revoked: return .revoked
        default: return .expired
        }
    }

    /// Logs the raw `originalAppVersion` and environment once per process,
    /// for the TestFlight legacy check.
    private func logInstallFactsIfNeeded(_ appTx: AppTransactionFacts?) {
        guard !loggedInstallFacts else { return }
        loggedInstallFacts = true
        logger.log("appTransaction originalAppVersion=\(appTx?.originalAppVersion ?? "nil", privacy: .public) environment=\(appTx?.environment.rawValue ?? "nil", privacy: .public) verified=\(appTx?.isVerified ?? false, privacy: .public)")
    }

    // MARK: - Paywall

    /// Runs `action` for a person the gate lets in (FULL). There is no soft paywall from 1.3.3 on: a person
    /// the gate keeps out (HARD) sits behind the cover, so no rail tap reaches here; if one ever does, it does nothing.
    /// `source` is kept so the call sites stay as they were.
    func require(_ source: PaywallSource, _ action: () -> Void) {
        guard gate == .full else { return }
        action()
    }

    /// The hard paywall (1.3.3). Raises the cover on its own when the person is proven never-paid,
    /// no other paywall is up, photo access is `.authorized`, and no onboarding screen is up.
    /// Called by `PermissionGateView` whenever one of those facts changes. Does nothing otherwise.
    func enforceHardGate(canPresent: Bool) {
        // Not before the first read: a saved verdict can be void, and a payer must never see the cover flash.
        guard canPresent, firstReadDone, gate == .hardPaywall, paywallRequest == nil else { return }
        purchasedThisVisit = false
        purchaseInFlight = false
        deadEndsThisVisit = []
        #if DEBUG
        hardRaiseCount += 1
        #endif
        paywallRequest = .hardGate
    }

    /// Path B of the start test: the price with the close button, at an open of the app. Only for a person who has not
    /// paid and whom path B lets in. Like the hard cover it is counted when it appears (`paywallAppeared`).
    func raiseEachOpenPrice(canPresent: Bool) {
        guard canPresent, firstReadDone, gate == .full, plainGate == .hardPaywall, paywallRequest == nil else { return }
        purchasedThisVisit = false
        purchaseInFlight = false
        deadEndsThisVisit = []
        paywallRequest = .eachOpen
    }

    /// The reason to record when the paywall raised now is a hard one (also the onboarding-end
    /// paywall), else `nil`.
    var hardReasonNow: String? {
        guard gate == .hardPaywall else { return nil }
        return hardReason
    }

    /// The close button of the price screen (path B only). It counts as a dismissal.
    func closePaywallByPerson() {
        guard paywallCanClose, !purchaseInFlight, !isRestoring else { return }
        pendingPaywallClose = .dismissed
        holdsPaywallForPrompt = false
        paywallRequest = nil
        paywallRaisedAt = nil   // `HardCoverGuard` must not wait for this cover when the hard price comes next
    }

    /// Drops the cover without counting a user dismissal: after the
    /// cancel-your-trial prompt is answered, or when the screen under
    /// the cover goes away (photo access lost).
    func clearPaywall() {
        #if DEBUG
        if paywallRequest != nil { logger.notice("clearPaywall from: \(Thread.callStackSymbols.dropFirst().prefix(4).joined(separator: " | "), privacy: .public)") }
        #endif
        holdsPaywallForPrompt = false
        paywallRequest = nil
    }

    /// The Continue on "Keep the best", the last onboarding screen: every new
    /// person sees this paywall. Source `onboardingEnd` (V4); the old source
    /// `onboarding` (the opt-in "Subscribe now") keeps its meaning and is no
    /// longer raised. It sends the ad `paywallShown` event too. The
    /// `alreadyUnlocked` value comes from `isUnlockedForOnboarding`.
    func presentOnboardingPaywall(source: PaywallSource = .onboardingEnd) {
        purchasedThisVisit = false
        purchaseInFlight = false
        deadEndsThisVisit = []
        // Not `access.isUnlocked`: that is true for `.unknown`, which would mark
        // the visit alreadyUnlocked and leave it untimed. Screen 6 shows only
        // when the person is not settled-unlocked.
        Usage.shared.paywallShown(source, alreadyUnlocked: access.isUnlockedForOnboarding, hardReason: hardReasonNow)
        // The ad event goes once per person, whatever the source (a restarted onboarding shows it again).
        sendAdPaywallShownOnce()
        paywallRequest = source
    }

    // MARK: - Transaction.updates

    /// The single `Transaction.updates` listener for the whole app.
    /// Finishes every unlock and tip transaction StoreKit hands the app
    /// outside a direct purchase call, for example a revocation, a Family
    /// Sharing grant, or one an interrupted launch left unfinished.
    func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else {
            logger.error("Ignored an unverified transaction update")
            return
        }
        if StoreProducts.isUnlockProduct(transaction.productID) {
            let offerKind = transaction.offerKind
            // A plan that this install started or extended with a code: its charges count as bought here.
            let local = CodePlans.isLocal(transaction.originalID, token: transaction.appAccountToken, defaults: defaults)
            // A free month of the monthly plan from an offer code has its own counts (`noteCodeMonth`).
            let isCodeMonth = offerKind == .codeFree && Usage.purchaseProduct(for: transaction.productID) == .monthly
            if transaction.offer?.type == .code, !isCodeMonth {
                Usage.shared.purchaseViaOfferCode()
            }
            // The usage record counts a renewal and a refund here, each transaction id once. No
            // `await`: this never delays `finish()`.
            transactionUsage.note(transaction)
            // A purchase that never went through `handlePurchase` in this
            // process: an Ask to Buy approval, a purchase on another
            // device, an offer code, or one a force-quit cut short. A
            // renewal is not a purchase, and neither is a refund or
            // revocation. (`product.purchase()` results are
            // not delivered here, so this never double counts.)
            if isCodeMonth {
                noteCodeMonth(transaction)
            } else if offerKind == .promoFree, transaction.reason == .purchase {
                // A sharer's free month that this process did not confirm (their other device): no money
                // moved and nothing new started, so no purchase count, first payment or ad event.
            } else if transaction.reason == .purchase, transaction.revocationDate == nil, let kind = Usage.purchaseProduct(for: transaction.productID) {
                Usage.shared.purchase(kind, .success, tier: StoreProducts.tier(of: transaction.productID), isTrial: transaction.offer?.type == .introductory)
                Usage.shared.purchaseElsewhere(kind, owner: Self.purchaseOwner(
                    isFamilyShared: transaction.ownershipType != .purchased,
                    token: transaction.appAccountToken,
                    installToken: AdEvents.installAccountToken()))
                noteSale(transaction, kind: kind, source: paywallRequest, local: local)
            } else if transaction.reason == .renewal, transaction.revocationDate == nil,
                      transaction.offer?.paymentMode != .freeTrial,
                      Usage.purchaseProduct(for: transaction.productID) == .monthly {
                // A monthly renewal. The ad facade checks first, with no wait, whether it can be the first
                // payment after a free trial this install started. Only then does it take the normal
                // purchase path; every other renewal touches no pending list. Synchronous, before `finish()`.
                firstPayment.note(transaction, kind: .monthly, tier: StoreProducts.tier(of: transaction.productID),
                                  source: nil, localPurchase: local,
                                  installToken: AdEvents.installAccountToken())
                var renewal = AdPurchaseFact(transaction, kind: .monthly, localPurchase: local, installToken: AdEvents.installAccountToken())
                renewal.isCodePlanCharge = local
                if let testAdEvents {
                    testAdEvents.considerFirstPaid(renewal, countOthers: true)
                } else {
                    AdEvents.shared.considerFirstPaid(renewal, countOthers: true)
                }
            }
            // A refund of the purchase this process proved ends the floor,
            // so the next refresh can lock again.
            if transaction.revocationDate != nil, provenPurchase?.transactionID == transaction.id {
                provenPurchase = nil
            }
            await transaction.finish()
            await refresh()
        } else if TipJar.productIDs.contains(transaction.productID) {
            await transaction.finish()
        }
    }

    /// Finishes any already-verified unlock or tip transaction left
    /// unfinished by an interrupted launch, before the first `refresh()`
    /// resolves access. StoreKit keeps handing an unfinished transaction
    /// back on every launch until it is finished.
    private func finishUnfinished() async {
        for await result in Transaction.unfinished {
            await finishUnfinishedTransaction(result)
        }
    }

    /// One transaction of `finishUnfinished`. Internal so a test can hand it one.
    func finishUnfinishedTransaction(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        guard StoreProducts.isUnlockProduct(transaction.productID) || TipJar.productIDs.contains(transaction.productID) else { return }
        // The updates listener may never see this transaction, so a renewal or a refund that
        // waited for this launch is counted here too. Each id counts once.
        transactionUsage.note(transaction)
        // Also a free month from a code: a finished transaction does not come back.
        if transaction.offerKind == .codeFree { noteCodeMonth(transaction) }
        // A charge of a code plan that was bought in the app and cut short by a kill. The entitlement read
        // leaves a purchase with a token to this path and to the listener, so it is counted before `finish()`.
        if transaction.reason == .purchase, transaction.offerKind == .paid, transaction.revocationDate == nil,
           Usage.purchaseProduct(for: transaction.productID) == .monthly,
           CodePlans.isLocal(transaction.originalID, token: transaction.appAccountToken, defaults: defaults) {
            noteSale(transaction, kind: .monthly, source: nil, local: true)
        }
        await transaction.finish()
    }

    /// A sale seen outside `handlePurchase`: the first-payment marker, then the ad facade.
    private func noteSale(_ transaction: Transaction, kind: Usage.PurchaseProduct, source: PaywallSource?, local: Bool) {
        // The first-payment marker is set before the ad call, so the ad facade can compare it.
        firstPayment.note(transaction, kind: kind, tier: StoreProducts.tier(of: transaction.productID),
                          source: source, localPurchase: local,
                          installToken: AdEvents.installAccountToken())
        // Another device of the same buyer gets this transaction too; only the install
        // whose token is on it counts the sale, so one sale is not counted twice.
        // The app's two calls stay written out: a source check counts the planned ad call sites.
        var sale = AdPurchaseFact(transaction, kind: kind, localPurchase: local, installToken: AdEvents.installAccountToken())
        sale.isCodePlanCharge = local
        if let testAdEvents { testAdEvents.purchased(sale) } else { AdEvents.shared.purchased(sale) }
    }

    // MARK: - Free month from a code

    /// A free month of the monthly plan that an offer code started. Called from the listener, the unfinished
    /// list and the entitlement read; each transaction id counts once and joins once. It does not read the
    /// reason (Apple can write a month after the free week as a renewal) or a token (a redemption in the App
    /// Store has none).
    ///
    /// `fromEntitlements`: the entitlement read also sees a plan that Apple restored on a new install, so
    /// it does nothing unless this install started the free week of the plan or saved a claim.
    func noteCodeMonth(_ transaction: Transaction, fromEntitlements: Bool = false) {
        guard transaction.offerKind == .codeFree, Usage.purchaseProduct(for: transaction.productID) == .monthly,
              transaction.revocationDate == nil, transaction.ownershipType == .purchased else { return }
        let startedTheWeek = firstPayment.knowsTrial(originalID: transaction.originalID)
        let isOurs = startedTheWeek || claimMayHaveMonth
        if fromEntitlements, !isOurs { return }

        let tier = StoreProducts.tier(of: transaction.productID)
        if markOnce(transaction.id, in: Self.countedCodeIDsKey) {
            usage.codeMonth(tier: tier, owner: Self.purchaseOwner(isFamilyShared: false, token: transaction.appAccountToken,
                                                                  installToken: AdEvents.installAccountToken(defaults: defaults)))
        }
        // Another device, or a code from somewhere else: counted only. The join has its own mark, so a claim
        // that is saved later can still take this month.
        guard isOurs, markOnce(transaction.id, in: Self.joinedCodeIDsKey) else { return }
        CodePlans.add(transaction.originalID, defaults: defaults)
        let adEvents = testAdEvents ?? .shared
        if startedTheWeek {
            // This install started the free week of this plan: the trial goes on, so no second StartTrial.
            if let end = transaction.expirationDate {
                firstPayment.extendTrialEnd(originalID: transaction.originalID, to: end)
                adEvents.extendTrialEnd(originalID: transaction.originalID, to: end)
            }
        } else {
            // This install added the friend's code: the plan starts here.
            firstPayment.note(transaction, kind: .monthly, tier: tier,
                              source: RedeemPending.current(defaults: defaults)?.source, localPurchase: true,
                              installToken: nil, startsCodeMonth: true)
            var fact = AdPurchaseFact(transaction, kind: .monthly, localPurchase: true)
            fact.isPurchaseReason = true
            fact.isRenewalReason = false
            fact.isCodeMonth = true   // kept over a kill while the ad launch decision is not made
            // StartTrial belongs to the start of a plan. A month that follows an earlier period (the free week of
            // an install before this one) is no new trial: it is only remembered, for the first payment.
            if transaction.id == transaction.originalID,
               now().timeIntervalSince(transaction.purchaseDate) < AdEvents.freshness {
                adEvents.purchased(fact)
            } else {
                adEvents.rememberLateTrial(fact)
            }
        }
        RedeemPending.clear(defaults: defaults)
        #if DEBUG
        overrideEndedByPurchase = true   // as after a purchase: a fixed test value would hide the new plan
        #endif
        // A free week that started here can also take another code: that is not a friend's month.
        if SavedClaim.current(defaults: defaults) != nil || transaction.offer?.id == OfferKind.friendOfferName {
            usage.setInstallFact("referral.joined", "1")
        }
        codeMonthTick += 1
        onCodeMonthStarted?()
    }

    /// This install added a friend's code and can still meet its free month. `paid` with no first payment
    /// here: our server saw the charge before this install did.
    private var claimMayHaveMonth: Bool {
        SavedClaim.isOpen(defaults: defaults)
            || (SavedClaim.current(defaults: defaults)?.status == "paid" && firstPayment.marker == nil)
    }

    /// Adds the id to the saved list. False when it was there already.
    private func markOnce(_ id: UInt64, in key: String) -> Bool {
        var ids = defaults.stringArray(forKey: key) ?? []
        guard !ids.contains(String(id)) else { return false }
        ids.append(String(id))
        if ids.count > Self.countedCodeIDsCap { ids.removeFirst(ids.count - Self.countedCodeIDsCap) }
        defaults.set(ids, forKey: key)
        return true
    }

    /// Another device can finish the code month before this install sees it. The paid plan is then the latest
    /// transaction, so the month is looked up in the history, one time for each plan and process.
    private func findCodeMonth(behind entitlements: [EntitlementFact]) async {
        guard claimMayHaveMonth else { return }
        for originalID in entitlements.compactMap(\.paidPlanID) {
            guard !CodePlans.contains(originalID, defaults: defaults),
                  codeMonthLookedUp.insert(originalID).inserted else { continue }
            for month in await source.codeMonths(originalID: originalID) { noteCodeMonth(month, fromEntitlements: true) }
            // The read of this run credited nothing: one more run offers the charge again.
            if CodePlans.contains(originalID, defaults: defaults) { refreshAgain = true }
        }
    }

    enum RedeemPoll: Equatable {
        /// The free month is here and was recorded.
        case started
        /// Apple or our server says the code is set and the month starts later (the free week).
        case set
        case nothing
        /// Another poll runs: nothing was read.
        case busy
    }

    /// The waits of `pollAfterRedeem`, in seconds from its start.
    nonisolated static let redeemPollTimes: [TimeInterval] = [0, 1, 2, 4, 8, 15]
    /// A tap older than this is not polled for.
    static let redeemPendingLifetime: TimeInterval = 3600
    /// The longest wait of `pollAfterRedeem` for one read of StoreKit.
    nonisolated static let redeemReadLimit: TimeInterval = 16

    /// After the return from Apple's code page: reads StoreKit and asks the server until something changes,
    /// for 15 seconds. `serverSaysSet` is the `/v1/me` call with `askApple`: true when the claim is accepted.
    /// One poll at a time: a second call while one runs returns `.busy` at once. A read of StoreKit that takes
    /// longer than `readLimit` ends the poll, so a hang cannot refuse each later poll until a restart.
    func pollAfterRedeem(times: [TimeInterval] = Entitlements.redeemPollTimes,
                         readLimit: TimeInterval = Entitlements.redeemReadLimit,
                         serverSaysSet: @MainActor () async -> Bool = { false }) async -> RedeemPoll {
        guard !redeemPollRunning else { return .busy }
        guard let pending = RedeemPending.current(defaults: defaults),
              now().timeIntervalSince(pending.at) < Self.redeemPendingLifetime else { return .nothing }
        redeemPollRunning = true
        defer { redeemPollRunning = false }
        let wasLocked = access == .locked
        let tick = codeMonthTick
        var waited: TimeInterval = 0
        for time in times {
            if time > waited {
                try? await Task.sleep(nanoseconds: UInt64((time - waited) * 1_000_000_000))
                waited = time
            }
            if Task.isCancelled { break }
            let read = await ReferralStore.within(readLimit) { [weak self] () -> Bool? in
                await self?.refresh()
                return true
            }
            // The read hangs: the poll ends. The read itself goes on, and is applied when it answers.
            if read == nil { break }
            if codeMonthTick != tick {
                RedeemPending.clear(defaults: defaults)
                return .started
            }
            // Unlocked by something else (Lifetime, a family plan): the wait is over, and no month started.
            if wasLocked, access.isUnlocked, access != .unknown {
                RedeemPending.clear(defaults: defaults)
                return .nothing
            }
            let serverSet = await serverSaysSet()
            // A locked person is not "set": nothing opened yet, so the wait goes on to its end.
            if access.isUnlocked, access != .unknown, serverSet || renewsWithFriendOffer {
                RedeemPending.clear(defaults: defaults)
                return .set
            }
        }
        return .nothing
    }

    /// The next bill of the plan carries the friend's offer code.
    private var renewsWithFriendOffer: Bool {
        guard case .verified(let renewalInfo) = subscriptionStatus?.renewalInfo, let offer = renewalInfo.offer else { return false }
        return offer.type == .code && offer.id == OfferKind.friendOfferName
    }

    // MARK: - Confirm a free month

    enum RewardOutcome: Equatable {
        case confirmed, cancelled, pending, failed
    }

    /// The sharer's "Confirm with Apple": buys the plan with the promotional offer that our server signed.
    /// Its own path, never `handlePurchase`: no money moves, so no purchase count, first payment or ad event.
    /// The caller asks the server to read Apple after `.confirmed`.
    func confirmReward(answer: RewardOffer,
                       purchase: (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult) async -> RewardOutcome {
        // An older plan's product (`monthly.299`) may not be in `products`.
        var product = products.first { $0.id == answer.productId }
        if product == nil { product = try? await Product.products(for: [answer.productId]).first }
        guard let product else {
            logger.error("The reward's product did not load: \(answer.productId, privacy: .public)")
            return .failed
        }
        var options = AdEvents.purchaseOptions()
        options.formUnion(Product.PurchaseOption.promotionalOffer(answer.offerId, compactJWS: answer.jws))
        let result: Product.PurchaseResult
        do {
            result = try await purchase(product, options)
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            logger.error("The reward purchase threw: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
        switch result {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { return .failed }
            await transaction.finish()
            #if DEBUG
            overrideEndedByPurchase = true
            #endif
            // A lapsed sharer: the same floor under the refresh as after a purchase. Only a period that still
            // runs proves access: Apple can answer "success" with an earlier transaction.
            if access == .locked, transaction.revocationDate == nil,
               let end = transaction.expirationDate, end > now() {
                let proven = Self.accessProven(by: transaction, kind: .monthly)
                provenPurchase = (transaction.id, proven)
                provenProductID = transaction.productID
                apply(proven)
            }
            await refresh()
            // "Success" can be an earlier transaction that ended: then nothing opened.
            let ended = transaction.revocationDate != nil || transaction.expirationDate.map { $0 <= now() } == true
            return ended && access == .locked ? .failed : .confirmed
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .failed
        }
    }

    // MARK: - Purchase

    /// Called from `.onInAppPurchaseStart`, before Apple's purchase sheet
    /// appears. A lifetime purchase while a monthly plan is live sets the
    /// hold now, not after the purchase: the sheet makes the scene
    /// inactive, and the `.active` refresh that follows it could unlock
    /// access and drop the paywall cover before `handlePurchase` runs.
    /// `fromMessageSheet` (1.3.12): the trial button of the "Message me" sheet started this purchase. The flag lives
    /// until `handlePurchase` ends, so the result keys (`...fromMessageSheet`) know the source.
    func purchaseStarted(_ product: Product, fromMessageSheet: Bool = false) {
        guard let kind = Usage.purchaseProduct(for: product.id) else { return }
        purchaseFromMessageSheet = fromMessageSheet && kind == .monthly
        purchaseSource = paywallRequest
        Usage.shared.purchaseStarted(kind, from: purchaseSource)
        Usage.shared.purchase(kind, .started, tier: StoreProducts.tier(of: product.id))
        AdEvents.shared.checkoutStarted(kind, price: Self.checkoutPrice(product: product, trialEligible: trialLooksPossible), currencyCode: product.priceFormatStyle.currencyCode)
        beginPurchaseAttempt()
        holdsPaywallForPrompt = kind == .lifetime && hasLiveSubscription
    }

    /// A free trial is possible for this person: eligible, or eligibility not read yet. Not read counts as possible,
    /// so a tap before the first read never sends the monthly price as if money were charged (a trial charges nothing).
    /// Not read yet counts as possible only for a person with no earlier plan: anyone who paid, whose trial ended, or
    /// who has a payment in the history cannot get the free trial again, so no false trial offer shows for them.
    static func trialPossible(eligibilityRead: Bool, eligible: Bool, hasEarlierPlan: Bool = false) -> Bool {
        eligible || (!eligibilityRead && !hasEarlierPlan)
    }

    /// `trialPossible` for this person now: the paywall wording, the button text and the checkout value read it.
    var trialLooksPossible: Bool {
        Self.trialPossible(eligibilityRead: trialEligibilityRead, eligible: isEligibleForTrial, hasEarlierPlan: hasEarlierPlan)
    }
    /// The person paid before, a trial of theirs ended, or the payment history holds a payment.
    var hasEarlierPlan: Bool { everPaid || trialExpiredUnpaid || lastHistory.hasPayment }

    /// The value sent with the ad checkout event. A free trial start charges nothing, so it is 0, never
    /// the monthly price (owner rule: no money value when no money is charged).
    static func checkoutPrice(product: Product, trialEligible: Bool) -> Decimal {
        checkoutPrice(isMonthly: Usage.purchaseProduct(for: product.id) == .monthly,
                      hasFreeTrialOffer: product.subscription?.introductoryOffer?.paymentMode == .freeTrial,
                      trialEligible: trialEligible, price: product.price)
    }
    static func checkoutPrice(isMonthly: Bool, hasFreeTrialOffer: Bool, trialEligible: Bool, price: Decimal) -> Decimal {
        isMonthly && hasFreeTrialOffer && trialEligible ? 0 : price
    }

    /// Processes the outcome of a `product.purchase()` call the caller
    /// already made. `product` must be one of `StoreProducts.unlockIDs`.
    /// Every path that does not end in the cancel-your-trial prompt
    /// releases the hold `purchaseStarted` may have set.
    func handlePurchase(_ product: Product, _ result: Result<Product.PurchaseResult, Error>) async -> PurchaseOutcome {
        guard let kind = Usage.purchaseProduct(for: product.id) else {
            logger.error("handlePurchase called for a non-unlock product: \(product.id, privacy: .public)")
            return .failed
        }
        // `.started` is counted by `PaywallView`'s own
        // `.onInAppPurchaseStart`, before this method is ever called, so
        // it is not bumped again here.
        switch result {
        case .failure(let error):
            logger.error("Purchase of \(product.id, privacy: .public) threw: \(error.localizedDescription, privacy: .public)")
            Usage.shared.purchase(kind, .failed, tier: StoreProducts.tier(of: product.id))
            Usage.shared.purchaseError(Self.purchaseErrorReason(error))
            releasePurchaseAttempt()
            return .failed
        case .success(let purchaseResult):
            switch purchaseResult {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    Usage.shared.purchase(kind, .unverified, tier: StoreProducts.tier(of: product.id))
                    Usage.shared.purchaseOutcomeFrom(kind, "unverifiedFrom", purchaseSource)
                    releasePurchaseAttempt()
                    return .unverified
                }
                // Before `finish()` and the awaits below: a kill after them would lose the sale. The
                // first-payment marker comes first, so the ad facade can compare it.
                FirstPayment.shared.note(transaction, kind: kind, tier: StoreProducts.tier(of: product.id),
                                         source: purchaseSource, localPurchase: true, installToken: nil)
                AdEvents.shared.purchased(AdPurchaseFact(transaction, kind: kind, localPurchase: true))
                await transaction.finish()
                #if DEBUG
                // A fixed override (None, Trial, …) would hide the real
                // result of the purchase that just succeeded. Flip to
                // Real so the phone shows what Apple now says.
                // Not under `-cloudfull-access=`: the launch argument wins
                // over the stored override anyway, so a flip would change
                // nothing now and only surprise the next launch.
                if launchArgumentToken() == nil,
                   AccessOverride.shared.value != .auto, AccessOverride.shared.value != .real {
                    AccessOverride.shared.value = .real
                }
                // A launch-argument override or a stored one: a real purchase ends it for this process.
                overrideEndedByPurchase = true
                #endif
                // Checked before `refresh()`: the refresh unlocks access,
                // and the unlock drops the paywall cover unless the hold
                // is already set.
                var promptToCancelMonthly = false
                if kind == .lifetime {
                    promptToCancelMonthly = await hasAutoRenewingMonthlySubscription()
                }
                holdsPaywallForPrompt = promptToCancelMonthly
                // StoreKit's entitlement list can lag a moment behind a
                // purchase. The verified transaction is itself proof of the
                // unlock, so it is applied now, before any refresh (which
                // may queue behind a slow older one), and kept as a floor
                // under later refreshes until StoreKit agrees. After the
                // hold above, so nothing can drop the cover first.
                if transaction.revocationDate == nil {
                    purchasedThisVisit = true   // before `apply`: the unlock can close the paywall
                    let proven = Self.accessProven(by: transaction, kind: kind)
                    provenPurchase = (transaction.id, proven)
                    provenProductID = transaction.productID
                    apply(proven)
                }
                await refresh()
                Usage.shared.purchase(kind, .success, from: purchaseSource, tier: StoreProducts.tier(of: product.id), isTrial: transaction.offer?.type == .introductory, fromMessageSheet: purchaseFromMessageSheet)
                purchaseFromMessageSheet = false
                if kind == .lifetime, transaction.revocationDate == nil, let wasTrial = monthlyAtPurchaseStart {
                    if wasTrial { Usage.shared.lifetimeFromTrial() } else { Usage.shared.lifetimeFromMonthly() }
                }
                purchaseInFlight = false
                monthlyAtPurchaseStart = nil
                if promptToCancelMonthly {
                    return .successCancelTrialPrompt
                }
                if access.isUnlocked { paywallRequest = nil }   // the hold set at start may have kept it up
                return .success
            case .userCancelled:
                Usage.shared.purchase(kind, .cancelled, tier: StoreProducts.tier(of: product.id), fromMessageSheet: purchaseFromMessageSheet)
                Usage.shared.purchaseOutcomeFrom(kind, "cancelFrom", purchaseSource)
                releasePurchaseAttempt()
                return .userCancelled
            case .pending:
                askToBuyPending = true
                defaults.set(now(), forKey: Self.askToBuyPendingKey)
                Usage.shared.purchase(kind, .pending, tier: StoreProducts.tier(of: product.id))
                Usage.shared.purchaseOutcomeFrom(kind, "pendingFrom", purchaseSource)
                releasePurchaseAttempt()
                return .pending
            @unknown default:
                Usage.shared.purchase(kind, .failed, tier: StoreProducts.tier(of: product.id))
                Usage.shared.purchaseError(Self.purchaseErrorReason(nil))
                releasePurchaseAttempt()
                return .failed
            }
        }
    }

    /// The `Access` a verified, unrevoked purchase transaction proves, for
    /// when the refreshed entitlement list has not caught up with it yet.
    private static func accessProven(by transaction: Transaction, kind: Usage.PurchaseProduct) -> Access {
        switch kind {
        case .lifetime:
            return .lifetime
        case .monthly:
            return .monthly(expiresAt: transaction.expirationDate, isTrial: transaction.offerKind.isFreeStart, willAutoRenew: true, inGracePeriod: false)
        }
    }

    /// After a lifetime purchase, checks whether the monthly subscription
    /// (bought earlier, independent of this purchase) is still set to
    /// renew, so the caller can prompt to cancel it.
    private func hasAutoRenewingMonthlySubscription() async -> Bool {
        guard let monthlyProduct = monthlyStatusProduct else { return false }
        let statuses = (try? await source.subscriptionStatuses(for: monthlyProduct)) ?? []
        return statuses.contains { status in
            guard case .verified(let renewalInfo) = status.renewalInfo else { return false }
            return renewalInfo.willAutoRenew
        }
    }

    /// True while a Settings "Buy Lifetime" purchase is running. The button is off meanwhile, so a double tap
    /// opens one Apple sheet and records one start.
    @Published private(set) var isBuyingLifetime = false

    /// Settings "Buy Lifetime": Apple's own purchase sheet straight away, no paywall screen. A person who has
    /// the monthly plan is FULL, so no paywall ever shows for them. Returns nil when the product is not loaded
    /// (a reload is started), and `.busy` when a purchase is already running.
    func buyLifetimeDirectly(_ purchase: (Product) async throws -> Product.PurchaseResult) async -> PurchaseOutcome? {
        guard !isBuyingLifetime else { return .busy }
        guard let product = products.first(where: { $0.id == offeredLifetimeID }) else {
            Task { await refresh() }   // the plans did not load: try again, so the next tap can work
            return nil
        }
        isBuyingLifetime = true
        defer { isBuyingLifetime = false }
        purchaseStarted(product)
        purchaseSource = .settings   // the direct Apple sheet from Settings: `purchase.lifetime.from.settings`
        let result: Result<Product.PurchaseResult, Error>
        do { result = .success(try await purchase(product)) } catch { result = .failure(error) }
        return await handlePurchase(product, result)
    }

    /// What Settings tells the person after "Buy Lifetime", in the paywall's own words. `nil` for a purchase that
    /// needs no message (done, or the person cancelled), and for the cancel-your-plan prompt (it has its own alert).
    static func lifetimeFeedback(for outcome: PurchaseOutcome?) -> String? {
        switch outcome {
        case nil: return PaywallCopy.deadEndProductsFailed
        case .unverified?, .failed?: return PaywallCopy.purchaseFailedAlert
        case .pending?: return PaywallCopy.deadEndAskToBuyPending
        case .success?, .successCancelTrialPrompt?, .userCancelled?, .busy?: return nil
        }
    }

    // MARK: - Restore

    /// A restore that ends with no alert to show releases the hold it set. If the person unlocked while the hold was
    /// up (a purchase, Family Sharing or a late entitlement during Apple's sheet), `apply` skipped dropping the cover
    /// because of the hold, so it is dropped here. No gap is left where a payer sits behind a cover.
    private func releaseRestoreHold() {
        holdsPaywallForPrompt = false
        if access.isUnlocked, access != .unknown, paywallRequest != nil { paywallRequest = nil }
    }

    @discardableResult
    func restore() async -> RestoreOutcome {
        Usage.shared.restore(.tapped)
        let restoreSource = paywallRequest   // the paywall that was up when the person tapped Restore
        isRestoring = true
        defer { isRestoring = false }
        // A restore from the paywall unlocks access, and the unlock would
        // drop the cover before the "Welcome back" alert is seen. Hold it
        // up from the start: Apple's sheet makes the scene inactive and
        // then active, and that refresh can unlock before `sync()`
        // returns. The alert's OK button calls `clearPaywall()`; every
        // path that shows no alert releases the hold.
        holdsPaywallForPrompt = paywallRequest != nil
        do {
            try await source.sync()
        } catch StoreKitError.userCancelled {
            // The user backed out of the sign-in: nothing was looked up, so
            // nothing is counted and no "not found" message is shown.
            releaseRestoreHold()
            return .cancelled
        } catch {
            logger.error("AppStore.sync() failed: \(error.localizedDescription, privacy: .public)")
            releaseRestoreHold()
            Usage.shared.restore(.failed)
            Usage.shared.restoreFrom(.failed, restoreSource)
            return .failed
        }
        #if DEBUG
        // A restore ends a LOCKING DEBUG override (none, lapsed, unknown) for this process: the real facts
        // then decide. An unlocking token (lifetime, legacy, ...) already unlocks, and tests use it to stand in for a restore.
        let currentToken = launchArgumentToken() ?? AccessOverride.shared.value.rawValue
        if let fixed = Self.debugAccess(for: currentToken, now: now()), !fixed.isUnlocked || fixed == .unknown {
            overrideEndedByPurchase = true
        }
        #endif
        if lastAppTx == nil || lastAppTx?.isVerified == false {
            // The one call that may show an App Store sign-in sheet; it
            // runs only here, on the user's own Restore tap.
            _ = try? await AppTransaction.refresh()
        }
        await refresh()
        let outcome: RestoreOutcome
        switch access {
        case .lifetime, .monthly, .legacy:
            outcome = .restored
        default:
            outcome = .nothingFound
            releaseRestoreHold()   // nothing to celebrate; the cover drops only if the person unlocked meanwhile
        }
        Usage.shared.restore(outcome == .restored ? .restored : .nothingFound)
        Usage.shared.restoreFrom(outcome == .restored ? .restored : .nothingFound, restoreSource)
        if outcome == .restored, paywallRequest != nil { restoredWhilePaywallUp = true }
        return outcome
    }

    // MARK: - Subscription management

    func manageSubscriptionsOpened() {
        Usage.shared.manageSubscriptionOpened()
    }

    /// Read from the loaded monthly product, not hard-coded. See the
    /// comment on `StoreProducts`.
    var subscriptionGroupID: String? {
        monthlyStatusProduct?.subscription?.subscriptionGroupID
    }

    /// Days since the monthly plan was first bought, or `nil` without one.
    var subscriptionAgeDays: Int? {
        guard case .monthly = access, let start = monthlyOriginalPurchaseDate else { return nil }
        return max(Calendar.current.dateComponents([.day], from: start, to: now()).day ?? 0, 0)
    }

    /// Whether the monthly plan will renew, or `nil` without one.
    var autoRenew: Bool? {
        guard case .monthly = access else { return nil }
        return monthlyWillAutoRenew
    }

    /// Whether the monthly plan is in Apple's grace period (a failed payment while the plan still
    /// works), or `nil` without one.
    var inGracePeriod: Bool? {
        guard case .monthly(_, _, _, let inGrace) = access else { return nil }
        return inGrace
    }

    /// The price tier of the product that gives access now (`299`), or
    /// `nil` for no plan, legacy, unknown, fork, debug, or an unknown tier.
    var entitlementTier: String? {
        switch access {
        case .monthly:
            return StoreProducts.tier(of: monthlyProductID ?? provenID(for: .monthly) ?? "")
        case .lifetime:
            return StoreProducts.tier(of: lifetimeProductID ?? provenID(for: .lifetime) ?? "")
        default:
            return nil
        }
    }

    private func provenID(for kind: Usage.PurchaseProduct) -> String? {
        guard provenPurchase != nil, let id = provenProductID, Usage.purchaseProduct(for: id) == kind else { return nil }
        return id
    }

    /// Days left in a free trial, or `nil` when `access` is not an active
    /// trial.
    var trialDaysLeft: Int? {
        guard case .monthly(let expiresAt, let isTrial, _, _) = access, isTrial, let expiresAt else { return nil }
        let days = Calendar.current.dateComponents([.day], from: now(), to: expiresAt).day ?? 0
        return max(days, 0)
    }

    // MARK: - DEBUG overrides

    #if DEBUG
    /// The token after `-cloudfull-access=`, when the launch argument is
    /// present. Applies to this launch only; never persisted.
    private func launchArgumentToken() -> String? {
        guard let raw = launchArguments.first(where: { $0.hasPrefix(CloudfullApp.accessArgument) }) else { return nil }
        return String(raw.dropFirst(CloudfullApp.accessArgument.count))
    }

    private func debugAccessIsFixed(_ token: String) -> Bool { Self.debugAccess(for: token, now: now()) != nil }

    private static func debugAccess(for token: String, now: Date) -> Access? {
        switch token {
        case "auto", "real": return nil
        case "unknown": return .unknown
        case "none", "lapsed": return .locked
        case "trial": return .monthly(expiresAt: now.addingTimeInterval(7 * 86_400), isTrial: true, willAutoRenew: true, inGracePeriod: false)
        case "monthly": return .monthly(expiresAt: now.addingTimeInterval(30 * 86_400), isTrial: false, willAutoRenew: true, inGracePeriod: false)
        case "lifetime": return .lifetime
        case "legacy": return .legacy
        default: return nil
        }
    }
    #endif
}

// MARK: - LiveStoreFactsSource

/// The production `StoreFactsSource`: every method is a thin wrapper
/// around the real StoreKit 2 API, with no caching and no fallback logic
/// of its own. `Entitlements` owns all of that.
struct LiveStoreFactsSource: StoreFactsSource {
    /// Where the first-payment calls of the entitlement read go. `nil` in the app: the shared ones.
    var testFirstPayment: FirstPayment? = nil
    var testAdEvents: AdEvents? = nil
    var defaults: UserDefaults = .standard

    var canMakePayments: Bool { AppStore.canMakePayments }

    func sync() async throws { try await AppStore.sync() }

    /// `AppTransaction.shared` never shows a sign-in sheet; only
    /// `AppTransaction.refresh()` can.
    func appTransaction() async -> AppTransactionFacts? {
        guard let result = try? await AppTransaction.shared else { return nil }
        return Self.facts(from: result)
    }

    /// The one mapping from Apple's result to `AppTransactionFacts`. `InstallChannelResolver` uses it too.
    static func facts(from result: VerificationResult<AppTransaction>) -> AppTransactionFacts {
        switch result {
        case .verified(let transaction):
            return AppTransactionFacts(
                environment: map(transaction.environment),
                originalAppVersion: transaction.originalAppVersion,
                originalPurchaseDate: transaction.originalPurchaseDate,
                isVerified: true
            )
        case .unverified(let transaction, _):
            return AppTransactionFacts(
                environment: map(transaction.environment),
                originalAppVersion: transaction.originalAppVersion,
                originalPurchaseDate: transaction.originalPurchaseDate,
                isVerified: false
            )
        }
    }

    /// Only `.verified` results count. Filtered to the two unlock product
    /// ids, so a tip's own (consumable, no-entitlement) transaction never
    /// reaches here.
    ///
    /// This leaves `renewalState`, `gracePeriodExpiresAt`, and
    /// `willAutoRenew` at their default `nil`. A bare `Transaction` has no
    /// renewal-state API of its own; only `Product.SubscriptionInfo.Status`
    /// does, and that needs a loaded `Product`. `Entitlements.enriched(_:)`
    /// fills those three fields in once products are loaded.
    func currentEntitlements() async -> [EntitlementFact] {
        var facts: [EntitlementFact] = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard StoreProducts.isUnlockProduct(transaction.productID) else { continue }
            // The first payment after a free trial can be missed by the updates listener (the app was
            // closed). The facade checks it against its own trial list and ignores every other
            // transaction without a count.
            // A plan of a code also counts when Apple writes its charge as a purchase (turned on again).
            // A purchase with a token was made in an app: `handlePurchase`, the listener or the unfinished list
            // counts it, with its paywall source. Counted here first, `Paid` could be lost.
            let local = await CodePlans.isLocal(transaction.originalID, token: transaction.appAccountToken, defaults: defaults)
            if transaction.reason == .renewal
                || (transaction.reason == .purchase && local && transaction.appAccountToken == nil),
               transaction.revocationDate == nil,
               transaction.offer?.paymentMode != .freeTrial,
               transaction.productID.hasPrefix(StoreProducts.monthlyPrefix) {
                await MainActor.run {
                    let installToken = AdEvents.installAccountToken(defaults: defaults)
                    (testFirstPayment ?? .shared).note(transaction, kind: .monthly, tier: StoreProducts.tier(of: transaction.productID),
                                                       source: nil, localPurchase: local, installToken: installToken)
                    var fact = AdPurchaseFact(transaction, kind: .monthly, localPurchase: local, installToken: installToken)
                    fact.isCodePlanCharge = local
                    // The app's two calls stay written out: a source check counts the planned ad call sites.
                    if let testAdEvents { testAdEvents.considerFirstPaid(fact) } else { AdEvents.shared.considerFirstPaid(fact) }
                }
            }
            facts.append(EntitlementFact(
                productID: transaction.productID,
                expirationDate: transaction.expirationDate,
                revocationDate: transaction.revocationDate,
                isIntroOffer: transaction.offerKind.isFreeStart,
                renewalState: nil,
                gracePeriodExpiresAt: nil,
                willAutoRenew: nil,
                originalPurchaseDate: transaction.originalPurchaseDate,
                isFamilyShared: transaction.ownershipType == .familyShared,
                paidPlanID: StoreProducts.isMonthly(transaction.productID) && transaction.offerKind == .paid
                    && transaction.ownershipType == .purchased && transaction.revocationDate == nil
                    ? transaction.originalID : nil
            ))
        }
        return facts
    }

    func subscriptionStatuses(for product: Product) async throws -> [Product.SubscriptionInfo.Status] {
        guard let subscriptionInfo = product.subscription else { return [] }
        return try await subscriptionInfo.status
    }

    func paymentHistory() async -> PaymentHistory {
        var paid = false
        var refunded = false
        var familyEnded = false
        for await result in Transaction.all {
            guard case .verified(let transaction) = result else { continue }
            let isLifetime = transaction.productID.hasPrefix(StoreProducts.lifetimePrefix)
            var isPaidMonthly = false
            if transaction.productID.hasPrefix(StoreProducts.monthlyPrefix) {
                isPaidMonthly = !transaction.offerKind.isFree
            }
            guard isLifetime || isPaidMonthly else { continue }
            // A revoked transaction is not a payment: an own refund, or a Family Sharing plan that ended.
            if transaction.revocationDate == nil {
                paid = true
            } else if transaction.ownershipType == .familyShared {
                familyEnded = true
            } else {
                refunded = true
            }
        }
        return PaymentHistory(hasPayment: paid, hasRefundedPayment: refunded && !paid, hasFamilyEnded: familyEnded && !paid)
    }

    func products() async throws -> [Product] {
        try await Product.products(for: StoreProducts.unlockIDs)
    }

    func isEligibleForIntroOffer(_ product: Product) async -> Bool {
        guard let subscriptionInfo = product.subscription else { return false }
        return await subscriptionInfo.isEligibleForIntroOffer
    }

    private static func map(_ environment: AppStore.Environment) -> StoreEnvironment {
        switch environment {
        case .production: return .production
        case .sandbox: return .sandbox
        case .xcode: return .xcode
        default: return .other
        }
    }
}


/// One shared network path monitor. `isSatisfied` is false until the first path update arrives, so
/// "no answer yet" counts as offline (the hard paywall then waits: fail open).
final class NetworkPath: @unchecked Sendable {
    static let shared = NetworkPath()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var satisfied = false
    private var answered = false
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock(); self.satisfied = path.status == .satisfied; self.answered = true; self.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "com.cloudfull.networkpath"))
    }
    var isSatisfied: Bool { lock.lock(); defer { lock.unlock() }; return satisfied }
    /// True once the first path update arrived.
    var hasAnswer: Bool { lock.lock(); defer { lock.unlock() }; return answered }
    /// Starts the monitor. Called at app start so the first answer is in by the first refresh.
    func start() {}
}
