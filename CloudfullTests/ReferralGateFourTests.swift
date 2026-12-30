//
//  ReferralGateFourTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import StoreKit
import SwiftUI
@testable import Cloudfull

/// Waits until `done`, at most about 5 s: a busy Mac can be slow to run another task.
@MainActor
private func wait(until done: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(5)
    while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
}

/// Holds a task until the test opens it. A cancel ends the hold too, and so do 30 s, so a fault hangs no run.
@MainActor
private final class Hold {
    var isOpen = false

    func wait() async {
        let end = ContinuousClock.now + .seconds(30)
        while !isOpen, !Task.isCancelled, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

/// A check that is under way and stays so until `finish`.
@MainActor
private struct HeldCheck {
    let hold: Hold
    let task: Task<Void, Never>

    func finish() async {
        hold.isOpen = true
        await task.value
    }
}

/// What the last review found (G4-1, G4-4): the way back from Apple's page or sheet when nothing came of it.
@Suite("ReferralGateFourTests", .serialized)
@MainActor
struct ReferralGateFourTests {
    private let code = "K7MWP4XR"

    private var sheetAnswer: ClaimAnswer {
        .good(.sheet(code: "SEEDCODE1"), ServerState(claim: .init(code: code, status: .added)))
    }

    /// A new, locked person who added a code and went to Apple's page.
    private func tapped(_ h: ReferralHarness) async -> ReferralStore {
        // A held check must not end at the store's own time limit.
        h.redeemLimit = 60
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        #expect(await store.startFreeMonth(source: .onboardingEnd) == .opened)
        return store
    }

    @Test("G4-1: a check that found nothing brings the normal offers back for this visit, and the code stays")
    func nothingFoundBringsTheOffersBack() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        await store.pollRedeem()
        #expect(store.priceState == .normal, "the $1 plan with the free days can be started")
        #expect(PaywallReferral(store).state == .normal)
        #expect(store.claimCode == code)
        #expect(store.friendState == .added)
        #expect(SavedClaim.current(defaults: h.defaults)?.status == "added")
        #expect(RedeemPending.current(defaults: h.defaults)?.source == .onboardingEnd)
        #expect(!store.isRedeeming)
    }

    @Test("G4-1: the next visit offers the free month again, the later check runs quietly, and a late month counts")
    func nextVisitOffersItAgain() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        await store.pollRedeem()
        store.priceVisitEnded()
        #expect(store.priceState == .codeAdded)
        // The return reads StoreKit again. The button does not spin and the offer stays.
        let hold = Hold()
        h.money.pollGate = { await hold.wait() }
        var ended = false
        let check = Task {
            await store.activate()
            ended = true
        }
        await wait(until: { h.money.polls == 2 })
        #expect(h.money.polls == 2)
        #expect(!store.isRedeeming, "the button stays free")
        #expect(store.priceState == .codeAdded)
        #expect(!ended, "the two lines above were read while the check ran")
        hold.isOpen = true
        await check.value
        #expect(store.priceState == .codeAdded, "the offers came back once, for the visit after the tap")
        // Apple's page is confirmed after all: the money code says so.
        h.money.onCodeMonthStarted?()
        #expect(store.friendState == .started)
        #expect(store.priceState == .normal)
    }

