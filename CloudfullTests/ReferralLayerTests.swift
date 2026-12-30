//
//  ReferralLayerTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Testing
import UIKit
@testable import Cloudfull

/// The order of the referral screens with the streak message, the price screen, the push question and the rating;
/// what waits for a link; and the message of the share sheet.
@MainActor
@Suite("ReferralLayerTests", .serialized)
struct ReferralLayerTests {

    private func paying(_ h: ReferralHarness) {
        h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true)
    }

    private func giftDue() async -> (ReferralHarness, ReferralStore) {
        let h = ReferralHarness()
        paying(h)
        let store = await h.ready()
        store.binWasEmptied(freedBytes: 5_000_000_000)
        return (h, store)
    }

    private func next(_ store: ReferralStore, cover: ReferralCover? = nil,
                      _ edit: (inout ReferralCoverMoment) -> Void = { _ in }) -> ReferralScreenItem? {
        var moment = ReferralCoverMoment(gate: MessageGate())
        edit(&moment)
        return ReferralQueue.next(store: store, cover: cover ?? ReferralCover(), moment: moment)
    }

    // MARK: The order

    @Test("The streak message goes first: its screen, its pill, and a message that is due")
    func streakFirst() async {
        let (_, store) = await giftDue()
        #expect(next(store) == .gift(.monthly))
        #expect(next(store) { $0.streakCoverUp = true } == nil)
        #expect(next(store) { $0.streakPillUp = true } == nil)
        #expect(next(store) { $0.streakMessageDue = true } == nil)
    }

    @Test("The price screen, the onboarding, a sheet and the rating go first")
    func priceFirst() async {
        let (_, store) = await giftDue()
        #expect(next(store) { $0.gate.paywallUp = true } == nil)
        #expect(next(store) { $0.gate.priceWaits = true } == nil)
        #expect(next(store) { $0.gate.accessReadSettled = false } == nil)
        #expect(next(store) { $0.gate.onboardingUp = true } == nil)
        #expect(next(store) { $0.gate.sheetOpen = true } == nil)
        #expect(next(store) { $0.gate.ratingDue = true } == nil)
        #expect(next(store) { $0.gate.onSettingsTab = true } == nil)
        #expect(next(store) { $0.gate.appActive = false } == nil)
    }

    @Test("One of our screens at a time")
    func oneAtATime() async {
        let (_, store) = await giftDue()
        let cover = ReferralCover()
        cover.present(.alreadyHave)
        #expect(next(store, cover: cover) == nil)
        cover.dismiss()
        #expect(next(store, cover: cover) == .gift(.monthly))
    }

    @Test("The gift goes before the push question, and the question comes after it")
    func pushAfterGift() async {
        let (_, store) = await giftDue()
        _ = await store.shareTapped(from: .settings)
        store.shareFinished(activity: nil)
        #expect(store.pushAskDue)
        #expect(next(store) == .gift(.monthly))
        store.giftScreenShown()
        #expect(next(store) == .pushAsk)
        #expect(next(store) { $0.streakMessageDue = true } == nil)
        store.pushQuestionShown()
        #expect(next(store) == nil)
    }

    @Test("\"Your free month is added\" shows on Settings too, and waits for the price from StoreKit")
    func added() async {
        let h = ReferralHarness()
        paying(h)
        h.defaults.set(true, forKey: ReferralStore.Key.addedDue)
        let store = await h.ready()
        #expect(next(store) == nil)
        #expect(next(store) { $0.monthlyPrice = "$1" } == .added(price: "$1"))
        #expect(next(store) { $0.monthlyPrice = "$1"; $0.gate.onSettingsTab = true } == .added(price: "$1"))
        #expect(next(store) { $0.monthlyPrice = "$1"; $0.gate.paywallUp = true } == nil)
    }

    @Test("A screen that is due holds the rating question until it was seen")
    func rating() async {
        let (_, store) = await giftDue()
        #expect(store.holdsRating)
        var state = ReviewPromptState(
            entitled: true, installDate: Date(timeIntervalSinceNow: -30 * 86_400), now: Date(), lastRequestDate: nil,
            lastRequestVersion: nil, currentVersion: "1.3.15", isOnboarding: false, isPaywallShown: false,
            isSheetPresented: false, isAppActive: true)
        let bigBin = ReviewPromptTrigger.binEmptied(bytesFreed: 5_000_000_000)
        #expect(ReviewPromptPolicy.shouldAsk(bigBin, state: state))
        state.isReferralDueOrUp = store.holdsRating
        #expect(!ReviewPromptPolicy.shouldAsk(bigBin, state: state))
        store.giftScreenShown()
        state.isReferralDueOrUp = store.holdsRating
        #expect(ReviewPromptPolicy.shouldAsk(bigBin, state: state))
    }

    @Test("A gift that was due before a restart shows one time after it")
    func restart() async {
        let (h, _) = await giftDue()
        let second = h.store()
        #expect(next(second) == .gift(.monthly))
        second.giftScreenShown()
        let third = h.store()
        #expect(next(third) == nil)
        third.binWasEmptied(freedBytes: 5_000_000_000)
        #expect(next(third) == nil)
    }

    @Test("With the switch off nothing shows")
    func switchOff() async {
        let h = ReferralHarness()
        paying(h)
        h.server.configData = Data(#"{"referral":false,"trialCode":false,"preview":[]}"#.utf8)
        h.defaults.set(true, forKey: ReferralStore.Key.giftDue)
        h.defaults.set(true, forKey: ReferralStore.Key.addedDue)
        let store = await h.ready()
        #expect(!store.isOn)
        #expect(next(store) { $0.monthlyPrice = "$1" } == nil)
        #expect(!store.holdsRating)
        store.shareFinished(activity: nil)
        #expect(!store.pushAskDue)
    }

    // MARK: The cover

    @Test("The sky look is on for the streak screen and for a referral screen")
    func skyCover() {
        let streak = StreakCover(count: { _ in })
        let referral = ReferralCover()
        let sky = SkyCover(streak: streak, referral: referral)
        #expect(!sky.isUp)
        referral.present(.pushAsk)
        #expect(sky.isUp)
        streak.present(.welcomeBack(best: 12), day: "2026-12-29")
        referral.dismiss()
        #expect(sky.isUp)
        streak.dismiss()
        #expect(!sky.isUp)
    }

    // MARK: Links

    @Test("A link to the share screen or the friend screen never goes behind the price screen")
    func routesBehindThePrice() {
        for route in [ReferralRoute.share, .alreadyHave] {
            #expect(ReferralRouteRule.step(route, .init()) == .present)
            #expect(ReferralRouteRule.step(route, .init(priceUp: true)) == .drop)
            #expect(ReferralRouteRule.step(route, .init(priceRising: true)) == .drop)
            #expect(ReferralRouteRule.step(route, .init(onboardingUp: true)) == .drop)
            #expect(ReferralRouteRule.step(route, .init(photosReadable: false)) == .drop)
            #expect(ReferralRouteRule.step(route, .init(factsSettled: false)) == .wait)
            #expect(ReferralRouteRule.step(route, .init(screenBusy: true)) == .wait)
        }
    }

    @Test("The code box belongs to the price screen while that is up, and waits for everything else")
    func codeBoxRoute() {
        let route = ReferralRoute.codeBox(code: "K7MWP4XR", hadPlan: false)
        #expect(ReferralRouteRule.step(route, .init()) == .present)
        #expect(ReferralRouteRule.step(route, .init(priceUp: true)) == .priceScreenHandles)
        #expect(ReferralRouteRule.step(route, .init(priceRising: true)) == .wait)
        #expect(ReferralRouteRule.step(route, .init(onboardingUp: true)) == .wait)
        #expect(ReferralRouteRule.step(route, .init(screenBusy: true)) == .wait)
    }

    @Test("The delete question shows in every state, only not while the price is on its way up")
    func deleteRoute() {
        #expect(ReferralRouteRule.step(.delete, .init()) == .present)
        #expect(ReferralRouteRule.step(.delete, .init(priceUp: true)) == .present)
        #expect(ReferralRouteRule.step(.delete, .init(onboardingUp: true, photosReadable: false, screenBusy: true))
                == .present)
        #expect(ReferralRouteRule.step(.delete, .init(priceRising: true)) == .wait)
    }

    @Test("Apple's alert has Cancel and a red Delete, and a failure has a line")
    func deleteAlert() {
        let alert = DeleteLinkAlert.make {}
        #expect(alert.title == ReferralCopy.DeleteLink.title)
        #expect(alert.message == ReferralCopy.DeleteLink.message)
        #expect(alert.actions.map(\.title) == [ReferralCopy.DeleteLink.cancel, ReferralCopy.DeleteLink.delete])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        #expect(DeleteLinkAlert.failureMessage(.done) == nil)
        #expect(DeleteLinkAlert.failureMessage(.offline) == ReferralCopy.CodeBox.offline)
        #expect(DeleteLinkAlert.failureMessage(.busy) == ReferralCopy.CodeBox.serverProblem)
    }

    // MARK: The share sheet

    @Test("The message and the link go to the share sheet, and finished tells if a share happened")
    func shareMessage() {
        let coordinator = ShareCoordinator(purgesShareDirectory: false)
        let link = URL(string: "https://get.cloudfull.app/f/TSHARERA")!
        var finished: [String?] = []
        #expect(coordinator.presentMessage(text: "words", url: link) { finished.append($0) })
        #expect(!coordinator.presentMessage(text: "words", url: link) { finished.append($0) })
        let items = coordinator.presentedShare?.activityItems ?? []
        #expect(items.count == 2)
        #expect(items.last as? URL == link)
        #expect(coordinator.presentedShare?.isWalkthrough == true)

        coordinator.shareSheetFinished(activityType: .message, completed: true)
        #expect(finished == [UIActivity.ActivityType.message.rawValue])
        #expect(coordinator.presentedShare == nil)
        #expect(coordinator.probeState == .idle)

        coordinator.presentMessage(text: "words", url: link) { finished.append($0) }
        coordinator.shareSheetFinished(activityType: .message, completed: false)
        coordinator.presentMessage(text: "words", url: link) { finished.append($0) }
        coordinator.cancelShare()
        #expect(finished == [UIActivity.ActivityType.message.rawValue, nil, nil])
    }

    @Test("The message is a String with a link placeholder, and AirDrop gets the link alone")
    func shareItem() {
        let link = URL(string: "https://get.cloudfull.app/f/TSHARERA")!
        let source = ShareMessageItemSource(text: "words", link: link)
        let sheet = UIActivityViewController(activityItems: [], applicationActivities: nil)
        #expect(source.activityViewControllerPlaceholderItem(sheet) as? URL == link)
        #expect(source.activityViewController(sheet, itemForActivityType: .message) as? String == "words")
        #expect(source.activityViewController(sheet, itemForActivityType: nil) as? String == "words")
        #expect(source.activityViewController(sheet, itemForActivityType: .airDrop) == nil)
    }

    // MARK: Screens

    @Test("Only a long swipe down closes the reward screen, and not while the content scrolls or a button waits")
    func swipe() {
        #expect(RewardSwipe.closes(CGSize(width: 0, height: 200), scrolls: false, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: 80), scrolls: false, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: -200), scrolls: false, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 300, height: 200), scrolls: false, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: 200), scrolls: true, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: 200), scrolls: false, busy: true))
    }

    #if DEBUG
    @Test("The DEBUG argument draws each full screen of the design")
    func debugScreens() {
        for screen in ["3", "7", "10", "12", "13", "23", "29", "33", "35", "37", "39", "40", "41", "41b", "42", "43",
                       "N2", "N3"] {
            #expect(ReferralDebugHost.view(for: screen) != nil, "screen \(screen)")
        }
        #expect(ReferralDebugHost.view(for: "999") == nil)
    }
    #endif
}
