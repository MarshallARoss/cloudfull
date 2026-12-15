//
//  FirstPaymentStoreKitTests.swift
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

/// The first-payment marker, driven through a real `Entitlements` and the simulated StoreKit store.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and
/// the one simulated StoreKit store. Each test ends with `tearDown()`, which clears the transactions.
extension EntitlementsStoreKitTests {

    private func clearFirstPaymentKeys() {
        FirstPayment.debugReset(defaults: .standard)
        UserDefaults.standard.removeObject(forKey: "usage.installFacts")
        UserDefaults.standard.removeObject(forKey: FirstPayment.flowVersionKey)
        // What the facade may write to the standard defaults during these tests.
        for key in [AdEvents.sentTransactionIDsKey, AdEvents.trialOriginalIDsKey, AdEvents.trialConvertedIDsKey,
                    AdEvents.trialEndDatesKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Waits for the latest verified transaction of `productID` whose reason is a renewal.
    private func latestRenewal(_ productID: String) async throws -> Transaction {
        for _ in 0..<50 {
            if let latest = await Transaction.latest(for: productID), case .verified(let t) = latest, t.reason == .renewal {
                return t
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw CancellationError()
    }

    @Test("An old Monthly payer: the renewal seen at the first refresh sets no marker; the seed gives preUpdate and K27 once")
    func oldPayerRenewalBeforeSeed() async throws {
        defer {
            tearDown()
            clearFirstPaymentKeys()
        }
        clearFirstPaymentKeys()
        let token = AdEvents.installAccountToken()
        // Bought and renewed on an old build, which finished both transactions.
        let purchase = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(token)])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let renewal = try await latestRenewal(StoreProducts.monthly)
        #expect(renewal.appAccountToken == token)   // the old rule would have taken it
        for await result in Transaction.unfinished {
            if case .verified(let t) = result { await t.finish() }
        }
        // The host app's own listener takes the purchase as a payment made now and sets the marker.
        // On an old build no marker code ran: wait for that listener, then forget what it wrote.
        for _ in 0..<30 where UserDefaults.standard.string(forKey: FirstPayment.markerKey) == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        clearFirstPaymentKeys()
        Usage.shared.beginSession(cold: false)
        let counts = { (key: String) in Usage.shared.current.counts[key] ?? 0 }
        let paid = counts("firstPaid.monthly")
        let seeded = counts("firstPaid.seededAtUpdate")
        let accepted = counts("ads.paid.accepted")

        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()   // the flow version is not decided yet: the seed waits
        let early = UserDefaults.standard.string(forKey: FirstPayment.markerKey)
        #expect(early == nil, "marker \(early ?? "-"), purchase \(purchase.id), renewal \(renewal.id)")
        #expect(counts("firstPaid.monthly") == paid)

        UserDefaults.standard.set("1", forKey: FirstPayment.flowVersionKey)
        await entitlements.refresh()
        await FirstPayment.shared.historyRead?.value   // the seed reads the StoreKit history first
        await entitlements.refresh()
        #expect(UserDefaults.standard.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
        #expect(counts("firstPaid.seededAtUpdate") - seeded == 1)
        #expect(counts("firstPaid.monthly") == paid)
        #expect(counts("ads.paid.accepted") == accepted)
    }

    @Test("A real trial, then its first paid renewal delivered twice: marker once, Subscribe then Paid once")
    func realTrialRenewalSetsMarker() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer {
            trialSession.clearTransactions()
            tearDown()
        }
        let suiteName = "FirstPaymentStoreKitTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let token = AdEvents.installAccountToken(defaults: defaults)
        let start = try await trialSession.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(token)])
        try trialSession.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let renewal = try await latestRenewal(StoreProducts.monthly)

        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] }, usage: log.usage)
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true),
                     keys: AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: nil, tiktokAccessToken: nil,
                                  hasFirebaseConfig: false))
        let marks = AdUsageLog()
        let payment = FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { marks.counts.append($0) }, installFact: { marks.facts[$0] = $1 }, day: { _ in 7 }))
        payment.seedIfNeeded(access: .monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false))

        payment.note(start, kind: .monthly, tier: nil, source: .onboardingEnd, localPurchase: true, installToken: nil)
        events.purchased(AdPurchaseFact(start, kind: .monthly, localPurchase: true))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        for _ in 0..<2 {
            payment.note(renewal, kind: .monthly, tier: nil, source: nil, localPurchase: false, installToken: token)
            events.considerFirstPaid(AdPurchaseFact(renewal, kind: .monthly, installToken: token))
        }
        #expect(defaults.string(forKey: FirstPayment.markerKey) == String(renewal.id))
        #expect(marks.counts == ["firstPaid.monthly", "firstPaid.monthly.from.onboardingEnd"])
        #expect(marks.facts["daysToFirst.paid"] == "7")
        #expect(sink.events.map(\.usageName) == ["trialStarted", "subscribed", "paid"])
        #expect(log.counts.filter { $0.hasPrefix("ads.paid.") } == ["ads.paid.accepted"])
    }

    @Test("K25, K26, F5: a real lifetime purchase sets the marker to its transaction id and counts once")
    func lifetimePurchaseSetsMarker() async throws {
        defer {
            tearDown()
            clearFirstPaymentKeys()
        }
        clearFirstPaymentKeys()
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        Usage.shared.beginSession(cold: false)
        let counts = { (key: String) in Usage.shared.current.counts[key] ?? 0 }
        let paid = counts("firstPaid.lifetime")
        let fromSource = counts("firstPaid.lifetime.from.onboardingEnd")
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.purchaseStarted(lifetime)
        let bought = try await session.buyProduct(identifier: StoreProducts.lifetime)
        // The simulated store can lag a moment behind the purchase: wait for this transaction.
        var found: VerificationResult<Transaction>?
        for _ in 0..<50 {
            if let latest = await Transaction.latest(for: StoreProducts.lifetime), case .verified(let t) = latest, t.id == bought.id {
                found = latest
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let verification = found, case .verified(let transaction) = verification else {
            Issue.record("No verified lifetime transaction found")
            return
        }
        _ = await entitlements.handlePurchase(lifetime, .success(.success(verification)))
        #expect(UserDefaults.standard.string(forKey: FirstPayment.markerKey) == String(transaction.id))
        #expect(counts("firstPaid.lifetime") - paid == 1)
        #expect(counts("firstPaid.lifetime.from.onboardingEnd") - fromSource == 1)
        #expect(Usage.shared.installFact("daysToFirst.paid") != nil)
        entitlements.clearPaywall()
    }
}
