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
import Foundation
@testable import Cloudfull

/// The hard paywall decision (1.3.3), one test per row of the spec. Pure: no StoreKit.
@Suite("AccessGate")
struct AccessGateTests {
    private func mode(_ access: Access, everPaid: Bool = false, settled: Bool = true) -> PaywallMode {
        AccessGate.decide(access: access, everPaid: everPaid, factsSettled: settled)
    }
    private func monthly(trial: Bool) -> Access {
        .monthly(expiresAt: nil, isTrial: trial, willAutoRenew: true, inGracePeriod: false)
    }

    @Test("Never paid, facts settled: hard paywall")
    func neverPaidIsHard() { #expect(mode(.locked) == .hardPaywall) }

    @Test("Trial ended unpaid reads as never paid: hard paywall")
    func trialExpiredUnpaidIsHard() {
        #expect(mode(.locked, everPaid: AccessGate.lapse(state: .expired, latestIsFreeTrial: true).everPaid) == .hardPaywall)
        #expect(AccessGate.hardReason(trialExpiredUnpaid: true) == "trialExpired")
        #expect(AccessGate.hardReason(trialExpiredUnpaid: false) == "neverPaid")
    }

    @Test("Legacy never gets the hard paywall")
    func legacyIsFull() { #expect(mode(.legacy) == .full) }

    @Test("A cached legacy customer with no app transaction (not settled) never gets it either")
    func cachedLegacyNoAppTransaction() {
        #expect(mode(.legacy, settled: false) == .full)
    }

    @Test("Active monthly and in-trial are full")
    func monthlyAndTrialFull() {
        #expect(mode(monthly(trial: false)) == .full)
        #expect(mode(monthly(trial: true)) == .full)
        #expect(mode(monthly(trial: true), settled: false) == .full)
    }

    @Test("Lifetime is full")
    func lifetimeFull() { #expect(mode(.lifetime) == .full) }

    @Test("Family Sharing reads as an entitlement: full (the resolver returns lifetime or monthly)")
    func familySharedFull() {
        let fact = EntitlementFact(productID: StoreProducts.lifetime, expirationDate: nil, revocationDate: nil,
                                   isIntroOffer: false, renewalState: nil, gracePeriodExpiresAt: nil, willAutoRenew: nil)
        let access = AccessResolver.resolve(isOfficial: true, appTx: nil, entitlements: [fact], cached: nil, now: Date())
        #expect(mode(access) == .full)
    }

    @Test("A lapsed paid monthly gets the soft paywall, never the hard one")
    func lapsedPaidIsSoft() {
        let lapse = AccessGate.lapse(state: .expired, latestIsFreeTrial: false)
        #expect(lapse.everPaid)
        #expect(mode(.locked, everPaid: lapse.everPaid) == .softPaywall)
        #expect(mode(.locked, everPaid: true, settled: false) == .softPaywall)
    }

    @Test("Unknown, offline, unverified or slow: never hard")
    func unknownIsNotHard() {
        #expect(mode(.unknown) == .full)
        #expect(mode(.unknown, settled: false) == .full)
        #expect(mode(.locked, settled: false) == .softPaywall)   // a cached lock without a verified fact this launch
    }

    @Test("Fork is full")
    func forkFull() { #expect(mode(.fork) == .full) }

    @Test("The lapse reader: billing retry and refund count as paid, active counts as nothing")
    func lapseTable() {
        #expect(AccessGate.lapse(state: .inBillingRetryPeriod, latestIsFreeTrial: false).everPaid)
        #expect(AccessGate.lapse(state: .revoked, latestIsFreeTrial: false).everPaid)
        #expect(!AccessGate.lapse(state: .subscribed, latestIsFreeTrial: false).everPaid)
        #expect(!AccessGate.lapse(state: .inGracePeriod, latestIsFreeTrial: false).everPaid)
        #expect(AccessGate.lapse(state: .expired, latestIsFreeTrial: true).trialExpiredUnpaid)
    }

    @Test("Only a settled, never-paid lock is hard: exhaustive over the flags")
    func onlyOneHardCell() {
        let accesses: [Access] = [.unknown, .fork, .legacy, .lifetime, monthly(trial: true), monthly(trial: false), .locked]
        for a in accesses {
            for paid in [false, true] {
                for settled in [false, true] {
                    let hard = mode(a, everPaid: paid, settled: settled) == .hardPaywall
                    #expect(hard == (a == .locked && !paid && settled))
                }
            }
        }
    }
}

/// The trial wording of the monthly card.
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

    @Test("A verified never-paid person gets the hard paywall, and enforce raises the cover")
    func hardGateRaisesCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults())
        await e.refresh()
        #expect(e.access == .locked)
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
        let e = Entitlements(source: fake, defaults: freshDefaults())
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
        let first = Entitlements(source: fake, defaults: freshDefaults())
        await first.refresh()                   // saves the cached `.locked`
        fake.appTransactionFacts = nil
        let second = Entitlements(source: fake, defaults: freshDefaults())
        await second.refresh()
        #expect(second.access == .locked)
        #expect(second.factsSettled == false)
        #expect(second.gate == .softPaywall)
    }

    @Test("Legacy gets no cover and counts as paid")
    func legacyNoCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = build17Tx
        let d = freshDefaults()
        let e = Entitlements(source: fake, defaults: d)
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

    @Test("A saved paid record keeps the soft paywall")
    func savedPaidRecordIsSoft() async {
        defer { tearDown() }
        let d = freshDefaults()
        d.set(true, forKey: Entitlements.everPaidKey)
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: d)
        await e.refresh()
        #expect(e.access == .locked)
        #expect(e.gate == .softPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
    }

