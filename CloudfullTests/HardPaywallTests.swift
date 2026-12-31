//
//  HardPaywallTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import SwiftUI
import UIKit
import Foundation
@testable import Cloudfull

/// The binary paywall rule (1.3.3): CURRENT ACCESS decides, FULL or HARD, nothing between. One test per row of
/// the spec. Pure: no StoreKit.
@Suite("AccessGate")
struct AccessGateTests {
    private func mode(_ access: Access, settled: Bool = true, verdict: Bool = false) -> PaywallMode {
        AccessGate.decide(access: access, factsSettled: settled, savedNeverPaidVerdict: verdict)
    }
    private func monthly(trial: Bool, grace: Bool = false) -> Access {
        .monthly(expiresAt: nil, isTrial: trial, willAutoRenew: true, inGracePeriod: grace)
    }
    private let prodTx = AppTransactionFacts(environment: .production, originalAppVersion: "18",
                                             originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
    private func fact(_ id: String, revoked: Bool = false, state: RenewalState? = nil, trial: Bool = false) -> EntitlementFact {
        EntitlementFact(productID: id, expirationDate: nil, revocationDate: revoked ? Date() : nil, isIntroOffer: trial,
                        renewalState: state, gracePeriodExpiresAt: nil, willAutoRenew: nil)
    }
    private func resolve(_ facts: [EntitlementFact]) -> Access {
        AccessResolver.resolve(isOfficial: true, appTx: prodTx, entitlements: facts, cached: nil, now: Date())
    }

    // MARK: FULL rows: an active plan now, or cannot tell with no saved verdict

    @Test("FULL: trial active, monthly active, in grace, lifetime, legacy, cached legacy, fork, a purchase or restore just done")
    func activeRowsAreFull() {
        for settled in [true, false] {
            #expect(mode(monthly(trial: true), settled: settled) == .full)
            #expect(mode(monthly(trial: false), settled: settled) == .full)
            #expect(mode(monthly(trial: false, grace: true), settled: settled) == .full)
            #expect(mode(.lifetime, settled: settled) == .full)
            #expect(mode(.legacy, settled: settled) == .full)       // also a cached legacy with no app transaction
            #expect(mode(.fork, settled: settled) == .full)
            // A stale saved verdict never outranks a current plan.
            #expect(mode(.lifetime, settled: settled, verdict: true) == .full)
            #expect(mode(monthly(trial: true), settled: settled, verdict: true) == .full)
            #expect(mode(.legacy, settled: settled, verdict: true) == .full)
        }
    }

    @Test("FULL: the resolver turns an active subscription, a subscription in Apple's grace period and an active family-shared plan into access")
    func resolverActiveRowsAreFull() {
        #expect(mode(resolve([fact(StoreProducts.monthly, state: .subscribed)])) == .full)
        #expect(mode(resolve([fact(StoreProducts.monthly, state: .inGracePeriod)])) == .full)
        #expect(mode(resolve([fact(StoreProducts.monthly, state: .subscribed, trial: true)])) == .full)
        #expect(mode(resolve([fact(StoreProducts.lifetime)])) == .full)          // an active family-shared plan arrives the same way
    }

    @Test("FULL: every earlier plan stays recognized: monthly.299 and lifetime.999, active, in grace, trial; the new monthly.100 and lifetime.1000 too")
    func legacyAndNewProductsAreFull() {
        for monthlyID in [StoreProducts.legacyMonthly, StoreProducts.previousMonthly, StoreProducts.monthly, "com.cloudfull.app.unlock.monthly.399"] {
            #expect(mode(resolve([fact(monthlyID, state: .subscribed)])) == .full, "\(monthlyID) active")
            #expect(mode(resolve([fact(monthlyID, state: .inGracePeriod)])) == .full, "\(monthlyID) grace")
            #expect(mode(resolve([fact(monthlyID, state: .subscribed, trial: true)])) == .full, "\(monthlyID) trial")
        }
        for lifetimeID in [StoreProducts.legacyLifetime, StoreProducts.previousLifetime, StoreProducts.lifetime] {
            #expect(mode(resolve([fact(lifetimeID)])) == .full, "\(lifetimeID)")
        }
    }

    @Test("HARD: an old monthly.299 that expired, is in billing retry without grace, or was refunded is no plan")
    func legacyMonthlyEndedIsHard() {
        #expect(mode(resolve([])) == .hardPaywall)                                                       // expired: gone from entitlements
        #expect(mode(resolve([fact(StoreProducts.legacyMonthly, state: .inBillingRetryPeriod)])) == .hardPaywall)
        #expect(mode(resolve([fact(StoreProducts.legacyMonthly, revoked: true, state: .subscribed)])) == .hardPaywall)
        #expect(mode(resolve([fact(StoreProducts.legacyLifetime, revoked: true)])) == .hardPaywall)
    }

    @Test("The offered products are monthly.100b and lifetime.1000b; the earlier four are still loaded and matched; kinds and tiers come from the id")
    @MainActor func offeredAndRecognizedProducts() {
        #expect(StoreProducts.monthly == "com.cloudfull.app.unlock.monthly.100b")
        #expect(StoreProducts.lifetime == "com.cloudfull.app.unlock.lifetime.1000b")
        #expect(StoreProducts.unlockIDs == [StoreProducts.monthly, StoreProducts.lifetime, StoreProducts.previousMonthly,
                                            StoreProducts.previousLifetime, StoreProducts.legacyMonthly, StoreProducts.legacyLifetime,
                                            StoreProducts.lifetime2999, StoreProducts.lifetime5999])
        #expect(StoreProducts.monthlyFallbackChain == ["com.cloudfull.app.unlock.monthly.100b", "com.cloudfull.app.unlock.monthly.100", "com.cloudfull.app.unlock.monthly.299"])
        #expect(StoreProducts.lifetimeFallbackChain == ["com.cloudfull.app.unlock.lifetime.1000b", "com.cloudfull.app.unlock.lifetime.1000", "com.cloudfull.app.unlock.lifetime.999"])
        for id in StoreProducts.monthlyFallbackChain {
            #expect(Usage.purchaseProduct(for: id) == .monthly, "\(id)")
            #expect(StoreProducts.isMonthly(id) && !StoreProducts.isLifetime(id))
        }
        for id in StoreProducts.lifetimeFallbackChain {
            #expect(Usage.purchaseProduct(for: id) == .lifetime, "\(id)")
            #expect(StoreProducts.isLifetime(id) && !StoreProducts.isMonthly(id))
        }
        // Tiers are the price in cents; a replacement id's trailing letter is not part of the tier.
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.monthly.100b") == "100")
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.lifetime.1000b") == "1000")
        #expect(StoreProducts.tier(of: StoreProducts.monthly) == "100")
        #expect(StoreProducts.tier(of: StoreProducts.lifetime) == "1000")
        #expect(StoreProducts.tier(of: StoreProducts.previousMonthly) == "100")
        #expect(StoreProducts.tier(of: StoreProducts.previousLifetime) == "1000")
        #expect(StoreProducts.tier(of: StoreProducts.legacyMonthly) == "299")
        #expect(StoreProducts.tier(of: StoreProducts.legacyLifetime) == "999")
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.monthly.") == nil)
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.monthly.b100") == nil)
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.monthly.100B") == nil)
        #expect(StoreProducts.tier(of: "com.cloudfull.app.unlock.monthly.299x1") == nil)
    }

    @Test("FULL: cannot tell, with no saved verdict (offline, slow, unverified, plans failed): fail open")
    func cannotTellWithoutVerdictIsFull() {
        #expect(mode(.unknown) == .full)
        #expect(mode(.unknown, settled: false) == .full)
        #expect(mode(.locked, settled: false) == .full)
    }

    // MARK: HARD rows: no current plan

    @Test("HARD: proven never paid (settled, no plan)")
    func neverPaidIsHard() { #expect(mode(.locked) == .hardPaywall) }

    @Test("HARD: monthly expired after paying; billing retry without grace; own refund; Family Sharing revoked; each resolves to no access")
    func noCurrentPlanRowsAreHard() {
        #expect(resolve([]) == .locked)                                                              // expired: no entitlement left
        #expect(resolve([fact(StoreProducts.monthly, state: .inBillingRetryPeriod)]) == .locked)      // retry without grace
        #expect(resolve([fact(StoreProducts.lifetime, revoked: true)]) == .locked)                    // refunded
        #expect(resolve([fact(StoreProducts.monthly, revoked: true, state: .subscribed)]) == .locked) // revoked (also a family plan that ended)
        for facts in [[], [fact(StoreProducts.monthly, state: .inBillingRetryPeriod)], [fact(StoreProducts.lifetime, revoked: true)]] {
            #expect(mode(resolve(facts)) == .hardPaywall)
        }
    }

    @Test("HARD: trial ended unpaid")
    func trialEndedIsHard() {
        let trial = AccessGate.lapse(state: .expired, latestIsFreeTrial: true)
        #expect(!trial.everPaid && trial.trialExpiredUnpaid)
        #expect(mode(.locked) == .hardPaywall)
        let paid = AccessGate.lapse(state: .expired, latestIsFreeTrial: false)
        #expect(paid.everPaid && !paid.trialExpiredUnpaid)       // paid once, expired: still HARD (the gate ignores history)
        #expect(mode(.locked) == .hardPaywall)
    }

    @Test("HARD: a SAVED no-plan verdict while the facts are not settled (offline, signed out, slow); a current plan clears it")
    func savedVerdictIsHard() {
        #expect(mode(.locked, settled: false, verdict: true) == .hardPaywall)
        #expect(mode(.unknown, settled: false, verdict: true) == .hardPaywall)
        #expect(mode(monthly(trial: false), settled: false, verdict: true) == .full)
    }

    @Test("The hard reason words")
    func reasonWords() {
        #expect(AccessGate.hardReason(trialExpiredUnpaid: false) == "neverPaid")
        #expect(AccessGate.hardReason(trialExpiredUnpaid: true) == "trialExpired")
        #expect(AccessGate.hardReason(trialExpiredUnpaid: false, lapsed: true) == "lapsed")
        #expect(AccessGate.hardReason(trialExpiredUnpaid: false, refunded: true) == "refunded")
        #expect(AccessGate.hardReason(trialExpiredUnpaid: false, familyEnded: true) == "familyEnded")
    }

    @Test("The lapse reader is for analytics only: active says nothing, a status of retry or revoked says nothing")
    func lapseTable() {
        #expect(!AccessGate.lapse(state: .subscribed, latestIsFreeTrial: false).everPaid)
        #expect(!AccessGate.lapse(state: .inGracePeriod, latestIsFreeTrial: false).everPaid)
        #expect(!AccessGate.lapse(state: .inBillingRetryPeriod, latestIsFreeTrial: false).everPaid)
        #expect(!AccessGate.lapse(state: .revoked, latestIsFreeTrial: false).everPaid)
    }

    @Test("Only a person with no current plan is HARD: exhaustive over every input; mutation-checks every active-plan row")
    func exhaustive() {
        let accesses: [Access] = [.unknown, .fork, .legacy, .lifetime, monthly(trial: true), monthly(trial: false), monthly(trial: false, grace: true), .locked]
        for a in accesses {
            for settled in [false, true] {
                for verdict in [false, true] {
                    let hard = mode(a, settled: settled, verdict: verdict) == .hardPaywall
                    let expected: Bool = {
                        if a == .locked { return settled || verdict }
                        if a == .unknown { return !settled && verdict }
                        return false
                    }()
                    #expect(hard == expected, "access \(a) settled \(settled) verdict \(verdict)")
                }
            }
        }
    }

    @Test("There are only two outcomes, and no soft paywall exists in the app source; one close control, for path B only")
    func noSoftPaywallInSource() throws {
        #expect(PaywallMode.full.rawValue == "full" && PaywallMode.hardPaywall.rawValue == "hardPaywall")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Cloudfull")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for banned in ["softPaywall", "dismissPaywall", "presentPaywall(from"] {
                #expect(!text.contains(banned), "\(banned) found in \(file.lastPathComponent)")
            }
            // The one row that raises the price on request is in Settings (owner, 2026-12-30).
            if file.lastPathComponent != "SettingsView.swift" {
                #expect(!text.contains("settings_unlock"), "settings_unlock found in \(file.lastPathComponent)")
            }
            // The start test (owner, 2026-12-27): on path B the price has a close button (old B before the
            // first Empty Bin; new B for 48 hours after the price behind the bin).
            for closeControl in ["paywall_close", "closeButton"] where file.lastPathComponent != "PaywallView.swift" {
                #expect(!text.contains(closeControl), "\(closeControl) found in \(file.lastPathComponent)")
            }
        }
        let view = try String(contentsOf: root.appendingPathComponent("Store/PaywallView.swift"), encoding: .utf8)
        #expect(view.components(separatedBy: "paywall_close").count == 2, "one close button")
        #expect(view.contains("private var closeButton: some View {\n        if entitlements.paywallCanClose,"),
                "the close button shows only when path B lets the person close the price")
    }
}

