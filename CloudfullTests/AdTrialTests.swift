//
//  AdTrialTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Free-trial awareness of the ad code: a trial start is `trialStarted` (fine 35), never `subscribed`;
/// the first payment after a trial this install started is `subscribed` one time; every other renewal
/// sends nothing.
@Suite("AdTrialTests", .serialized)
@MainActor
struct AdTrialTests {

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
    private let on = AdGateResult(sdksMayStart: true, appleAdsMayRun: true)
    private let regionOff = AdGateResult(sdksMayStart: false, appleAdsMayRun: true)
    private let closed = AdGateResult(sdksMayStart: false, appleAdsMayRun: false)
    private func v(_ fine: Int, _ coarse: AdCoarseValue) -> AdConversionValue { AdConversionValue(fine: fine, coarse: coarse) }

    /// The facade's clock, so a test can move time forward.
    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private struct Rig {
        let events: AdEvents
        let sink: FakeAdSink
        let updater: FakeConversionUpdater
        let defaults: UserDefaults
        let log: AdUsageLog
        let clock: Clock
    }

    private let day: TimeInterval = 24 * 60 * 60

    private func makeRig(defaults existing: UserDefaults? = nil) -> Rig {
        let defaults = existing ?? UserDefaults(suiteName: "AdTrialTests.\(UUID().uuidString)")!
        // A new install: the first-payment seed rule never holds a renewal back.
        if defaults.string(forKey: FirstPayment.flowVersionKey) == nil { defaults.set("2", forKey: FirstPayment.flowVersionKey) }
        let sink = FakeAdSink()
        let updater = FakeConversionUpdater()
        let log = AdUsageLog()
        let clock = Clock(fixedNow)
        let events = AdEvents(defaults: defaults, now: { clock.now }, makeSinks: { _ in [sink] },
                              conversionUpdater: updater, usage: log.usage)
        return Rig(events: events, sink: sink, updater: updater, defaults: defaults, log: log, clock: clock)
    }

    /// The trial start of original transaction 100.
    /// The trial ends `endsIn` seconds after `fixedNow` (a week by default).
    private func trial(id: UInt64 = 1, original: UInt64 = 100, age: TimeInterval = 60,
                       endsIn: TimeInterval = 7 * 24 * 60 * 60) -> AdPurchaseFact {
        AdPurchaseFact(kind: .monthly, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: 0, currencyCode: "USD", isFreeTrial: true, originalID: original,
                       expirationDate: fixedNow.addingTimeInterval(endsIn))
    }

    /// A monthly renewal of original transaction 100: the first payment, or any later one.
    private func renewal(id: UInt64 = 2, original: UInt64 = 100, age: TimeInterval = 60,
                         revoked: Bool = false, family: Bool = false, upgraded: Bool = false,
                         thisInstall: Bool = true) -> AdPurchaseFact {
        AdPurchaseFact(kind: .monthly, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: Decimal(string: "2.99"), currencyCode: "USD", isPurchaseReason: false,
                       isRevoked: revoked, isFamilyShared: family, isUpgraded: upgraded,
                       isFromThisInstall: thisInstall, originalID: original)
    }

    /// A renewal that happened `age` seconds before the rig's clock.
    private func renewal(_ rig: Rig, id: UInt64 = 2, age: TimeInterval = 60) -> AdPurchaseFact {
        AdPurchaseFact(kind: .monthly, transactionID: id, purchaseDate: rig.clock.now.addingTimeInterval(-age),
                       price: Decimal(string: "2.99"), currencyCode: "USD", isPurchaseReason: false, originalID: 100)
    }

    private func started(_ rig: Rig, keys: AdKeys? = nil) {
        rig.events.apply(on, keys: keys ?? noMetaKeys)
        rig.events.purchased(trial())
    }

    // MARK: - A trial start

