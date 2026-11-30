//
//  AdUsageKeysTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import Foundation
@testable import Cloudfull

/// Records what the ad code writes into the usage record, in place of `Usage`.
@MainActor
final class AdUsageLog {
    var counts: [String] = []
    var facts: [String: String] = [:]

    var usage: AdUsage {
        AdUsage(count: { [self] key in counts.append(key) },
                fact: { [self] key, value in facts[key] = value })
    }
}

/// A sink that says it is Meta's, so a test can see the `ads.sinks` and `ads.conversionWriter` facts
/// without Meta's SDK.
@MainActor
private final class StandInMetaSink: AdSink {
    func start(keys: AdKeys) {}
    func send(_ event: AdEvent) {}
    var network: AdNetwork? { .meta }
}

/// The app's own usage keys for the ad code: `ads.sent.*`, `ads.purchase.*`, `ads.state`,
/// `ads.sinks`, `ads.conversionWriter`, `ads.conversionValue`, `storefront` and
/// `subscription.inGracePeriod`; and the renewal and refund counts of `TransactionUsage`.
@Suite("AdUsageKeysTests", .serialized)
@MainActor
struct AdUsageKeysTests {

    // MARK: - Fixtures

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")
    private var noMetaKeys: AdKeys {
        var keys = allKeys
        keys.metaAppID = nil
        keys.metaClientToken = nil
        return keys
    }
    private let noKeys = AdKeys(metaAppID: nil, metaClientToken: nil, tiktokAppID: nil, tiktokAccessToken: nil,
                                hasFirebaseConfig: false)
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let closedByRegion = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)
    private let closedByGate = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
    private let purchase = AdPurchase(kind: .monthly, price: nil, currencyCode: nil, storeKitTransaction: nil)

    private func makeSuite() -> UserDefaults {
        UserDefaults(suiteName: "AdUsageKeysTests.\(UUID().uuidString)")!
    }

    private func makeEvents(_ log: AdUsageLog, sinks: [any AdSink]? = nil,
                            conversion: FakeConversionUpdater? = nil) -> AdEvents {
        let sinks = sinks ?? [FakeAdSink()]
        return AdEvents(defaults: makeSuite(), now: { fixedNow }, makeSinks: { _ in sinks },
                 conversionUpdater: conversion, usage: log.usage)
    }

    private func fact(id: UInt64 = 1, age: TimeInterval = 60, kind: Usage.PurchaseProduct = .lifetime,
                      purchase: Bool = true, revoked: Bool = false, family: Bool = false,
                      upgraded: Bool = false, thisInstall: Bool = true) -> AdPurchaseFact {
        AdPurchaseFact(kind: kind, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: Decimal(string: "9.99"), currencyCode: "USD", isPurchaseReason: purchase,
                       isRevoked: revoked, isFamilyShared: family, isUpgraded: upgraded,
                       isFromThisInstall: thisInstall)
    }

    // MARK: - ads.sent.<network>.<event>

    @Test("Each facade event has one fixed name, and the key is ads.sent.<network>.<event>")
    func sentKeyShape() {
        let events: [AdEvent] = [.paywallShown, .checkoutStarted(purchase), .subscribed(purchase), .lifetimePurchased(purchase)]
        #expect(events.map(\.usageName) == ["paywallShown", "checkoutStarted", "subscribed", "lifetimePurchased"])
        #expect(AdNetwork.allCases.map(\.rawValue) == ["meta", "google", "tiktok"])
        let log = AdUsageLog()
        for network in AdNetwork.allCases { for event in events { log.usage.sent(network, event) } }
        #expect(log.counts.count == 12)
        #expect(log.counts.first == "ads.sent.meta.paywallShown")
        #expect(log.counts.last == "ads.sent.tiktok.lifetimePurchased")
        #expect(log.counts.contains("ads.sent.google.subscribed"))
    }

    @Test("TikTok sink: one count per event it hands to the SDK, none before it starts or when it did not start")
    func tiktokSinkCounts() {
        let log = AdUsageLog()
        let hooks = AdEventsTests.TikTokHookLog()
        let sink = TikTokAdSink(hooks: hooks.hooks, usage: log.usage)
        #expect(sink.network == .tiktok)
        sink.send(.paywallShown)
        #expect(log.counts.isEmpty)
        #expect(!sink.hasStarted)

        sink.start(keys: allKeys)
        #expect(sink.hasStarted)
        sink.send(.paywallShown)
        sink.send(.checkoutStarted(purchase))
        sink.send(.subscribed(purchase))
        sink.send(.lifetimePurchased(purchase))
        #expect(log.counts == ["ads.sent.tiktok.paywallShown", "ads.sent.tiktok.checkoutStarted",
                               "ads.sent.tiktok.subscribed", "ads.sent.tiktok.lifetimePurchased"])
        #expect(hooks.tracked.count == 4)

        // A sink whose screenshot block is not installed does not start, so it counts nothing.
        let blocked = TikTokAdSink(hooks: TikTokHooks(initialize: { _, _ in true }, track: { _, _ in },
                                                      blockScreenshots: { false }), usage: log.usage)
        blocked.start(keys: allKeys)
        #expect(!blocked.hasStarted)
        let before = log.counts.count
        blocked.send(.paywallShown)
        #expect(log.counts.count == before)
    }

    @Test("Firebase sink: a purchase without a StoreKit transaction logs nothing, so it counts nothing")
    func firebaseSinkCountsOnlyRealCalls() {
        let log = AdUsageLog()
        let hooks = FirebaseHookLog()
        let sink = FirebaseAdSink(hooks: hooks.hooks, usage: log.usage)
        #expect(sink.network == .google)
        #expect(!sink.hasStarted)
        sink.start(keys: allKeys)
        #expect(sink.hasStarted)
        sink.send(.subscribed(purchase))          // no transaction: `logTransaction` is not called
        sink.send(.lifetimePurchased(purchase))
        #expect(log.counts.isEmpty)

        let off = FirebaseAdSink(hooks: FirebaseHookLog().hooks, usage: log.usage)
        off.start(keys: noKeys)
        #expect(!off.hasStarted)
        off.send(.subscribed(purchase))
        #expect(log.counts.isEmpty)
    }

    // MARK: - ads.purchase.<outcome>

    private func scenarioSent() -> [String] {
        let log = AdUsageLog()
        let events = makeEvents(log)
        events.apply(on, keys: allKeys)
        events.purchased(fact(id: 1))
        return log.counts
    }

    private func scenarioSkip(_ make: (AdEvents) -> Void, fact: AdPurchaseFact) -> [String] {
        let log = AdUsageLog()
        let sink = FakeAdSink()
        let events = makeEvents(log, sinks: [sink])
        events.apply(on, keys: allKeys)
        make(events)
        events.purchased(fact)
        return log.counts
    }

    @Test("A purchase that passes the rules counts sent")
    func outcomeSent() {
        #expect(scenarioSent() == ["ads.purchase.sent"])
    }

    @Test("Each reason shouldSend says no has its own outcome, and nothing is sent")
    func outcomeSkips() {
        let cases: [(AdPurchaseFact, String)] = [
            (fact(purchase: false), "notPurchase"),
            (fact(revoked: true), "revoked"),
            (fact(family: true), "familyShared"),
            (fact(upgraded: true), "upgraded"),
            (fact(thisInstall: false), "otherInstall"),
            (fact(age: AdEvents.freshness + 1), "stale"),
        ]
        for (skipped, name) in cases {
            let log = AdUsageLog()
            let sink = FakeAdSink()
            let events = makeEvents(log, sinks: [sink])
            events.apply(on, keys: allKeys)
            events.purchased(skipped)
            #expect(log.counts == ["ads.purchase.\(name)"], "\(name)")
            #expect(sink.events.isEmpty, "\(name)")
        }
        // The same id twice: the first is sent, the second is a duplicate.
        let log = AdUsageLog()
        let sink = FakeAdSink()
        let events = makeEvents(log, sinks: [sink])
        events.apply(on, keys: allKeys)
        events.purchased(fact(id: 5))
        events.purchased(fact(id: 5))
        #expect(log.counts == ["ads.purchase.sent", "ads.purchase.duplicate"])
        #expect(sink.events.count == 1)
    }

    @Test("The first failing rule names the outcome, in the order of shouldSend")
    func skipOrder() {
        let everything = fact(id: 9, age: AdEvents.freshness + 1, purchase: false, revoked: true, family: true,
                              upgraded: true, thisInstall: false)
        #expect(AdEvents.skipOutcome(everything, now: fixedNow, alreadySent: [9]) == .notPurchase)
        #expect(AdEvents.skipOutcome(fact(id: 9, revoked: true, family: true), now: fixedNow, alreadySent: [9]) == .revoked)
        #expect(AdEvents.skipOutcome(fact(id: 9, age: AdEvents.freshness + 1), now: fixedNow, alreadySent: [9]) == .stale)
        #expect(AdEvents.skipOutcome(fact(id: 9), now: fixedNow, alreadySent: [9]) == .duplicate)
        #expect(AdEvents.skipOutcome(fact(id: 9), now: fixedNow, alreadySent: []) == nil)
        // `shouldSend` is exactly "no skip outcome".
        #expect(AdEvents.shouldSend(fact(id: 9), now: fixedNow, alreadySent: []))
        #expect(!AdEvents.shouldSend(fact(id: 9), now: fixedNow, alreadySent: [9]))
    }

    private func scenarioHeldThenSent() -> [String] {
        let log = AdUsageLog()
        let events = makeEvents(log)
        events.apply(closedByRegion, keys: allKeys, waitingForRegion: true)
        for id in 1...UInt64(AdEvents.pendingCap + 1) { events.purchased(fact(id: id)) }
        events.startAfterRegionKnown(on, keys: allKeys)
        return log.counts
    }

    private func scenarioHeldThenDropped() -> [String] {
        let log = AdUsageLog()
        let events = makeEvents(log)
        events.apply(closedByRegion, keys: allKeys, waitingForRegion: true)
        events.purchased(fact(id: 1))
        events.purchased(fact(id: 2))
        events.startAfterRegionKnown(closedByRegion, keys: allKeys)
        return log.counts
    }

    private func scenarioHeldEarlyThenOff() -> [String] {
        let log = AdUsageLog()
        let events = makeEvents(log)
        events.purchased(fact(id: 1))                 // before the launch decision
        events.apply(closedByGate, keys: allKeys)     // the gate stays closed: the held one is forgotten
        events.purchased(fact(id: 2))                 // after the decision, gate closed
        return log.counts
    }

    @Test("A purchase while the storefront is unknown counts held, then its own outcome; the list is bounded")
    func outcomeHeld() {
        let counts = scenarioHeldThenSent()
        let cap = AdEvents.pendingCap
        #expect(counts.filter { $0 == "ads.purchase.held" }.count == cap)
        #expect(counts.filter { $0 == "ads.purchase.droppedFull" }.count == 1)
        #expect(counts.filter { $0 == "ads.purchase.sent" }.count == cap)
    }

    @Test("A held purchase is counted droppedAfterWait when the storefront is off-list")
    func outcomeDroppedAfterWait() {
        let counts = scenarioHeldThenDropped()
        #expect(counts == ["ads.purchase.held", "ads.purchase.held",
                           "ads.purchase.droppedAfterWait", "ads.purchase.droppedAfterWait"])
    }

    @Test("Before the launch decision a purchase counts heldEarly; with the gate closed it counts off")
    func outcomeHeldEarlyAndOff() {
        #expect(scenarioHeldEarlyThenOff() == ["ads.purchase.heldEarly", "ads.purchase.off", "ads.purchase.off"])
    }

    @Test("Every outcome in the fixed set is reachable and written as ads.purchase.<outcome>")
    func everyOutcomeReachable() {
        var seen = Set<String>()
        seen.formUnion(scenarioSent())
        seen.formUnion(scenarioHeldThenSent())
        seen.formUnion(scenarioHeldThenDropped())
        seen.formUnion(scenarioHeldEarlyThenOff())
        for (skipped, _) in [(fact(purchase: false), 0), (fact(revoked: true), 0), (fact(family: true), 0),
                             (fact(upgraded: true), 0), (fact(thisInstall: false), 0),
                             (fact(age: AdEvents.freshness + 1), 0)] {
            seen.formUnion(scenarioSkip({ _ in }, fact: skipped))
        }
        seen.formUnion(scenarioSkip({ $0.purchased(self.fact(id: 1)) }, fact: fact(id: 1)))
        #expect(seen == Set(AdPurchaseOutcome.allCases.map { "ads.purchase.\($0.rawValue)" }))
    }

    // MARK: - ads.state, ads.sinks

    @Test("ads.state follows the gate result")
    func stateTable() {
        #expect(AdEvents.state(on, keys: allKeys, waiting: false) == .on)
        #expect(AdEvents.state(closedByRegion, keys: allKeys, waiting: true) == .waiting)
        #expect(AdEvents.state(closedByGate, keys: allKeys, waiting: false) == .offGate)
        #expect(AdEvents.state(closedByRegion, keys: noKeys, waiting: false) == .offKeys)
        #expect(AdEvents.state(closedByRegion, keys: allKeys, waiting: false) == .offRegion)
        #expect(AdState.allCases.map(\.rawValue) == ["on", "waiting", "offGate", "offKeys", "offRegion"])
    }

    @Test("apply writes ads.state and ads.sinks")
    func applyWritesState() {
        for (result, keys, expected) in [(on, allKeys, "on"), (closedByRegion, allKeys, "offRegion"),
                                         (closedByRegion, noKeys, "offKeys"), (closedByGate, allKeys, "offGate")] {
            let log = AdUsageLog()
            makeEvents(log).apply(result, keys: keys)
            #expect(log.facts["ads.state"] == expected)
        }
        let log = AdUsageLog()
        makeEvents(log).apply(closedByRegion, keys: allKeys, waitingForRegion: true)
        #expect(log.facts["ads.state"] == "waiting")
        #expect(log.facts["ads.sinks"] == "none")
    }

    @Test("ads.sinks lists the sinks that started, in the order meta, google, tiktok, or none")
    func sinksFact() {
        let log = AdUsageLog()
        let tiktok = TikTokAdSink(hooks: AdEventsTests.TikTokHookLog().hooks, usage: log.usage)
        let google = FirebaseAdSink(hooks: FirebaseHookLog().hooks, usage: log.usage)
        makeEvents(log, sinks: [tiktok, google]).apply(on, keys: allKeys)
        #expect(log.facts["ads.sinks"] == "google+tiktok")

        let withMeta = AdUsageLog()
        let tiktok2 = TikTokAdSink(hooks: AdEventsTests.TikTokHookLog().hooks, usage: withMeta.usage)
        makeEvents(withMeta, sinks: [tiktok2, StandInMetaSink()]).apply(on, keys: allKeys)
        #expect(withMeta.facts["ads.sinks"] == "meta+tiktok")

        // A sink that did not start (its key is missing) is not listed.
        let partial = AdUsageLog()
        let g = FirebaseAdSink(hooks: FirebaseHookLog().hooks, usage: partial.usage)
        let t = TikTokAdSink(hooks: AdEventsTests.TikTokHookLog().hooks, usage: partial.usage)
        var keys = allKeys
        keys.tiktokAccessToken = nil
        makeEvents(partial, sinks: [g, t]).apply(on, keys: keys)
        #expect(partial.facts["ads.sinks"] == "google")

        let none = AdUsageLog()
        makeEvents(none).apply(closedByRegion, keys: allKeys)
        #expect(none.facts["ads.sinks"] == "none")
    }

    @Test("A late start moves ads.state from waiting to on, or to offRegion, and lists the sinks then")
    func lateStartState() {
        let log = AdUsageLog()
        let tiktok = TikTokAdSink(hooks: AdEventsTests.TikTokHookLog().hooks, usage: log.usage)
        let events = makeEvents(log, sinks: [tiktok])
        events.apply(closedByRegion, keys: allKeys, waitingForRegion: true)
        #expect(log.facts["ads.state"] == "waiting")
        #expect(log.facts["ads.sinks"] == "none")
        events.startAfterRegionKnown(on, keys: allKeys)
        #expect(log.facts["ads.state"] == "on")
        #expect(log.facts["ads.sinks"] == "tiktok")

        let off = AdUsageLog()
        let late = makeEvents(off)
        late.apply(closedByRegion, keys: allKeys, waitingForRegion: true)
        late.startAfterRegionKnown(closedByRegion, keys: allKeys)
        #expect(off.facts["ads.state"] == "offRegion")
        #expect(off.facts["ads.sinks"] == "none")
    }

    // MARK: - launch: ads.state offGate, storefront

    private func input(simulator: Bool = false) -> AdGateInput {
        AdGateInput(isReleaseBuild: true, isOfficialBuild: true, isSimulator: simulator, isRunningTests: false,
                    debugOverride: false, hasAnyKeys: true, appTransaction: nil, regionAllowsSDKs: false)
    }
    private let production = AppTransactionFacts(environment: .production, originalAppVersion: "1.1",
                                                 originalPurchaseDate: nil, isVerified: true)

    @MainActor final class CodeBox { var code: String? }

    @Test("A failed production condition at launch writes ads.state offGate and ads.sinks none, and reads no storefront")
    func launchOffGate() async {
        let log = AdUsageLog()
        let events = makeEvents(log)
        let box = CodeBox()
        box.code = "USA"
        await events.launch(input: input(simulator: true), keys: allKeys, appTransaction: { nil },
                            region: { .allowed }, regionChanges: { AsyncStream { $0.finish() } },
                            storefront: { box.code }, startAppleAds: {})
        #expect(log.facts["ads.state"] == "offGate")
        #expect(log.facts["ads.sinks"] == "none")
        #expect(log.facts["storefront"] == nil)
    }

    @Test("The storefront country code is written once it is known, also when the region is off")
    func launchStorefront() async {
        let production = production
        for (decision, code, state) in [(AdRegion.Decision.allowed, "USA", "on"), (.off, "DEU", "offRegion")] {
            let log = AdUsageLog()
            let events = makeEvents(log)
            await events.launch(input: input(), keys: allKeys, appTransaction: { production },
                                region: { decision }, regionChanges: { AsyncStream { $0.finish() } },
                                storefront: { code }, startAppleAds: {})
            #expect(log.facts["storefront"] == code)
            #expect(log.facts["ads.state"] == state)
        }
    }

    @Test("An unknown storefront writes no storefront fact until it is known; the late tick writes it")
    func launchStorefrontLate() async {
        let production = production
        let log = AdUsageLog()
        let events = makeEvents(log)
        let probe = RegionProbe()
        let box = CodeBox()
        let task = Task { @MainActor in
            await events.launch(input: input(), keys: allKeys, appTransaction: { production },
                                region: { probe.decision }, regionChanges: { probe.changes() },
                                storefront: { box.code }, startAppleAds: {})
        }
        for _ in 0..<2000 where !events.waitingForRegion { await Task.yield() }
        #expect(log.facts["ads.state"] == "waiting")
        #expect(log.facts["storefront"] == nil)
        box.code = "CAN"
        probe.tick(.allowed)
        await task.value
        #expect(log.facts["storefront"] == "CAN")
        #expect(log.facts["ads.state"] == "on")
    }

    // MARK: - ads.conversionWriter, ads.conversionValue

    @Test("The app writes the conversion value: writer app, and the fine value follows the stored facts")
    func conversionApp() {
        let log = AdUsageLog()
        let updater = FakeConversionUpdater()
        let events = makeEvents(log, sinks: [FakeAdSink()], conversion: updater)
        events.apply(on, keys: noMetaKeys)
        #expect(log.facts["ads.conversionWriter"] == "app")
        #expect(log.facts["ads.conversionValue"] == "0")
        events.purchased(fact(id: 1, kind: .monthly))
        #expect(log.facts["ads.conversionValue"] == "1")
        events.purchased(fact(id: 2, kind: .lifetime))
        #expect(log.facts["ads.conversionValue"] == "2")
        #expect(!updater.calls.isEmpty)
    }

    @Test("Meta writes the conversion value: writer meta; no Meta and a closed gate: writer none, no value")
    func conversionMetaAndNone() {
        let meta = AdUsageLog()
        let events = makeEvents(meta, sinks: [StandInMetaSink()], conversion: FakeConversionUpdater())
        events.apply(on, keys: allKeys)
        #expect(meta.facts["ads.conversionWriter"] == "meta")
        #expect(meta.facts["ads.conversionValue"] == "0")
        events.purchased(fact(id: 1, kind: .lifetime))
        #expect(meta.facts["ads.conversionValue"] == "2")

        let none = AdUsageLog()
        makeEvents(none, conversion: FakeConversionUpdater()).apply(closedByGate, keys: allKeys)
        #expect(none.facts["ads.conversionWriter"] == "none")
        #expect(none.facts["ads.conversionValue"] == nil)

        // No updater at all (the test host): the two facts are not written.
        let bare = AdUsageLog()
        makeEvents(bare).apply(on, keys: noMetaKeys)
        #expect(bare.facts["ads.conversionWriter"] == nil)
    }

    // MARK: - subscription.inGracePeriod

    @Test("accessState writes subscription.inGracePeriod next to autoRenew, and clears it when nil")
    func gracePeriodFact() {
        Usage.shared.accessState(.monthly, trialDaysLeft: nil, subscriptionAgeDays: 40, autoRenew: true, tier: "299",
                                 inGracePeriod: true)
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "true")
        #expect(Usage.shared.current.facts["subscription.autoRenew"] == "true")
        Usage.shared.accessState(.monthly, trialDaysLeft: nil, subscriptionAgeDays: 40, autoRenew: true, tier: "299",
                                 inGracePeriod: false)
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "false")
        // An existing call without the new argument leaves the fact cleared, like the facts beside it.
        Usage.shared.accessState(.lifetime, trialDaysLeft: nil, tier: "999")
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == nil)
        #expect(Usage.shared.current.facts["subscription.autoRenew"] == nil)
        #expect(Usage.shared.current.facts["entitlement"] == "lifetime")
    }

    @Test("adsFact and the counts reach the usage record; a fact is written again into the next session")
    func liveUsageWrites() {
        let before = Usage.shared.current.counts["ads.purchase.sent"] ?? 0
        Usage.shared.adsCount("ads.purchase.sent")
        #expect(Usage.shared.current.counts["ads.purchase.sent"] == before + 1)
        Usage.shared.adsFact("ads.state", "on")
        #expect(Usage.shared.current.facts["ads.state"] == "on")
        Usage.shared.adsFact("ads.state", "offGate")   // leaves the record as the host app expects
    }

    // MARK: - TransactionUsage: renewal and refund

    private let monthly = StoreProducts.monthly
    private let lifetime = StoreProducts.lifetime

    @Test("A monthly renewal that is not revoked is a renewal with its tier")
    func kindRenewal() {
        #expect(TransactionUsage.kind(productID: monthly, reason: .renewal, isRevoked: false) == .renewal(tier: "299"))
    }

    @Test("A purchase, a lifetime unlock and a tip are not renewals or refunds")
    func kindNone() {
        #expect(TransactionUsage.kind(productID: monthly, reason: .purchase, isRevoked: false) == nil)
        #expect(TransactionUsage.kind(productID: lifetime, reason: .purchase, isRevoked: false) == nil)
        #expect(TransactionUsage.kind(productID: lifetime, reason: .renewal, isRevoked: false) == nil)
        let tip = TipJar.productIDs[0]
        #expect(TransactionUsage.kind(productID: tip, reason: .purchase, isRevoked: false) == nil)
        #expect(TransactionUsage.kind(productID: tip, reason: .purchase, isRevoked: true) == nil)
        #expect(TransactionUsage.kind(productID: "com.example.other", reason: .renewal, isRevoked: true) == nil)
    }

    @Test("A revoked unlock transaction is a refund of its product and tier, whatever its reason")
    func kindRefund() {
        #expect(TransactionUsage.kind(productID: monthly, reason: .purchase, isRevoked: true) == .refund(product: .monthly, tier: "299"))
        #expect(TransactionUsage.kind(productID: monthly, reason: .renewal, isRevoked: true) == .refund(product: .monthly, tier: "299"))
        #expect(TransactionUsage.kind(productID: lifetime, reason: .purchase, isRevoked: true) == .refund(product: .lifetime, tier: "999"))
    }

    private final class KindLog {
        var kinds: [TransactionUsage.Kind] = []
    }

    private func counter(_ defaults: UserDefaults, _ log: KindLog) -> TransactionUsage {
        TransactionUsage(defaults: defaults, record: { log.kinds.append($0) })
    }

    @Test("The same renewal id twice counts one renewal, also in a new instance on the same defaults")
    func renewalOnce() {
        let defaults = makeSuite()
        let log = KindLog()
        counter(defaults, log).note(productID: monthly, id: 100, reason: .renewal, isRevoked: false)
        counter(defaults, log).note(productID: monthly, id: 100, reason: .renewal, isRevoked: false)
        counter(defaults, log).note(productID: monthly, id: 101, reason: .renewal, isRevoked: false)
        #expect(log.kinds == [.renewal(tier: "299"), .renewal(tier: "299")])
    }

    @Test("The same refund id twice counts one refund, also in a new instance; a refund of a renewal counts too")
    func refundOnce() {
        let defaults = makeSuite()
        let log = KindLog()
        counter(defaults, log).note(productID: lifetime, id: 200, reason: .purchase, isRevoked: true)
        counter(defaults, log).note(productID: lifetime, id: 200, reason: .purchase, isRevoked: true)
        #expect(log.kinds == [.refund(product: .lifetime, tier: "999")])
        // The renewal and the refund of the same transaction are two facts, each counted once.
        counter(defaults, log).note(productID: monthly, id: 300, reason: .renewal, isRevoked: false)
        counter(defaults, log).note(productID: monthly, id: 300, reason: .renewal, isRevoked: true)
        counter(defaults, log).note(productID: monthly, id: 300, reason: .renewal, isRevoked: true)
        #expect(log.kinds == [.refund(product: .lifetime, tier: "999"), .renewal(tier: "299"),
                              .refund(product: .monthly, tier: "299")])
    }

    @Test("A purchase, a restore of it and a tip count no renewal and no refund, and store no id")
    func purchaseRestoreTipCountNothing() {
        let defaults = makeSuite()
        let log = KindLog()
        let usage = counter(defaults, log)
        usage.note(productID: monthly, id: 1, reason: .purchase, isRevoked: false)
        usage.note(productID: lifetime, id: 2, reason: .purchase, isRevoked: false)
        usage.note(productID: monthly, id: 1, reason: .purchase, isRevoked: false)   // a restore hands it back
        usage.note(productID: TipJar.productIDs[0], id: 3, reason: .purchase, isRevoked: false)
        #expect(log.kinds.isEmpty)
        #expect(defaults.stringArray(forKey: TransactionUsage.renewalIDsKey) == nil)
        #expect(defaults.stringArray(forKey: TransactionUsage.refundIDsKey) == nil)
    }

    @Test("Each stored id list is bounded")
    func idListBounded() {
        let defaults = makeSuite()
        let log = KindLog()
        let usage = counter(defaults, log)
        for id in 1...UInt64(TransactionUsage.cap + 10) {
            usage.note(productID: monthly, id: id, reason: .renewal, isRevoked: false)
        }
        let stored = defaults.stringArray(forKey: TransactionUsage.renewalIDsKey) ?? []
        #expect(stored.count == TransactionUsage.cap)
        #expect(stored.last == String(TransactionUsage.cap + 10))
        #expect(!stored.contains("1"))
        #expect(log.kinds.count == TransactionUsage.cap + 10)
    }
}
