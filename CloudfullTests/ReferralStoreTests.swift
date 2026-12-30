//
//  ReferralStoreTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The friend's side of spec 4.4 with the fake server, and the failure branches of 2.3 that the app handles.
@Suite("ReferralFriendTests", .serialized)
@MainActor
struct ReferralFriendTests {
    private let code = "K7MWP4XR"

    // MARK: none -> checking -> added | refused | waiting

    @Test("A typed code goes none, checking, added, and the claim is saved for the money code")
    func typedCodeAdds() async {
        let h = ReferralHarness()
        let store = await h.ready()
        #expect(store.friendState == .none)
        var seen: ReferralFriendState?
        h.server.beforeAnswer = { seen = store.friendState }
        let result = await store.submit(text: " k7mw p4xr ", source: .typed)
        #expect(seen == .checking)
        #expect(result == .added(openAppleNow: false))
        #expect(store.friendState == .added)
        #expect(SavedClaim.current(defaults: h.defaults)?.code == code)
        #expect(SavedClaim.current(defaults: h.defaults)?.status == "added")
        #expect(store.pendingCode == nil)
        #expect(store.priceState == .codeAdded)
        #expect(h.server.claimCalls == [ClaimRequest(appTx: "app-transaction", code: code, source: .typed,
                                                     savedAt: Int(h.now.timeIntervalSince1970))])
        #expect(h.referralCounts == ["referral.paste.result.good": 1, "referral.code.source.typed": 1])
    }

    @Test("A code that the server refuses goes back to none, with its result",
          arguments: [(ClaimAnswer.badCode, ReferralCodeResult.badCode, "badCode"),
                      (.ownCode, .ownCode, "ownCode"), (.hadPlan, .hadPlan, "hadPlan")])
    func refused(answer: ClaimAnswer, result: ReferralCodeResult, word: String) async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = answer
        #expect(await store.submit(text: code, source: .paste) == result)
        #expect(store.friendState == .none)
        #expect(store.pendingCode == nil)
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
        #expect(h.referralCounts == ["referral.paste.result.\(word)": 1])
    }

    @Test("Text with no code, and the person's own code, are answered on the phone")
    func answeredHere() async {
        let h = ReferralHarness()
        h.defaults.set(code, forKey: ReferralStore.Key.code)
        h.server.state.code = code
        let store = await h.ready()
        #expect(await store.submit(text: "hello there", source: .paste) == .noCode)
        #expect(await store.submit(text: "https://get.cloudfull.app/f/\(code)", source: .paste) == .ownCode)
        #expect(h.server.claimCalls.isEmpty)
        #expect(h.referralCounts == ["referral.paste.result.noCode": 1, "referral.paste.result.ownCode": 1])
    }

    @Test("A person who paid before gets hadPlan with no server call")
    func paidBeforeIsRefused() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: .locked, everPaid: true)
        let store = await h.ready()
        #expect(await store.submit(text: code, source: .typed) == .hadPlan)
        #expect(h.server.claimCalls.isEmpty)
    }

    @Test("Offline keeps the code; the network coming back sends it")
    func offlineWaits() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        #expect(await store.submit(text: code, source: .typed) == .offline)
        #expect(store.friendState == .waiting)
        #expect(store.pendingCode == code)
        #expect(store.priceState == .normal, "the price screen keeps the 7 free days until the claim is good")
        h.server.failure = nil
        await store.networkCameBack()
        #expect(store.friendState == .added)
        #expect(store.pendingCode == nil)
    }

    @Test("A server problem counts nothing in the app, and the price screen sends the code again")
    func busyWaits() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .busy
        #expect(await store.submit(text: code, source: .typed) == .busy)
        #expect(store.friendState == .waiting)
        #expect(h.referralCounts.isEmpty)
        h.server.failure = nil
        await store.priceScreenAppeared()
        #expect(store.friendState == .added)
    }

    @Test("No AppTransaction is treated as a server problem, with no call")
    func noAppTransaction() async {
        let h = ReferralHarness()
        h.appTx = nil
        let store = await h.ready()
        #expect(await store.submit(text: code, source: .typed) == .busy)
        #expect(h.server.claimCalls.isEmpty)
        #expect(store.pendingCode == code)
    }

    // MARK: Links

    @Test("A link for a new person claims at once, as a link")
    func linkClaims() async {
        let h = ReferralHarness()
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.friendState == .added)
        #expect(store.route == nil)
        #expect(h.server.claimCalls.first?.source == .link)
        #expect(h.referralCounts == ["referral.code.source.link": 1])
    }

    @Test("A bad code from a link is dropped with nothing on the screen")
    func badLinkIsSilent() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = .badCode
        await store.handle(url: h.link(code))
        #expect(store.route == nil)
        #expect(store.friendState == .none)
        #expect(store.priceState == .normal)
    }

    @Test("A link for a person with a plan shows You already have Cloudfull")
    func linkAlreadyHave() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true)
        h.money.firstPurchase = h.now.addingTimeInterval(-86_400)
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.route == .alreadyHave)
        #expect(h.server.claimCalls.isEmpty)
        store.alreadyHaveShown()
        #expect(h.count("referral.hasApp.shown") == 1)
        store.routeHandled()
        #expect(store.route == nil)
    }

    @Test("A link for a lapsed payer opens the code box with new people only")
    func linkLapsed() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: .locked, everPaid: true)
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.route == .codeBox(code: code, hadPlan: true))
        #expect(h.server.claimCalls.isEmpty)
        #expect(store.pendingCode == nil)
    }

    @Test("A locked person that the server knows as a payer also gets new people only")
    func linkServerHadPlan() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = .hadPlan
        h.server.beforeAnswer = { h.money.referralPerson = .init(access: .locked, everPaid: true) }
        await store.handle(url: h.link(code))
        #expect(store.route == .codeBox(code: code, hadPlan: true))
    }

    @Test("The own link opens the share screen")
    func linkOwn() async {
        let h = ReferralHarness()
        h.defaults.set(code, forKey: ReferralStore.Key.code)
        h.server.state.code = code
        h.money.referralPerson = .init(access: .lifetime, everPaid: true)
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.route == .share)
    }

    @Test("open(url:) takes only our links")
    func openTakesOurLinks() async {
        let h = ReferralHarness()
        let store = await h.ready()
        #expect(!store.open(url: URL(string: "https://cloudfull.app/f/\(code)")!))
        #expect(store.open(url: h.link(code)))
        await store.background?.value
        #expect(store.friendState == .added)
    }

    // MARK: The App Clip

    @Test("The App Clip's code is claimed at the first open, with the time the clip got it")
    func clipCode() async {
        let h = ReferralHarness()
        let got = h.now.addingTimeInterval(-3 * 86_400)
        h.inbox.save(code: code, at: got)
        let store = await h.ready()
        #expect(store.friendState == .added)
        #expect(h.server.claimCalls.first?.savedAt == Int(got.timeIntervalSince1970))
        #expect(h.server.claimCalls.first?.source == .link)
        #expect(h.inbox.take() == nil)
    }

    @Test("A code from before the first purchase goes to the server, and no screen shows")
    func codeFromBeforeThePurchase() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: .lifetime, everPaid: true)
        h.money.firstPurchase = h.now.addingTimeInterval(-3600)
        h.inbox.save(code: code, at: h.now.addingTimeInterval(-7200))
        let store = await h.ready()
        #expect(h.server.claimCalls.count == 1)
        #expect(store.route == nil)
    }

    @Test("A clip code from after the first purchase is not sent")
    func codeFromAfterThePurchase() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: .lifetime, everPaid: true)
        h.money.firstPurchase = h.now.addingTimeInterval(-7200)
        h.inbox.save(code: code, at: h.now.addingTimeInterval(-3600))
        let store = await h.ready()
        #expect(h.server.claimCalls.isEmpty)
        #expect(store.route == .alreadyHave)
    }

    @Test("Offline at launch: the clip's code stays and is claimed at the next open")
    func clipCodeOfflineAtLaunch() async {
        let h = ReferralHarness()
        h.server.failure = .offline
        h.inbox.save(code: code, at: h.now)
        let store = await h.ready()
        #expect(!store.isOn)
        #expect(store.pendingCode == code)
        h.server.failure = nil
        h.now += 60
        await store.activate()
        #expect(store.friendState == .added)
        #expect(h.server.claimCalls.first?.savedAt == Int(h.now.timeIntervalSince1970) - 60)
    }

    // MARK: The free week

    @Test("Free week with the plan renewing: added, and Apple's page opens at once")
    func freeWeekRenewing() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        #expect(await store.submit(text: code, source: .typed) == .added(openAppleNow: true))
        #expect(store.priceState == .normal)
    }

    @Test("Free week with auto-renew off: saved for later, and Apple's page does not open")
    func freeWeekAutoRenewOff() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial(renews: false))
        let store = await h.ready()
        #expect(await store.submit(text: code, source: .typed) == .savedForLater)
        #expect(await store.startFreeMonth(source: nil) == .waitsForWeek)
        #expect(h.opened.isEmpty)
        #expect(RedeemPending.current(defaults: h.defaults) == nil)
        // After the free week the price screen offers the month.
        h.money.referralPerson = .init(access: .locked, trialExpiredUnpaid: true)
        #expect(store.priceState == .codeAdded)
    }

    @Test("Free week with trialCode on: the link opens the code box, and only the person's tap sends it")
    func freeWeekLink() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        await store.handle(url: h.link(code))
        #expect(store.route == .codeBox(code: code, hadPlan: false))
        await store.priceScreenAppeared()
        await store.activate()
        #expect(h.server.claimCalls.isEmpty)
    }

    @Test("Free week with trialCode off: the code is kept quietly and claimed when the week ended")
    func freeWeekSwitchOff() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":true,"trialCode":false}"#.utf8)
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        #expect(!store.showsCodeRow)
        await store.handle(url: h.link(code))
        #expect(store.route == nil)
        #expect(store.pendingCode == code)
        await store.priceScreenAppeared()
        #expect(h.server.claimCalls.isEmpty)
        h.money.referralPerson = .init(access: .locked, trialExpiredUnpaid: true)
        await store.priceScreenAppeared()
        #expect(store.priceState == .codeAdded)
    }

    // MARK: added -> redeeming -> started | set | added

    @Test("Start my free month saves the mark with the paywall, opens Apple's page and spins")
    func startOpensApple() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        #expect(await store.startFreeMonth(source: .onboardingEnd) == .opened)
        #expect(h.opened.count == 1)
        #expect(RedeemPending.current(defaults: h.defaults)?.source == .onboardingEnd)
        #expect(store.friendState == .redeeming)
        #expect(store.priceState == .codeAdded)
        #expect(h.server.claimCalls.count == 1, "the address from the claim is still in memory")
    }

    @Test("The transaction arrives: started")
    func redeemStarted() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: .settings)
        h.money.pollResult = .started
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        await store.activate()
        #expect(store.friendState == .started)
        #expect(SavedClaim.current(defaults: h.defaults)?.status == "joined")
        #expect(RedeemPending.current(defaults: h.defaults) == nil)
        #expect(!store.isAddedDue)
    }

    @Test("In the free week the server says the offer is set: screen 39, and referral.joined")
    func redeemSetInFreeWeek() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollAsksServer = true
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.pollRedeem()
        #expect(store.friendState == .set)
        #expect(store.isAddedDue)
        #expect(h.fact("referral.joined") == "1")
        #expect(h.server.meCalls.contains { $0.askApple })
        #expect(store.nextCover(gateClear: true, streakCoverUp: false, streakPillUp: false, streakMessageDue: false,
                                screenUp: false) == .added)
        store.addedShown()
        #expect(!store.isAddedDue)
        // The same answer again does not bring the screen back.
        await store.sync()
        #expect(!store.isAddedDue)
    }

    @Test("A new person whose claim the server already accepted is not in the set state before the transaction")
    func newPersonIsNotSet() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        h.money.pollAsksServer = true
        h.server.state.claim = .init(code: code, status: .joined, accepted: true)
        await store.pollRedeem()
        #expect(!store.isAddedDue)
        #expect(h.fact("referral.joined") == nil)
    }

    @Test("No answer in 15 seconds: added again, and the next open asks again")
    func redeemNothing() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        await store.activate()
        #expect(store.friendState == .added)
        #expect(h.money.polls == 1)
        h.now += 600
        await store.activate()
        #expect(h.money.polls == 2)
        h.now += 3600
        await store.activate()
        #expect(h.money.polls == 2, "a tap older than an hour is not polled for")
    }

    @Test("The money code says the code month started: started, and the server reads Apple")
    func codeMonthCallback() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.money.onCodeMonthStarted?()
        await store.background?.value
        #expect(store.friendState == .started)
        #expect(h.server.meCalls.last?.askApple == true)
    }

    @Test("The server says paid: paid, and referral.firstPaid")
    func paid() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.server.state.claim = .init(code: code, status: .paid, accepted: true)
        await store.sync()
        #expect(store.friendState == .paid)
        #expect(SavedClaim.current(defaults: h.defaults)?.status == "paid")
        #expect(h.fact("referral.firstPaid") == "1")
        #expect(!store.mayAddCode)
    }

    // MARK: Restart, and Apple's address

    @Test("After a new start the claim is there, and the tap asks for Apple's address again, counted once")
    func restartAsksAgain() async {
        let h = ReferralHarness()
        _ = await (await h.ready()).submit(text: code, source: .typed)
        let store = h.store()
        #expect(store.friendState == .added)
        #expect(store.claimCode == code)
        h.server.failure = .offline
        #expect(await store.startFreeMonth(source: nil) == .offline)
        h.server.failure = .busy
        #expect(await store.startFreeMonth(source: nil) == .busy)
        #expect(h.opened.isEmpty)
        h.server.failure = nil
        #expect(await store.startFreeMonth(source: nil) == .opened)
        #expect(h.server.claimCalls.last?.source == .typed)
        #expect(h.count("referral.code.source.typed") == 1)
    }

    @Test("A sandbox one-time code opens with no spinner, and a failed open leaves no mark")
    func sheetAndFailedOpen() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.claimAnswer = .good(.sheet(code: "SEEDCODE1"),
                                     ServerState(claim: .init(code: code, status: .added)))
        _ = await store.submit(text: code, source: .typed)
        #expect(await store.startFreeMonth(source: nil) == .opened)
        #expect(h.opened == [.sheet(code: "SEEDCODE1")])
        #expect(!store.isRedeeming)
        h.opens = false
        #expect(await store.startFreeMonth(source: nil) == .busy)
        #expect(RedeemPending.current(defaults: h.defaults) == nil)
    }

    @Test("A code that the server does not know any more clears the saved claim")
    func sharerGone() async {
        let h = ReferralHarness()
        _ = await (await h.ready()).submit(text: code, source: .typed)
        let store = h.store()
        h.server.claimAnswer = .badCode
        #expect(await store.startFreeMonth(source: nil) == .refused(.badCode))
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
        #expect(store.friendState == .none)
    }

    @Test("A refused second code leaves the first claim")
    func refusedSecondCode() async {
        let h = ReferralHarness()
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        h.server.claimAnswer = .badCode
        _ = await store.submit(text: "ABCDEFGH", source: .typed)
        #expect(store.claimCode == code)
        #expect(store.friendState == .added)
    }
}