    @Test("A free trial start is trialStarted with value 0, never subscribed; it stores fine 35 and the trial id")
    func trialStartIsNotASale() {
        let rig = makeRig()
        rig.events.apply(on, keys: noMetaKeys)
        rig.events.purchased(trial())
        #expect(rig.sink.events.count == 1)
        guard case .trialStarted(let p)? = rig.sink.events.first else {
            Issue.record("Expected trialStarted, got \(rig.sink.events)")
            return
        }
        #expect(p.price == 0 && p.currencyCode == "USD" && p.kind == .monthly)
        #expect(rig.updater.calls == [v(0, .low), v(35, .low)])             // coarse stays low
        #expect(rig.defaults.integer(forKey: AdConversionWriter.factsKey) == AdFacts.trialStarted.rawValue)
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])
        #expect(rig.log.counts.contains("trial.started") && rig.log.counts.contains("ads.purchase.sent"))
    }

    @Test("A paid introductory offer is not a free trial: it stays a purchase, subscribed, fine 40")
    func paidIntroOfferStaysAPurchase() {
        let rig = makeRig()
        rig.events.apply(on, keys: noMetaKeys)
        rig.events.purchased(AdPurchaseFact(kind: .monthly, transactionID: 5, purchaseDate: fixedNow.addingTimeInterval(-60),
                                            price: Decimal(string: "0.99"), currencyCode: "USD"))   // offer.paymentMode payAsYouGo
        guard case .subscribed(let p)? = rig.sink.events.first else {
            Issue.record("Expected subscribed, got \(rig.sink.events)")
            return
        }
        #expect(p.price == Decimal(string: "0.99"))
        #expect(rig.updater.calls.last == v(40, .medium))
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == nil)
    }

    @Test("A trial start is remembered in an off region and while the storefront is unknown; a closed gate keeps it unreported, with no count and no ad fact")
    func trialStoredEverywhereThatCounts() {
        let off = makeRig()
        off.events.apply(regionOff, keys: allKeys)
        off.events.purchased(trial())
        #expect(off.sink.events.isEmpty)                                      // no SDK in an off region
        #expect(off.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])
        #expect(off.updater.calls == [v(0, .low), v(35, .low)])

        let waiting = makeRig()
        waiting.events.apply(regionOff, keys: noMetaKeys, waitingForRegion: true)
        waiting.events.purchased(trial())
        #expect(waiting.sink.events.isEmpty)
        #expect(waiting.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])
        waiting.events.startAfterRegionKnown(on, keys: noMetaKeys)
        #expect(waiting.sink.events.count == 1)                               // the late start sends it once
        if case .trialStarted? = waiting.sink.events.first {} else { Issue.record("Expected trialStarted, got \(waiting.sink.events)") }
        #expect(waiting.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])

        let shut = makeRig()
        shut.events.apply(closed, keys: allKeys)
        shut.events.purchased(trial())
        #expect(shut.sink.events.isEmpty)
        // Kept for the first-payment marker only: marked unreported, and no existing key counts.
        #expect(shut.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) == ["100"])
        #expect(shut.defaults.stringArray(forKey: AdEvents.trialUnreportedIDsKey) == ["100"])
        #expect(!shut.log.counts.contains("trial.started"))
        #expect(shut.log.counts.filter { $0.hasPrefix("trial.") }.isEmpty)
        #expect(shut.defaults.object(forKey: AdConversionWriter.factsKey) == nil)
        // A later launch with an open gate that sees the same trial reports it as before: trial.started once.
        let reopened = makeRig(defaults: shut.defaults)
        reopened.events.apply(on, keys: allKeys)
        reopened.events.purchased(trial())
        #expect(reopened.log.counts.filter { $0 == "trial.started" }.count == 1)
        #expect(reopened.defaults.stringArray(forKey: AdEvents.trialUnreportedIDsKey) == [])
    }

    // MARK: - The first payment

    @Test("The first payment after our trial sends subscribed one time with its own price; a second delivery sends nothing")
    func firstPaymentOnce() {
        let rig = makeRig()
        started(rig)
        rig.events.purchased(renewal(id: 2))
        rig.events.purchased(renewal(id: 2))                                  // delivered again
        #expect(rig.sink.events.count == 2)
        guard case .subscribed(let p)? = rig.sink.events.last else {
            Issue.record("Expected subscribed, got \(rig.sink.events)")
            return
        }
        #expect(p.price == Decimal(string: "2.99") && p.currencyCode == "USD")
        #expect(rig.updater.calls.last == v(40, .medium))
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"])
        #expect(rig.log.counts.filter { $0 == "trial.converted" }.count == 1)
        #expect(rig.log.counts.last == "ads.purchase.notFirstPaid")        // the second delivery is no longer a first payment
    }

    @Test("The next renewal of the same plan sends nothing: the first payment was already reported")
    func laterRenewalSendsNothing() {
        let rig = makeRig()
        started(rig)
        rig.events.purchased(renewal(id: 2))
        rig.events.purchased(renewal(id: 3, age: 30))
        #expect(rig.sink.events.count == 2)
        #expect(rig.log.counts.last == "ads.purchase.notFirstPaid")
    }

    @Test("A renewal of a plan that never had our trial sends nothing and counts notFirstPaid")
    func ordinaryRenewalSendsNothing() {
        let rig = makeRig()
        rig.events.apply(on, keys: noMetaKeys)
        rig.events.purchased(renewal(id: 2, original: 555))
        #expect(rig.sink.events.isEmpty)
        #expect(rig.log.counts == ["ads.purchase.notFirstPaid"])
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == nil)
    }

    @Test("A first payment that is another install's, revoked, family-shared or upgraded sends nothing")
    func firstPaymentSkips() {
        let cases: [(AdPurchaseFact, String)] = [
            (renewal(thisInstall: false), "otherInstall"),
            (renewal(revoked: true), "revoked"),
            (renewal(family: true), "familyShared"),
            (renewal(upgraded: true), "upgraded"),
        ]
        for (fact, name) in cases {
            let rig = makeRig()
            started(rig)
            rig.events.purchased(fact)
            #expect(rig.sink.events.count == 1, Comment(rawValue: name))          // only the trial start
            #expect(rig.log.counts.last == "ads.purchase.\(name)", Comment(rawValue: name))
            #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == nil, Comment(rawValue: name))
        }
    }

    @Test("The purchase date of a first payment is checked on its own: 30 days old passes, 36 days old is stale; any other purchase keeps the 24 hour rule")
    func firstPaymentFreshness() {
        let day: TimeInterval = 24 * 60 * 60
        let late = makeRig()
        started(late)
        late.events.purchased(renewal(id: 2, age: 30 * day))
        #expect(late.sink.events.count == 2)

        // This case checks the second limit alone: the renewal's own date, whatever the trial dates say
        // (the limit from the trial end is `firstPaymentAfterTrialEnd`).
        let tooLate = makeRig()
        started(tooLate)
        tooLate.events.purchased(renewal(id: 2, age: 36 * day))
        #expect(tooLate.sink.events.count == 1)
        #expect(tooLate.log.counts.last == "ads.purchase.stale")

        let stalePurchase = makeRig()
        stalePurchase.events.apply(on, keys: noMetaKeys)
        stalePurchase.events.purchased(AdPurchaseFact(kind: .monthly, transactionID: 9, purchaseDate: fixedNow.addingTimeInterval(-3 * day),
                                                      price: 3, currencyCode: "USD"))
        #expect(stalePurchase.sink.events.isEmpty)
        #expect(AdEvents.firstPaidFreshness == 35 * day && AdEvents.freshness == day)
    }

    @Test("The refresh check counts a missed first payment once, and ignores every other monthly entitlement without a count")
    func refreshFallback() {
        let rig = makeRig()
        started(rig)
        rig.events.considerFirstPaid(renewal(id: 2))
        rig.events.considerFirstPaid(renewal(id: 2))
        #expect(rig.sink.events.count == 2)
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"])

        let none = makeRig()
        none.events.apply(on, keys: noMetaKeys)
        none.events.considerFirstPaid(renewal(id: 3, original: 777))
        #expect(none.sink.events.isEmpty)
        #expect(none.log.counts.isEmpty)                                      // not even a notFirstPaid count
    }

    @Test("The id lists are bounded")
    func trialListsBounded() {
        let rig = makeRig()
        rig.events.apply(on, keys: noMetaKeys)
        for n in 1...UInt64(AdEvents.trialIDsCap + 5) { rig.events.purchased(trial(id: n, original: 1000 + n)) }
        let stored = rig.defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) ?? []
        #expect(stored.count == AdEvents.trialIDsCap)
        #expect(stored.last == String(1000 + AdEvents.trialIDsCap + 5))
    }

    // MARK: - Event names and sinks

    @Test("The event map gives StartTrial to Meta and TikTok and a custom event to Google; the usage name is fixed")
    func eventMap() {
        let p = AdPurchase(kind: .monthly, price: 0, currencyCode: "USD", storeKitTransaction: nil)
        #expect(AdEventMap.meta(.trialStarted(p)) == .startTrial)
        #expect(AdEventMap.firebase(.trialStarted(p)) == .trialStarted)
        #expect(AdEventMap.tiktok(.trialStarted(p)) == "StartTrial")
        #expect(AdEvent.trialStarted(p).usageName == "trialStarted")
        #expect(AdEventMap.meta(.subscribed(p)) == .subscribe)               // a payment is still Subscribe
    }

    @Test("TikTok gets StartTrial with value 0 and the currency, and counts it")
    func tiktokTrial() {
        let log = AdUsageLog()
        let hooks = AdEventsTests.TikTokHookLog()
        let sink = TikTokAdSink(hooks: hooks.hooks, usage: log.usage)
        sink.start(keys: allKeys)
        sink.send(.trialStarted(AdPurchase(kind: .monthly, price: 0, currencyCode: "USD", storeKitTransaction: nil)))
        #expect(hooks.tracked.map(\.0) == ["StartTrial"])
        #expect(hooks.tracked.first?.1["value"] as? String == "0")
        #expect(hooks.tracked.first?.1["currency"] as? String == "USD")
        #expect(log.counts == ["ads.sent.tiktok.trialStarted"])
    }

    @Test("Source check: Google logs a custom trial_started with no logTransaction; Meta never sends an order id")
    func sinkSources() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Cloudfull/Analytics/AdEvents.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "case (.trialStarted, _):"))
        let end = try #require(source.range(of: "case (.transaction", range: start.upperBound..<source.endIndex))
        let trialCase = source[start.upperBound..<end.lowerBound]
        #expect(trialCase.contains("trial_started"))
        #expect(!trialCase.contains("logTransaction"))
        #expect(!source.lowercased().contains("orderid") && !source.contains("fb_order_id"))
    }

    // MARK: - An ordinary renewal touches nothing (T1)

    @Test("An ordinary renewal, with no stored trial, changes no purchase outcome key and no pending list in any state")
    func ordinaryRenewalTouchesNothing() {
        let plain = renewal(id: 2, original: 555)
        // Before the launch decision, then a closed gate.
        let early = makeRig()
        early.events.considerFirstPaid(plain, countOthers: true)
        early.events.apply(closed, keys: allKeys)
        #expect(early.log.counts.isEmpty)
        // Gate closed after the decision.
        let shut = makeRig()
        shut.events.apply(closed, keys: allKeys)
        shut.events.considerFirstPaid(plain, countOthers: true)
        #expect(shut.log.counts.isEmpty)
        // During the wait: nothing held, nothing at the late start (the pending list is untouched).
        let waiting = makeRig()
        waiting.events.apply(regionOff, keys: noMetaKeys, waitingForRegion: true)
        waiting.events.considerFirstPaid(plain, countOthers: true)
        waiting.events.startAfterRegionKnown(on, keys: noMetaKeys)
        #expect(waiting.log.counts.isEmpty)
        #expect(waiting.sink.events.isEmpty)
        // Active: only notFirstPaid, and it is counted.
        let active = makeRig()
        active.events.apply(on, keys: noMetaKeys)
        active.events.considerFirstPaid(plain, countOthers: true)
        #expect(active.log.counts == ["ads.purchase.notFirstPaid"])
        #expect(active.sink.events.isEmpty)
        // The refresh check never counts.
        let refresh = makeRig()
        refresh.events.apply(on, keys: noMetaKeys)
        refresh.events.considerFirstPaid(plain)
        #expect(refresh.log.counts.isEmpty)
    }

    @Test("It does not take a pending slot: eight held purchases still fit after many ordinary renewals")
    func ordinaryRenewalTakesNoPendingSlot() {
        let rig = makeRig()
        for n in 1...UInt64(AdEvents.pendingCap + 3) { rig.events.considerFirstPaid(renewal(id: n, original: 555), countOthers: true) }
        for n in 1...UInt64(AdEvents.pendingCap) {
            rig.events.purchased(AdPurchaseFact(kind: .lifetime, transactionID: 100 + n, purchaseDate: fixedNow.addingTimeInterval(-60),
                                                price: 9, currencyCode: "USD"))
        }
        #expect(rig.log.counts.filter { $0 == "ads.purchase.heldEarly" }.count == AdEvents.pendingCap)
        #expect(!rig.log.counts.contains("ads.purchase.droppedFull"))
    }

    @Test("A first payment seen during the wait is held, counts for the app's value at once, and is sent one time at the late start")
    func firstPaymentDuringWait() {
        let stored = makeRig()                       // the trial was started by an earlier launch
        started(stored)
        let rig = makeRig(defaults: stored.defaults)
        rig.events.apply(regionOff, keys: noMetaKeys, waitingForRegion: true)
        rig.events.considerFirstPaid(renewal(id: 2), countOthers: true)
        #expect(rig.sink.events.isEmpty)
        #expect(rig.log.counts == ["ads.purchase.held"])
        #expect(rig.updater.calls.last == v(40, .medium))
        rig.events.startAfterRegionKnown(on, keys: noMetaKeys)
        #expect(rig.sink.events.count == 1)
        if case .subscribed? = rig.sink.events.first {} else { Issue.record("Expected subscribed, got \(rig.sink.events)") }
        rig.events.considerFirstPaid(renewal(id: 2), countOthers: true)       // delivered again
        #expect(rig.sink.events.count == 1)
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"])
    }

    // MARK: - Review fixes (what-if review findings 2 and 3)

    /// A paid monthly purchase (reason `.purchase`, not a trial) of original transaction 100.
    private func resubscribe(id: UInt64 = 5, age: TimeInterval = 60, from now: Date? = nil) -> AdPurchaseFact {
        AdPurchaseFact(kind: .monthly, transactionID: id, purchaseDate: (now ?? fixedNow).addingTimeInterval(-age),
                       price: Decimal(string: "2.99"), currencyCode: "USD", originalID: 100)
    }

    @Test("A cancelled trial and a new paid purchase: Subscribe goes out once, and the next renewal counts notFirstPaid")
    func resubscribeAfterCancelledTrialSendsOnce() {
        let rig = makeRig()
        started(rig)                                                   // trial, original id 100
        rig.clock.now = fixedNow.addingTimeInterval(10 * day)          // the trial ended, the user bought again
        rig.events.purchased(resubscribe(id: 5, age: 60, from: rig.clock.now))     // dated by the moved clock
        #expect(rig.sink.events.count == 2)
        rig.clock.now = fixedNow.addingTimeInterval(40 * day)          // inside trial end + 35 days
        rig.events.considerFirstPaid(renewal(rig, id: 6, age: 60), countOthers: true)
        #expect(rig.sink.events.count == 2)
        #expect(rig.log.counts.last == "ads.purchase.notFirstPaid")
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"])
    }

    @Test("A resubscribe bought during the wait is held and, when replayed, ends in the same state")
    func resubscribeHeldThenReplayed() {
        let stored = makeRig()
        started(stored)
        let rig = makeRig(defaults: stored.defaults)
        rig.events.apply(regionOff, keys: noMetaKeys, waitingForRegion: true)
        rig.events.purchased(resubscribe())
        rig.events.startAfterRegionKnown(on, keys: noMetaKeys)
        #expect(rig.sink.events.count == 1)
        rig.events.considerFirstPaid(renewal(rig, id: 6, age: 60), countOthers: true)
        #expect(rig.sink.events.count == 1)
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"])
    }

    @Test("The refresh check offers one first payment ten times during the wait: one held copy, one count, no lost purchase")
    func refreshDuringWaitHoldsOnce() {
        let stored = makeRig()
        started(stored)
        let rig = makeRig(defaults: stored.defaults)
        rig.events.apply(regionOff, keys: noMetaKeys, waitingForRegion: true)
        for _ in 0..<10 { rig.events.considerFirstPaid(renewal(id: 2)) }
        #expect(rig.log.counts.filter { $0 == "ads.purchase.held" }.count == 1)
        rig.events.purchased(AdPurchaseFact(kind: .lifetime, transactionID: 77, purchaseDate: fixedNow.addingTimeInterval(-60),
                                            price: 9, currencyCode: "USD"))
        #expect(!rig.log.counts.contains("ads.purchase.droppedFull"))
        rig.events.startAfterRegionKnown(on, keys: noMetaKeys)
        #expect(rig.sink.events.count == 2)                            // the first payment and the lifetime purchase
    }

    @Test("Before the launch decision the refresh check offers one first payment ten times: one held copy, no lost purchase, both sent after the decision")
    func refreshBeforeDecisionHoldsOnce() {
        let stored = makeRig()
        started(stored)
        let rig = makeRig(defaults: stored.defaults)            // no apply yet: the launch is not decided
        for _ in 0..<10 { rig.events.considerFirstPaid(renewal(id: 2)) }
        rig.events.purchased(AdPurchaseFact(kind: .lifetime, transactionID: 77, purchaseDate: fixedNow.addingTimeInterval(-60),
                                            price: 9, currencyCode: "USD"))
        #expect(rig.log.counts.filter { $0 == "ads.purchase.heldEarly" }.count == 2)   // one each
        #expect(!rig.log.counts.contains("ads.purchase.droppedFull"))
        rig.events.apply(on, keys: noMetaKeys)
        #expect(rig.sink.events.count == 2)
    }

    // MARK: - The 35 days run from the end of the trial (T2)

    @Test("A first payment 30 days after the trial end is sent, also after billing recovery; 36 days after is not")
    func firstPaymentAfterTrialEnd() {
        for (daysAfterEnd, sent) in [(0.0, true), (20.0, true), (30.0, true), (35.0, true), (36.0, false)] {
            let rig = makeRig()
            started(rig)                                         // the trial ends 7 days after fixedNow
            rig.clock.now = fixedNow.addingTimeInterval(7 * day + daysAfterEnd * day)
            rig.events.considerFirstPaid(renewal(rig, id: 2, age: 60), countOthers: true)   // the payment just happened
            #expect(rig.sink.events.count == (sent ? 2 : 1), Comment(rawValue: "\(daysAfterEnd) days after the end"))
            #expect((rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == ["100"]) == sent)
        }
    }

    @Test("A renewal first seen 100 days after the trial end is not sent, however recent that renewal is")
    func lateRenewalNeverConverts() {
        let rig = makeRig()
        started(rig)
        rig.clock.now = fixedNow.addingTimeInterval(7 * day + 100 * day)
        rig.events.considerFirstPaid(renewal(rig, id: 9, age: 7 * day), countOthers: true)   // the day-93 renewal
        rig.events.considerFirstPaid(renewal(rig, id: 9, age: 7 * day))                      // and through the refresh check
        #expect(rig.sink.events.count == 1)
        #expect(rig.defaults.stringArray(forKey: AdEvents.trialConvertedIDsKey) == nil)
        #expect(!rig.log.counts.contains("trial.converted"))
    }

    @Test("A trial transaction with no expiration date is taken to end 31 days after its purchase date")
    func trialWithoutExpirationDate() {
        let rig = makeRig()
        rig.events.apply(on, keys: noMetaKeys)
        rig.events.purchased(AdPurchaseFact(kind: .monthly, transactionID: 1, purchaseDate: fixedNow.addingTimeInterval(-60),
                                            price: 0, currencyCode: "USD", isFreeTrial: true, originalID: 100))
        let ends = rig.defaults.dictionary(forKey: AdEvents.trialEndDatesKey) as? [String: Double]
        #expect(ends?["100"] == fixedNow.addingTimeInterval(-60 + AdEvents.trialLengthFallback).timeIntervalSince1970)
    }

    @Test("With a Meta key and an allowed region a trial start is stored and sent to the sink, and the app makes no Apple call")
    func trialWithMetaKeyMakesNoAppleCall() {
        let rig = makeRig()
        rig.events.apply(on, keys: allKeys)
        rig.events.purchased(trial())
        #expect(rig.sink.events.count == 1)
        #expect(!rig.events.appIsWriter)
        #expect(rig.updater.calls.isEmpty)
        #expect(rig.defaults.integer(forKey: AdConversionWriter.factsKey) == AdFacts.trialStarted.rawValue)
    }
}