    @Test("G4-1: a second tap gets its own check, with the spinner")
    func secondTapIsCheckedAgain() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        await store.pollRedeem()
        store.priceVisitEnded()
        h.now += 60
        #expect(await store.startFreeMonth(source: nil) == .opened)
        #expect(store.isRedeeming)
        await store.pollRedeem()
        #expect(store.priceState == .normal)
    }

    @Test("G4-1: in the free week nothing falls back")
    func freeWeekKeepsItsState() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        _ = await store.startFreeMonth(source: nil)
        await store.pollRedeem()
        #expect(!store.offerFellBack)
        #expect(store.friendState == .added)
    }

    @Test("G4-4: a code sheet that was closed is a return from Apple, not an error")
    func closedSheetIsAReturn() async {
        // What a close with X throws (seen with the test store, 2026-12-30).
        #expect(await ReferralStore.presentCodeSheet({ throw StoreKitError.userCancelled }))
        #expect(await ReferralStore.presentCodeSheet({}))
        #expect(await !ReferralStore.presentCodeSheet(nil), "no window: nothing opened")
    }

    @Test("G4-4: after Apple's sheet the app checks, keeps the code, and gives the normal offers back")
    func sheetIsChecked() async {
        let h = ReferralHarness()
        h.server.claimAnswer = sheetAnswer
        let store = await tapped(h)
        #expect(h.money.polls == 1, "the sheet sends no return to the app, so the tap itself checks")
        #expect(store.priceState == .normal)
        #expect(store.claimCode == code)
        #expect(RedeemPending.current(defaults: h.defaults) != nil)
        #expect(!store.isRedeeming)
    }

    @Test("G4-4: a month from Apple's sheet: started")
    func sheetStartsTheMonth() async {
        let h = ReferralHarness()
        h.server.claimAnswer = sheetAnswer
        h.money.pollResult = .started
        let store = await tapped(h)
        #expect(store.friendState == .started)
        #expect(!store.offerFellBack)
    }

    // MARK: WI5: the last review

    private let otherCode = "M9QRT3VB"

    /// A check that is started and under way. It ends only at `finish`.
    private func running(_ h: ReferralHarness, _ store: ReferralStore) async -> HeldCheck {
        let hold = Hold()
        h.money.pollGate = { await hold.wait() }
        let polls = h.money.polls
        let check = Task { await store.pollRedeem() }
        await wait(until: { h.money.polls != polls })
        #expect(h.money.polls == polls + 1)
        return HeldCheck(hold: hold, task: check)
    }

    private func checkedTap(_ h: ReferralHarness) -> Date? { h.defaults.object(forKey: "referral.checkedTap") as? Date }

    @Test("WI5-1: a check that the app left brings no offers back and does not use up the tap")
    func leftDuringTheCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        store.priceVisitEnded()
        await check.finish()
        #expect(store.priceState == .codeAdded)
        #expect(checkedTap(h) == nil)
        #expect(!store.isRedeeming)
        let next = await running(h, store)
        #expect(store.isRedeeming, "the next check is a first one")
        await next.finish()
        #expect(store.priceState == .normal)
    }

    @Test("WI5-1: a return during a check that the app left gets its own full check, one time")
    func returnDuringTheCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        store.priceVisitEnded()
        // The price screen and the activation both call at a return.
        await store.pollRedeem()
        await store.pollRedeem()
        await check.finish()
        #expect(h.money.polls == 2)
        #expect(checkedTap(h) != nil)
        #expect(store.priceState == .normal, "the second check ran to its end in this visit")
        #expect(!store.isRedeeming)
    }

    @Test("WI5-1: a normal return is one check, also with two calls")
    func normalReturnIsOneCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        store.priceVisitEnded()
        let check = await running(h, store)
        await store.pollRedeem()
        await check.finish()
        #expect(h.money.polls == 1)
        #expect(store.priceState == .normal)
    }

    @Test("WI5-4: a code that was added during a check stays on the screen after that check")
    func codeAddedDuringTheCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        h.server.state = ServerState()
        _ = await store.submit(text: otherCode, source: .typed)
        #expect(store.claimCode == otherCode)
        await check.finish()
        #expect(store.priceState == .codeAdded)
        #expect(h.money.polls == 1)
    }

    @Test("WI5-2: a tap during a quiet check shows the spinner at once, until the check of that tap ends")
    func tapDuringAQuietCheck() async {
        let h = ReferralHarness()
        h.redeemLimit = 60
        let store = await h.ready()
        _ = await store.submit(text: code, source: .typed)
        // Apple's page is confirmed: the server says so at the check, StoreKit does not show it.
        h.server.state = ServerState(claim: .init(code: code, status: .joined, accepted: true))
        h.money.pollAsksServer = true
        _ = await store.startFreeMonth(source: nil)
        await store.pollRedeem()
        #expect(store.priceState == .codeAdded, "Apple has the offer, StoreKit does not show it")
        #expect(h.money.polls == 1)
        #expect(!store.isRedeeming)
        let quiet = await running(h, store)
        #expect(!store.isRedeeming, "the check is a quiet one")
        h.now += 60
        #expect(await store.startFreeMonth(source: nil) == .opened)
        #expect(store.isRedeeming, "the tap shows something at once")
        await quiet.finish()
        #expect(h.money.polls == 3)
        #expect(!store.isRedeeming)
    }

    @Test("WI5-5: the Message me sheet closes when the price screen offers the friend's month, with no closed count")
    func messageSheetClosesForAFriendsMonth() async throws {
        let h = ReferralHarness()
        let store = await h.ready()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), defaults: ReferralHarness.throwaway("sheet"))
        await entitlements.refresh()
        let closed = Usage.shared.current.counts["paywall.messageSheet.closed"]
        let host = UIHostingController(rootView: PaywallView(source: .onboardingEnd, entitlements: entitlements,
                                                             referral: store, messageSheet: true))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
        }
        for _ in 0..<50 where host.presentedViewController == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try #require(host.presentedViewController != nil, "the sheet did not show")
        // Its own entry ends first.
        try? await Task.sleep(for: .seconds(1))
        _ = await store.submit(text: code, source: .typed)
        #expect(store.priceState == .codeAdded)
        for _ in 0..<50 where host.presentedViewController != nil { try? await Task.sleep(for: .milliseconds(100)) }
        #expect(host.presentedViewController == nil, "the sheet with the 7-day trial stayed over the free month")
        #expect(Usage.shared.current.counts["paywall.messageSheet.closed"] == closed)
    }

    // MARK: WI6: the review of the repairs

    @Test("R1: a new code during a check: a later check for the old tap is quiet and brings no offers over it")
    func oldTapIsQuietAfterANewCode() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        h.server.state = ServerState()
        _ = await store.submit(text: otherCode, source: .typed)
        await check.finish()
        let later = await running(h, store)
        #expect(!store.isRedeeming, "the button of the new code stays free")
        await later.finish()
        #expect(store.priceState == .codeAdded)
        #expect(RedeemPending.current(defaults: h.defaults) != nil, "a late month of the old code still counts")
    }

    @Test("R2: a network that comes back during a check is no leave: one check, and the offers come back")
    func networkDuringTheCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        await store.networkCameBack()
        await store.pollRedeem()
        await check.finish()
        #expect(h.money.polls == 1)
        #expect(checkedTap(h) != nil)
        #expect(store.priceState == .normal)
        #expect(!store.isRedeeming)
    }

    @Test("R3: a return and a second leave during a check: no follow-up check starts in the background")
    func leftAgainDuringTheCheck() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        let check = await running(h, store)
        store.priceVisitEnded()
        await store.pollRedeem()
        store.priceVisitEnded()
        await check.finish()
        #expect(h.money.polls == 1)
        #expect(checkedTap(h) == nil)
        #expect(store.priceState == .codeAdded)
    }

    @Test("R3: a newer tap, a return and a leave: the spinner of the newer tap ends after the next return")
    func newerTapEndsAfterTheNextReturn() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        await store.pollRedeem()
        store.priceVisitEnded()
        let quiet = await running(h, store)
        h.now += 60
        #expect(await store.startFreeMonth(source: nil) == .opened)
        await store.pollRedeem()
        store.priceVisitEnded()
        await quiet.finish()
        #expect(h.money.polls == 2, "nothing starts in the background")
        let next = await running(h, store)
        await next.finish()
        #expect(!store.isRedeeming)
        #expect(checkedTap(h) == h.now)
        #expect(store.priceState == .normal)
    }

    @Test("R4: the \"Message me\" sheet does not open while the live state is a free month")
    func messageSheetLooksAtTheLiveState() {
        let normal = PaywallReferral(on: true, state: .normal)
        let added = PaywallReferral(on: true, state: .codeAdded)
        #expect(PaywallView.messageSheetMayShow(shown: normal, live: normal))
        #expect(!PaywallView.messageSheetMayShow(shown: normal, live: added))
        #expect(!PaywallView.messageSheetMayShow(shown: added, live: normal))
    }

    // MARK: WI6-5: a link and the activation of one start

    private var paidPerson: ReferralPerson { .init(access: FakeReferralMoney.paid, everPaid: true) }
    private var endedPerson: ReferralPerson { .init(access: .locked, everPaid: true) }

    /// A store of a person who paid before, and StoreKit that needs a moment for the first purchase.
    private func payer(_ h: ReferralHarness, _ person: ReferralPerson) async -> ReferralStore {
        h.money.referralPerson = person
        h.money.firstPurchase = h.now - 1000
        let store = await h.ready()
        h.money.firstPurchaseHangs = 0.2
        return store
    }

    /// The link comes, then the activation of the same start. The link's own wait for StoreKit is the longer one,
    /// so the activation overtakes it (seen on the running app after a cold start).
    private func linkThenActivation(_ h: ReferralHarness, _ store: ReferralStore) async {
        var asked = 0
        let hold = Hold()
        h.money.settleGate = {
            asked += 1
            if asked == 1 { await hold.wait() }
        }
        let link = Task { await store.handle(url: h.link(code)) }
        await wait(until: { asked == 1 })
        #expect(asked == 1, "the link waits for StoreKit")
        await store.activate()
        hold.isOpen = true
        await link.value
    }

    /// The code waits already (StoreKit gave no answer), the activation sends it, and the link comes in between.
    private func activationThenLink(_ h: ReferralHarness, _ store: ReferralStore) async {
        h.money.firstPurchaseHangs = 5
        await store.handle(url: h.link(code))
        #expect(store.pendingCode == code)
        #expect(store.route == nil)
        h.money.firstPurchaseHangs = 0.2
        let hold = Hold()
        h.money.firstPurchaseGate = { await hold.wait() }
        let reads = h.money.firstPurchaseReads
        let activation = Task { await store.activate() }
        await wait(until: { h.money.firstPurchaseReads != reads })
        #expect(h.money.firstPurchaseReads == reads + 1, "the activation reads StoreKit for the code")
        var came = false
        let link = Task {
            came = true
            await store.handle(url: h.link(code))
        }
        await wait(until: { came })
        hold.isOpen = true
        await link.value
        await activation.value
    }

    @Test("WI6-5: a person with a plan gets \"You already have Cloudfull\", in both orders", arguments: [true, false])
    func linkAnswersAPayer(linkFirst: Bool) async {
        let h = ReferralHarness()
        h.appTransactionLimit = 3
        let store = await payer(h, paidPerson)
        if linkFirst { await linkThenActivation(h, store) } else { await activationThenLink(h, store) }
        #expect(store.route == .alreadyHave)
        #expect(store.pendingCode == nil)
    }

    @Test("WI6-5: a person whose plan ended gets the box with \"had a plan\", in both orders", arguments: [true, false])
    func linkAnswersAnEndedPlan(linkFirst: Bool) async {
        let h = ReferralHarness()
        h.appTransactionLimit = 3
        let store = await payer(h, endedPerson)
        if linkFirst { await linkThenActivation(h, store) } else { await activationThenLink(h, store) }
        #expect(store.route == .codeBox(code: code, hadPlan: true))
        #expect(store.pendingCode == nil)
    }

    @Test("WI6-5: a new person: one claim goes to the server")
    func linkOfANewPersonClaimsOnce() async {
        let h = ReferralHarness()
        let store = await h.ready()
        await linkThenActivation(h, store)
        #expect(h.server.claimCalls.count == 1)
        #expect(store.claimCode == code)
    }

    // MARK: the third repairs: the review of the second ones

    /// The server fails the first claim only, or every claim.
    private func failClaims(_ h: ReferralHarness, _ failure: ServerFailure, always: Bool) {
        h.server.beforeAnswer = { [unowned server = h.server] in
            let calls = server.claimCalls.count
            server.failure = calls == 1 || (always && calls > 1) ? failure : nil
        }
    }

    @Test("S1: the link's claim fails one time, and the retry stood back for it: it goes one more time",
          arguments: [ServerFailure.offline, .busy])
    func linkClaimGoesAgain(failure: ServerFailure) async {
        let h = ReferralHarness()
        let store = await h.ready()
        failClaims(h, failure, always: false)
        await linkThenActivation(h, store)
        #expect(h.server.claimCalls.count == 2)
        #expect(store.claimCode == code)
        #expect(store.pendingCode == nil)
    }

    @Test("S1: a server that always fails gets the code two times, and the code waits",
          arguments: [ServerFailure.offline, .busy])
    func linkClaimGoesTwoTimesAtMost(failure: ServerFailure) async {
        let h = ReferralHarness()
        let store = await h.ready()
        failClaims(h, failure, always: true)
        await linkThenActivation(h, store)
        #expect(h.server.claimCalls.count == 2)
        #expect(store.pendingCode == code)
    }

    @Test("S1: a link with no retry behind it sends its code one time")
    func linkAloneClaimsOneTime() async {
        let h = ReferralHarness()
        let store = await h.ready()
        failClaims(h, .busy, always: true)
        await store.handle(url: h.link(code))
        #expect(h.server.claimCalls.count == 1)
        #expect(store.pendingCode == code)
    }

    @Test("S1: a code from before the first purchase also goes one more time")
    func boughtCodeGoesAgain() async {
        let h = ReferralHarness()
        h.money.referralPerson = paidPerson
        h.money.firstPurchase = h.now + 10
        let store = await h.ready()
        failClaims(h, .busy, always: false)
        await linkThenActivation(h, store)
        #expect(h.server.claimCalls.count == 2)
        #expect(store.pendingCode == nil)
    }

    @Test("S2: an activation that waited for its turn starts no check after a leave")
    func noCheckForALeftApp() async {
        let h = ReferralHarness()
        let store = await tapped(h)
        await store.pollRedeem()
        store.priceVisitEnded()
        let hold = Hold()
        h.money.pollGate = { await hold.wait() }
        let first = Task { await store.activate() }
        await wait(until: { h.money.polls != 1 })
        #expect(h.money.polls == 2)
        h.now += 60
        #expect(await store.startFreeMonth(source: nil) == .opened)
        // `came` and the first step of `activate` run in one turn, so the second one waits for its turn now.
        var came = false
        let second = Task {
            came = true
            await store.activate()
        }
        await wait(until: { came })
        store.priceVisitEnded()
        hold.isOpen = true
        await first.value
        await second.value
        #expect(h.money.polls == 2, "the app is in the background")
        #expect(checkedTap(h) != h.now)
        #expect(!store.offerFellBack)
        // The next return checks the tap.
        await store.activate()
        #expect(h.money.polls == 3)
        #expect(checkedTap(h) == h.now)
        #expect(!store.isRedeeming)
    }

    @Test("S3: the same link two times: the run that ends first leaves the code to the other one")
    func twoTapsOnOneLink() async {
        let h = ReferralHarness()
        h.appTransactionLimit = 3
        let store = await payer(h, paidPerson)
        var asked = 0
        let hold = Hold()
        h.money.settleGate = {
            asked += 1
            if asked == 2 { await hold.wait() }
        }
        // StoreKit gives the first one no answer, so it ends early.
        h.money.firstPurchaseHangs = 5
        let reads = h.money.firstPurchaseReads
        let first = Task { await store.handle(url: h.link(code)) }
        await wait(until: { h.money.firstPurchaseReads != reads })
        #expect(h.money.firstPurchaseReads == reads + 1)
        h.money.firstPurchaseHangs = 0.2
        let second = Task { await store.handle(url: h.link(code)) }
        await wait(until: { asked == 2 })
        #expect(asked == 2, "the second one is under way before the first one ends")
        await first.value
        await store.activate()
        hold.isOpen = true
        await second.value
        #expect(store.route == .alreadyHave)
        #expect(store.pendingCode == nil)
    }
}
