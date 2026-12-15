//
//  TrialStoreKitTests.swift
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

/// A real free trial, proved with StoreKit Test. The trial product lives in its own configuration,
/// `CloudfullTrial.storekit` (in the test target only, never in the app), so the products of
/// `Cloudfull.storekit` and every paywall UI test stay as they are.
///
/// Part of `EntitlementsStoreKitTests` (an extension) for its `.serialized` trait. The test makes its
/// own `SKTestSession`; the next test's `init` loads `Cloudfull.storekit` again.
extension EntitlementsStoreKitTests {
    @Test("A free trial: the transaction says freeTrial, the first payment is a renewal with no offer, and the ad code sends trialStarted then subscribed")
    func realFreeTrialThenFirstPayment() async throws {
        let trialSession = try SKTestSession(configurationFileNamed: "CloudfullTrial")
        trialSession.disableDialogs = true
        trialSession.clearTransactions()
        trialSession.resetToDefaultState()
        defer {
            trialSession.clearTransactions()
            tearDown()
        }

        let defaults = UserDefaults(suiteName: "TrialStoreKitTests.\(UUID().uuidString)")!
        let token = AdEvents.installAccountToken(defaults: defaults)
        let start = try await trialSession.buyProduct(identifier: StoreProducts.monthly,
                                                      options: [.appAccountToken(token)])
        #expect(start.offer?.paymentMode == .freeTrial)
        #expect(start.offerIsFreeTrial)
        #expect(start.reason == .purchase)
        #expect(start.price == 0 || start.price == nil)      // pinned here: the design expected 0

        try trialSession.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        var payment: Transaction?
        for _ in 0..<50 {
            if let latest = await Transaction.latest(for: StoreProducts.monthly), case .verified(let t) = latest, t.reason == .renewal {
                payment = t
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let paid = try #require(payment)
        #expect(paid.offer == nil)
        #expect(paid.offerIsFreeTrial == false)
        #expect(paid.originalID == start.originalID)

        let sink = FakeAdSink()
        let events = AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] })
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true),
                     keys: AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: nil, tiktokAccessToken: nil,
                                  hasFirebaseConfig: false))
        events.purchased(AdPurchaseFact(start, kind: .monthly, localPurchase: true))
        events.purchased(AdPurchaseFact(paid, kind: .monthly, installToken: token))
        events.purchased(AdPurchaseFact(paid, kind: .monthly, installToken: token))
        #expect(sink.events.count == 2)
        if case .trialStarted? = sink.events.first {} else { Issue.record("Expected trialStarted first, got \(sink.events)") }
        if case .subscribed? = sink.events.last {} else { Issue.record("Expected subscribed last, got \(sink.events)") }
    }
}