/// The sharer's side, the gift, the messages, the calls and the switches.
@Suite("ReferralSharerTests", .serialized)
@MainActor
struct ReferralSharerTests {
    private func paying(_ h: ReferralHarness) {
        h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true)
    }

    private func sharerStore(_ h: ReferralHarness, _ state: ServerState) async -> ReferralStore {
        paying(h)
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        h.defaults.set(0, forKey: ReferralStore.Key.seenPaid)
        h.server.state = state
        return await h.ready()
    }

    @Test("A friend paid: the card, then nothing new, the row stays, and the next call says what was seen")
    func rewardSeen() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 3, friends: 3, status: .ready, months: 3))
        #expect(store.rewardCard == .ready(friends: 3, months: 3))
        store.rewardShown(.ready(friends: 3, months: 3))
        #expect(store.rewardCard == nil)
        #expect(store.readyMonths == 3)
        #expect(store.rowCard == .ready(friends: 3, months: 3))
        #expect(h.count("referral.reward.shown") == 1)
        await store.sync()
        #expect(h.server.meCalls.last?.seen == .init(joined: 4, paid: 3))
        store.rewardClosed()
        #expect(h.count("referral.reward.closed") == 1)
    }

    @Test("A waiting month shows 41 or 41b and counts waits")
    func rewardWaits() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 1, friends: 1, status: .waitsFirstPayment, months: 1, waiting: 1))
        #expect(store.rewardCard == .waitsFirstPayment(friends: 1, months: 1))
        store.rewardShown(.waitsFirstPayment(friends: 1, months: 1))
        #expect(h.count("referral.reward.waits") == 1)
        #expect(h.count("referral.reward.shown") == 0)
        #expect(store.readyMonths == nil)
    }

    @Test("Confirm: the offer goes to StoreKit, the row hides at once, and the server reads Apple")
    func confirmed() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 3, friends: 3, status: .ready, months: 3))
        let offer = RewardOffer(months: 3, productId: "com.cloudfull.app.unlock.monthly.100b", offerId: "give_3_100b", jws: "a.b.c")
        h.server.rewardAnswer = .offer(offer)
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .confirmed)
        #expect(store.readyMonths == nil)
        #expect(store.rewardCard == nil)
        await store.background?.value
        #expect(h.money.confirmed == [offer])
        #expect(h.server.meCalls.last?.askApple == true)
        #expect(h.count("referral.reward.taken") == 1)
        #expect(h.count("referral.reward.months.3") == 1)
        // The server still says ready (Apple did not answer): no second confirm for 24 hours.
        #expect(store.readyMonths == nil)
        h.now += 25 * 3600
        #expect(store.readyMonths == 3)
    }

    @Test("A later server answer that is not ready ends the hidden state")
    func confirmedEndsWithTheServer() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.server.rewardAnswer = .offer(.init(months: 1, productId: "p", offerId: "give_1_100b", jws: "j"))
        _ = await store.confirm(purchase: ReferralHarness.purchase)
        h.server.state = h.sharer(paid: 1, friends: 1, status: .waitsFree, months: 0)
        await store.sync()
        #expect(h.defaults.object(forKey: ReferralStore.Key.confirmedAt) == nil)
    }

    @Test("Cancel keeps the row; refused, offline, busy and failed say so")
    func notConfirmed() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        h.server.rewardAnswer = .offer(.init(months: 1, productId: "p", offerId: "give_1_100b", jws: "j"))
        h.money.confirmOutcome = .cancelled
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .cancelled)
        #expect(h.count("referral.reward.cancelled") == 1)
        #expect(store.readyMonths == 1)
        h.money.confirmOutcome = .failed
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .failed)
        h.server.rewardAnswer = .refused(.waitsFree)
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .notReady)
        h.server.failure = .offline
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .offline)
        h.server.failure = .busy
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .busy)
        #expect(h.count("referral.reward.taken") == 0)
    }

    @Test("A lapsed payer sees screen 15, counted once for each payment, and no full screen")
    func lapsedPayer() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 2, friends: 2, status: .ready, months: 2))
        h.money.referralPerson = .init(access: .locked, everPaid: true)
        #expect(store.priceState == .friendPaid(friends: 2, months: 2))
        store.priceFriendPaidShown()
        store.priceFriendPaidShown()
        #expect(h.count("referral.reward.shown") == 1)
        #expect(store.nextCover(gateClear: true, streakCoverUp: false, streakPillUp: false, streakMessageDue: false,
                                screenUp: false) == nil)
    }

    @Test("A new phone takes the server's count, so old friends bring no new screen")
    func newPhone() async {
        let h = ReferralHarness()
        paying(h)
        h.usage.setInstallFact(InstallKind.key, "back")
        h.server.state = h.sharer(paid: 7, friends: 1, status: .ready, months: 6)
        let store = await h.ready()
        #expect(h.server.meCalls.count == 1)
        #expect(h.server.meCalls[0].seen == nil)
        #expect(!h.server.meCalls[0].make)
        #expect(store.ownCode == "TSHARERA")
        #expect(store.rewardCard == .ready(friends: 1, months: 6))
        h.now += 60
        await store.activate()
        #expect(h.server.meCalls.count == 1, "one call for a new phone, not one at each open")
        // The server does not know the code any more: it goes from the phone too.
        h.server.state = ServerState()
        await store.sync()
        #expect(store.ownCode == nil)
    }

    @Test("The sharer facts are written after a server answer")
    func facts() async {
        let h = ReferralHarness()
        _ = await sharerStore(h, h.sharer(paid: 3, friends: 3, status: .ready, months: 3))
        #expect(h.fact("referral.friendsJoined") == "4")
        #expect(h.fact("referral.friendsPaid") == "3")
        #expect(h.fact("referral.monthsEarned") == "3")
        #expect(h.fact("referral.monthsUsed") == "0")
    }

    @Test("Saved values survive a new start")
    func survivesRestart() async {
        let h = ReferralHarness()
        let first = await sharerStore(h, h.sharer(paid: 2, friends: 2, status: .ready, months: 2))
        first.binWasEmptied(freedBytes: 10)
        h.server.failure = .offline
        let store = h.store()
        #expect(store.isOn)
        #expect(store.ownCode == "TSHARERA")
        #expect(store.ownLink?.absoluteString == "https://get.cloudfull.app/f/TSHARERA")
        #expect(store.serverState.paid == 2)
        #expect(store.rewardCard == .ready(friends: 2, months: 2))
        #expect(store.isGiftDue)
        #expect(await store.shareTapped(from: .settings) == .ready(store.ownLink!), "a saved code shares with no network")
    }

    @Test("Share my link makes the code at the first tap; offline and busy open nothing")
    func share() async {
        let h = ReferralHarness()
        paying(h)
        let store = await h.ready()
        #expect(h.server.meCalls.isEmpty, "a person who never shared sends only the switch read")
        h.server.failure = .offline
        #expect(await store.shareTapped(from: .gift) == .offline)
        h.server.failure = .busy
        #expect(await store.shareTapped(from: .gift) == .busy)
        h.server.failure = nil
        #expect(await store.shareTapped(from: .gift) == .ready(h.link("TFAKECDE")))
        #expect(h.server.meCalls.last?.make == true)
        #expect(h.server.meCalls.last?.kind == "monthly")
        #expect(await store.shareTapped(from: .settings) == .ready(h.link("TFAKECDE")))
        #expect(h.count("referral.share.tap.gift") == 3)
        #expect(h.count("referral.share.tap.settings") == 1)
        store.skipTapped(from: .gift)
        store.skipTapped(from: .settings)
        #expect(h.count("referral.skip.gift") == 1)
        #expect(h.count("referral.skip.settings") == 1)
    }

    @Test("The gift comes once, after an Empty Bin that freed space, for a person with a plan")
    func gift() async {
        let h = ReferralHarness()
        let store = await h.ready()
        store.binWasEmptied(freedBytes: 0)
        #expect(!store.isGiftDue)
        store.binWasEmptied(freedBytes: 5)
        #expect(store.isGiftDue)
        #expect(store.holdsRating)
        // Path B, behind the hard price: it waits.
        #expect(store.nextCover(gateClear: true, streakCoverUp: false, streakPillUp: false, streakMessageDue: false,
                                screenUp: false) == nil)
        paying(h)
        #expect(store.nextCover(gateClear: true, streakCoverUp: false, streakPillUp: false, streakMessageDue: false,
                                screenUp: false) == .gift)
        store.giftScreenShown()
        store.giftScreenShown()
        #expect(!store.isGiftDue)
        #expect(!store.holdsRating)
        store.binWasEmptied(freedBytes: 5)
        #expect(!store.isGiftDue)
        #expect(h.count("referral.gift.shown") == 1)
    }

    @Test("The question about messages comes once, after the first share sheet")
    func pushQuestion() async {
        let h = ReferralHarness()
        paying(h)
        let store = await h.ready()
        _ = await store.shareTapped(from: .settings)
        store.shareFinished(activity: "com.apple.UIKit.activity.Message")
        #expect(h.count("referral.share.messages") == 1)
        #expect(store.pushAskDue)
        #expect(!store.showsPushSwitch)
        store.pushQuestionShown()
        #expect(!store.pushAskDue)
        #expect(store.showsPushSwitch)
        await store.answerPushQuestion(yes: true)
        #expect(h.push.asks == 1)
        #expect(h.push.registers == 1)
        #expect(store.push.switchShowsOn)
        store.shareFinished(activity: nil)
        #expect(h.count("referral.share.cancelled") == 1)
        #expect(!store.pushAskDue)
        #expect(h.count("referral.push.asked") == 1)
        #expect(h.count("referral.push.yes") == 1)

        store.didRegisterForPush(Data([0x01, 0xAB]))
        await store.background?.value
        await store.background?.value
        #expect(h.server.meCalls.last?.push == .init(on: true, token: "01ab", apns: "development"))

        h.server.failure = .offline
        await store.setPush(on: false)
        #expect(h.push.unregisters == 1)
        #expect(h.count("referral.push.off") == 1)
        h.server.failure = nil
        await store.sync()
        #expect(h.server.meCalls.last?.push == .init(on: false), "off is sent again until the server has it")
        await store.sync()
        #expect(h.server.meCalls.last?.push == nil)
    }

    @Test("No thanks asks iOS nothing; a denied permission shows the switch off")
    func pushNoAndDenied() async {
        let h = ReferralHarness()
        paying(h)
        let store = await h.ready()
        await store.answerPushQuestion(yes: false)
        #expect(h.push.asks == 0)
        #expect(h.count("referral.push.no") == 1)
        h.push.grant = false
        await store.setPush(on: true)
        #expect(store.push.isOn)
        #expect(!store.push.switchShowsOn)
        #expect(h.push.registers == 0)
    }

    @Test("A tap on a lock screen message is counted; a friend joined opens the share screen")
    func notificationTap() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        #expect(!store.notificationTapped(action: "streak"))
        #expect(store.notificationTapped(action: "friendPaid"))
        #expect(store.route == nil, "the reward screen comes through the normal queue")
        await store.background?.value
        #expect(store.notificationTapped(action: "friendJoined"))
        #expect(store.route == .share)
        #expect(h.count("notificationTap.friendPaid") == 1)
        #expect(h.count("notificationTap.friendJoined") == 1)
    }

    // MARK: The calls

    @Test("/v1/me on open at most once in 15 minutes, on a screen at most once in 1 minute")
    func syncGaps() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 0, friends: 0, status: .none, months: 0))
        #expect(h.server.meCalls.count == 1)
        h.now += 14 * 60
        await store.activate()
        #expect(h.server.meCalls.count == 1)
        await store.friendsSectionAppeared()
        #expect(h.server.meCalls.count == 2)
        h.now += 30
        await store.friendsSectionAppeared()
        #expect(h.server.meCalls.count == 2)
        h.now += 15 * 60
        await store.activate()
        #expect(h.server.meCalls.count == 3)
    }

    // MARK: The switches

    @Test("With the switch off nothing happens except the read, and a link does nothing")
    func off() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false,"trialCode":false,"preview":[]}"#.utf8)
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        let store = await h.ready()
        #expect(!store.isOn)
        await store.handle(url: h.link("K7MWP4XR"))
        #expect(store.route == nil)
        #expect(store.pendingCode == nil)
        store.binWasEmptied(freedBytes: 5)
        #expect(!store.isGiftDue)
        #expect(!store.showsCodeRow && !store.showsGiftRow && !store.pushCanAsk && !store.holdsRating)
        #expect(store.priceState == .normal)
        #expect(h.server.meCalls.isEmpty && h.server.claimCalls.isEmpty)
        // Delete works in every state of the switch.
        await store.handle(url: URL(string: "https://get.cloudfull.app/delete")!)
        #expect(store.route == .delete)
    }

    @Test("A preview code turns the feature on for this install only, and stays")
    func preview() async {
        let h = ReferralHarness()
        h.server.configData = Data(#"{"referral":false,"preview":["\#(ServerConfig.hash("PREVXEWW"))"]}"#.utf8)
        let store = await h.ready()
        await store.handle(url: h.link("K7MWP4XR"))
        #expect(!store.isOn)
        await store.handle(url: h.link("PREVXEWW"))
        #expect(store.isOn)
        #expect(h.store().isOn)
        #expect(!ReferralHarness().store().isOn)
    }

    @Test("A failed switch read is tried again; a good one holds for 12 hours")
    func configRetry() async {
        let h = ReferralHarness()
        h.server.configFailure = .busy
        let store = await h.ready()
        #expect(!store.isOn)
        await store.priceScreenAppeared()
        #expect(h.server.configReads.count == 2)
        h.server.configFailure = nil
        await store.activate()
        #expect(store.isOn)
        #expect(h.server.configReads == [true, true, true], "the test store reads v1-test.json")
        h.now += 11 * 3600
        await store.activate()
        await store.priceScreenAppeared()
        #expect(h.server.configReads.count == 3)
        h.server.configFailure = .offline
        h.now += 3600
        await store.activate()
        #expect(h.server.configReads.count == 4)
        #expect(store.isOn, "the last good answer stays")
    }

    @Test("The DEBUG switch turns everything on with no read")
    func forced() async {
        let h = ReferralHarness()
        let store = h.store(forcedOn: true)
        await store.activate()
        #expect(store.isOn && store.config.trialCode)
        #expect(h.server.configReads.isEmpty)
    }

    // MARK: Delete my data

    @Test("Delete waits for a claim that runs, drops the waiting code first, and sends nothing while it runs")
    func forgetDuringAClaim() async {
        let h = ReferralHarness()
        let store = await h.ready()
        var release: CheckedContinuation<Void, Never>?
        h.server.beforeAnswer = { await withCheckedContinuation { release = $0 } }
        let claim = Task { await store.submit(text: "K7MWP4XR", source: .typed) }
        while release == nil { await Task.yield() }
        h.inbox.save(code: "PQ4R7TWX", at: h.now)
        let forget = Task { await store.forgetMe() }
        while store.pendingCode != nil { await Task.yield() }
        #expect(h.server.forgetCalls.isEmpty, "the claim still runs")
        #expect(h.inbox.take() == nil)
        #expect(await store.sync() == .busy)
        #expect(h.server.meCalls.isEmpty)
        h.server.beforeAnswer = nil
        release?.resume()
        _ = await claim.value
        #expect(await forget.value == .done)
        #expect(h.server.forgetCalls.count == 1)
        #expect(store.claimCode == nil && store.pendingCode == nil)
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
    }

    @Test("A delete that fails keeps the waiting code: nothing was deleted")
    func failedForgetKeepsTheWaitingCode() async {
        let h = ReferralHarness()
        let store = await h.ready()
        h.server.failure = .offline
        _ = await store.submit(text: "K7MWP4XR", source: .typed)
        #expect(await store.forgetMe() == .offline)
        #expect(store.pendingCode == "K7MWP4XR")
    }

    @Test("Delete forgets this person, keeps the gift and question marks, and says when it could not")
    func forget() async {
        let h = ReferralHarness()
        let store = await sharerStore(h, h.sharer(paid: 1, friends: 1, status: .ready, months: 1))
        store.binWasEmptied(freedBytes: 5)
        store.giftScreenShown()
        store.pushQuestionShown()
        _ = await store.submit(text: "K7MWP4XR", source: .typed)
        CodePlans.add(7, defaults: h.defaults)
        h.server.failure = .offline
        #expect(await store.forgetMe() == .offline)
        #expect(store.ownCode == "TSHARERA")
        h.server.failure = nil
        #expect(await store.forgetMe() == .done)
        #expect(h.server.forgetCalls.count == 2)
        #expect(store.ownCode == nil)
        #expect(store.claimCode == nil)
        #expect(store.friendState == .none)
        #expect(store.serverState == ServerState())
        #expect(h.defaults.bool(forKey: ReferralStore.Key.giftShown))
        #expect(store.push.asked)
        #expect(CodePlans.contains(7, defaults: h.defaults))
    }
}
