//
//  PaidEndToEndTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import Foundation
@testable import Cloudfull

/// The custom ad event `Paid` through BOTH halves, in the order of the app's call sites:
/// `FirstPayment.note` sets the marker, then `AdEvents.purchased` compares it. Both halves share one
/// throwaway defaults suite, as both share `UserDefaults.standard` in the app. No test here writes the
/// marker by hand. Nothing here asserts a value or currency on `Paid`.
@Suite("PaidEndToEndTests", .serialized)
@MainActor
struct PaidEndToEndTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let mine = UUID()

    private struct StandIn: AdTransactionFacts {
        var id: UInt64
        var originalID: UInt64
        var offerIsFreeTrial = false
        var expirationDate: Date? = nil
        var purchaseDate: Date
        var price: Decimal? = Decimal(string: "9.99")
        var currencyIdentifier: String? = "USD"
        var reason: Transaction.Reason = .purchase
        var revocationDate: Date? = nil
        var ownershipType: Transaction.OwnershipType = .purchased
        var isUpgraded = false
        var appAccountToken: UUID? = nil
        var storeKitTransaction: Transaction? { nil }
    }

    /// One install: a marker and a facade on the same defaults, the facade sending to `sink`.
    @MainActor
    private struct Rig {
        let defaults: UserDefaults
        let sink: FakeAdSink
        let log: AdUsageLog
        let events: AdEvents
        let payment: FirstPayment
        var sent: [String] { sink.events.map(\.usageName) }
        var paidCounts: [String] { log.counts.filter { $0.hasPrefix("ads.paid.") } }
        var firstPaidCounts: [String] { log.counts.filter { $0.hasPrefix("firstPaid.") } }
        var marker: String? { defaults.string(forKey: FirstPayment.markerKey) }
    }

    private func rig() -> Rig {
        let defaults = UserDefaults(suiteName: "PaidEndToEndTests.\(UUID().uuidString)")!
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let now = fixedNow
        let events = AdEvents(defaults: defaults, now: { now }, makeSinks: { _ in [sink] }, usage: log.usage)
        events.apply(on, keys: allKeys)
        let payment = FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { log.counts.append($0) },
            installFact: { log.facts[$0] = $1 },
            day: { _ in 2 },
            isFirstPaidAfterTrial: { events.isFirstPaidAfterTrial($0) }))
        return Rig(defaults: defaults, sink: sink, log: log, events: events, payment: payment)
    }

    private func buy(_ id: UInt64, trial: Bool = false, token: UUID? = nil) -> StandIn {
        StandIn(id: id, originalID: id, offerIsFreeTrial: trial,
                expirationDate: trial ? fixedNow.addingTimeInterval(7 * 86_400) : nil,
                purchaseDate: fixedNow.addingTimeInterval(-60), price: trial ? 0 : Decimal(string: "9.99"),
                appAccountToken: token)
    }

    /// `handlePurchase`: the marker first, then the facade (Entitlements.swift, the `.verified` branch).
    private func direct(_ r: Rig, _ t: StandIn, _ kind: Usage.PurchaseProduct) {
        r.payment.note(t, kind: kind, tier: "t999", source: .onboardingEnd, localPurchase: true, installToken: nil)
        r.events.purchased(AdPurchaseFact(t, kind: kind, localPurchase: true))
    }

    /// The `Transaction.updates` purchase branch: the marker first, then the facade, both with the install token.
    private func listener(_ r: Rig, _ t: StandIn, _ kind: Usage.PurchaseProduct) {
        r.payment.note(t, kind: kind, tier: "t999", source: nil, localPurchase: false, installToken: mine)
        r.events.purchased(AdPurchaseFact(t, kind: kind, installToken: mine))
    }

    @Test("A direct Lifetime purchase: marker then facade send Purchase, then Paid, once")
    func lifetimeDirectSendsPaid() {
        let r = rig()
        let t = buy(41)
        direct(r, t, .lifetime)
        #expect(r.marker == "41")
        #expect(r.sent == ["lifetimePurchased", "paid"])
        #expect(r.paidCounts == ["ads.paid.accepted"])
        direct(r, t, .lifetime)   // a second delivery of the same id
        #expect(r.sent == ["lifetimePurchased", "paid"])
        #expect(r.firstPaidCounts.filter { $0 == "firstPaid.lifetime" }.count == 1)
    }

    @Test("A direct Monthly purchase with no trial: Subscribe, then Paid")
    func monthlyDirectSendsPaid() {
        let r = rig()
        direct(r, buy(42), .monthly)
        #expect(r.marker == "42")
        #expect(r.sent == ["subscribed", "paid"])
    }

    @Test("The reverse call order (facade before marker) sends no Paid: this pins the call-site order")
    func reverseOrderSendsNoPaid() {
        let r = rig()
        let t = buy(43)
        r.events.purchased(AdPurchaseFact(t, kind: .lifetime, localPurchase: true))
        r.payment.note(t, kind: .lifetime, tier: "t999", source: .onboardingEnd, localPurchase: true, installToken: nil)
        #expect(r.marker == "43")
        #expect(r.sent == ["lifetimePurchased"])
        #expect(!r.paidCounts.contains("ads.paid.accepted"))
    }

    @Test("A listener purchase with this install's token sends Paid; another install's token sends nothing")
    func listenerTokenRule() {
        let r = rig()
        listener(r, buy(44, token: UUID()), .lifetime)   // the same buyer on another device
        #expect(r.marker == nil)
        #expect(r.sent.isEmpty)
        listener(r, buy(45, token: mine), .lifetime)
        #expect(r.marker == "45")
        #expect(r.sent == ["lifetimePurchased", "paid"])
    }

    @Test("A free trial start through both halves: trialStarted only, no marker, no ads.paid count")
    func trialStartSendsNoPaid() {
        let r = rig()
        direct(r, buy(46, trial: true), .monthly)
        #expect(r.marker == nil)
        #expect(r.sent == ["trialStarted"])
        #expect(r.paidCounts.isEmpty)
        #expect(r.firstPaidCounts.isEmpty)
    }

    @Test("The second real payment of an install sends its own event and no Paid")
    func secondPaymentSendsNoPaid() {
        let r = rig()
        direct(r, buy(47), .monthly)
        direct(r, buy(48), .lifetime)
        #expect(r.marker == "47")
        #expect(r.sent == ["subscribed", "paid", "lifetimePurchased"])
        #expect(r.paidCounts == ["ads.paid.accepted", "ads.paid.notFirst"])
    }

    @Test("An old Lifetime payer: the seed gives preUpdate and K27 once; a later Monthly purchase sends no Paid and no K25")
    func oldLifetimePayerNeverSendsPaid() {
        let r = rig()
        // The flow-version writer lands in another lane; this test writes the key by hand, as that
        // writer will for an install that began on the old flow.
        r.defaults.set("1", forKey: FirstPayment.flowVersionKey)
        r.payment.seedIfNeeded(access: .unknown)    // not settled: waits
        #expect(r.marker == nil)
        r.payment.seedIfNeeded(access: .lifetime)
        r.payment.seedIfNeeded(access: .lifetime)   // runs once
        #expect(r.marker == FirstPayment.preUpdate)
        #expect(r.firstPaidCounts == ["firstPaid.seededAtUpdate"])
        direct(r, buy(49), .monthly)
        #expect(r.marker == FirstPayment.preUpdate)
        #expect(r.sent == ["subscribed"])
        #expect(r.firstPaidCounts == ["firstPaid.seededAtUpdate"])
        #expect(r.paidCounts == ["ads.paid.notFirst"])
    }

    @Test("A new install (flow 2) with Lifetime access is never seeded: its first purchase still sends Paid")
    func newInstallIsNotSeeded() {
        let r = rig()
        r.defaults.set("2", forKey: FirstPayment.flowVersionKey)   // written by hand, see above
        r.payment.seedIfNeeded(access: .lifetime)
        #expect(r.marker == nil)
        direct(r, buy(50), .lifetime)
        #expect(r.sent == ["lifetimePurchased", "paid"])
    }
}
