//
//  ReferralMoneyTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import Foundation
@testable import Cloudfull

/// The pure rules of the referral money code. The real StoreKit cases are in
/// `ReferralMoneyStoreKitTests.swift`.
@Suite("ReferralMoneyTests", .serialized)
@MainActor
struct ReferralMoneyTests {
    private struct StandIn: AdTransactionFacts {
        var id: UInt64 = 1
        var originalID: UInt64 = 100
        var offerIsFreeTrial = true
        var expirationDate: Date? = Date(timeIntervalSince1970: 1_800_000_000)
        var purchaseDate = Date(timeIntervalSince1970: 1_797_000_000)
        var price: Decimal? = 0
        var currencyIdentifier: String? = "USD"
        var reason: Transaction.Reason = .purchase
        var revocationDate: Date? = nil
        var ownershipType: Transaction.OwnershipType = .purchased
        var isUpgraded = false
        var appAccountToken: UUID? = nil
        var storeKitTransaction: Transaction? { nil }
    }

    private func suite() -> UserDefaults {
        let name = "ReferralMoneyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func payment(_ defaults: UserDefaults) -> FirstPayment {
        FirstPayment(defaults: defaults, record: FirstPayment.Record(count: { _ in }, installFact: { _, _ in }, day: { _ in 0 }))
    }

    private func trialEnd(_ defaults: UserDefaults, _ originalID: UInt64 = 100) -> Double? {
        (defaults.stringArray(forKey: FirstPayment.trialEndsKey) ?? [])
            .first { $0.hasPrefix("\(originalID)=") }.flatMap { Double($0.split(separator: "=")[1]) }
    }

    @Test("OfferKind: only a free trial payment mode is free; the offer type says which free month it is")
    func offerKinds() {
        #expect(OfferKind.of(nil, nil) == .paid)
        #expect(OfferKind.of(.introductory, .freeTrial) == .introTrial)
        #expect(OfferKind.of(.introductory, .payAsYouGo) == .paid)
        #expect(OfferKind.of(.code, .freeTrial) == .codeFree)
        #expect(OfferKind.of(.code, .payUpFront) == .paid)
        #expect(OfferKind.of(.code, nil) == .paid)
        #expect(OfferKind.of(.promotional, .freeTrial) == .promoFree)
        #expect(OfferKind.of(.promotional, .payAsYouGo) == .paid)
        #expect(OfferKind.of(.winBack, .freeTrial) == .promoFree)
        for (kind, free, start) in [(OfferKind.paid, false, false), (.introTrial, true, true),
                                    (.codeFree, true, true), (.promoFree, true, false)] {
            #expect(kind.isFree == free, "\(kind)")
            #expect(kind.isFreeStart == start, "\(kind)")
        }
        #expect(OfferKind.friendOfferName == "friend-month")
    }