@Suite("Paywall 1.3.3 copy")
struct PaywallTrialCopyTests {
    @Test("A 7-day trial reads from the offer period and the product price")
    func trialLineFromPeriod() {
        let line = PaywallView.trialLine(value: 1, unit: .week, price: "$2.99")
        #expect(line.primary == "7 days free")
        #expect(line.safeLine == "7 days free, then $2.99 a month.")
        #expect(line.adjective == "7-day")
        #expect(PaywallView.monthlyButtonTitle(line) == "Start 7-day free trial")
    }

    @Test("A 3-day trial is not hard-coded as 7")
    func threeDays() {
        let line = PaywallView.trialLine(value: 3, unit: .day, price: "$3.99")
        #expect(line.primary == "3 days free")
        #expect(PaywallView.monthlyButtonTitle(line) == "Start 3-day free trial")
    }

    @Test("Not eligible: the button is Subscribe")
    func notEligible() {
        #expect(PaywallView.monthlyButtonTitle(nil) == "Subscribe")
    }

    @Test("Owner words")
    func ownerWords() {
        #expect(PaywallCopy.hardTitle == "Try & Buy Cloudfull")
        #expect(PaywallCopy.body == "Subscribe or buy to delete, keep, share, organize, shrink videos, and more.")
        #expect(PaywallCopy.lifetimeBuyNow == "Buy now")
        #expect(String(format: PaywallCopy.lifetimeLine, "$9.99") == "Lifetime: $9.99 one payment. ")
        #expect(PaywallCopy.monthlyCaption == "Cancel or purchase anytime. Your subscription funds updates and new features. Thanks for supporting a small business.")
    }

