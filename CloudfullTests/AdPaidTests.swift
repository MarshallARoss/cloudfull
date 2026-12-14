//
//  AdPaidTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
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

    // MARK: - The marker and the facade together

    private struct StandIn: AdTransactionFacts {
        var id: UInt64
        var originalID: UInt64
        var offerIsFreeTrial = false
        var expirationDate: Date? = nil
        var purchaseDate: Date
        var price: Decimal? = Decimal(string: "2.99")
        var currencyIdentifier: String? = "USD"
        var reason: Transaction.Reason = .renewal
        var revocationDate: Date? = nil
        var ownershipType: Transaction.OwnershipType = .purchased
        var isUpgraded = false
        var appAccountToken: UUID?
        var storeKitTransaction: Transaction? { nil }
    }

    private let mine = UUID()
    private let paidMonthly = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)
    private let trialMonthly = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)

    /// A marker that asks `events` for the trial rule, as the live app asks `AdEvents.shared`.
    private func marker(_ defaults: UserDefaults, _ events: AdEvents, _ log: AdUsageLog) -> FirstPayment {
        FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { log.counts.append($0) },
            installFact: { log.facts[$0] = $1 },
            day: { _ in 8 },
            isFirstPaidAfterTrial: { events.isFirstPaidAfterOwnTrial($0) }))
    }

    /// One delivery of a monthly renewal, in the order of the app's call sites.
    private func deliver(_ renewal: StandIn, _ payment: FirstPayment, _ events: AdEvents) {
        payment.note(renewal, kind: .monthly, tier: "t299", source: nil, localPurchase: false, installToken: mine)
        events.considerFirstPaid(AdPurchaseFact(renewal, kind: .monthly, installToken: mine))
    }

    /// The trial this install starts: a local purchase, marker first, then the facade.
    private func startTrial(_ payment: FirstPayment, _ events: AdEvents, at start: Date) {
        let trial = StandIn(id: 1, originalID: 1, offerIsFreeTrial: true, expirationDate: start.addingTimeInterval(7 * 86_400),
                            purchaseDate: start, price: 0, reason: .purchase, appAccountToken: mine)
        payment.note(trial, kind: .monthly, tier: "t299", source: .onboardingEnd, localPurchase: true, installToken: nil)
        events.purchased(AdPurchaseFact(trial, kind: .monthly, localPurchase: true))
    }

    @Test("An old Monthly payer: the renewal before the seed sets no marker; the seed gives preUpdate, K27 once, no Paid")
    func oldPayerRenewalBeforeSeed() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        let renewal = StandIn(id: 7, originalID: 6, purchaseDate: fixedNow.addingTimeInterval(-3_600), appAccountToken: mine)
        deliver(renewal, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(!log.counts.contains { $0.hasPrefix("firstPaid.") })
        defaults.set("1", forKey: FirstPayment.flowVersionKey)
        payment.seedIfNeeded(access: paidMonthly)
        payment.seedIfNeeded(access: paidMonthly)
        deliver(renewal, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
        #expect(log.counts.filter { $0.hasPrefix("firstPaid.") } == ["firstPaid.seededAtUpdate"])
        #expect(!sink.events.contains { $0.usageName == "paid" })
        #expect(paidCounts(log).isEmpty)
    }

    @Test("A trial this install started, then its first paid renewal delivered twice: marker, K25, K26 (the trial source), F5 once; Subscribe then Paid once")
    func trialRenewalSendsPaidOnce() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        payment.seedIfNeeded(access: trialMonthly)
        startTrial(payment, events, at: fixedNow.addingTimeInterval(-3_600))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        deliver(renewal, payment, events)
        deliver(renewal, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        #expect(log.counts.filter { $0.hasPrefix("firstPaid.") }
                == ["firstPaid.monthly", "firstPaid.monthly.t299", "firstPaid.monthly.from.onboardingEnd"])
        #expect(log.facts["daysToFirst.paid"] == "8")
        #expect(sink.events.map(\.usageName) == ["trialStarted", "subscribed", "paid"])
        #expect(paidCounts(log) == ["ads.paid.accepted"])
    }

    @Test("The marker's renewal that the facade no longer takes (opened more than 35 days after the trial) counts missed.otherSkip once over three foregrounds")
    func missedOtherSkipCountedOnce() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let start = fixedNow
        let log = AdUsageLog()
        let first = sending(defaults, sink: FakeAdSink(), log: log)
        let payment = marker(defaults, first, log)
        payment.seedIfNeeded(access: trialMonthly)
        startTrial(payment, first, at: start)
        // The renewal sets the marker, then the process dies before the facade sees it.
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: start.addingTimeInterval(7 * 86_400), appAccountToken: mine)
        payment.note(renewal, kind: .monthly, tier: "t299", source: nil, localPurchase: false, installToken: mine)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        // The next launch is 36 days after the trial ended.
        let late = start.addingTimeInterval((7 + 36) * 86_400)
        let sink = FakeAdSink()
        let later = AdEvents(defaults: defaults, now: { late }, makeSinks: { _ in [sink] }, usage: log.usage)
        later.apply(on, keys: allKeys)
        for _ in 0..<3 { later.considerFirstPaid(AdPurchaseFact(renewal, kind: .monthly, installToken: mine)) }
        #expect(sink.events.isEmpty)
        #expect(paidCounts(log) == ["ads.paid.missed.otherSkip"])
    }

    @Test("A closed gate counts missed.off once over three foregrounds, and no otherSkip later")
    func gateClosedCountedOnce() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let log = AdUsageLog()
        let open = sending(defaults, sink: FakeAdSink(), log: log)
        let payment = marker(defaults, open, log)
        payment.seedIfNeeded(access: trialMonthly)
        startTrial(payment, open, at: fixedNow.addingTimeInterval(-3_600))
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        payment.note(renewal, kind: .monthly, tier: "t299", source: nil, localPurchase: false, installToken: mine)
        // This launch the gate is closed; the launch check offers the renewal at every foreground.
        let closed = makeEvents(defaults, sink: FakeAdSink(), log: log)
        closed.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: allKeys)
        let convertedBefore = log.counts.filter { $0 == "trial.converted" }.count
        for _ in 0..<3 { closed.considerFirstPaid(AdPurchaseFact(renewal, kind: .monthly, installToken: mine)) }
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
        // The miss marks the trial as used (storage only): trial.converted does not count.
        #expect(log.counts.filter { $0 == "trial.converted" }.count == convertedBefore)
        #expect(defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["1"])
        // Much later the facade no longer takes the renewal: the miss is already counted.
        let late = fixedNow.addingTimeInterval(60 * 86_400)
        let after = AdEvents(defaults: defaults, now: { late }, makeSinks: { _ in [] }, usage: log.usage)
        after.apply(on, keys: allKeys)
        after.considerFirstPaid(AdPurchaseFact(renewal, kind: .monthly, installToken: mine))
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
    }

    @Test("A trial started with the gate closed is kept: its renewal sets the marker and counts missed.off; a gate open later sends nothing")
    func closedGateKeepsTrial() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let log = AdUsageLog()
        let closed = makeEvents(defaults, sink: FakeAdSink(), log: log)
        closed.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: allKeys)
        let payment = marker(defaults, closed, log)
        payment.seedIfNeeded(access: trialMonthly)
        startTrial(payment, closed, at: fixedNow.addingTimeInterval(-3_600))
        #expect(defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["1"])
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        deliver(renewal, payment, closed)
        deliver(renewal, payment, closed)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        #expect(log.counts.filter { $0 == "firstPaid.monthly" }.count == 1)
        #expect(log.facts["daysToFirst.paid"] == "8")
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
        #expect(!log.counts.contains("trial.started") && !log.counts.contains("trial.converted"))
        // The next launch, within 35 days, has an open gate: the launch scan sends nothing.
        let sink = FakeAdSink()
        let open = sending(defaults, sink: sink, log: log)
        deliver(renewal, marker(defaults, open, log), open)
        #expect(sink.events.isEmpty)
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
        #expect(!log.counts.contains("trial.started") && !log.counts.contains("trial.converted"))
    }

    @Test("A renewal held back by the seed rule is not used up: after the seed the next refresh sends Subscribe and Paid")
    func seedWaitKeepsRenewal() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.flowVersionKey)   // an old install, in a live trial at the update
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        startTrial(payment, events, at: fixedNow.addingTimeInterval(-3_600))
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        deliver(renewal, payment, events)   // the first refresh: the seed has not run yet
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(sink.events.map(\.usageName) == ["trialStarted"])
        #expect(defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == nil)
        #expect(!(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) ?? []).contains("2"))
        payment.seedIfNeeded(access: trialMonthly)   // apply() at the end of that refresh
        deliver(renewal, payment, events)            // the next refresh decides
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        #expect(sink.events.map(\.usageName) == ["trialStarted", "subscribed", "paid"])
        #expect(paidCounts(log) == ["ads.paid.accepted"])
    }

    @Test("A Lifetime first payment with the gate closed counts missed.off once over three deliveries")
    func lifetimeOffCountedOnce() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let log = AdUsageLog()
        let events = makeEvents(defaults, sink: FakeAdSink(), log: log)
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: allKeys)
        for _ in 0..<3 { events.purchased(fact(.lifetime, id: 1)) }
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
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

    @Test("TikTok: Paid and tutorial complete carry no value and no currency; Subscribe keeps its value")
    func tiktokPaidProperties() {
        let hooks = AdEventsTests.TikTokHookLog()
        let log = AdUsageLog()
        let sink = TikTokAdSink(hooks: hooks.hooks, usage: log.usage)
        sink.start(keys: allKeys)
        sink.send(.paid(paidPurchase))
        sink.send(.tutorialCompleted)
        sink.send(.lifetimePurchased(paidPurchase))
        #expect(hooks.tracked.map(\.0).prefix(2) == ["Paid", "CompleteTutorial"])
        #expect(hooks.tracked[0].1.isEmpty)
        #expect(hooks.tracked[1].1.isEmpty)
        #expect(hooks.tracked[2].1["value"] as? String == "9.99")
        #expect(hooks.tracked[2].1["currency"] as? String == "USD")
        #expect(log.counts.prefix(2) == ["ads.sent.tiktok.paid", "ads.sent.tiktok.tutorialCompleted"])
    }

    @Test("Paid adds no step to the conversion value: after Subscribe or Purchase the value stays 40 or 50")
    func paidKeepsConversionValue() {
        let monthly = AdPurchase(kind: .monthly, price: Decimal(string: "2.99"), currencyCode: "USD", storeKitTransaction: nil)
        let subscribed = AdConversionSchema.fact(for: .subscribed(monthly))
        let bought = AdConversionSchema.fact(for: .lifetimePurchased(paidPurchase))
        #expect(subscribed.union(AdConversionSchema.fact(for: .paid(monthly))) == subscribed)
        #expect(bought.union(AdConversionSchema.fact(for: .paid(paidPurchase))) == bought)
        #expect(AdConversionSchema.value(for: subscribed.union(AdConversionSchema.fact(for: .paid(monthly))))
                == AdConversionSchema.value(for: subscribed))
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
