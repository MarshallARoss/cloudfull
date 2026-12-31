//
//  AdConversionValueTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Records the calls the app would make to Apple. The live type is never used in the test host.
final class FakeConversionUpdater: AdConversionUpdating, @unchecked Sendable {
    var calls: [AdConversionValue] = []
    /// The `lockWindow` flag of each call, in the same order as `calls`.
    var locks: [Bool] = []
    func update(_ value: AdConversionValue, lockWindow: Bool) {
        calls.append(value)
        locks.append(lockWindow)
    }
}

@Suite("AdConversionValueTests", .serialized)
@MainActor
struct AdConversionValueTests {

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

    private func makeSuite() -> (UserDefaults, String) {
        let name = "AdConversionValueTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func makeEvents(_ defaults: UserDefaults, updater: FakeConversionUpdater) -> AdEvents {
        AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [FakeAdSink()] },
                 conversionUpdater: updater)
    }

    private func goodInput() -> AdGateInput {
        AdGateInput(
            isReleaseBuild: true, isOfficialBuild: true, isSimulator: false, isRunningTests: false,
            debugOverride: false, hasAnyKeys: true,
            appTransaction: AppTransactionFacts(environment: .production, originalAppVersion: "1.1",
                                                originalPurchaseDate: nil, isVerified: true),
            regionAllowsSDKs: true
        )
    }

    private func launch(_ events: AdEvents, keys: AdKeys, region: Bool, input: AdGateInput? = nil) async {
        var base = input ?? goodInput()
        let transaction = base.appTransaction
        base.appTransaction = nil
        base.regionAllowsSDKs = false
        await events.launch(input: base, keys: keys,
                            appTransaction: { transaction },
                            region: { region ? .allowed : .off },
                            regionChanges: { AsyncStream { $0.finish() } },
                            startAppleAds: {})
    }

    private func fact(_ kind: Usage.PurchaseProduct = .lifetime, id: UInt64 = 1, age: TimeInterval = 60,
                      purchase: Bool = true, revoked: Bool = false, family: Bool = false,
                      upgraded: Bool = false, thisInstall: Bool = true) -> AdPurchaseFact {
        AdPurchaseFact(kind: kind, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: Decimal(string: "9.99"), currencyCode: "USD", isPurchaseReason: purchase,
                       isRevoked: revoked, isFamilyShared: family, isUpgraded: upgraded,
                       isFromThisInstall: thisInstall)
    }

    private let registered = AdConversionValue(fine: 0, coarse: .low)

    // MARK: - Writer choice

    @Test("Writer choice table: Meta started, no production, no Meta key, off region")
    func writerChoice() {
        let open = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
        let offRegion = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)
        let closed = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
        #expect(AdConversionWriter.appIsWriter(open, keys: allKeys) == false)
        #expect(AdConversionWriter.appIsWriter(open, keys: noMetaKeys) == true)
        #expect(AdConversionWriter.appIsWriter(offRegion, keys: allKeys) == true)
        #expect(AdConversionWriter.appIsWriter(offRegion, keys: noMetaKeys) == true)
        #expect(AdConversionWriter.appIsWriter(closed, keys: allKeys) == false)
        #expect(AdConversionWriter.appIsWriter(closed, keys: noMetaKeys) == false)
    }

    @Test("Launch: Meta starts, so the app does not write")
    func metaIsTheWriter() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: true)
        #expect(events.isSending)
        #expect(events.appIsWriter == false)
        #expect(updater.calls.isEmpty)
        events.purchased(fact(.monthly))
        #expect(updater.calls.isEmpty)
    }

    @Test("Launch: an off region in production registers once with fine 0 and coarse low")
    func offRegionRegisters() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        #expect(events.isSending == false)
        #expect(events.appIsWriter)
        #expect(updater.calls == [registered])
        #expect(updater.locks == [false])
    }

    @Test("Launch: an allowed region with no Meta key registers too")
    func noMetaKeyRegisters() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: noMetaKeys, region: true)
        #expect(events.appIsWriter)
        #expect(updater.calls == [registered])
    }

    @Test("Launch: without the production conditions nobody writes")
    func noProductionNoWrite() async {
        var simulator = goodInput()
        simulator.isSimulator = true
        var tests = goodInput()
        tests.isRunningTests = true
        var fork = goodInput()
        fork.isOfficialBuild = false
        var debug = goodInput()
        debug.isReleaseBuild = false
        var unverified = goodInput()
        unverified.appTransaction = AppTransactionFacts(environment: .sandbox, originalAppVersion: "1.1",
                                                        originalPurchaseDate: nil, isVerified: true)
        for input in [simulator, tests, fork, debug, unverified] {
            let (defaults, _) = makeSuite()
            let updater = FakeConversionUpdater()
            let events = makeEvents(defaults, updater: updater)
            await launch(events, keys: allKeys, region: false, input: input)
            #expect(events.appIsWriter == false)
            #expect(updater.calls.isEmpty)
            events.purchased(fact())
            #expect(updater.calls.isEmpty)
        }
    }

    @Test("The debug argument waives Release and AppTransaction, so the app writes in Debug")
    func debugOverrideWrites() async {
        var input = goodInput()
        input.isReleaseBuild = false
        input.debugOverride = true
        input.appTransaction = nil
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false, input: input)
        #expect(updater.calls == [registered])
    }

    @Test("The test host: an AdEvents with no updater never writes, even in an open gate")
    func noUpdaterNoWrite() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let events = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [] })
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys)
        #expect(events.appIsWriter == false)
        #expect(defaults.object(forKey: AdConversionWriter.factsKey) == nil)
    }

    // MARK: - The table

    private func v(_ fine: Int, _ coarse: AdCoarseValue) -> AdConversionValue {
        AdConversionValue(fine: fine, coarse: coarse)
    }

    @Test("Five bits: monthly bought 1, lifetime bought 2, then the three funnel bits; every event kind has a fact")
    func bits() {
        #expect(AdFacts.subscribed.rawValue == 1)
        #expect(AdFacts.lifetimePurchased.rawValue == 2)
        #expect(AdFacts.paywallShown.rawValue == 4)
        #expect(AdFacts.monthlyCheckoutStarted.rawValue == 8)
        #expect(AdFacts.lifetimeCheckoutStarted.rawValue == 16)
        #expect(AdFacts.trialStarted.rawValue == 32)
        #expect(AdFacts.knownMask == 63)
        let monthly = AdPurchase(kind: .monthly, price: nil, currencyCode: nil, storeKitTransaction: nil)
        let lifetime = AdPurchase(kind: .lifetime, price: nil, currencyCode: nil, storeKitTransaction: nil)
        #expect(AdConversionSchema.fact(for: .paywallShown) == .paywallShown)
        #expect(AdConversionSchema.fact(for: .checkoutStarted(monthly)) == .monthlyCheckoutStarted)
        #expect(AdConversionSchema.fact(for: .checkoutStarted(lifetime)) == .lifetimeCheckoutStarted)
        #expect(AdConversionSchema.fact(for: .trialStarted(monthly)) == .trialStarted)
        #expect(AdConversionSchema.fact(for: .subscribed(monthly)) == .subscribed)
        #expect(AdConversionSchema.fact(for: .lifetimePurchased(lifetime)) == .lifetimePurchased)
        // `Paid` adds no step: it maps to the bit of its own plan. The tutorial event records nothing.
        #expect(AdConversionSchema.fact(for: .paid(monthly)) == .subscribed)
        #expect(AdConversionSchema.fact(for: .paid(lifetime)) == .lifetimePurchased)
        #expect(AdConversionSchema.fact(for: .tutorialCompleted).isEmpty)
        // The two bin events of new B add no step either.
        #expect(AdConversionSchema.fact(for: .firstItemInBin).isEmpty)
        #expect(AdConversionSchema.fact(for: .firstEmptyBin).isEmpty)
    }

    @Test("No fact set, also with unknown stored bits, gives a fine value off the ladder 0, 10, 20, 30, 35, 40, 50")
    func fineValueStaysOnTheLadder() {
        let ladder: Set<Int> = [0, 10, 20, 30, 35, 40, 50]
        var seen = Set<Int>()
        for raw in 0..<256 {                       // the stored number is read through the known mask
            let facts = AdFacts(rawValue: raw & AdFacts.knownMask)
            let fine = AdConversionSchema.value(for: facts).fine
            #expect(ladder.contains(fine), Comment(rawValue: "set \(raw)"))
            seen.insert(fine)
        }
        for raw in 0..<64 { seen.insert(AdConversionSchema.value(for: AdFacts(rawValue: raw)).fine) }
        #expect(seen == ladder)                    // and every rung is reachable
    }

    @Test("The ladder: each single step gives its number, and the coarse value stays low until a plan is bought")
    func ladderSingleSteps() {
        #expect(AdConversionSchema.value(for: []) == v(0, .low))
        #expect(AdConversionSchema.value(for: [.paywallShown]) == v(10, .low))
        #expect(AdConversionSchema.value(for: [.monthlyCheckoutStarted]) == v(20, .low))
        #expect(AdConversionSchema.value(for: [.lifetimeCheckoutStarted]) == v(30, .low))
        #expect(AdConversionSchema.value(for: [.trialStarted]) == v(35, .low))                 // a trial start is low
        #expect(AdConversionSchema.value(for: [.subscribed]) == v(40, .medium))
        #expect(AdConversionSchema.value(for: [.lifetimePurchased]) == v(50, .high))
        #expect(AdConversionSchema.value(for: [.subscribed, .lifetimePurchased]) == v(50, .high))
    }

    @Test("All 64 fact sets: the fine value is the highest single step, the coarse value is the old rule")
    func allSixtyFourSets() {
        for raw in 0..<64 {
            let facts = AdFacts(rawValue: raw)
            var steps: [Int] = [0]
            if facts.contains(.paywallShown) { steps.append(10) }
            if facts.contains(.monthlyCheckoutStarted) { steps.append(20) }
            if facts.contains(.lifetimeCheckoutStarted) { steps.append(30) }
            if facts.contains(.trialStarted) { steps.append(35) }
            if facts.contains(.subscribed) { steps.append(40) }
            if facts.contains(.lifetimePurchased) { steps.append(50) }
            let coarse: AdCoarseValue = facts.contains(.lifetimePurchased) ? .high : (facts.contains(.subscribed) ? .medium : .low)
            #expect(AdConversionSchema.value(for: facts) == v(steps.max()!, coarse), Comment(rawValue: "set \(raw)"))
        }
    }

    @Test("No call locks the window: not registration, not monthly, not lifetime")
    func neverLocks() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.purchased(fact(.monthly, id: 1))
        events.purchased(fact(.lifetime, id: 2))
        #expect(updater.calls.count == 3)
        #expect(updater.locks == [false, false, false])
    }

    // MARK: - Stored state

    @Test("A later launch repeats the stored value")
    func laterLaunchRepeats() async {
        let (defaults, _) = makeSuite()
        let first = FakeConversionUpdater()
        await launch(makeEvents(defaults, updater: first), keys: allKeys, region: false)
        #expect(first.calls == [registered])

        defaults.set(3, forKey: AdConversionWriter.factsKey)
        let second = FakeConversionUpdater()
        await launch(makeEvents(defaults, updater: second), keys: allKeys, region: false)
        #expect(second.calls == [v(50, .high)])
        #expect(second.locks == [false])

        // A funnel-only set: a later launch writes its own value, never a lower one.
        defaults.set(0b11100, forKey: AdConversionWriter.factsKey)
        let third = FakeConversionUpdater()
        await launch(makeEvents(defaults, updater: third), keys: allKeys, region: false)
        #expect(third.calls == [v(30, .low)])
    }

    @Test("A stored value with unknown high bits reads only the five known bits")
    func unknownBitsIgnored() async {
        let (defaults, _) = makeSuite()
        defaults.set(0b11000000 | 1, forKey: AdConversionWriter.factsKey)
        let updater = FakeConversionUpdater()
        await launch(makeEvents(defaults, updater: updater), keys: allKeys, region: false)
        #expect(updater.calls == [v(40, .medium)])
    }

    // MARK: - Facts

    @Test("Paywall shown and purchase started are facts: each makes one call the first time and none after")
    func funnelStepsRecordOnce() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.paywallShown()
        #expect(updater.calls == [registered, v(10, .low)])
        events.paywallShown()
        events.paywallShown()
        #expect(updater.calls.count == 2)                       // the screen shows many times: one call
        events.checkoutStarted(.monthly, price: 3, currencyCode: "USD")
        #expect(updater.calls.last == v(20, .low))
        events.checkoutStarted(.monthly, price: 3, currencyCode: "USD")
        events.checkoutStarted(.lifetime, price: 9, currencyCode: "USD")
        #expect(updater.calls == [registered, v(10, .low), v(20, .low), v(30, .low)])
        #expect(updater.locks == [false, false, false, false])
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 8 | 16)
    }

    @Test("A trial start stores fine 35 / low and never the monthly bit; the first payment then raises it to 40 / medium")
    func trialThenPayment() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let writer = AdConversionWriter(defaults: defaults, updater: updater)
        let purchase = AdPurchase(kind: .monthly, price: 0, currencyCode: "USD", storeKitTransaction: nil)
        writer.record(.trialStarted(purchase))
        #expect(updater.calls == [v(35, .low)])
        #expect(writer.stored == [.trialStarted] && !writer.stored.contains(.subscribed))
        writer.record(.trialStarted(purchase))                      // a second record: no call
        writer.record(.subscribed(purchase))
        #expect(updater.calls == [v(35, .low), v(40, .medium)])
    }

    @Test("A funnel step recorded after a bigger step makes a call with the same value, never a lower one")
    func funnelAfterPurchaseNeverLowers() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.purchased(fact(.lifetime, id: 1))
        events.paywallShown()
        #expect(updater.calls == [registered, v(50, .high), v(50, .high)])
    }

    @Test("A funnel fact recorded with writeToApple false is stored and makes no call")
    func writeToAppleFalseStoresOnly() {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let writer = AdConversionWriter(defaults: defaults, updater: updater)
        let purchase = AdPurchase(kind: .monthly, price: nil, currencyCode: nil, storeKitTransaction: nil)
        writer.record(.paywallShown, writeToApple: false)
        writer.record(.checkoutStarted(purchase), writeToApple: false)
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 8)
        #expect(writer.stored == [.paywallShown, .monthlyCheckoutStarted])
        writer.record(.paywallShown, writeToApple: true)         // already stored: no call
        #expect(updater.calls.isEmpty)
    }

    @Test("Monthly bought: fine 40, coarse medium, window open. Lifetime bought: fine 50, coarse high, window open")
    func singleFacts() async {
        let cases: [(String, Usage.PurchaseProduct, AdConversionValue)] = [
            ("monthly", .monthly, v(40, .medium)),
            ("lifetime", .lifetime, v(50, .high)),
        ]
        for (name, kind, expected) in cases {
            let (defaults, _) = makeSuite()
            let updater = FakeConversionUpdater()
            let events = makeEvents(defaults, updater: updater)
            await launch(events, keys: allKeys, region: false)
            events.purchased(fact(kind, id: 1))
            #expect(updater.calls == [registered, expected], Comment(rawValue: name))
            #expect(updater.locks == [false, false], Comment(rawValue: name))
        }
    }

    @Test("The whole ladder in order: 10, 30, 40, 50 (the highest step wins), no call locks")
    func monthlyThenLifetime() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.paywallShown()
        events.checkoutStarted(.lifetime, price: 9, currencyCode: "USD")
        events.purchased(fact(.monthly, id: 1))
        events.purchased(fact(.lifetime, id: 2))
        #expect(updater.calls == [registered, v(10, .low), v(30, .low), v(40, .medium), v(50, .high)])
        #expect(updater.locks == [false, false, false, false, false])
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 16 | 1 | 2)
    }

    @Test("Order does not matter: lifetime then monthly gives 5 then 5, and no call locks")
    func lifetimeThenMonthly() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.purchased(fact(.lifetime, id: 1))
        events.purchased(fact(.monthly, id: 2))
        #expect(updater.calls == [registered, v(50, .high), v(50, .high)])
        #expect(updater.locks == [false, false, false])
    }

    @Test("Both plans, in either order, end at fine 50 / coarse high, and the app never writes a number off the ladder")
    func bothNeverWritesThree() async {
        for order in [[Usage.PurchaseProduct.monthly, .lifetime], [.lifetime, .monthly]] {
            let (defaults, _) = makeSuite()
            let updater = FakeConversionUpdater()
            let events = makeEvents(defaults, updater: updater)
            await launch(events, keys: allKeys, region: false)
            for (index, kind) in order.enumerated() { events.purchased(fact(kind, id: UInt64(index + 1))) }
            #expect(updater.calls.last == v(50, .high))
            #expect(updater.calls.allSatisfy { [0, 10, 20, 30, 35, 40, 50].contains($0.fine) })
            #expect(AdConversionSchema.value(for: [.subscribed, .lifetimePurchased]).fine == 50)
        }
    }

    @Test("A repeated fact makes no second call; the value never goes down")
    func repeatedFact() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.purchased(fact(.monthly, id: 1))
        events.paywallShown()                       // a new fact: one call, the same value
        let count = updater.calls.count
        events.paywallShown()
        events.purchased(fact(.monthly, id: 2))     // a second monthly sale: same bit
        #expect(updater.calls.count == count)
        #expect(updater.calls.last == v(40, .medium))
    }

    @Test("A restore, renewal, refund, family share, other-device and repeated transaction set no bit")
    func nonSalesSetNoBit() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: false)
        events.purchased(fact(.monthly, id: 1, purchase: false))      // restore or renewal
        events.purchased(fact(.monthly, id: 2, revoked: true))        // refund
        events.purchased(fact(.monthly, id: 3, family: true))         // family share
        events.purchased(fact(.monthly, id: 4, upgraded: true))       // upgraded
        events.purchased(fact(.monthly, id: 5, age: 3 * 24 * 3600))   // stale replay
        events.purchased(fact(.lifetime, id: 6, thisInstall: false))  // another device
        #expect(updater.calls == [registered])
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 0)

        events.purchased(fact(.lifetime, id: 8))
        #expect(updater.calls == [registered, v(50, .high)])
        events.purchased(fact(.lifetime, id: 8))                       // the same transaction again
        #expect(updater.calls.count == 2)
    }

    @Test("A purchase held before the launch decision is written after it, once")
    func heldPurchaseWrites() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        events.purchased(fact(.monthly, id: 1))
        #expect(updater.calls.isEmpty)
        await launch(events, keys: allKeys, region: false)
        #expect(updater.calls == [registered, v(40, .medium)])
    }

    @Test("With Meta as writer no call reaches Apple, but the purchase is stored")
    func metaWriterStoresFactsOnly() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: allKeys, region: true)
        events.paywallShown()
        events.checkoutStarted(.lifetime, price: 9, currencyCode: "USD")
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 16)   // the funnel is stored too, no call
        events.purchased(fact(.lifetime, id: 1))
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 16 | 2)
    }

    @Test("A value Meta wrote is not lowered when the app becomes the writer in a later launch")
    func laterAppLaunchKeepsMetaPurchase() async {
        let (defaults, _) = makeSuite()
        let metaUpdater = FakeConversionUpdater()
        let first = makeEvents(defaults, updater: metaUpdater)
        await launch(first, keys: allKeys, region: true)      // day 0: Meta writes
        first.purchased(fact(.lifetime, id: 1))

        let appUpdater = FakeConversionUpdater()
        let later = makeEvents(defaults, updater: appUpdater)
        await launch(later, keys: allKeys, region: false)     // day 1: the device region is now off
        #expect(appUpdater.calls == [v(50, .high)])            // not 0 / low
    }

    @Test("A build with no Meta key writes facts too")
    func noMetaKeyWritesFacts() async {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        await launch(events, keys: noMetaKeys, region: true)
        events.purchased(fact(.monthly, id: 1))
        #expect(updater.calls == [registered, v(40, .medium)])
    }

    // MARK: - Values the first build stored

    @Test("A stored 1, 2 or 3 (what the first build wrote) reads as 40 medium, 50 high, 50 high, and register writes that")
    func firstBuildValuesRead() {
        for (raw, expected) in [(1, v(40, .medium)), (2, v(50, .high)), (3, v(50, .high))] {
            let (defaults, _) = makeSuite()
            defaults.set(raw, forKey: AdConversionWriter.factsKey)
            let updater = FakeConversionUpdater()
            let writer = AdConversionWriter(defaults: defaults, updater: updater)
            #expect(AdConversionSchema.value(for: writer.stored) == expected, Comment(rawValue: "raw \(raw)"))
            writer.register()
            #expect(updater.calls == [expected], Comment(rawValue: "raw \(raw)"))
            #expect(updater.locks == [false])
        }
    }

    // MARK: - During the wait, with a Meta key

    private let regionOff = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)
    private let regionOn = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)

    @Test("A Meta key and a storefront that never becomes known: held funnel events and purchases are stored, and no call reaches Apple")
    func waitStoresWithoutCall() {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        events.apply(regionOff, keys: allKeys, waitingForRegion: true)
        events.paywallShown()
        events.checkoutStarted(.monthly, price: 3, currencyCode: "USD")
        events.purchased(fact(.monthly, id: 1))
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4 | 8 | 1)
    }

    @Test("Then the region turns out to be off: one Apple call with the stored value, and the replay makes none")
    func waitThenOffWritesOnce() {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        events.apply(regionOff, keys: allKeys, waitingForRegion: true)
        events.paywallShown()
        events.purchased(fact(.monthly, id: 1))
        events.startAfterRegionKnown(regionOff, keys: allKeys)
        #expect(events.appIsWriter)
        #expect(updater.calls == [v(40, .medium)])
        #expect(updater.locks == [false])
    }

    @Test("Or the region turns out to be allowed: Meta writes, the app makes no call, the facts stay stored")
    func waitThenAllowedMakesNoCall() {
        let (defaults, _) = makeSuite()
        let updater = FakeConversionUpdater()
        let events = makeEvents(defaults, updater: updater)
        events.apply(regionOff, keys: allKeys, waitingForRegion: true)
        events.checkoutStarted(.lifetime, price: 9, currencyCode: "USD")
        events.startAfterRegionKnown(regionOn, keys: allKeys)
        #expect(!events.appIsWriter)
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 16)
    }

    // MARK: - A funnel event before the launch decision

    private func earlyEvent(keys: AdKeys, decide: (AdEvents, AdKeys) -> Void) -> (FakeAdSink, FakeConversionUpdater, UserDefaults, AdEvents) {
        let (defaults, _) = makeSuite()
        let sink = FakeAdSink()
        let updater = FakeConversionUpdater()
        let events = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, conversionUpdater: updater)
        events.paywallShown()                                   // before the launch decision
        #expect(sink.events.isEmpty)
        decide(events, keys)
        return (sink, updater, defaults, events)
    }

    @Test("A paywall event before the launch decision is sent when the gate opens, and counts for the app's value")
    func earlyEventActive() {
        let (sink, updater, defaults, _) = earlyEvent(keys: noMetaKeys) { $0.apply(self.regionOn, keys: $1) }
        #expect(sink.events == [.paywallShown])
        #expect(updater.calls == [registered, v(10, .low)])
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4)
    }

    @Test("A paywall event before the launch decision is held on while the storefront is unknown, and sent at the late start")
    func earlyEventWaiting() {
        let (sink, updater, _, events) = earlyEvent(keys: noMetaKeys) { $0.apply(self.regionOff, keys: $1, waitingForRegion: true) }
        #expect(sink.events.isEmpty)
        #expect(updater.calls == [registered, v(10, .low)])     // the app's value needs no region
        events.startAfterRegionKnown(regionOn, keys: noMetaKeys)
        #expect(sink.events == [.paywallShown])
        #expect(updater.calls.count == 2)                       // the replay adds no second call
    }

    @Test("A paywall event before the launch decision is dropped when the gate is closed: nothing sent, nothing stored")
    func earlyEventGateClosed() {
        let (sink, updater, defaults, events) = earlyEvent(keys: allKeys) { $0.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: false), keys: $1) }
        #expect(sink.events.isEmpty)
        #expect(updater.calls.isEmpty)
        #expect(defaults.object(forKey: AdConversionWriter.factsKey) == nil)
        events.paywallShown()                                   // after the decision: dropped as well
        #expect(sink.events.isEmpty)
    }

    @Test("A launch whose static gate is closed stores nothing and sends nothing for an early paywall event")
    func earlyEventStaticGateClosed() async {
        let (defaults, _) = makeSuite()
        let sink = FakeAdSink()
        let updater = FakeConversionUpdater()
        let events = AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] }, conversionUpdater: updater)
        events.paywallShown()
        var simulator = goodInput()
        simulator.isSimulator = true
        await launch(events, keys: allKeys, region: true, input: simulator)
        events.paywallShown()
        #expect(sink.events.isEmpty)
        #expect(updater.calls.isEmpty)
        #expect(defaults.object(forKey: AdConversionWriter.factsKey) == nil)
    }

    @Test("A paywall event before the launch decision, region already off, with a Meta key: no sink gets it, the app writes once")
    func earlyEventRegionOffWithMetaKey() {
        let (sink, updater, defaults, _) = earlyEvent(keys: allKeys) { $0.apply(self.regionOff, keys: $1) }
        #expect(sink.events.isEmpty)                            // no SDK starts in an off region
        #expect(updater.calls == [registered, v(10, .low)])     // the app is the writer
        #expect(updater.locks == [false, false])
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4)
    }

    @Test("A paywall event before the launch decision, region allowed, with a Meta key: the sink gets it, the fact is stored, the app makes no call")
    func earlyEventAllowedWithMetaKey() {
        let (sink, updater, defaults, events) = earlyEvent(keys: allKeys) { $0.apply(self.regionOn, keys: $1) }
        #expect(sink.events == [.paywallShown])
        #expect(!events.appIsWriter)                            // Meta writes
        #expect(updater.calls.isEmpty)
        #expect(defaults.integer(forKey: AdConversionWriter.factsKey) == 4)
    }
}
