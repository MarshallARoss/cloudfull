//
//  ReferralReviewTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Holds a call until the test lets it go.
@MainActor
private final class Gate {
    private(set) var entered = 0
    private var open = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        entered += 1
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }

    /// Returns when a call is held, or after 5 seconds.
    func reached() async { await until { self.entered > 0 } }
}

@MainActor
private func until(_ condition: () -> Bool) async {
    var tries = 0
    while !condition(), tries < 1000 {
        try? await Task.sleep(for: .milliseconds(5))
        tries += 1
    }
}

private func pause() async { try? await Task.sleep(for: .milliseconds(100)) }

@MainActor
private func seconds(_ work: () async -> Void) async -> TimeInterval {
    let start = Date()
    await work()
    return Date().timeIntervalSince(start)
}

/// The cases that the review of the store found (G3C-1 to G3C-19).
@Suite("ReferralReviewTests", .serialized)
@MainActor
struct ReferralReviewTests {
    private let code = "K7MWP4XR"
    private let typo = "ABCDEFGH"

    private var newPerson: ReferralPerson { .init(access: .locked) }
    private var payer: ReferralPerson { .init(access: FakeReferralMoney.paid, everPaid: true) }
    private var lapsed: ReferralPerson { .init(access: .locked, everPaid: true) }
    private var lifetime: ReferralPerson { .init(access: .lifetime, everPaid: true) }
    private var week: ReferralPerson { .init(access: FakeReferralMoney.trial()) }
    private var weekOver: ReferralPerson { .init(access: .locked, trialExpiredUnpaid: true) }

    private func good(_ claim: ServerState.Claim) -> ClaimAnswer {
        .good(.link(URL(string: "https://apps.apple.com/redeem?ctx=offercodes&code=FAKE")!), ServerState(claim: claim))
    }

    private func sharer(_ h: ReferralHarness, _ state: ServerState) async -> ReferralStore {
        h.money.referralPerson = payer
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        h.defaults.set(0, forKey: ReferralStore.Key.seenPaid)
        h.server.state = state
        return await h.ready()
    }

    private func messagesOn(_ h: ReferralHarness) {
        h.defaults.set(true, forKey: ReferralPush.askedKey)
        h.defaults.set(true, forKey: ReferralPush.onKey)
        h.push.status = .authorized
    }

    private let offer = RewardOffer(months: 3, productId: "com.cloudfull.app.unlock.monthly.100b",
                                    offerId: "give_3_100b", jws: "a.b.c")

    private func savedAt(_ h: ReferralHarness) -> Double? {
        h.defaults.object(forKey: ReferralStore.Key.pendingSavedAt) as? Double
    }

    // MARK: G3C-1, no month that does not exist

