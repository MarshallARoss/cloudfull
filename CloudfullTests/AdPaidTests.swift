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
/// Removes the throwaway defaults suites of one test when the test's suite value goes away.
final class DefaultsSuiteCleanup: @unchecked Sendable {
    private var names: [String] = []
    func make(_ prefix: String) -> UserDefaults {
        let name = "\(prefix).\(UUID().uuidString)"
        names.append(name)
        return UserDefaults(suiteName: name)!
    }
    deinit { for name in names { UserDefaults.standard.removePersistentDomain(forName: name) } }
}

@Suite("AdPaidTests", .serialized)
@MainActor
struct AdPaidTests {

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let offRegion = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)

    private let suites = DefaultsSuiteCleanup()

    private func makeSuite() -> UserDefaults { suites.make("AdPaidTests") }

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

    @Test("The 29.99 and 59.99 unlocks send their own price in USD, as a lifetime purchase", arguments: ["29.99", "59.99"])
    func biggerUnlocksSendTheirPrice(amount: String) {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        let sink = FakeAdSink()
        let events = sending(defaults, sink: sink, log: AdUsageLog())
        var sale = fact(.lifetime, id: 1)
        sale.price = Decimal(string: amount)
        events.purchased(sale)
        #expect(sink.events.count == 2)
        for event in sink.events {
            switch event {
            case .lifetimePurchased(let p), .paid(let p):
                #expect(p.price == Decimal(string: amount))
                #expect(p.currencyCode == "USD")
            default:
                Issue.record("unexpected event \(event.usageName)")
            }
        }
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

    /// The first-payment marker on the same defaults. `events` is the facade it runs next to (the marker
    /// never asks it anything).
    private func marker(_ defaults: UserDefaults, _ events: AdEvents, _ log: AdUsageLog,
                        history: FirstPayment.PaidHistory? = nil) -> FirstPayment {
        FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { log.counts.append($0) },
            installFact: { log.facts[$0] = $1 },
            day: { _ in 8 }), history: history)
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
        // As on main: a miss does not mark the trial converted.
        #expect(log.counts.filter { $0 == "trial.converted" }.count == convertedBefore)
        #expect(defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == nil)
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
        // The marker keeps the trial in its own list; the facade's list stays as on main (empty).
        #expect(defaults.stringArray(forKey: FirstPayment.trialEndsKey)?.count == 1)
        #expect(defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == nil)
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

    @Test("Parity (b): with the seed unchecked, Subscribe goes out at once as on main; the marker is set at the next refresh after the seed; no Paid, missed.otherSkip once")
    func seedUncheckedSendsSubscribeAtOnce() {
        let defaults = makeSuite()
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        startTrial(payment, events, at: fixedNow.addingTimeInterval(-3_600))
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        deliver(renewal, payment, events)   // the seed is not checked yet: only the marker waits
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(sink.events.map(\.usageName) == ["trialStarted", "subscribed"])
        #expect(log.counts.filter { $0 == "trial.converted" }.count == 1)
        #expect(log.counts.filter { $0 == "ads.purchase.sent" }.count == 2)
        #expect(paidCounts(log).isEmpty)
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        payment.seedIfNeeded(access: trialMonthly)
        deliver(renewal, payment, events)   // the next refresh
        deliver(renewal, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        #expect(log.counts.filter { $0 == "firstPaid.monthly" }.count == 1)
        #expect(sink.events.map(\.usageName) == ["trialStarted", "subscribed"])
        #expect(log.counts.filter { $0 == "trial.converted" }.count == 1)
        #expect(log.counts.filter { $0 == "ads.purchase.sent" }.count == 2)
        #expect(paidCounts(log) == ["ads.paid.missed.otherSkip"])
    }

    @Test("Parity (a): gate closed at the first paid renewal, open at the next scan within 35 days: Subscribe once as on main, no Paid, missed.off once")
    func closedThenOpenSendsSubscribeOnly() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let log = AdUsageLog()
        let first = sending(defaults, sink: FakeAdSink(), log: log)
        let payment = marker(defaults, first, log)
        startTrial(payment, first, at: fixedNow.addingTimeInterval(-3_600))
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine)
        let closed = makeEvents(defaults, sink: FakeAdSink(), log: log)
        closed.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: allKeys)
        deliver(renewal, payment, closed)
        deliver(renewal, payment, closed)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        let converted = log.counts.filter { $0 == "trial.converted" }.count
        let sent = log.counts.filter { $0 == "ads.purchase.sent" }.count
        let sink = FakeAdSink()
        let open = sending(defaults, sink: sink, log: log)
        deliver(renewal, payment, open)
        deliver(renewal, payment, open)
        #expect(sink.events.map(\.usageName) == ["subscribed"])
        #expect(log.counts.filter { $0 == "trial.converted" }.count == converted + 1)
        #expect(log.counts.filter { $0 == "ads.purchase.sent" }.count == sent + 1)
        #expect(paidCounts(log) == ["ads.paid.missed.off"])
    }

    /// One run of the parity list through a fresh facade; returns the non-`Paid` events and the
    /// existing usage keys (`ads.purchase.*`, `ads.sent.*`, `trial.*`).
    private func parityRun(_ setUp: (UserDefaults) -> Void) -> ([String], [String]) {
        let defaults = makeSuite()
        setUp(defaults)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        // 1. An open-gate trial start.
        startTrial(payment, events, at: fixedNow.addingTimeInterval(-3_600))
        // 2. Its first paid renewal (the launch scan).
        deliver(StandIn(id: 2, originalID: 1, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine),
                payment, events)
        // 3. A Monthly purchase with no trial.
        let monthly = StandIn(id: 10, originalID: 10, purchaseDate: fixedNow.addingTimeInterval(-60), reason: .purchase,
                              appAccountToken: mine)
        payment.note(monthly, kind: .monthly, tier: "t299", source: .keep, localPurchase: true, installToken: nil)
        events.purchased(AdPurchaseFact(monthly, kind: .monthly, localPurchase: true))
        // 4. A Lifetime purchase, 5. delivered again, 6. a stale Lifetime transaction.
        let lifetime = fact(.lifetime, id: 20)
        events.purchased(lifetime)
        events.purchased(lifetime)
        events.purchased(fact(.lifetime, id: 21, age: AdEvents.freshness + 60))
        let existing = log.counts.filter { $0.hasPrefix("ads.purchase.") || $0.hasPrefix("ads.sent.") || $0.hasPrefix("trial.") }
        return (sink.events.map(\.usageName).filter { $0 != "paid" }, existing)
    }

    @Test("Parity table: the existing events and keys are the same as on main for every marker state")
    func parityWithMain() {
        // Written by hand from main's `purchased` / `considerFirstPaid` (a11af0d).
        let mainEvents = ["trialStarted", "subscribed", "subscribed", "lifetimePurchased"]
        let mainCounts = ["trial.started", "ads.purchase.sent",      // 1
                          "trial.converted", "ads.purchase.sent",    // 2
                          "ads.purchase.sent",                       // 3
                          "ads.purchase.sent",                       // 4
                          "ads.purchase.duplicate",                  // 5
                          "ads.purchase.stale"]                      // 6
        let states: [(String, (UserDefaults) -> Void)] = [
            ("new install", { $0.set("2", forKey: FirstPayment.flowVersionKey) }),
            ("seed not checked", { _ in }),
            ("old payer", { $0.set(FirstPayment.preUpdate, forKey: FirstPayment.markerKey) }),
            ("marker on the renewal", { $0.set("2", forKey: FirstPayment.markerKey) }),
            ("marker on the stale one", { $0.set("21", forKey: FirstPayment.markerKey) }),
        ]
        for (name, setUp) in states {
            let (events, counts) = parityRun(setUp)
            #expect(events == mainEvents, "\(name)")
            #expect(counts == mainCounts, "\(name)")
        }
    }

    // MARK: - The seed reads the paid history (old installs)

    /// A local purchase in the app's call order: marker first, then the facade.
    private func buyNow(_ id: UInt64, _ kind: Usage.PurchaseProduct, _ payment: FirstPayment, _ events: AdEvents) {
        let t = StandIn(id: id, originalID: id, purchaseDate: fixedNow.addingTimeInterval(-60), reason: .purchase)
        payment.note(t, kind: kind, tier: nil, source: .settings, localPurchase: true, installToken: nil)
        events.purchased(AdPurchaseFact(t, kind: kind, localPurchase: true))
    }

    @Test("A lapsed old Monthly payer (no access at the update) who subscribes again: preUpdate, K27 once, no K25, no Paid")
    func lapsedPayerNeverSendsPaid() async {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.flowVersionKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log, history: { _ in [5] })
        payment.seedIfNeeded(access: .locked)
        #expect(!defaults.bool(forKey: FirstPayment.seedCheckedKey))   // waits for the history read
        await payment.historyRead?.value
        payment.seedIfNeeded(access: .locked)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
        buyNow(30, .monthly, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
        #expect(log.counts.filter { $0.hasPrefix("firstPaid.") } == ["firstPaid.seededAtUpdate"])
        #expect(sink.events.map(\.usageName) == ["subscribed"])
        #expect(paidCounts(log) == ["ads.paid.notFirst"])
    }

    @Test("A never-paid old install: after the history read, its first purchase gets K25 and Paid")
    func neverPaidOldInstallSendsPaid() async {
        let defaults = makeSuite()
        defaults.set("1.5", forKey: FirstPayment.flowVersionKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log, history: { _ in [] })
        payment.seedIfNeeded(access: .locked)
        await payment.historyRead?.value
        #expect(defaults.bool(forKey: FirstPayment.seedCheckedKey))
        buyNow(31, .lifetime, payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "31")
        #expect(log.counts.filter { $0.hasPrefix("firstPaid.") } == ["firstPaid.lifetime", "firstPaid.lifetime.from.settings"])
        #expect(sink.events.map(\.usageName) == ["lifetimePurchased", "paid"])
        #expect(paidCounts(log) == ["ads.paid.accepted"])
    }

    @Test("A purchase while the history read runs is held: a payer before gets preUpdate; a never-payer gets the marker with missed.otherSkip, no late Paid")
    func purchaseDuringHistoryReadIsHeld() async {
        for paidBefore in [true, false] {
            let defaults = makeSuite()
            defaults.set("1", forKey: FirstPayment.flowVersionKey)
            let sink = FakeAdSink()
            let log = AdUsageLog()
            let events = sending(defaults, sink: sink, log: log)
            let payment = marker(defaults, events, log, history: { _ in paidBefore ? [5, 32] : [32] })
            payment.seedIfNeeded(access: .locked)              // the read starts
            buyNow(32, .lifetime, payment, events)             // bought before it ends (the history holds it too)
            #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
            #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])   // Purchase as on main
            #expect(paidCounts(log).isEmpty)
            payment.seedIfNeeded(access: .lifetime)            // the access the purchase gave
            await payment.historyRead?.value
            #expect(defaults.object(forKey: FirstPayment.pendingKey) == nil)
            let firstPaid = log.counts.filter { $0.hasPrefix("firstPaid.") }
            if paidBefore {
                #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
                #expect(firstPaid == ["firstPaid.seededAtUpdate"])
                #expect(paidCounts(log).isEmpty)
            } else {
                #expect(defaults.string(forKey: FirstPayment.markerKey) == "32")
                #expect(firstPaid == ["firstPaid.lifetime", "firstPaid.lifetime.from.settings"])
                #expect(paidCounts(log) == ["ads.paid.missed.otherSkip"])
            }
            #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])   // never a late Paid
            events.purchased(AdPurchaseFact(StandIn(id: 32, originalID: 32, purchaseDate: fixedNow.addingTimeInterval(-60),
                                                    reason: .purchase), kind: .lifetime, localPurchase: true))
            #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])   // a replay is a duplicate
        }
    }

    @Test("A purchase held before the first refresh (Ask to Buy, offer code) is in the history too: alone it is not paid history; with an older payment it is")
    func heldPurchaseIsNotPaidHistory() async {
        for older in [false, true] {
            let defaults = makeSuite()
            defaults.set("1", forKey: FirstPayment.flowVersionKey)
            let sink = FakeAdSink()
            let log = AdUsageLog()
            let events = sending(defaults, sink: sink, log: log)
            let payment = marker(defaults, events, log, history: { _ in older ? [4, 40] : [40] })
            buyNow(40, .monthly, payment, events)              // the listener, before the first refresh
            payment.seedIfNeeded(access: paidMonthly)
            await payment.historyRead?.value
            let firstPaid = log.counts.filter { $0.hasPrefix("firstPaid.") }
            if older {
                #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
                #expect(firstPaid == ["firstPaid.seededAtUpdate"])
                #expect(paidCounts(log).isEmpty)
            } else {
                #expect(defaults.string(forKey: FirstPayment.markerKey) == "40")
                #expect(firstPaid == ["firstPaid.monthly", "firstPaid.monthly.from.settings"])
                #expect(paidCounts(log) == ["ads.paid.missed.otherSkip"])
            }
            #expect(sink.events.map(\.usageName) == ["subscribed"])
        }
    }

    @Test("An old-build trial: the seed copies the facade's trial into the marker's list (read-only), so its first charge is the marker")
    func seedCopiesOldBuildTrial() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.flowVersionKey)
        let end = fixedNow.addingTimeInterval(-86_400)
        defaults.set(["7"], forKey: AdEvents.trialOriginalIDsKey)
        defaults.set(["7": end.timeIntervalSince1970], forKey: AdEvents.trialEndDatesKey)
        let sink = FakeAdSink()
        let log = AdUsageLog()
        let events = sending(defaults, sink: sink, log: log)
        let payment = marker(defaults, events, log)
        payment.seedIfNeeded(access: trialMonthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(defaults.stringArray(forKey: FirstPayment.trialEndsKey) == ["7=\(end.timeIntervalSince1970)"])
        #expect(defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["7"])   // facade keys unchanged
        #expect(defaults.dictionary(forKey: AdEvents.trialEndDatesKey) as? [String: Double] == ["7": end.timeIntervalSince1970])
        deliver(StandIn(id: 8, originalID: 7, purchaseDate: fixedNow.addingTimeInterval(-60), appAccountToken: mine), payment, events)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "8")
        #expect(sink.events.map(\.usageName) == ["subscribed", "paid"])
        buyNow(9, .lifetime, payment, events)
        #expect(sink.events.map(\.usageName) == ["subscribed", "paid", "lifetimePurchased"])
    }

    @Test("The trial's first charge first seen 40 days after the trial end: marker = that renewal, K25 Monthly once, missed.otherSkip once; a later Lifetime sends no Paid")
    func lateRenewalStillTakesMarker() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let log = AdUsageLog()
        let start = fixedNow
        let first = sending(defaults, sink: FakeAdSink(), log: log)
        let payment = marker(defaults, first, log)
        startTrial(payment, first, at: start)
        let late = start.addingTimeInterval((7 + 40) * 86_400)
        let sink = FakeAdSink()
        let later = AdEvents(defaults: defaults, now: { late }, makeSinks: { _ in [sink] }, usage: log.usage)
        later.apply(on, keys: allKeys)
        let renewal = StandIn(id: 2, originalID: 1, purchaseDate: start.addingTimeInterval(7 * 86_400), appAccountToken: mine)
        deliver(renewal, payment, later)
        deliver(renewal, payment, later)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        #expect(log.counts.filter { $0 == "firstPaid.monthly" }.count == 1)
        #expect(paidCounts(log) == ["ads.paid.missed.otherSkip"])
        let lifetime = StandIn(id: 3, originalID: 3, purchaseDate: late.addingTimeInterval(-60), reason: .purchase)
        payment.note(lifetime, kind: .lifetime, tier: nil, source: .settings, localPurchase: true, installToken: nil)
        later.purchased(AdPurchaseFact(lifetime, kind: .lifetime, localPurchase: true))
        #expect(sink.events.map(\.usageName) == ["lifetimePurchased"])
        #expect(paidCounts(log) == ["ads.paid.missed.otherSkip", "ads.paid.notFirst"])
        #expect(!log.counts.contains("firstPaid.lifetime"))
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