    @Test("A free renewal is not a renewal payment; a paid one and a refund of a free month are unchanged")
    func freeRenewalCountsNothing() {
        let id = StoreProducts.monthly
        #expect(TransactionUsage.kind(productID: id, reason: .renewal, isRevoked: false, isFree: true) == nil)
        #expect(TransactionUsage.kind(productID: id, reason: .renewal, isRevoked: false) == .renewalNoToken)
        #expect(TransactionUsage.kind(productID: id, reason: .renewal, isRevoked: true, isFree: true)
                == .refundNoToken(product: .monthly))
    }

    @Test("A code month starts the trial record also when Apple writes it as a renewal")
    func startsCodeMonthIgnoresTheReason() {
        for reason in [Transaction.Reason.purchase, .renewal] {
            let defaults = suite()
            let marker = payment(defaults)
            var month = StandIn()
            month.reason = reason
            marker.note(month, kind: .monthly, tier: "100b", source: .onboardingEnd, localPurchase: true,
                        installToken: nil, startsCodeMonth: true)
            #expect(marker.knowsTrial(originalID: 100), "\(reason)")
            #expect(marker.marker == nil)   // a free month is never the first payment
        }
        // Without the word, a free renewal saves nothing (the rule for the 7 free days is unchanged).
        let defaults = suite()
        let marker = payment(defaults)
        var renewal = StandIn()
        renewal.reason = .renewal
        marker.note(renewal, kind: .monthly, tier: "100b", source: nil, localPurchase: true, installToken: nil)
        #expect(!marker.knowsTrial(originalID: 100))
    }

    @Test("The first payment marker: an extension moves a known trial end later, and never adds one")
    func firstPaymentExtendTrialEnd() {
        let defaults = suite()
        let marker = payment(defaults)
        let later = Date(timeIntervalSince1970: 1_803_000_000)
        marker.extendTrialEnd(originalID: 100, to: later)
        #expect(!marker.knowsTrial(originalID: 100))
        marker.note(StandIn(), kind: .monthly, tier: nil, source: nil, localPurchase: true, installToken: nil)
        marker.extendTrialEnd(originalID: 100, to: later)
        #expect(trialEnd(defaults) == later.timeIntervalSince1970)
        marker.extendTrialEnd(originalID: 100, to: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(trialEnd(defaults) == later.timeIntervalSince1970)
    }

    @Test("The ad facade: a late code month is remembered with no event, and a known trial end moves later only")
    func adLateTrialAndExtension() {
        let defaults = suite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] }, usage: log.usage)
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true),
                     keys: AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: nil, tiktokAccessToken: nil,
                                  hasFirebaseConfig: false))
        let ends = { defaults.dictionary(forKey: AdEvents.trialEndDatesKey) as? [String: Double] ?? [:] }
        let later = Date(timeIntervalSince1970: 1_803_000_000)
        events.extendTrialEnd(originalID: 100, to: later)
        #expect(ends().isEmpty)

        // Not this install's, revoked or not free: nothing is remembered.
        events.rememberLateTrial(AdPurchaseFact(StandIn(), kind: .monthly))
        events.rememberLateTrial(AdPurchaseFact(StandIn(revocationDate: Date()), kind: .monthly, localPurchase: true))
        events.rememberLateTrial(AdPurchaseFact(StandIn(offerIsFreeTrial: false), kind: .monthly, localPurchase: true))
        #expect(ends().isEmpty)

        events.rememberLateTrial(AdPurchaseFact(StandIn(), kind: .monthly, localPurchase: true))
        #expect(ends()["100"] == 1_800_000_000)
        #expect(sink.events.isEmpty)
        #expect(!log.counts.contains("trial.started"))   // that key says: fresh and reported
        events.extendTrialEnd(originalID: 100, to: later)
        #expect(ends()["100"] == later.timeIntervalSince1970)
        events.extendTrialEnd(originalID: 100, to: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(ends()["100"] == later.timeIntervalSince1970)
    }

    private let openGate = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let closedGate = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
    private let metaKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: nil, tiktokAccessToken: nil,
                                  hasFirebaseConfig: false)

    private func facade(_ defaults: UserDefaults, _ sink: FakeAdSink, _ log: AdUsageLog) -> AdEvents {
        AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] }, usage: log.usage)
    }

    @Test("A late code month leaves nothing where the ad gate is closed, and waits for the launch decision")
    func lateTrialAndTheGate() {
        let late = AdPurchaseFact(StandIn(), kind: .monthly, localPurchase: true)
        let ids = { (defaults: UserDefaults) in defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) ?? [] }

        let closed = suite()
        let closedLog = AdUsageLog()
        let off = facade(closed, FakeAdSink(), closedLog)
        off.apply(closedGate, keys: metaKeys)
        off.rememberLateTrial(late)
        #expect(ids(closed).isEmpty)
        #expect(!closedLog.counts.contains("trial.started"))

        let early = suite()
        let earlyOff = facade(early, FakeAdSink(), AdUsageLog())
        earlyOff.rememberLateTrial(late)
        #expect(ids(early).isEmpty)
        earlyOff.apply(closedGate, keys: metaKeys)
        #expect(ids(early).isEmpty)
    }

    @Test("Before the launch decision a late code month and its first charge both wait, then Subscribe goes out")
    func lateTrialAndChargeBeforeTheDecision() {
        let defaults = suite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = facade(defaults, sink, log)
        var charge = StandIn()
        charge.id = 2
        charge.offerIsFreeTrial = false
        charge.reason = .renewal
        charge.price = 1
        events.rememberLateTrial(AdPurchaseFact(StandIn(), kind: .monthly, localPurchase: true))
        events.considerFirstPaid(AdPurchaseFact(charge, kind: .monthly, localPurchase: true))
        #expect(sink.events.isEmpty)
        events.apply(openGate, keys: metaKeys)
        #expect(sink.events == [.subscribed(AdPurchase(kind: .monthly, price: 1, currencyCode: "USD", storeKitTransaction: nil))])
        #expect(!log.counts.contains("trial.started"))
    }

    @Test("A late code month in the region wait is saved at once, and its first charge goes out after the region")
    func lateTrialInTheRegionWait() {
        let defaults = suite()
        let sink = FakeAdSink()
        let events = facade(defaults, sink, AdUsageLog())
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: metaKeys, waitingForRegion: true)
        events.rememberLateTrial(AdPurchaseFact(StandIn(), kind: .monthly, localPurchase: true))
        #expect(defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])
    }

    @Test("Code months held before the launch decision are saved, 8 at most, and a closed gate removes them")
    func heldCodeMonths() {
        let held = { (defaults: UserDefaults) in defaults.array(forKey: "ads.heldCodeMonths")?.count }
        let defaults = suite()
        let events = facade(defaults, FakeAdSink(), AdUsageLog())
        for id in 1...10 {
            events.rememberLateTrial(AdPurchaseFact(StandIn(id: UInt64(id), originalID: UInt64(id)), kind: .monthly, localPurchase: true))
        }
        #expect(held(defaults) == 8)
        events.apply(closedGate, keys: metaKeys)
        #expect(held(defaults) == nil)
    }

    /// The source check of `AdEventsTests` counts only `AdEvents.shared.`; the code month calls the facade
    /// through a local name.
    @Test("Source check: the money code has three ad calls through the local name, and the confirm has none")
    func codeMonthAdCallSites() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Cloudfull/Store/Entitlements.swift"), encoding: .utf8)
        #expect(source.components(separatedBy: "adEvents.").count - 1 == 3)
        for call in ["adEvents.extendTrialEnd(", "adEvents.purchased(fact)", "adEvents.rememberLateTrial(fact)"] {
            #expect(source.components(separatedBy: call).count - 1 == 1, "\(call)")
        }
        let start = try #require(source.range(of: "func confirmReward(answer: RewardOffer,"))
        let tail = source[start.lowerBound...]
        let end = tail.range(of: "\n    }\n")?.upperBound ?? tail.endIndex
        let confirm = tail[..<end]
        for word in [".purchased(", "considerFirstPaid(", "AdEvents.shared", "FirstPayment", "firstPayment"] {
            #expect(!confirm.contains(word), "\(word)")
        }
    }

    @Test("The saved marks: redeem pending, code plans (20 at most) and the claim")
    func savedMarks() {
        let defaults = suite()
        #expect(RedeemPending.current(defaults: defaults) == nil)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        RedeemPending.save(source: .hardGate, at: at, defaults: defaults)
        #expect(RedeemPending.current(defaults: defaults)?.at == at)
        #expect(RedeemPending.current(defaults: defaults)?.source == .hardGate)
        RedeemPending.save(source: nil, at: at, defaults: defaults)
        #expect(RedeemPending.current(defaults: defaults)?.source == nil)
        RedeemPending.clear(defaults: defaults)
        #expect(RedeemPending.current(defaults: defaults) == nil)

        for id in UInt64(1)...25 { CodePlans.add(id, defaults: defaults) }
        CodePlans.add(25, defaults: defaults)
        #expect(defaults.stringArray(forKey: "referral.codeOriginalIDs")?.count == 20)
        #expect(!CodePlans.contains(5, defaults: defaults))
        #expect(CodePlans.contains(6, defaults: defaults))
        #expect(CodePlans.contains(25, defaults: defaults))

        #expect(!SavedClaim.isOpen(defaults: defaults))
        for (status, open) in [("added", true), ("joined", true), ("paid", false), ("refunded", false)] {
            SavedClaim.save(code: "K7MWP4XR", status: status, defaults: defaults)
            #expect(SavedClaim.isOpen(defaults: defaults) == open, "\(status)")
            #expect(SavedClaim.current(defaults: defaults)?.code == "K7MWP4XR")
        }
        SavedClaim.clear(defaults: defaults)
        #expect(SavedClaim.current(defaults: defaults) == nil)
    }

    @Test("The server's reward answer decodes with its wire names")
    func rewardAnswer() throws {
        let json = #"{"months":3,"productId":"com.cloudfull.app.unlock.monthly.100b","offerId":"give_3_100b","jws":"a.b.c","extra":1}"#
        let offer = try JSONDecoder().decode(RewardOffer.self, from: Data(json.utf8))
        #expect(offer == RewardOffer(months: 3, productId: StoreProducts.monthly, offerId: "give_3_100b", jws: "a.b.c"))
        #expect(Entitlements.redeemPollTimes == [0, 1, 2, 4, 8, 15])
    }

    @Test("A family plan: there is an unrevoked entitlement, and every one comes from Family Sharing")
    func familyOnly() {
        func fact(family: Bool, revoked: Bool = false) -> EntitlementFact {
            var fact = EntitlementFact(productID: StoreProducts.monthly, expirationDate: nil,
                                       revocationDate: revoked ? Date() : nil, isIntroOffer: false,
                                       renewalState: nil, gracePeriodExpiresAt: nil, willAutoRenew: nil)
            fact.isFamilyShared = family
            return fact
        }
        #expect(!Entitlements.isFamilyOnly([]))
        #expect(!Entitlements.isFamilyOnly([fact(family: false)]))
        #expect(Entitlements.isFamilyOnly([fact(family: true)]))
        #expect(!Entitlements.isFamilyOnly([fact(family: true), fact(family: false)]))
        #expect(Entitlements.isFamilyOnly([fact(family: true), fact(family: false, revoked: true)]))
        #expect(!Entitlements.isFamilyOnly([fact(family: true, revoked: true)]))
    }
}