    @Test("No waiting month: no card for waitsFree or waitsFirstPayment")
    func noCardForNothing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for status in [ReferralRewardStatus.waitsFree, .waitsFirstPayment] {
            #expect(ReferralRules.rewardCard(.init(status: status, months: 0, friends: 1, waiting: 0), paid: 1,
                                             seenPaid: 0, confirmedAt: nil, now: now) == nil, "\(status)")
        }
    }

    @Test("Price screen 15 marks the friends as seen")
    func priceScreenMarksSeen() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 2, friends: 2, status: .ready, months: 2))
        h.money.referralPerson = lapsed
        store.priceFriendPaidShown()
        #expect(h.defaults.object(forKey: ReferralStore.Key.seenPaid) as? Int == 2)
        #expect(store.priceState == .friendPaid(friends: 2, months: 2))
        #expect(store.rowCard == .ready(friends: 2, months: 2))
        h.server.state = h.sharer(paid: 2, friends: 0, status: .waitsFree, months: 0, waiting: 1)
        await store.sync()
        #expect(store.rewardCard == nil)
    }

    @Test("A confirm marks the friends as seen, so no card comes after it")
    func confirmMarksSeen() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 4, friends: 4, status: .ready, months: 3))
        h.server.rewardAnswer = .offer(offer)
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .confirmed)
        await store.background?.value
        h.server.state = h.sharer(paid: 4, friends: 0, status: .waitsFree, months: 1, waiting: 1)
        await store.sync()
        #expect(store.rewardCard == nil)
    }

    // MARK: G3C-2, nothing is claimed after "Delete my data"

    @Test("A waiting code that is being retried is not sent after the delete")
    func deleteStopsARetry() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        _ = await store.submit(text: code, source: .typed)
        h.server.failure = nil
        let gate = Gate()
        h.money.settleGate = { await gate.wait() }
        let retry = Task { await store.priceScreenAppeared() }
        await gate.reached()
        #expect(await store.forgetMe() == .done)
        gate.release()
        await retry.value
        #expect(h.server.claimCalls.count == 1, "only the call that was offline")
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
        #expect(store.pendingCode == nil)
    }

    @Test("A link that still waits for StoreKit is not claimed after the delete")
    func deleteStopsALink() async {
        let h = ReferralHarness()
        let store = await h.ready()
        let gate = Gate()
        h.money.settleGate = { await gate.wait() }
        let link = Task { await store.handle(url: h.link(code)) }
        await gate.reached()
        #expect(await store.forgetMe() == .done)
        gate.release()
        await link.value
        #expect(h.server.claimCalls.isEmpty)
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
        #expect(store.pendingCode == nil)
    }

    // MARK: G3C-3, a mistyped code keeps the good one

    @Test("A refused typed code leaves the code that waits, with its time")
    func typoKeepsTheWaitingCode() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        await store.handle(url: h.link(code))
        h.server.failure = nil
        let first = savedAt(h)
        h.now += 100
        h.server.claimAnswers[typo] = .badCode
        #expect(await store.submit(text: typo, source: .typed) == .badCode)
        #expect(store.pendingCode == code)
        #expect(savedAt(h) == first)
    }

    @Test("A typo while offline: the quiet retry drops it and sends the good code")
    func offlineTypoKeepsTheWaitingCode() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        await store.handle(url: h.link(code))
        _ = await store.submit(text: typo, source: .typed)
        h.server.failure = nil
        h.server.claimAnswers[typo] = .badCode
        await store.priceScreenAppeared()
        #expect(h.server.claimCalls.last?.code == code)
        #expect(SavedClaim.current(defaults: h.defaults)?.code == code)
        #expect(store.pendingCode == nil)
    }

    // MARK: G3C-4, the same link again keeps the first time

    @Test("The same link after a purchase does not drop the code from before it")
    func secondTapKeepsTheTime() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        let got = h.now
        await store.handle(url: h.link(code))
        h.now += 100
        h.money.referralPerson = lifetime
        h.money.firstPurchase = h.now
        h.now += 100
        await store.handle(url: h.link(code))
        #expect(store.route == nil)
        #expect(store.pendingCode == code)
        h.server.failure = nil
        await store.priceScreenAppeared()
        #expect(h.server.claimCalls.last?.savedAt == Int(got.timeIntervalSince1970))
    }

    // MARK: G3C-5, the server knows the join before StoreKit does

    @Test("Joined at Apple and not yet on the phone: the price screen keeps the code state")
    func joinedBeforeStoreKit() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollAsksServer = true
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.pollRedeem()
        #expect(store.priceState == .codeAdded)
        #expect(h.store().priceState == .codeAdded, "also after a new start")
        // The button checks again. It does not say "for new people only".
        let polls = h.money.polls
        #expect(await store.startFreeMonth(source: nil) == .opened)
        #expect(h.money.polls == polls + 1)
        #expect(h.server.claimCalls.count == 1)
        h.money.onCodeMonthStarted?()
        #expect(store.priceState == .normal, "the month started here: the friend's month can end as always")
    }

    // MARK: G3C-6, the switch off

    @Test("Switch off with messages on: no registration and nothing sent")
    func offSendsNothing() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false}"#.utf8)
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        messagesOn(h)
        let store = await h.ready()
        store.didRegisterForPush(Data([0x01, 0x02]))
        await store.background?.value
        await store.friendsSectionAppeared()
        #expect(h.push.registers == 0)
        #expect(h.server.meCalls.isEmpty)
    }

    @Test("Switch off: an off that still waits goes out")
    func offStillGoesOut() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false}"#.utf8)
        h.defaults.set(true, forKey: ReferralPush.offPendingKey)
        let store = await h.ready()
        #expect(h.server.meCalls.map(\.push) == [.init(on: false)])
        await store.activate()
        #expect(h.server.meCalls.count == 1)
    }

    // MARK: G3C-7, "off" is the last word

    @Test("An older call with the address cannot land after off")
    func offIsLast() async {
        let h = ReferralHarness()
        messagesOn(h)
        let store = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        store.didRegisterForPush(Data([0x01, 0x02]))
        await store.background?.value
        let gate = Gate()
        var first = true
        h.server.beforeAnswer = {
            guard first else { return }
            first = false
            await gate.wait()
        }
        let on = Task { await store.sync() }
        await gate.reached()
        let off = Task { await store.setPush(on: false) }
        await pause()
        gate.release()
        _ = await on.value
        await off.value
        #expect(h.server.handled.compactMap(\.push).last == .init(on: false))
    }

    @Test("The server still has the address after off: off is sent again")
    func serverKeptTheAddress() async {
        let h = ReferralHarness()
        messagesOn(h)
        let store = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        await store.setPush(on: false)
        h.server.state.push = true
        await store.sync()
        h.server.state.push = false
        await store.sync()
        #expect(h.server.meCalls.last?.push == .init(on: false))
        await store.sync()
        #expect(h.server.meCalls.last?.push == nil)
    }

    @Test("A phone that never turned messages off leaves the address of another one alone")
    func otherPhoneKeepsItsAddress() async {
        let h = ReferralHarness()
        var state = h.sharer(paid: 0, friends: 0, status: .none, months: 0)
        state.push = true
        let store = await sharer(h, state)
        await store.sync()
        #expect(h.server.meCalls.allSatisfy { $0.push == nil })
    }

    // MARK: G3C-8, people who earn nothing

    @Test("A family member and a Lifetime owner see no reward, and cannot confirm one")
    func nothingForThoseWhoEarnNothing() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        for person in [ReferralPerson(access: FakeReferralMoney.paid, isFamilyPlan: true), lifetime] {
            h.money.referralPerson = person
            #expect(store.readyMonths == nil)
            #expect(store.rowCard == nil)
            #expect(store.rewardCard == nil)
            h.server.rewardAnswer = .offer(offer)
            #expect(await store.confirm(purchase: ReferralHarness.purchase) == .notReady)
        }
        #expect(h.server.rewardCalls.isEmpty)
    }

    @Test("A sync waits for the first read of StoreKit before it names the kind")
    func syncWaitsForStoreKit() async {
        let h = ReferralHarness()
        h.money.settleGate = { h.money.referralPerson = .init(access: FakeReferralMoney.paid, isFamilyPlan: true) }
        _ = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        #expect(h.server.meCalls.first?.kind == "family")
    }

    @Test("A new kind goes to the server at once, and only a new one")
    func kindChange() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        #expect(h.server.meCalls.count == 1)
        h.money.changes.send()
        await pause()
        #expect(h.server.meCalls.count == 1)
        h.money.referralPerson = lifetime
        h.money.changes.send()
        await until { h.server.meCalls.count == 2 }
        await pause()
        #expect(h.server.meCalls.map(\.kind) == ["monthly", "lifetime"])
        _ = store
    }

    @Test("The server hears the kind before it signs a free month")
    func kindBeforeReward() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.money.referralPerson = lapsed
        h.server.rewardAnswer = .offer(offer)
        _ = await store.confirm(purchase: ReferralHarness.purchase)
        #expect(h.server.kindAtReward == ["none"])
    }

    // MARK: G3C-9, a tap on a message

    @Test("The share screen is not asked for with the switch off, or with no plan")
    func messageTapNeedsAPlan() async {
        let off = ReferralHarness()
        off.server.configData = Data(#"{"referral":false}"#.utf8)
        off.money.referralPerson = payer
        let switchedOff = await off.ready()
        #expect(switchedOff.notificationTapped(action: "friendJoined"))
        #expect(switchedOff.route == nil)
        #expect(off.count("notificationTap.friendJoined") == 1)

        let h = ReferralHarness()
        let noPlan = await h.ready()
        #expect(noPlan.notificationTapped(action: "friendJoined"))
        #expect(noPlan.route == nil)
    }

    // MARK: G3C-10, a refunded payer

    @Test("A refunded person on the price screen who taps a link reads new people only")
    func refundedPayer() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = .hadPlan
        await store.handle(url: h.link(code))
        #expect(store.route == .codeBox(code: code, hadPlan: true))
    }

    // MARK: G3C-11, the free week ended

    @Test("A redeem after the free week is not the free week's")
    func redeemAfterTheWeek() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial(renews: false))
        let store = await h.ready()
        #expect(await store.submit(text: code, source: .typed) == .savedForLater)
        h.money.referralPerson = weekOver
        #expect(await store.startFreeMonth(source: nil) == .opened)
        h.money.pollAsksServer = true
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.pollRedeem()
        #expect(store.friendState != .set)
        #expect(!store.isAddedDue)
        #expect(store.priceState == .codeAdded)
    }

    @Test("A locked person is never set for the free week")
    func lockedIsNotSet() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.defaults.set(true, forKey: ReferralStore.Key.claimInWeek)
        h.money.pollAsksServer = true
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.pollRedeem()
        #expect(!store.isAddedDue)
    }

    // MARK: G3C-12, joined by the 7 free days themselves

    @Test("Joined with no offer from Apple: the friend can still get the free month")
    func joinedByTheTrial() async {
        let h = ReferralHarness()
        h.money.referralPerson = week
        let store = await h.ready()
        let joined = ServerState.Claim(code: code, status: .joined, accepted: false)
        h.server.claimAnswer = good(joined)
        h.server.state.claim = joined
        #expect(await store.submit(text: code, source: .typed) == .added(openAppleNow: true))
        #expect(store.friendState == .added)
        #expect(store.showsCodeRow)
        #expect(!store.isAddedDue)
        h.money.pollAsksServer = true
        _ = await store.startFreeMonth(source: nil)
        await store.pollRedeem()
        #expect(!store.isAddedDue, "joined is not the offer: no screen 39")
        h.money.referralPerson = weekOver
        #expect(store.priceState == .codeAdded)
        #expect(await store.startFreeMonth(source: nil) == .opened)
    }

    // MARK: G3C-13, one friend counts one time

    @Test("The price screen does not send a code that is being sent")
    func oneClaimForTheClip() async {
        let h = ReferralHarness()
        h.inbox.save(code: code, at: h.now)
        let gate = Gate()
        h.server.beforeAnswer = { await gate.wait() }
        let store = h.store()
        let launch = Task { await store.activate() }
        await gate.reached()
        let price = Task { await store.priceScreenAppeared() }
        await pause()
        gate.release()
        await launch.value
        await price.value
        #expect(h.server.claimCalls.count == 1)
        #expect(h.count("referral.code.source.link") == 1)
    }

    @Test("Three taps on one link count one source")
    func oneSourceForThreeTaps() async {
        let h = ReferralHarness()
        let store = await h.ready()
        for _ in 0..<3 { await store.handle(url: h.link(code)) }
        #expect(h.count("referral.code.source.link") == 1)
    }

    // MARK: G3C-14, 15 seconds

    @Test("A hanging server does not hold up the reads of StoreKit")
    func pollWithAHangingServer() async {
        let h = ReferralHarness()
        h.redeemServerWait = 0.05
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollSteps = 6
        h.server.beforeAnswer = { try? await Task.sleep(for: .seconds(1)) }
        let time = await seconds { await store.pollRedeem() }
        #expect(time < 1.5)
        #expect(h.money.steps == 6)
        #expect(h.server.meCalls.count == 1, "one question at a time")
    }

    @Test("The check ends at its limit")
    func pollEndsAtTheLimit() async {
        let h = ReferralHarness()
        h.redeemLimit = 0.3
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollSleeps = 5
        let time = await seconds { await store.pollRedeem() }
        #expect(time < 2)
        #expect(!store.isRedeeming)
    }

    // MARK: G3C-15, StoreKit hangs

    @Test("A hanging AppTransaction ends as a server problem, also for delete")
    func appTransactionHangs() async {
        let h = ReferralHarness()
        h.appTransactionLimit = 0.2
        let store = await h.ready()
        h.appTxDelay = 3
        var result: ReferralCodeResult?
        var forgot: ReferralForgetResult?
        let time = await seconds {
            result = await store.submit(text: code, source: .typed)
            forgot = await store.forgetMe()
        }
        #expect(result == .busy)
        #expect(forgot == .busy)
        #expect(time < 2)
        #expect(h.server.claimCalls.isEmpty && h.server.forgetCalls.isEmpty)
    }

    @Test("A hanging store check does not hold up the switch read for ever")
    func storeCheckHangs() async {
        let h = ReferralHarness()
        h.appTransactionLimit = 0.2
        h.isTestDelay = 3
        let time = await seconds { _ = await h.ready() }
        #expect(time < 2)
        #expect(h.server.configReads.isEmpty, "the kind of store is not known: nothing is read")
    }

    // MARK: G3C-16, the code of a link is saved first

    @Test("The code of a link is saved before the switch read")
    func linkSavedFirst() async {
        let h = ReferralHarness()
        let gate = Gate()
        h.server.beforeConfig = { await gate.wait() }
        let store = h.store()
        let link = Task { await store.handle(url: h.link(code)) }
        await gate.reached()
        #expect(store.pendingCode == code)
        gate.release()
        await link.value
    }

    @Test("Switch off: a link leaves no code, and keeps one that waited before")
    func linkWithTheSwitchOff() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false}"#.utf8)
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.pendingCode == nil)
        h.defaults.set(code, forKey: ReferralStore.Key.pendingCode)
        await store.handle(url: h.link(code))
        #expect(store.pendingCode == code)
    }

    @Test("Switch off: the App Clip's code still waits, for a later switch on")
    func clipCodeWithTheSwitchOff() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false}"#.utf8)
        h.inbox.save(code: code, at: h.now)
        let store = await h.ready()
        #expect(store.pendingCode == code)
        #expect(h.server.claimCalls.isEmpty)
    }

    // MARK: G3C-17, TestFlight values in the App Store copy

    @Test("A copy with the other data set drops every value that the server made")
    func otherDataSet() async {
        let h = ReferralHarness()
        h.money.referralPerson = payer
        let test = await h.ready()
        _ = await test.shareTapped(from: .settings)
        SavedClaim.save(code: code, status: "joined", defaults: h.defaults)
        h.defaults.set(3, forKey: ReferralStore.Key.seenPaid)
        h.defaults.set("set", forKey: ReferralStore.Key.claimPhase)
        h.defaults.set("PQ4R7TWX", forKey: ReferralStore.Key.pendingCode)

        h.isTestStore = false
        h.server.state = ServerState()
        h.server.failure = .busy
        let live = h.store()
        await live.activate()
        #expect(live.ownCode == nil)
        #expect(live.serverState == ServerState())
        #expect(live.claimCode == nil)
        #expect(h.defaults.object(forKey: ReferralStore.Key.seenPaid) == nil)
        #expect(h.defaults.object(forKey: ReferralStore.Key.claimPhase) == nil)
        #expect(live.pendingCode == "PQ4R7TWX", "the person's own input stays")
        // A later failed read does not wipe what the live copy makes.
        h.defaults.set("LIVECODE", forKey: ReferralStore.Key.code)
        await live.activate()
        #expect(live.ownCode == "LIVECODE")
    }

    // MARK: G3C-18, an old claim is not a new code

    @Test("The server keeps an old joined claim: for new people only, and no source")
    func oldJoinedClaim() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = good(.init(code: code, status: .joined, accepted: true))
        #expect(await store.submit(text: typo, source: .typed) == .hadPlan)
        #expect(h.referralCounts == ["referral.paste.result.hadPlan": 1])
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
        #expect(store.pendingCode == nil)
        #expect(!store.mayAddCode)
    }

    @Test("This phone's own claim that Apple has already is not refused")
    func ownJoinedClaim() async {
        let h = ReferralHarness()
        _ = await (await h.ready()).submit(text: code, source: .typed)
        let store = h.store()
        let joined = ServerState.Claim(code: code, status: .joined, accepted: true)
        h.server.claimAnswer = good(joined)
        h.server.state.claim = joined
        #expect(await store.startFreeMonth(source: nil) == .opened)
        // Apple has the offer: StoreKit is read, and Apple's page does not open again.
        #expect(h.opened.isEmpty)
        #expect(h.money.polls == 1)
        #expect(store.priceState == .codeAdded)
        h.now += 3601
        #expect(store.priceState == .normal)
    }

    // MARK: G3C-19, lines with no test

    @Test("The App Clip's code is saved before any wait")
    func clipSavedFirst() async {
        let h = ReferralHarness()
        h.inbox.save(code: code, at: h.now)
        let gate = Gate()
        h.server.beforeConfig = { await gate.wait() }
        let store = h.store()
        let launch = Task { await store.activate() }
        await gate.reached()
        #expect(store.pendingCode == code)
        gate.release()
        await launch.value
    }

    @Test("No code is saved while a delete runs")
    func nothingSavedDuringADelete() async {
        let h = ReferralHarness()
        let store = await h.ready()
        let gate = Gate()
        h.server.beforeForget = { await gate.wait() }
        let forget = Task { await store.forgetMe() }
        await gate.reached()
        _ = await store.submit(text: code, source: .typed)
        #expect(store.pendingCode == nil)
        gate.release()
        _ = await forget.value
    }

    @Test("A typed code and a link are judged after the first read of StoreKit")
    func judgedAfterStoreKit() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.money.settleGate = { h.money.referralPerson = .init(access: .locked, everPaid: true) }
        #expect(await store.submit(text: code, source: .typed) == .hadPlan)
        #expect(h.server.claimCalls.isEmpty)

        h.money.referralPerson = newPerson
        h.money.settleGate = { h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true) }
        await store.handle(url: h.link(code))
        #expect(store.route == .alreadyHave)
    }

    @Test("A code from before the free week goes at once")
    func retryFromBeforeTheWeek() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        await store.handle(url: h.link(code))
        h.server.failure = nil
        h.money.referralPerson = week
        h.money.firstPurchase = h.now.addingTimeInterval(10)
        await store.priceScreenAppeared()
        #expect(h.server.claimCalls.count == 2)
    }

    @Test("One check after a redeem at a time")
    func onePoll() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollSleeps = 0.2
        async let first: Void = store.pollRedeem()
        async let second: Void = store.pollRedeem()
        _ = await (first, second)
        #expect(h.money.polls == 1)
    }

    @Test("A claim from before the free week, redeemed in it, is the free week's")
    func startInTheWeek() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.money.referralPerson = week
        _ = await store.startFreeMonth(source: nil)
        #expect(h.defaults.bool(forKey: ReferralStore.Key.claimInWeek))
    }

    @Test("A month that is set does not bring the code state back, and a new code clears it")
    func setInTheWeek() async {
        let h = ReferralHarness()
        h.money.referralPerson = week
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.server.state.claim = .init(code: code, status: .added, accepted: true)
        await store.sync()
        #expect(store.friendState == .set)
        h.money.referralPerson = weekOver
        #expect(store.priceState == .normal)
        h.money.referralPerson = week
        h.server.claimAnswer = good(.init(code: typo, status: .added))
        _ = await store.submit(text: typo, source: .typed)
        #expect(h.defaults.object(forKey: ReferralStore.Key.claimPhase) == nil)
    }

    @Test("A code month with the switch off sends nothing")
    func codeMonthWithTheSwitchOff() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false}"#.utf8)
        let store = await h.ready()
        h.money.onCodeMonthStarted?()
        await store.background?.value
        #expect(h.server.meCalls.isEmpty)
    }

    @Test("A new phone asks again until the server answered one time")
    func newPhoneAfterAFailure() async {
        let h = ReferralHarness()
        h.money.referralPerson = payer
        h.usage.setInstallFact(InstallKind.key, "back")
        h.server.beforeAnswer = { h.server.failure = .busy }
        let store = await h.ready()
        h.server.beforeAnswer = nil
        h.server.failure = nil
        await store.activate()
        await store.activate()
        #expect(h.server.meCalls.count == 2)
    }

    @Test("No second confirm while one runs, and none during a delete")
    func oneConfirm() async {
        let h = ReferralHarness()
        let store = await sharer(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.server.rewardAnswer = .offer(offer)
        let gate = Gate()
        h.server.beforeForget = { await gate.wait() }
        let forget = Task { await store.forgetMe() }
        await gate.reached()
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .busy)
        gate.release()
        _ = await forget.value
        #expect(h.server.rewardCalls.isEmpty)

        h.money.referralPerson = payer
        h.appTxDelay = 0.2
        async let first = store.confirm(purchase: ReferralHarness.purchase)
        await pause()
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .pending)
        _ = await first
        #expect(h.server.rewardCalls.count == 1)
    }

    @Test("A delete turns the messages off on the phone")
    func deleteTurnsMessagesOff() async {
        let h = ReferralHarness()
        messagesOn(h)
        let store = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        #expect(await store.forgetMe() == .done)
        #expect(!store.push.isOn)
        #expect(h.push.unregisters == 1)
    }

    @Test("A fork has the feature off")
    func fork() async {
        let h = ReferralHarness()
        h.isOfficialBuild = false
        let store = await h.ready()
        #expect(!store.isOn)
    }

    @Test("A code from the same moment as the first purchase is not from before it")
    func sameMoment() async {
        let h = ReferralHarness()
        h.money.referralPerson = lifetime
        h.money.firstPurchase = h.now
        h.inbox.save(code: code, at: h.now)
        _ = await h.ready()
        #expect(h.server.claimCalls.isEmpty)
    }

    @Test("At launch the phone registers again only when iOS allows it")
    func registerAgain() async {
        let h = ReferralHarness()
        messagesOn(h)
        h.push.status = .denied
        let store = await h.ready()
        #expect(h.push.registers == 0)
        h.push.status = .authorized
        await store.activate()
        #expect(h.push.registers == 1)
    }

    // MARK: Second review, R1: "Apple has it, the phone does not" ends after 1 hour

    private func joinedAtApple(_ h: ReferralHarness) async -> ReferralStore {
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.sync()
        return store
    }

    @Test("Joined and accepted with nothing in StoreKit: the normal price screen 1 hour after the first tap")
    func waitForAppleEnds() async {
        let h = ReferralHarness()
        let store = await joinedAtApple(h)
        #expect(store.priceState == .codeAdded)
        h.now += 59 * 60
        #expect(store.priceState == .codeAdded)
        // A later tap reads again and keeps the first time.
        #expect(await store.startFreeMonth(source: nil) == .opened)
        h.now += 2 * 60
        #expect(store.priceState == .normal)
        #expect(h.store().priceState == .normal, "also after a new start")
        h.now += 30 * 86400
        #expect(store.priceState == .normal)
        #expect(h.store().priceState == .normal)
    }

    @Test("Joined and accepted with no tap on this phone: the normal price screen")
    func noTapNoWait() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.sync()
        #expect(store.priceState == .normal)
    }

    // MARK: R3: StoreKit hangs

    @Test("A read of StoreKit that hangs after Apple's page ends at the limit")
    func hungPollEnds() async {
        let h = ReferralHarness()
        h.redeemLimit = 0.3
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollHangs = 4
        let time = await seconds { await store.activate() }
        #expect(time < 2)
        #expect(!store.isRedeeming)
    }

    @Test("A hanging read of the first purchase ends, and the code stays")
    func hungFirstPurchase() async {
        let h = ReferralHarness()
        h.appTransactionLimit = 0.2
        h.money.referralPerson = lifetime
        h.money.firstPurchaseHangs = 4
        let store = await h.ready()
        var result: ReferralCodeResult?
        let time = await seconds { result = await store.submit(text: code, source: .typed) }
        #expect(time < 2)
        #expect(result == .busy)
        #expect(store.pendingCode == code)
    }

    @Test("Apple said yes and the read after it hangs: the confirm is saved and ends")
    func hungAfterTheYes() async {
        let h = ReferralHarness()
        h.redeemLimit = 0.3
        let store = await sharer(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.server.rewardAnswer = .offer(offer)
        h.money.confirmHangsAfterAnswer = 4
        var result: ReferralConfirmResult?
        let time = await seconds { result = await store.confirm(purchase: ReferralHarness.purchase) }
        #expect(time < 2)
        #expect(result == .confirmed)
        #expect(!store.isConfirming)
        #expect(h.defaults.object(forKey: ReferralStore.Key.confirmedAt) != nil)
    }

    @Test("A confirm that hangs before Apple's sheet ends, and no sheet opens later")
    func hungBeforeTheSheet() async {
        let h = ReferralHarness()
        h.redeemLimit = 0.3
        let store = await sharer(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.server.rewardAnswer = .offer(offer)
        h.money.confirmHangsBeforeSheet = 1
        var result: ReferralConfirmResult?
        let time = await seconds { result = await store.confirm(purchase: ReferralHarness.purchase) }
        #expect(time < 0.9)
        #expect(result == .failed)
        #expect(!store.isConfirming)
        await until { !h.money.sheetAllowed.isEmpty }
        #expect(h.money.sheetAllowed == [false])
    }

    // MARK: R4: after a refused code the good one that waits goes out

    @Test("A typo after a code that waits: the good code is sent")
    func goodCodeAfterATypo() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .busy
        await store.handle(url: h.link(code))
        h.server.failure = nil
        h.server.claimAnswers[typo] = .badCode
        #expect(await store.submit(text: typo, source: .typed) == .badCode)
        await store.background?.value
        #expect(h.server.claimCalls.map(\.code) == [code, typo, code])
        #expect(SavedClaim.current(defaults: h.defaults)?.code == code)
        #expect(store.priceState == .codeAdded)
    }

    @Test("A refused link after a code that waits: the waiting code is sent")
    func goodCodeAfterABadLink() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .busy
        _ = await store.submit(text: code, source: .typed)
        h.server.failure = nil
        h.server.claimAnswers[typo] = .badCode
        await store.handle(url: h.link(typo))
        await store.background?.value
        #expect(SavedClaim.current(defaults: h.defaults)?.code == code)
    }

    // MARK: R5: the switch read is tried again

    @Test("A slow first launch with the price screen up: the switches are read again")
    func priceScreenReadsAgain() async {
        let h = ReferralHarness()
        h.configRetryDelays = [0.05, 0.05, 0.05]
        h.server.configFailure = .busy
        var reads = 0
        h.server.beforeConfig = {
            reads += 1
            if reads == 3 { h.server.configFailure = nil }
        }
        let store = h.store()
        await store.priceScreenAppeared()
        #expect(h.server.configReads.count == 3)
        #expect(store.isOn)
    }

    @Test("A code waits: the switches are read again, and the code is claimed")
    func waitingCodeReadsAgain() async {
        let h = ReferralHarness()
        h.configRetryDelays = [0.05, 0.05, 0.05]
        h.server.configFailure = .busy
        h.server.beforeConfig = { if h.server.configReads.count == 2 { h.server.configFailure = nil } }
        h.inbox.save(code: code, at: h.now)
        let store = await h.ready()
        await until { !h.server.claimCalls.isEmpty }
        await pause()
        #expect(h.server.claimCalls.map(\.code) == [code])
        #expect(store.priceState == .codeAdded)
    }

    @Test("The reads stop after three tries, and with no code and no price screen none comes")
    func readsStop() async {
        let h = ReferralHarness()
        h.configRetryDelays = [0.02, 0.02, 0.02]
        h.server.configFailure = .busy
        h.inbox.save(code: code, at: h.now)
        _ = await h.ready()
        await until { h.server.configReads.count >= 4 }
        await pause()
        #expect(h.server.configReads.count == 4)

        let quiet = ReferralHarness()
        quiet.configRetryDelays = [0.02, 0.02, 0.02]
        quiet.server.configFailure = .busy
        _ = await quiet.ready()
        await pause()
        #expect(quiet.server.configReads.count == 1)
    }

    // MARK: R6: "off" is repeated for 10 minutes only

    @Test("10 minutes after the tap on off, the address of another phone stays")
    func offRepeatsForTenMinutes() async {
        let h = ReferralHarness()
        messagesOn(h)
        let store = await sharer(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        await store.setPush(on: false)
        h.now += 601
        h.server.state.push = true
        await store.sync()
        await store.sync()
        #expect(h.server.meCalls.last?.push == nil)
    }

    // MARK: R7: messages on do not call at each return

    @Test("The same token is not sent again at each return, a new or lost one is")
    func sameTokenFollowsTheGap() async {
        let h = ReferralHarness()
        messagesOn(h)
        var state = h.sharer(paid: 0, friends: 0, status: .none, months: 0)
        state.push = true
        let store = await sharer(h, state)
        func open(_ token: UInt8) async {
            await store.activate()
            store.didRegisterForPush(Data([token]))
            await store.background?.value
        }
        await open(1)
        let first = h.server.meCalls.count
        for _ in 0..<10 {
            h.now += 60
            await open(1)
        }
        #expect(h.server.meCalls.count == first)
        h.now += 16 * 60
        await open(1)
        #expect(h.server.meCalls.count == first + 1)
        h.now += 60
        await open(2)
        #expect(h.server.meCalls.count == first + 2)
        #expect(h.server.meCalls.last?.push?.token == "02")
        // The server lost the address.
        h.server.state.push = false
        await store.sync()
        h.server.state.push = true
        h.now += 60
        await open(2)
        #expect(h.server.meCalls.last?.push?.token == "02")
        #expect(h.server.meCalls.count == first + 4)
    }

    // MARK: N2: the last code wins

    @Test("A link that waits does not replace a code that was accepted after it")
    func lastCodeWins() async {
        let h = ReferralHarness()
        let store = await h.ready()
        let gate = Gate()
        h.money.settleGate = { await gate.wait() }
        let link = Task { await store.handle(url: h.link(code)) }
        await gate.reached()
        let typed = Task { await store.submit(text: typo, source: .typed) }
        await pause()
        gate.release()
        await link.value
        _ = await typed.value
        #expect(h.server.claimCalls.map(\.code) == [typo])
        #expect(SavedClaim.current(defaults: h.defaults)?.code == typo)
    }

    // MARK: N3: typos never push out the link code

    @Test("Four typos while offline keep the code of the link")
    func typosKeepTheLink() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        await store.handle(url: h.link(code))
        for text in ["ABCDEFGH", "ABCDEFGJ", "ABCDEFGK", "ABCDEFGM"] {
            h.server.claimAnswers[text] = .badCode
            _ = await store.submit(text: text, source: .typed)
        }
        h.server.failure = nil
        await store.priceScreenAppeared()
        #expect(SavedClaim.current(defaults: h.defaults)?.code == code)
    }

    // MARK: N4: a delete that failed removes nothing

    @Test("A delete with no connection keeps the codes that wait")
    func failedDeleteKeepsTheCode() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        await store.handle(url: h.link(code))
        _ = await store.submit(text: typo, source: .typed)
        let time = savedAt(h)
        h.inbox.save(code: "PQ4R7TWX", at: h.now)
        #expect(await store.forgetMe() == .offline)
        #expect(store.pendingCode == typo)
        #expect(savedAt(h) == time)
        #expect(h.defaults.data(forKey: ReferralStore.Key.olderPending) != nil)
        #expect(h.inbox.take()?.code == "PQ4R7TWX")
    }

    // MARK: N5: a forced DEBUG run saves the kind of store

    @Test("The App Store copy drops the test values of a -cloudfull-referral-on run")
    func forcedRunSavesTheStoreKind() async {
        let h = ReferralHarness()
        h.money.referralPerson = payer
        let dev = h.store(forcedOn: true)
        await dev.activate()
        _ = await dev.shareTapped(from: .settings)
        #expect(dev.ownCode != nil)
        h.isTestStore = false
        h.server.state = ServerState()
        h.server.failure = .busy
        let live = h.store()
        await live.activate()
        #expect(live.ownCode == nil)
    }

    // MARK: N6: a sync after the other data set

    @Test("App Store, TestFlight, App Store: the own code comes back")
    func syncAfterADataChange() async {
        let h = ReferralHarness()
        h.isTestStore = false
        h.money.referralPerson = payer
        h.defaults.set("KSHARERA", forKey: ReferralStore.Key.code)
        h.server.state = h.sharer(paid: 1, friends: 0, status: .ready, months: 1)
        h.server.state.code = "KSHARERA"
        _ = await h.ready()
        let live = h.server.state
        h.isTestStore = true
        h.server.state = ServerState()
        h.now += 60
        await h.store().activate()
        h.isTestStore = false
        h.server.state = live
        h.now += 60
        let back = h.store()
        await back.activate()
        #expect(back.ownCode == "KSHARERA")
        #expect(back.readyMonths == 1)
        let calls = h.server.meCalls.count
        await back.activate()
        #expect(h.server.meCalls.count == calls)
    }

    @Test("A person who never used the server sends nothing after a data change")
    func noSyncForANewPerson() async {
        let h = ReferralHarness()
        h.isTestStore = false
        _ = await h.ready()
        h.isTestStore = true
        await h.store().activate()
        #expect(h.server.meCalls.isEmpty)
    }

    // MARK: N7: one call at a cold launch

    @Test("The plan is compared after the first read of StoreKit")
    func oneCallForAFamilyMember() async {
        let h = ReferralHarness()
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        h.defaults.set("family", forKey: ReferralStore.Key.sentKind)
        h.defaults.set(h.now, forKey: ReferralStore.Key.lastSync)
        h.defaults.set(Data(#"{"referral":true}"#.utf8), forKey: ServerConfigStore.dataKey)
        h.defaults.set(h.now, forKey: ServerConfigStore.atKey)
        h.defaults.set(true, forKey: ServerConfigStore.testKey)
        h.money.referralPerson = payer
        h.money.settleGate = {
            try? await Task.sleep(for: .milliseconds(100))
            h.money.referralPerson = .init(access: FakeReferralMoney.paid, isFamilyPlan: true)
        }
        let store = h.store()
        store.start()
        h.money.changes.send()
        await pause()
        await store.activate()
        await pause()
        await pause()
        #expect(h.server.meCalls.isEmpty)
    }

    // MARK: N8: a friend who never pays

    @Test("After 40 days a friend who never paid asks at most each 12 hours")
    func oldClaimAsksLess() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        await store.activate()
        h.now += 39 * 86400
        await store.activate()
        h.now += 16 * 60
        let before = h.server.meCalls.count
        await store.activate()
        #expect(h.server.meCalls.count == before + 1)
        h.now += 2 * 86400
        await store.activate()
        let old = h.server.meCalls.count
        h.now += 11 * 3600
        await store.activate()
        #expect(h.server.meCalls.count == old)
        h.now += 3600 + 60
        await store.activate()
        #expect(h.server.meCalls.count == old + 1)
    }

    @Test("A tap after the hour on a phone that did not know: StoreKit is read, no second page")
    func lateTapOpensNoSecondPage() async {
        let h = ReferralHarness()
        let first = await h.ready()
        _ = await first.submit(text: code, source: .typed)
        _ = await first.startFreeMonth(source: nil)
        RedeemPending.clear(defaults: h.defaults)
        h.now += 7200
        let cold = h.store()
        let joined = ServerState.Claim(code: code, status: .joined, accepted: true)
        h.server.claimAnswer = good(joined)
        h.server.state.claim = joined
        #expect(await cold.startFreeMonth(source: nil) == .opened)
        #expect(h.opened.count == 1)
        #expect(cold.priceState == .normal)
    }
}