    @Test("The trial-primary switch defaults to on (owner approved 2026-12-18); the Apple-safe variant is one constant away")
    func switchDefault() { #expect(PaywallMetrics.trialIsPrimary) }
}

/// `Entitlements` with the hard paywall: the settled flag, the payment history and the cover.
extension EntitlementsStoreKitTests {
    private var neverPaidTx: AppTransactionFacts {
        AppTransactionFacts(environment: .production, originalAppVersion: "18",
                            originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
    }
    private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "HardPaywallTests.\(UUID().uuidString)")! }

    @Test("A verified never-paid person gets the hard paywall only after two clean refreshes, and enforce raises the cover")
    func hardGateRaisesCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0.5, isOnline: { true })
        await e.refresh()
        await e.refresh()                         // the same moment: still one look
        #expect(e.access == .locked)
        #expect(e.gate == .full)          // one look is not enough (a late entitlement could still arrive)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
        try? await Task.sleep(nanoseconds: 700_000_000)
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        e.enforceHardGate(canPresent: false)
        #expect(e.paywallRequest == nil)        // photo access or the onboarding not ready
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        e.clearPaywall()
    }

    @Test("Unverified or missing app transaction: fail open, no cover")
    func failOpen() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = AppTransactionFacts(environment: .production, originalAppVersion: "18",
                                                       originalPurchaseDate: nil, isVerified: false)
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        #expect(e.gate != .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)

        fake.appTransactionFacts = nil          // offline
        await e.refresh()
        #expect(e.gate != .hardPaywall)
    }

    @Test("A cached lock with no answer this launch stays soft")
    func cachedLockNoAnswerIsSoft() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let first = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await first.refresh()                   // saves the cached `.locked`
        fake.appTransactionFacts = nil
        let second = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await second.refresh()
        #expect(second.access == .locked)
        #expect(second.factsSettled == false)
        #expect(second.gate == .full)
    }

    @Test("Legacy gets no cover and counts as paid")
    func legacyNoCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = build17Tx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        #expect(e.gate == .full)
        #expect(e.everPaid)
        #expect(d.bool(forKey: Entitlements.everPaidKey))
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
    }

    private var build17Tx: AppTransactionFacts {
        AppTransactionFacts(environment: .production, originalAppVersion: "17", originalPurchaseDate: nil, isVerified: true)
    }

    @Test("A saved paid record does not unlock: paying once is not free forever; the reason reads lapsed")
    func savedPaidRecordDoesNotUnlock() async {
        defer { tearDown() }
        let d = freshDefaults()
        d.set(true, forKey: Entitlements.everPaidKey)
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        #expect(e.access == .locked)
        #expect(e.gate == .hardPaywall)
        #expect(e.hardReasonNow == "lapsed")
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
    }

    @Test("The hard cover closes when the person buys (legacy proof stands in for the unlock)")
    func unlockClosesHardCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        fake.appTransactionFacts = build17Tx
        await e.refresh()
        #expect(e.paywallRequest == nil)
        #expect(e.gate == .full)
    }

    @Test("A trial that ended with no charge is never paid (hard); the history decides billing retry")
    func trialExpiredVersusPaidLapsed() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer { trialSession.clearTransactions(); tearDown() }

        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        try trialSession.expireSubscription(productIdentifier: StoreProducts.monthly)
        var spins = 0
        while !(e.access == .locked && e.trialExpiredUnpaid), spins < 100 {
            await e.refresh()
            try await Task.sleep(nanoseconds: 300_000_000)
            spins += 1
        }
        #expect(e.access == .locked)
        #expect(e.trialExpiredUnpaid)
        #expect(e.everPaid == false)
        await e.refresh()
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        // The billing-retry case is covered by the pure rule (`AccessGate.lapse(.inBillingRetryPeriod)` says nothing; the
        // payment history decides). StoreKit Test lists the failed renewal as a transaction, so it cannot model it.
    }

    @Test("BLOCKING 1: a purchase that arrives between the first and second look never meets the hard paywall")
    func lateEntitlementNeverMeetsHardGate() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 30, isOnline: { true })
        await e.refresh()
        #expect(e.gate != .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
        fake.appTransactionFacts = build17Tx      // the entitlement shows up late
        await e.refresh()
        await e.refresh()
        #expect(e.gate == .full)
        #expect(e.paywallRequest == nil)
    }

    @Test("BLOCKING 1: the second look runs by itself a few seconds after the first")
    func secondLookRunsByItself() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0.2, isOnline: { true })
        await e.refresh()
        var spins = 0
        while e.gate != .hardPaywall, spins < 60 { try? await Task.sleep(nanoseconds: 100_000_000); spins += 1 }
        #expect(e.gate == .hardPaywall)
    }

    @Test("BLOCKING 2: a lapsed payer on a new phone (no saved record, plans not loaded) is soft, from the payment history")
    func historyGivesPaidRecordAfterReinstall() async {
        defer { tearDown() }
        struct NoProducts: Error {}
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        fake.productsOverride = { throw NoProducts() }          // the plans did not load
        fake.hasEverPaidOverride = true                          // Transaction.all holds a paid month
        let d = freshDefaults()                                  // a fresh phone: no saved record
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        #expect(e.everPaid)
        #expect(d.bool(forKey: Entitlements.everPaidKey))
        #expect(e.gate != .hardPaywall)
    }

    @Test("F: a payer does not read the payment history; a locked person does")
    func historyReadOnlyWhenLocked() async {
        defer { tearDown() }
        let paid = FakeStoreFactsSource()
        paid.appTransactionFacts = build17Tx
        let e = Entitlements(source: paid, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        #expect(paid.hasEverPaidCalls == 0)
        let locked = FakeStoreFactsSource()
        locked.appTransactionFacts = neverPaidTx
        let e2 = Entitlements(source: locked, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e2.refresh()
        #expect(locked.hasEverPaidCalls >= 1)
    }

    @Test("E: the history counts a paid renewal, not a trial start, and not a refunded transaction")
    func historyRules() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer { trialSession.clearTransactions(); tearDown() }
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        #expect(await LiveStoreFactsSource().hasEverPaid() == false)          // a trial start
        try trialSession.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        for _ in 0..<50 {
            if let latest = await Transaction.latest(for: StoreProducts.monthly), case .verified(let t) = latest, t.reason == .renewal { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(await LiveStoreFactsSource().hasEverPaid())                    // a paid renewal
        let renewal = try #require(trialSession.allTransactions().last(where: { $0.productIdentifier == StoreProducts.monthly }))
        try trialSession.refundTransaction(identifier: renewal.identifier)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(await LiveStoreFactsSource().hasEverPaid() == false)           // refunded: not a payment (the trial start is not one either)
    }

    @Test("E: a refunded lifetime alone is never paid (hard); a refunded month with an earlier unrefunded paid month is paid (soft)")
    func refundRules() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer { trialSession.clearTransactions(); tearDown() }
        // A refunded lifetime only.
        _ = try await trialSession.buyProduct(identifier: StoreProducts.lifetime)
        let lifetime = try #require(trialSession.allTransactions().last(where: { $0.productIdentifier == StoreProducts.lifetime }))
        try trialSession.refundTransaction(identifier: lifetime.identifier)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(await LiveStoreFactsSource().hasEverPaid() == false)
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        #expect(e.access == .locked)
        #expect(e.everPaid == false)
        #expect(e.gate == .hardPaywall)

        // A paid month, then a second paid month that is refunded: the first still counts.
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        for _ in 0..<2 {
            try trialSession.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        let months = trialSession.allTransactions().filter { $0.productIdentifier == StoreProducts.monthly }
        let last = try #require(months.last)
        try trialSession.refundTransaction(identifier: last.identifier)
        try await Task.sleep(nanoseconds: 500_000_000)
        #expect(await LiveStoreFactsSource().hasEverPaid(), "an earlier unrefunded paid month remains")
    }

    @Test("A: offline is not a clean look, even if StoreKit answered from its cache")
    func offlineIsNotClean() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { false })
        await e.refresh()
        await e.refresh()
        await e.refresh()
        #expect(e.factsSettled == false)
        #expect(e.gate != .hardPaywall)
        let online = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await online.refresh()
        await online.refresh()
        #expect(online.gate == .hardPaywall)
    }

    @Test("C: a pending Ask to Buy expires after 48 hours, measured with the injected clock")
    func askToBuyExpires() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let d = freshDefaults()
        d.set(t0, forKey: Entitlements.askToBuyPendingKey)
        let fresh = Entitlements(source: FakeStoreFactsSource(), now: { t0.addingTimeInterval(47 * 3600) }, defaults: d, secondLookDelay: 0, isOnline: { true })
        #expect(fresh.askToBuyPending)
        let d2 = freshDefaults()
        d2.set(t0, forKey: Entitlements.askToBuyPendingKey)
        let old = Entitlements(source: FakeStoreFactsSource(), now: { t0.addingTimeInterval(49 * 3600) }, defaults: d2, secondLookDelay: 0, isOnline: { true })
        #expect(old.askToBuyPending == false)
        #expect(d2.object(forKey: Entitlements.askToBuyPendingKey) == nil)
    }

    @Test("Verdict: saved when the gate settles hard, cleared by a look that finds a payment")
    func verdictSavedAndCleared() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        #expect(d.bool(forKey: Entitlements.neverPaidVerdictKey))
        fake.appTransactionFacts = build17Tx          // a payment is found
        await e.refresh()
        #expect(d.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
        #expect(e.gate == .full)
    }

    @Test("Verdict: not saved by one look, by an offline look, or by an override")
    func verdictNotSavedEarly() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 30, isOnline: { true })
        await e.refresh()
        #expect(d.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
        let d2 = freshDefaults()
        let off = Entitlements(source: fake, defaults: d2, secondLookDelay: 0, isOnline: { false })
        await off.refresh(); await off.refresh()
        #expect(d2.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
        AccessOverride.shared.value = .none
        let d3 = freshDefaults()
        let o = Entitlements(source: fake, defaults: d3, secondLookDelay: 0, isOnline: { true })
        await o.refresh()
        #expect(o.gate == .hardPaywall)
        #expect(d3.object(forKey: Entitlements.neverPaidVerdictKey) == nil, "a DEBUG override must not leave a verdict on the phone")
    }

    @Test("Path not known yet is not a fail-open count; a known offline path is")
    func pathUnknownIsNotFailOpen() async {
        defer { tearDown() }
        let key = "access.hardGate.unknownFailOpen"
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let before = Usage.shared.current.counts[key] ?? 0
        let unknown = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { false }, pathKnown: { false })
        await unknown.refresh()
        #expect((Usage.shared.current.counts[key] ?? 0) == before)
        #expect(unknown.gate != .hardPaywall)
        let offline = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { false }, pathKnown: { true })
        await offline.refresh()
        #expect((Usage.shared.current.counts[key] ?? 0) == before + 1)
    }

    @Test("The hard replay paywall has its own source and never writes the 1.2 onboarding paywall result")
    func hardReplayPaywallSource() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        e.presentOnboardingPaywall(source: .hardReplay)
        #expect(e.paywallRequest == .hardReplay)
        e.clearPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == nil)
        let key = "paywall.shown.hardReplay"
        #expect((Usage.shared.current.counts[key] ?? 0) >= 1)
    }

    @Test("B: the production second look is 30 seconds")
    func productionSecondLook() throws {
        let src = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Store/Entitlements.swift"), encoding: .utf8)
        #expect(src.contains("secondLookDelay: TimeInterval = 30"))
    }

    @Test("BLOCKING 2: a trial start alone is not a payment in the history")
    func trialStartIsNotInTheHistoryAsPaid() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer { trialSession.clearTransactions(); tearDown() }
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        #expect(await LiveStoreFactsSource().hasEverPaid() == false)
    }

    @Test("BLOCKING 3: offline or unreadable status is not settled; the gate never goes hard")
    func offlineIsNotSettled() async {
        defer { tearDown() }
        struct Offline: Error {}
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx             // Apple keeps the app transaction on the phone
        fake.productsOverride = { throw Offline() }
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        await e.refresh()
        #expect(e.factsSettled == false)
        #expect(e.gate != .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)

        // Products load, but the status read fails: also not settled.
        let fake2 = FakeStoreFactsSource()
        fake2.appTransactionFacts = neverPaidTx
        fake2.statusesError = Offline()
        let e2 = Entitlements(source: fake2, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e2.refresh()
        await e2.refresh()
        #expect(e2.factsSettled == false)
        #expect(e2.gate != .hardPaywall)
    }



    // MARK: - A purchase ends the override, and a real purchase ends the hard gate for good

    private func latestVerified(_ id: String) async -> VerificationResult<StoreKit.Transaction>? {
        for _ in 0..<50 {
            if let latest = await Transaction.latest(for: id) { return latest }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    /// Buys `productID` in the StoreKit test session and feeds the result to `handlePurchase`.
    private func buy(_ productID: String, _ e: Entitlements) async throws {
        _ = try await session.buyProduct(identifier: productID)
        let product = try #require(e.products.first { $0.id == productID })
        let verification = try #require(await latestVerified(productID))
        let outcome = await e.handlePurchase(product, .success(.success(verification)))
        switch outcome {
        case .success, .successCancelTrialPrompt: break
        default: Issue.record("purchase outcome \(outcome)")
        }
    }

    /// The gate stays `.full` across two more refreshes and the second look.
    private func expectStaysFull(_ e: Entitlements) async {
        #expect(e.gate == .full)
        await e.refresh()
        await e.refresh()
        try? await Task.sleep(nanoseconds: 600_000_000)
        await e.refresh()
        #expect(e.gate == .full)
        #expect(e.access != .locked)
    }

    @Test("(a) override none (launch argument), settled hard: a monthly purchase ends the override and stays unlocked")
    func overrideNonePurchaseMonthly() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0.2, isOnline: { true },
                             launchArguments: ["-cloudfull-access=none"])
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        try await buy(StoreProducts.monthly, e)
        await expectStaysFull(e)
    }

    @Test("(b) override none: a lifetime purchase ends the override too; so does a restore")
    func overrideNonePurchaseLifetimeAndRestore() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0.2, isOnline: { true },
                             launchArguments: ["-cloudfull-access=none"])
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        try await buy(StoreProducts.lifetime, e)
        await expectStaysFull(e)
        #expect(e.access == .lifetime)

        // A restore during a stored (not launch-argument) override.
        session.clearTransactions()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        AccessOverride.shared.value = .none
        let r = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0.2, isOnline: { true })
        await r.refresh()
        #expect(r.gate == .hardPaywall)
        let outcome = await r.restore()
        if case .restored = outcome {} else { Issue.record("restore outcome \(outcome)") }
        await expectStaysFull(r)
    }

    @Test("(c) the real path, no override: never-paid and settled hard, then a purchase: unlocked for good, verdict cleared, replay ends, no replay at the next cold launch")
    func realPurchaseEndsHardGateForGood() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0.2, isOnline: { true }, launchArguments: [])
        await e.refresh()
        try? await Task.sleep(nanoseconds: 400_000_000)
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        #expect(d.bool(forKey: Entitlements.neverPaidVerdictKey))

        // A restarted onboarding is up for this person (verdict saved at launch).
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let dFlow = UserDefaults(suiteName: "HardPaywallTests.flow.\(UUID().uuidString)")!
        dFlow.set("done", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: dFlow, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {}, neverPaidVerdict: true)
        #expect(store.state.hardReplay)

        try await buy(StoreProducts.monthly, e)
        store.send(.accessKnown(e.access.unlockKnowledge))   // what PermissionGateView sends
        #expect(store.state.isReplay == false)
        await expectStaysFull(e)
        #expect(d.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
        #expect(!Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: []), "the next cold launch does not replay")
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        #expect(store.restartForHardGate() == false)
    }


    @Test("Dead ends keep a PROVEN never-paid person on the HARD paywall (Ask to Buy pending, payments off, plans failed later)")
    func deadEndsStayHard() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        await e.refresh()
        #expect(e.gate == .hardPaywall)
        let monthly = try #require(e.products.first { $0.id == StoreProducts.monthly })
        let outcome = await e.handlePurchase(monthly, .success(.pending))
        if case .pending = outcome {} else { Issue.record("expected pending, got \(outcome)") }
        #expect(e.askToBuyPending)
        #expect(e.gate == .hardPaywall, "Ask to Buy pending: HARD with its message and Restore, no way out")
        #expect(d.object(forKey: Entitlements.askToBuyPendingKey) is Date)
        // The plans fail to load on a later look: the settled never-paid person stays HARD (retry + Restore).
        fake.productsOverride = { throw URLError(.notConnectedToInternet) }
        let failing = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await failing.refresh()
        #expect(failing.gate == .full, "plans failed at launch with no saved verdict: cannot tell, FULL")

        let fake2 = FakeStoreFactsSource()
        fake2.appTransactionFacts = neverPaidTx
        fake2.canMakePaymentsOverride = false
        let e2 = Entitlements(source: fake2, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e2.refresh()
        await e2.refresh()
        #expect(e2.gate == .hardPaywall, "payments off: HARD with its message and Restore")
    }

    @Test("A saved never-paid verdict while offline: HARD with the cover (Restore stays); a payment found clears it")
    func savedVerdictOfflineIsHard() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        d.set(true, forKey: Entitlements.neverPaidVerdictKey)
        let offline = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { false }, pathKnown: { true })
        await offline.refresh()
        #expect(offline.gate == .hardPaywall)
        offline.enforceHardGate(canPresent: true)
        #expect(offline.paywallRequest == .hardGate)
        // Back online, a clean look finds a payment: the verdict clears and the cover goes.
        fake.appTransactionFacts = build17Tx
        let online = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await online.refresh()
        #expect(online.gate == .full)
        #expect(d.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
    }

    @Test("Family Sharing ended or revoked, and an own refund, are HARD with their own reason words")
    func familyEndedAndRefundAreHard() async {
        defer { tearDown() }
        let fam = FakeStoreFactsSource()
        fam.appTransactionFacts = neverPaidTx
        fam.historyFamilyEnded = true
        let e = Entitlements(source: fam, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await e.refresh(); await e.refresh()
        #expect(e.access == .locked)
        #expect(e.gate == .hardPaywall)
        #expect(e.hardReasonNow == "familyEnded")
        let own = FakeStoreFactsSource()
        own.appTransactionFacts = neverPaidTx
        own.historyAllRefunded = true           // an own refund only
        let h = Entitlements(source: own, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await h.refresh(); await h.refresh()
        #expect(h.gate == .hardPaywall)
        #expect(h.hardReasonNow == "refunded")
        let never = FakeStoreFactsSource()
        never.appTransactionFacts = neverPaidTx
        let n = Entitlements(source: never, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await n.refresh(); await n.refresh()
        #expect(n.hardReasonNow == "neverPaid")
    }

    @Test("Paid once, then expired: HARD (reason lapsed) and the onboarding restarts for that person")
    func paidThenExpiredIsHard() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        fake.hasEverPaidOverride = true         // the history holds an earlier paid month; no entitlement is left
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await e.refresh(); await e.refresh()
        #expect(e.access == .locked)
        #expect(e.everPaid)
        #expect(e.gate == .hardPaywall)
        #expect(e.hardReasonNow == "lapsed")
        #expect(d.bool(forKey: Entitlements.neverPaidVerdictKey), "the no-plan verdict is saved, so the next cold launch restarts the onboarding at once")
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let dFlow = UserDefaults(suiteName: "HardPaywallTests.lapsed.\(UUID().uuidString)")!
        dFlow.set("done", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: dFlow, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
            neverPaidVerdict: Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: []))
        #expect(store.state.hardReplay && store.state.screen == .welcome)
    }

    @Test("The hard cover is raised once however often enforce runs; it is counted as shown only when it appears; a cover that never appeared has no close")
    func coverRaisedOnceAndCountedAtAppear() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh(); await e.refresh()
        Usage.shared.beginSession(cold: false)
        let shown = "paywall.shown.hardGate"
        let before = Usage.shared.current.counts[shown] ?? 0
        let closesBefore = Usage.shared.current.counts["paywall.timedClose.lost"] ?? 0
        for _ in 0..<6 { e.enforceHardGate(canPresent: true) }
        #expect(e.hardRaiseCount == 1)
        #expect(e.paywallRequest == .hardGate)
        #expect((Usage.shared.current.counts[shown] ?? 0) == before, "raised but not on screen yet: nothing counted")
        // A raise lost before it appeared: cleared, no close recorded, then raised again.
        e.clearPaywall()
        #expect(e.paywallRequest == nil)
        #expect((Usage.shared.current.counts["paywall.timedClose.lost"] ?? 0) == closesBefore)
        e.enforceHardGate(canPresent: true)
        #expect(e.hardRaiseCount == 2)
        e.paywallAppeared()
        e.paywallAppeared()                      // a second view instance: still one count
        #expect((Usage.shared.current.counts[shown] ?? 0) - before == 1)
        #expect(e.paywallOnScreen)
    }

    @Test("paywallOnScreen is a counter: an old instance's late disappear does not mark the live cover gone")
    func onScreenCounter() async {
        defer { tearDown() }
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        #expect(!e.paywallOnScreen)
        e.paywallAppeared()                      // the old instance
        e.paywallAppeared()                      // the live one overlaps
        e.paywallDisappeared()                   // the old one goes away late
        #expect(e.paywallOnScreen)
        e.paywallDisappeared()
        #expect(!e.paywallOnScreen)
        e.paywallDisappeared()                   // never below 0
        e.paywallAppeared()
        #expect(e.paywallOnScreen)
    }

    @Test("The guard decides from app state: nothing while the paywall is on screen or the gate is FULL; close sheets when one blocks; raise again when a request was lost")
    func guardActions() {
        typealias G = HardCoverGuard
        // On screen or FULL: never anything, whatever is presented.
        #expect(G.action(gateHard: true, requested: true, onScreen: true, raisedAgo: 50, sheetOpen: true) == .none)
        #expect(G.action(gateHard: false, requested: true, onScreen: false, raisedAgo: 50, sheetOpen: true) == .none)
        // A sheet with no request: close and raise (the gate just turned HARD).
        #expect(G.action(gateHard: true, requested: false, onScreen: false, raisedAgo: nil, sheetOpen: true) == .closeSheetsAndRaise)
        // A fresh request with something presented: the cover is still presenting.
        #expect(G.action(gateHard: true, requested: true, onScreen: false, raisedAgo: 5, sheetOpen: true) == .none)
        // An old request, never shown, a sheet is up: it blocks.
        #expect(G.action(gateHard: true, requested: true, onScreen: false, raisedAgo: 20, sheetOpen: true) == .closeSheetsAndRaise)
        // Requested, never shown, nothing presented, not in the last 3 s: raise again.
        #expect(G.action(gateHard: true, requested: true, onScreen: false, raisedAgo: 4, sheetOpen: false) == .raiseAgain)
        #expect(G.action(gateHard: true, requested: true, onScreen: false, raisedAgo: 1, sheetOpen: false) == .none)
        // No request, nothing presented: the normal enforce raises it.
        #expect(G.action(gateHard: true, requested: false, onScreen: false, raisedAgo: nil, sheetOpen: false) == .none)
    }

    @Test("A gate that turns FULL cancels the rescue looks")
    func fullCancelsRescue() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 30, forcedLookGap: 0, isOnline: { true }, pathKnown: { true })
        await e.refresh()
        await e.settleNow()
        #expect(e.gate == .hardPaywall)
        fake.appTransactionFacts = build17Tx
        await e.refresh()
        #expect(e.gate == .full)               // the rescue task was cancelled with the unlock (no crash, no stale hard)
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(e.gate == .full)
    }

    @Test("The store loads all six unlock products; the new monthly has the 7-day free trial and the person is eligible")
    func productsLoadAndTrialOffer() async throws {
        defer { tearDown() }
        // A trial bought in an earlier test (the trial configuration) leaves the intro offer used for the group:
        // reset both configurations, ending on the main one.
        for name in ["CloudfullTrial", "Cloudfull"] {
            let reset = try SKTestSession(configurationFileNamed: name)
            reset.disableDialogs = true
            reset.clearTransactions()
            reset.resetToDefaultState()
        }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        let ids = Set(e.products.map(\.id))
        #expect(ids == StoreProducts.unlockIDs)
        let monthly = try #require(e.products.first { $0.id == StoreProducts.monthly })
        let offer = try #require(monthly.subscription?.introductoryOffer)
        #expect(offer.paymentMode == .freeTrial)
        #expect(PaywallView.trialLine(value: offer.period.value, unit: offer.period.unit, price: monthly.displayPrice).primary == "7 days free")
        // Eligibility is StoreKit's own answer (an earlier test in this process may have used the group's intro
        // offer, which StoreKit Test remembers); the app must mirror it.
        var spins = 0
        let eligible = await monthly.subscription?.isEligibleForIntroOffer ?? false
        while e.isEligibleForTrial != eligible, spins < 20 { await e.refresh(); try await Task.sleep(nanoseconds: 200_000_000); spins += 1 }
        #expect(e.isEligibleForTrial == eligible, "the app mirrors the store's eligibility (\(eligible))")
        #expect(monthly.displayPrice.contains("1.00"))
        #expect(monthly.priceText == "$1", "the paywall text drops the .00: \(monthly.priceText)")
        let lifetime = try #require(e.products.first { $0.id == StoreProducts.lifetime })
        #expect(lifetime.displayPrice.contains("10.00"))
        #expect(lifetime.priceText == "$10", "\(lifetime.priceText)")
    }

    @Test("Fallback chain: .100b, else .100, else .299 (and .1000b, .1000, .999); nothing loads => the products-failed dead end")
    func offersFallBackToEarlierProducts() async throws {
        defer { tearDown() }
        func entitlements(loading ids: Set<String>?) async -> Entitlements {
            let fake = FakeStoreFactsSource()
            fake.appTransactionFacts = neverPaidTx
            if let ids { fake.productsOverride = { try await LiveStoreFactsSource().products().filter { ids.contains($0.id) } } }
            let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
            await e.refresh()
            return e
        }
        let all = await entitlements(loading: nil)
        #expect(all.offeredMonthlyID == StoreProducts.monthly)
        #expect(all.offeredLifetimeID == StoreProducts.lifetime)
        let withoutB = await entitlements(loading: [StoreProducts.previousMonthly, StoreProducts.previousLifetime,
                                                    StoreProducts.legacyMonthly, StoreProducts.legacyLifetime])
        #expect(withoutB.offeredMonthlyID == StoreProducts.previousMonthly)
        #expect(withoutB.offeredLifetimeID == StoreProducts.previousLifetime)
        let legacyOnly = await entitlements(loading: [StoreProducts.legacyMonthly, StoreProducts.legacyLifetime])
        #expect(legacyOnly.productsLoadFailed == false)
        #expect(legacyOnly.offeredMonthlyID == StoreProducts.legacyMonthly)
        #expect(legacyOnly.offeredLifetimeID == StoreProducts.legacyLifetime)
        let legacyMonthly = try #require(legacyOnly.products.first { $0.id == legacyOnly.offeredMonthlyID })
        #expect(legacyMonthly.subscription?.introductoryOffer == nil)        // no trial wording for the earliest plan
        let none = await entitlements(loading: [])
        #expect(none.productsLoadFailed)
    }

    @Test("Partial load: only lifetime loads => the monthly card shows Try Again; a retry that returns the monthly product fills it")
    func monthlyMissingThenRetried() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        fake.productsOverride = { try await LiveStoreFactsSource().products().filter { StoreProducts.isLifetime($0.id) } }
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        #expect(e.monthlyMissing, "no monthly product loaded: the card shows Try Again")
        #expect(e.productsLoadFailed == false)
        #expect(e.products.contains { StoreProducts.isLifetime($0.id) }, "lifetime stays buyable")
        fake.productsOverride = nil              // the retry gets everything
        await e.refresh()
        #expect(e.monthlyMissing == false)
        #expect(e.products.contains { $0.id == StoreProducts.monthly })
        #expect(e.offeredMonthlyID == StoreProducts.monthly)
    }

    @Test("Buying an earlier plan or a new one all give access: legacy monthly.299, new monthly.100 (trial), legacy lifetime.999, new lifetime.1000")
    func everyUnlockProductGivesAccess() async throws {
        defer { tearDown() }
        let cases: [(String, (Access) -> Bool)] = [
            (StoreProducts.legacyMonthly, { if case .monthly = $0 { return true } else { return false } }),
            (StoreProducts.monthly, { if case .monthly(_, let trial, _, _) = $0 { return trial } else { return false } }),
            (StoreProducts.legacyLifetime, { $0 == .lifetime }),
            (StoreProducts.lifetime, { $0 == .lifetime }),
            (StoreProducts.previousMonthly, { if case .monthly(_, let trial, _, _) = $0 { return trial } else { return false } }),
            (StoreProducts.previousLifetime, { $0 == .lifetime }),
        ]
        for (id, check) in cases {
            session.clearTransactions()
            let fake = FakeStoreFactsSource()
            fake.appTransactionFacts = neverPaidTx
            let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
            await e.refresh()
            _ = try await session.buyProduct(identifier: id)
            var spins = 0
            while !check(e.access), spins < 30 { await e.refresh(); try await Task.sleep(nanoseconds: 200_000_000); spins += 1 }
            #expect(check(e.access), "\(id) gave \(e.access)")
            #expect(e.gate == .full, "\(id)")
        }
    }

    @Test("4 (money part): settleNow does the second look at once, without waiting for the 30 s gap")
    func settleNowSettlesAtOnce() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 30, forcedLookGap: 0, isOnline: { true }, pathKnown: { true })
        await e.refresh()
        #expect(e.gate == .full, "one look is not enough")
        await e.settleNow()
        #expect(e.gate == .hardPaywall)
        #expect(e.factsSettled)
    }

    @Test("Money part: the store asks for an immediate settle when the wait starts; unknown after the wait finishes first-run as failOpen")
    func moneyPartAsksSettleAndRecordsFailOpen() async {
        let d = throwawayDefaultsHP()
        d.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        var settles = 0
        let store = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
            factsWait: .milliseconds(100), settleFacts: { settles += 1 })
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.continue, on: .subscribe))
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(settles == 1)
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(store.state.stage == .done)
    }

    private func throwawayDefaultsHP() -> UserDefaults {
        let name = "HardPaywallTests.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("9: a fail-open finish writes onboardingPaywallResult = failOpen (first run only)")
    func failOpenWritesResult() {
        defer { UserDefaults.standard.removeObject(forKey: "usage.installFacts") }
        Usage.shared.track(.moneyPartFailOpen)
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "failOpen")
    }

    @Test("Settings Buy Lifetime goes straight to Apple's sheet and counts purchase.lifetime.from.settings")
    func directLifetimeCountsSettings() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        Usage.shared.beginSession(cold: false)
        let before = Usage.shared.current.counts["purchase.lifetime.from.settings"] ?? 0
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        let verification = try #require(await latestVerified(StoreProducts.lifetime))
        let outcome = await e.buyLifetimeDirectly { _ in .success(verification) }
        if case .success? = outcome {} else { Issue.record("outcome \(String(describing: outcome))") }
        #expect((Usage.shared.current.counts["purchase.lifetime.from.settings"] ?? 0) - before == 1)
        #expect(e.paywallRequest == nil, "no paywall screen is involved")
        #expect(e.gate == .full)
    }

    @Test("4: a saved paid record clears when a clean online read finds only refunded payments; never on an empty or offline read")
    func paidRecordClearsWhenAllRefunded() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        // Empty history (nothing found, or a failed read): the record stays.
        let d0 = freshDefaults(); d0.set(true, forKey: Entitlements.everPaidKey)
        fake.hasEverPaidOverride = false
        let empty = Entitlements(source: fake, defaults: d0, secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await empty.refresh()
        #expect(empty.everPaid)
        // Offline: the record stays, even with a refunded-only history.
        fake.hasEverPaidOverride = nil
        fake.historyAllRefunded = true
        let d1 = freshDefaults(); d1.set(true, forKey: Entitlements.everPaidKey)
        let offline = Entitlements(source: fake, defaults: d1, secondLookDelay: 0, isOnline: { false }, pathKnown: { true })
        await offline.refresh()
        #expect(offline.everPaid)
        // Clean and online, every paid transaction refunded: the record is void.
        let d2 = freshDefaults(); d2.set(true, forKey: Entitlements.everPaidKey)
        let clean = Entitlements(source: fake, defaults: d2, secondLookDelay: 0, isOnline: { true }, pathKnown: { true })
        await clean.refresh()
        #expect(clean.everPaid == false)
        #expect(d2.object(forKey: Entitlements.everPaidKey) == nil)
        await clean.refresh()
        #expect(clean.gate == .hardPaywall)
    }

    @Test("5: the path-unknown retry stops after 5 tries, then the look is a fail-open count")
    func pathRetryIsBounded() async {
        defer { tearDown() }
        let key = "access.hardGate.unknownFailOpen"
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let before = Usage.shared.current.counts[key] ?? 0
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 30, isOnline: { false }, pathKnown: { false })
        for _ in 0..<3 { await e.refresh() }      // the init refresh may add one more: at most 4 runs
        #expect((Usage.shared.current.counts[key] ?? 0) == before)
        for _ in 0..<5 { await e.refresh() }      // past 5 retries the look is a fail-open count, once
        #expect((Usage.shared.current.counts[key] ?? 0) == before + 1)
        #expect(e.gate != .hardPaywall)
    }


    @Test("2: a current plan found fires the tick that ends a restarted onboarding")
    func paymentFoundTicks() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh(); await e.refresh()
        #expect(d.bool(forKey: Entitlements.neverPaidVerdictKey))
        let before = e.paymentFoundTick
        fake.appTransactionFacts = build17Tx         // a current plan is found (legacy)
        await e.refresh()
        #expect(e.gate == .full)
        #expect(e.paymentFoundTick > before)
        #expect(d.object(forKey: Entitlements.neverPaidVerdictKey) == nil)
    }


    @Test("The checkout value is 0 for a free-trial start, the price otherwise")
    func checkoutPriceZeroForTrial() {
        #expect(Entitlements.checkoutPrice(isMonthly: true, hasFreeTrialOffer: true, trialEligible: true, price: 2.99) == 0)
        #expect(Entitlements.checkoutPrice(isMonthly: true, hasFreeTrialOffer: true, trialEligible: false, price: 2.99) == 2.99)
        #expect(Entitlements.checkoutPrice(isMonthly: true, hasFreeTrialOffer: false, trialEligible: true, price: 2.99) == 2.99)
        #expect(Entitlements.checkoutPrice(isMonthly: false, hasFreeTrialOffer: true, trialEligible: true, price: 9.99) == 9.99)
    }

    @Test("A DEBUG override of none is a never-paid person even when the phone's saved paid record is true")
    func overrideNoneIgnoresSavedPaidRecord() async {
        defer { tearDown() }
        let d = freshDefaults()
        d.set(true, forKey: Entitlements.everPaidKey)
        AccessOverride.shared.value = .none
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        #expect(e.access == .locked)
        #expect(e.everPaid == false)
        #expect(e.gate == .hardPaywall)
        #expect(d.bool(forKey: Entitlements.everPaidKey))   // the real record is untouched

        AccessOverride.shared.value = .lapsed
        await e.refresh()
        #expect(e.gate == .hardPaywall, "lapsed = a plan that ended = no current plan")
        #expect(e.hardReasonNow == "lapsed")

        // An overridden lifetime never writes a paid record.
        let d2 = freshDefaults()
        AccessOverride.shared.value = .lifetime
        let e2 = Entitlements(source: fake, defaults: d2, secondLookDelay: 0, isOnline: { true })
        await e2.refresh()
        #expect(d2.object(forKey: Entitlements.everPaidKey) == nil)
    }

    // MARK: - The hard paywall does not scroll

    private func hasScrollView(_ view: UIView) -> Bool {
        if view is UIScrollView { return true }
        return view.subviews.contains { hasScrollView($0) }
    }

    /// Hosts the paywall at one size and reports whether a scroll view exists in it.
    private func scrolls(token: AccessOverride.Value, size: CGSize, typeSize: DynamicTypeSize = .large) async -> Bool {
        AccessOverride.shared.value = token
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults(), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        let host = UIHostingController(rootView: PaywallView(source: .hardGate, entitlements: e).environment(\.dynamicTypeSize, typeSize))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.makeKeyAndVisible()
        for _ in 0..<10 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = hasScrollView(host.view)
        window.isHidden = true
        return result
    }

    @Test("The paywall has no scroll view at 402 x 874 and at 375 x 667 (default text size)")
    func hardPaywallDoesNotScroll() async {
        defer { tearDown() }
        #expect(await scrolls(token: .none, size: CGSize(width: 402, height: 874)) == false)
        #expect(await scrolls(token: .none, size: CGSize(width: 375, height: 667)) == false)
    }

    @Test("At the largest text size the hard paywall falls back to scrolling")
    func hardPaywallScrollsAtHugeText() async {
        defer { tearDown() }
        #expect(await scrolls(token: .none, size: CGSize(width: 375, height: 667), typeSize: .accessibility5))
    }
}