    @Test("The hard cover closes when the person buys (legacy proof stands in for the unlock)")
    func unlockClosesHardCover() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults())
        await e.refresh()
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        fake.appTransactionFacts = build17Tx
        await e.refresh()
        #expect(e.paywallRequest == nil)
        #expect(e.gate == .full)
    }

    @Test("A trial that ended with no charge is never paid (hard); a paid month that ended (refund) is soft")
    func trialExpiredVersusPaidLapsed() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer { trialSession.clearTransactions(); tearDown() }

        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = neverPaidTx
        let e = Entitlements(source: fake, defaults: freshDefaults())
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        try trialSession.expireSubscription(productIdentifier: StoreProducts.monthly)
        var spins = 0
        while !(e.access == .locked && e.trialExpiredUnpaid), spins < 40 {
            await e.refresh()
            try await Task.sleep(nanoseconds: 300_000_000)
            spins += 1
        }
        #expect(e.access == .locked)
        #expect(e.trialExpiredUnpaid)
        #expect(e.everPaid == false)
        #expect(e.gate == .hardPaywall)

        // A second person: trial, then a paid renewal, then expiry.
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        let e2 = Entitlements(source: fake, defaults: freshDefaults())
        _ = try await trialSession.buyProduct(identifier: StoreProducts.monthly)
        try trialSession.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        // Wait until the paid renewal exists (reason .renewal, no offer), then expire the subscription.
        var renewed = false
        for _ in 0..<50 where !renewed {
            if let latest = await Transaction.latest(for: StoreProducts.monthly), case .verified(let t) = latest, t.reason == .renewal {
                renewed = true
            } else {
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        #expect(renewed)
        // StoreKit Test does not expire a renewed subscription here, so the paid month ends by a
        // refund of its paid renewal (revoked). The expired-after-paid case is the pure `lapse` row.
        let renewal = try #require(trialSession.allTransactions().last(where: { $0.productIdentifier == StoreProducts.monthly }))
        try trialSession.refundTransaction(identifier: renewal.identifier)
        spins = 0
        while !(e2.access == .locked && e2.everPaid), spins < 40 {
            await e2.refresh()
            try await Task.sleep(nanoseconds: 300_000_000)
            spins += 1
        }
        #expect(e2.access == .locked)
        #expect(e2.everPaid)
        #expect(e2.gate == .softPaywall)
    }
}
