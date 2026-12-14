//
//  AdPaidTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The custom ad event `Paid` and the "tutorial complete" event: when the facade sends them, the
/// `ads.paid.*` keys (K28, K29), and what each sink hands to its SDK.
@Suite("AdPaidTests", .serialized)
@MainActor
struct AdPaidTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let offRegion = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)

    private func makeSuite() -> UserDefaults {
        UserDefaults(suiteName: "AdPaidTests.\(UUID().uuidString)")!
    }

    private func makeEvents(_ defaults: UserDefaults, sink: FakeAdSink, log: AdUsageLog) -> AdEvents {
        AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, usage: log.usage)
    }

    private func sending(_ defaults: UserDefaults, sink: FakeAdSink, log: AdUsageLog) -> AdEvents {
        let events = makeEvents(defaults, sink: sink, log: log)
        events.apply(on, keys: allKeys)
        return events
    }

    private func fact(_ kind: Usage.PurchaseProduct = .lifetime, id: UInt64 = 1, age: TimeInterval = 60,
                      trial: Bool = false) -> AdPurchaseFact {
        AdPurchaseFact(kind: kind, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: Decimal(string: "9.99"), currencyCode: "USD", isFreeTrial: trial)
    }

    private func paidCounts(_ log: AdUsageLog) -> [String] { log.counts.filter { $0.hasPrefix("ads.paid.") } }

    // MARK: - The facade

    @Test("The first payment sends the paired event, then Paid, once")
    func acceptedSendsPaid() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let lifetime = fact(.lifetime, id: 1)
        events.purchased(lifetime)
        #expect(sink.events.count == 2)
        if case .lifetimePurchased(let p)? = sink.events.first { #expect(p.kind == .lifetime) } else { Issue.record("no Purchase first") }
        if case .paid(let p)? = sink.events.last { #expect(p.price == Decimal(string: "9.99")); #expect(p.currencyCode == "USD") } else { Issue.record("no Paid last") }
        #expect(paidCounts(log) == ["ads.paid.accepted"])
        // A replay of the same id is a duplicate: nothing more is sent, and it is not a miss.
        events.purchased(lifetime)
        #expect(sink.events.count == 2)
        #expect(paidCounts(log) == ["ads.paid.accepted"])
    }

    @Test("A Monthly first payment sends Subscribe, then Paid")
    func monthlySendsPaid() {
        let defaults = makeSuite()
        defaults.set("5", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let events = sending(defaults, sink: sink, log: AdUsageLog())
        events.purchased(fact(.monthly, id: 5))
        #expect(sink.events.map(\.usageName) == ["subscribed", "paid"])
    }

    @Test("A payment that is not the marker's sends no Paid and counts notFirst")
    func notFirstSendsNoPaid() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        events.purchased(fact(.lifetime, id: 2))
        #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])
        #expect(paidCounts(log) == ["ads.paid.notFirst"])
    }

    @Test("A person who paid before the update (preUpdate) never sends Paid")
    func preUpdateSendsNoPaid() {
        let defaults = makeSuite()
        defaults.set(FirstPayment.preUpdate, forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        sending(defaults, sink: sink, log: log).purchased(fact(.lifetime, id: 3))
        #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])
        #expect(paidCounts(log) == ["ads.paid.notFirst"])
    }

    @Test("A free trial start sends no Paid and counts nothing under ads.paid")
    func trialSendsNoPaid() {
        let defaults = makeSuite()
        defaults.set("9", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        sending(defaults, sink: sink, log: log).purchased(fact(.monthly, id: 8, trial: true))
        #expect(sink.events.map(\.usageName) == ["trialStarted"])
        #expect(paidCounts(log).isEmpty)
    }

    @Test("The marker's own fact that is too old counts missed.stale, and no later payment sends Paid")
    func staleCountsMissed() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        events.purchased(fact(.lifetime, id: 1, age: AdEvents.freshness + 60))
        #expect(sink.events.isEmpty)
        #expect(paidCounts(log) == ["ads.paid.missed.stale"])
        events.purchased(fact(.lifetime, id: 2))
        #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])
    }

    @Test("A skipped fact that is not the marker's counts no miss")
    func otherSkipNotCounted() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        sending(defaults, sink: FakeAdSink(), log: log).purchased(fact(.lifetime, id: 2, age: AdEvents.freshness + 60))
        #expect(paidCounts(log).isEmpty)
    }

    @Test("A closed gate counts missed.off for the marker's fact only")
    func offCountsMissed() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        let events = makeEvents(defaults, sink: FakeAdSink(), log: log)
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: allKeys)
        events.purchased(fact(.lifetime, id: 1))
        events.purchased(fact(.lifetime, id: 2))
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
    }

    @Test("A held first payment lost to an off region counts missed.off")
    func heldThenOffCountsMissed() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        let events = makeEvents(defaults, sink: FakeAdSink(), log: log)
        events.purchased(fact(.lifetime, id: 1))   // before the launch decision: held
        events.apply(offRegion, keys: allKeys)
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
    }

    @Test("A full pending list counts missed.droppedFull for the marker's fact")
    func fullCountsMissed() {
        let defaults = makeSuite()
        defaults.set("99", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        let events = makeEvents(defaults, sink: FakeAdSink(), log: log)
        for id in 1...UInt64(AdEvents.pendingCap) { events.purchased(fact(.lifetime, id: id)) }
        events.purchased(fact(.lifetime, id: 99))
        #expect(paidCounts(log) == ["ads.paid.missed.droppedFull"])
    }

    @Test("A fact held while the storefront is unknown and lost at the late start counts missed.droppedAfterWait")
    func droppedAfterWaitCountsMissed() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        let events = makeEvents(defaults, sink: FakeAdSink(), log: log)
        events.apply(offRegion, keys: allKeys, waitingForRegion: true)
        events.purchased(fact(.lifetime, id: 1))
        events.startAfterRegionKnown(offRegion, keys: allKeys)
        #expect(paidCounts(log) == ["ads.paid.missed.droppedAfterWait"])
    }

    // MARK: - Tutorial complete

    @Test("Tutorial complete is sent once per install")
    func tutorialSentOnce() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let events = sending(defaults, sink: sink, log: AdUsageLog())
        events.tutorialCompleted()
        events.tutorialCompleted()
        #expect(sink.events == [.tutorialCompleted])
        #expect(defaults.bool(forKey: AdEvents.tutorialSentKey))
        // A new facade on the same defaults (the next launch) does not send it again.
        let again = FakeAdSink()
        sending(defaults, sink: again, log: AdUsageLog()).tutorialCompleted()
        #expect(again.events.isEmpty)
    }

    // MARK: - Sinks

    private let paidPurchase = AdPurchase(kind: .lifetime, price: Decimal(string: "9.99"), currencyCode: "USD",
                                          storeKitTransaction: nil)

    @Test("TikTok: Paid carries value and currency; tutorial complete carries none")
    func tiktokPaidProperties() {
        let hooks = AdEventsTests.TikTokHookLog()
        let log = AdUsageLog()
        let sink = TikTokAdSink(hooks: hooks.hooks, usage: log.usage)
        sink.start(keys: allKeys)
        sink.send(.paid(paidPurchase))
        sink.send(.tutorialCompleted)
        #expect(hooks.tracked.map(\.0) == ["Paid", "CompleteTutorial"])
        #expect(hooks.tracked[0].1["value"] as? String == "9.99")
        #expect(hooks.tracked[0].1["currency"] as? String == "USD")
        #expect(hooks.tracked[1].1.isEmpty)
        #expect(log.counts == ["ads.sent.tiktok.paid", "ads.sent.tiktok.tutorialCompleted"])
    }

    @Test("The event maps: Meta custom Paid, Firebase custom paid, and the tutorial standard events")
    func eventMaps() {
        #expect(AdEventMap.meta(.paid(paidPurchase)) == .paid)
        #expect(AdEventMap.meta(.tutorialCompleted) == .completedTutorial)
        #expect(AdEventMap.firebase(.paid(paidPurchase)) == .paid)
        #expect(AdEventMap.firebase(.tutorialCompleted) == .tutorialComplete)
        #expect(AdEventMap.tiktok(.paid(paidPurchase)) == "Paid")
        #expect(AdEventMap.tiktok(.tutorialCompleted) == "CompleteTutorial")
    }
}
