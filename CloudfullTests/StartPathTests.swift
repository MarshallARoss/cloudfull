//
//  StartPathTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

@Suite("StartPathTests")
@MainActor
struct StartPathTests {

    private func freshDefaults() -> UserDefaults {
        let name = "StartPathTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func store(_ defaults: UserDefaults, debugLetter: StartPath? = nil) -> StartPathStore {
        StartPathStore(defaults: defaults, takesPart: true, debugLetter: debugLetter, adFirstItem: {}, adFirstEmpty: {},
                       usage: nil)
    }

    private func storeB(_ defaults: UserDefaults) -> StartPathStore {
        store(defaults, debugLetter: .b)
    }

    /// A store that reads the saved letter, as the app does at the next launch.
    private func savedB() -> (UserDefaults, StartPathStore) {
        let defaults = freshDefaults()
        defaults.set("B", forKey: StartPathStore.letterKey)
        return (defaults, store(defaults))
    }

    /// Waits at most 2 seconds for work that runs in the store's own task.
    private func wait(until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: The letter

    @Test("The price is due once for each time the app opens")
    func priceOncePerOpen() {
        let paths = storeB(freshDefaults())
        #expect(paths.priceIsDue)
        paths.priceCameUp()
        #expect(!paths.priceIsDue)
        paths.appWentToBackground()
        #expect(paths.priceIsDue)
    }

    @Test("After a return the price waits for the store, and an answer from an earlier return does not count")
    func priceWaitsForTheStore() {
        let paths = storeB(freshDefaults())
        #expect(!paths.waitsForStoreRead)
        paths.appWentToBackground()
        let first = paths.departures
        paths.appWentToBackground()
        paths.storeWasRead(after: first)
        #expect(paths.waitsForStoreRead)
        paths.storeWasRead(after: paths.departures)
        #expect(!paths.waitsForStoreRead)
    }

    // MARK: The first run

    @Test("The flow counts the videos once; A shows the tutorial, old B goes on without it, new B stays on Keep the best",
          arguments: [(StartPath.a, false), (.b, false), (.b, true)])
    func oneCount(path: StartPath, newB: Bool) async {
        let defaults = freshDefaults()
        defaults.set("walkthrough", forKey: OnboardingFlowStore.stageKey)
        var counts = 0, filters = 0
        let flow = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { counts += 1; return 12 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
            startPath: { path }, firstOpenFilter: { filters += 1 }, isNewB: newB)
        await wait { flow.state.videosFound != nil && filters > 0 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(counts == 1)
        #expect(filters == 1)
        #expect(flow.state.stage == (path == .a || newB ? .walkthrough : .notifications))
        #expect((flow.state.screen == .walkthrough) == (path == .a))
        #expect((flow.state.screen == .subscribe) == newB)
    }

    // MARK: Who sees the price

    private func entitlements(_ access: String, pathBHolds: Bool, defaults: UserDefaults? = nil) async -> Entitlements {
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: defaults ?? freshDefaults(), isOnline: { true },
                             launchArguments: ["-cloudfull-access=\(access)"], startPathHolds: { pathBHolds })
        await e.refresh()
        return e
    }

    @Test("Legacy, Lifetime, Monthly and trial people never get a price, on either path",
          arguments: ["legacy", "lifetime", "monthly", "trial"], [true, false])
    func payersNeverSeeThePrice(access: String, pathBHolds: Bool) async {
        let e = await entitlements(access, pathBHolds: pathBHolds)
        #expect(e.gate == .full)
        #expect(e.plainGate == .full)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == nil)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
    }

    @Test("No plan, path B before Empty Bin: a price with a close button at an open, and never the hard one")
    func closablePriceOnB() async {
        let e = await entitlements("none", pathBHolds: true)
        #expect(e.gate == .full && e.plainGate == .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil)
        e.raiseEachOpenPrice(canPresent: false)
        #expect(e.paywallRequest == nil)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == .eachOpen)
        #expect(e.paywallCanClose)
        e.closePaywallByPerson()
        #expect(e.paywallRequest == nil)
        #expect(e.paywallRaisedAgo == nil, "the hard price that comes next must not wait for this one")
    }

    @Test("No plan, path A or path B after Empty Bin: only the price with no close button")
    func hardPriceForAll() async {
        let e = await entitlements("none", pathBHolds: false)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == nil)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        #expect(!e.paywallCanClose)
        e.closePaywallByPerson()
        #expect(e.paywallRequest == .hardGate)
    }

    @Test("A person who had a plan or a trial before does not get the open door of path B")
    func hadPlanIsHard() async {
        let defaults = freshDefaults()
        defaults.set(true, forKey: Entitlements.hadPlanKey)
        let e = await entitlements("none", pathBHolds: true, defaults: defaults)
        #expect(e.gate == .hardPaywall)
    }

    @Test("An old install gets no letter and nothing is saved")
    func oldInstall() {
        let defaults = freshDefaults()
        let paths = store(defaults)
        paths.begin(isNewInstall: false, savedStage: nil)
        #expect(paths.letterNow() == .a)
        #expect(paths.letter == nil)
        #expect(defaults.string(forKey: StartPathStore.letterKey) == nil)
        #expect(defaults.object(forKey: StartPathStore.newInstallKey) == nil)
    }

    @Test("A new install always gets B and keeps it")
    func newInstall() {
        let defaults = freshDefaults()
        let first = store(defaults)
        first.begin(isNewInstall: true, savedStage: nil)
        #expect(first.letter == .b)
        #expect(defaults.string(forKey: StartPathStore.letterKey) == "B")

        let second = store(defaults)
        second.begin(isNewInstall: false, savedStage: .done)
        #expect(second.letterNow() == .b)
    }

    // MARK: The tips on the feed

    @Test("The swipe tip is alone until the first swipe, whatever else was used")
    func swipeFirst() {
        #expect(StartTip.onFeed(done: [], canShrinkHere: true, binCount: 0) == [.swipe])
        #expect(StartTip.onFeed(done: [.keep, .delete, .filter], canShrinkHere: true, binCount: 1) == [.swipe])
    }

    @Test("After the first swipe all three tools show at once; Keep has no tip")
    func allTools() {
        #expect(StartTip.onFeed(done: [.swipe], canShrinkHere: true, binCount: 0) == [.share, .shrink, .delete])
        #expect(!StartTip.tools.contains(.keep))
    }

    @Test("No shrink tip on a video that cannot be shrunk")
    func noShrinkTip() {
        #expect(StartTip.onFeed(done: [.swipe], canShrinkHere: false, binCount: 0) == [.share, .delete])
    }

    @Test("Each used tool goes, also one that was used before the first swipe")
    func usedToolsGo() {
        for tool in StartTip.tools {
            #expect(StartTip.onFeed(done: [.swipe, tool], canShrinkHere: true, binCount: 1) == Set(StartTip.tools).subtracting([tool]))
        }
    }

    @Test("A drag to any other page is the swipe, the end page too, also with a deck of one video")
    func dragToTheEndPage() {
        func counts(_ from: String, _ to: String) -> Bool {
            StartTip.dragIsASwipe(from: from, to: to, deck: ["one"], endPage: "end")
        }
        #expect(counts("one", "end"))
        #expect(counts("end", "one"))
        #expect(!counts("one", "one"))
        #expect(!counts("gone", "one"))
        #expect(!counts("one", "gone"))
    }

    @Test("One video and no end page: nothing to swipe to, so the tools come at once")
    func onePage() {
        #expect(!StartTip.canSwipe(deckCount: 1, hasEndPage: false))
        #expect(StartTip.onFeed(done: [], canShrinkHere: true, binCount: 0, canSwipe: false) == [.share, .shrink, .delete])
    }

    @Test("Two videos, or one video and the end page: the swipe comes first")
    func twoPages() {
        #expect(StartTip.canSwipe(deckCount: 2, hasEndPage: false))
        #expect(StartTip.canSwipe(deckCount: 1, hasEndPage: true))
        #expect(StartTip.onFeed(done: [], canShrinkHere: true, binCount: 0, canSwipe: true) == [.swipe])
    }

    @Test("One video with the tools used: the filter, then the bin, with no swipe")
    func onePageUpToTheFilter() {
        let done: Set<StartTip> = [.share, .shrink, .delete]
        #expect(StartTip.onFeed(done: done, canShrinkHere: false, binCount: 1, canSwipe: false) == [.filter])
        #expect(StartTip.onFeed(done: done.union([.filter]), canShrinkHere: false, binCount: 1, canSwipe: false) == [.bin])
    }

    @Test("With no video, the swipe and the tools do not hold up the filter and the bin")
    func noVideos() {
        for done in [Set<StartTip>(), [.swipe], [.share]] {
            #expect(StartTip.onFeed(done: done, canShrinkHere: false, binCount: 0, hasVideos: false) == [.filter])
        }
        #expect(StartTip.onFeed(done: [.filter], canShrinkHere: false, binCount: 2, hasVideos: false) == [.bin])
        #expect(StartTip.onFeed(done: [.filter], canShrinkHere: false, binCount: 0, hasVideos: false) == [])
    }

    @Test("Closing the filter at its tip brings the bin tip, or Delete with an empty bin")
    func filterClosedAtTip() {
        let (_, paths) = savedB()
        for tool in [StartTip.swipe, .share, .delete] { paths.did(tool) }
        #expect(paths.tips(canShrinkHere: false, binCount: 1) == [.filter])
        paths.filterMenuClosed(openedAtTip: false)
        #expect(paths.tips(canShrinkHere: false, binCount: 1) == [.filter])
        paths.filterMenuClosed(openedAtTip: true)
        #expect(paths.done.contains(.filter))
        #expect(paths.tips(canShrinkHere: false, binCount: 1) == [.bin])
        #expect(paths.tips(canShrinkHere: false, binCount: 0) == [.delete])
    }

    @Test("Delete before Shrink: the deleted video does not bring the filter tip; the next video shows Shrink")
    func deleteBeforeShrink() {
        let done: Set<StartTip> = [.swipe, .share, .delete]
        // The deleted video is in the bin, so it cannot be shrunk now. It gives no answer.
        #expect(StartTip.shrinkAnswer(canShrinkNow: false, isShrinkable: true, done: done, canSwipe: true) == nil)
        // The next video can be shrunk: Shrink, not the filter.
        let next = StartTip.shrinkAnswer(canShrinkNow: true, isShrinkable: true, done: done, canSwipe: true)
        #expect(next == true)
        #expect(StartTip.onFeed(done: done, canShrinkHere: next ?? false, binCount: 1) == [.shrink])
    }

    @Test("The page answers when Shrink was used, when the video is not one to shrink, and when there is no other page")
    func shrinkAnswers() {
        let open: Set<StartTip> = [.swipe, .share, .delete]
        #expect(StartTip.shrinkAnswer(canShrinkNow: false, isShrinkable: true, done: open.union([.shrink]), canSwipe: true) == false)
        #expect(StartTip.shrinkAnswer(canShrinkNow: false, isShrinkable: false, done: open, canSwipe: true) == false)
        #expect(StartTip.shrinkAnswer(canShrinkNow: false, isShrinkable: true, done: open, canSwipe: false) == false)
        #expect(StartTip.shrinkAnswer(canShrinkNow: true, isShrinkable: true, done: [], canSwipe: false) == true)
    }

    @Test("Shrink alone does not hold up the filter; then the bin, or Delete again with an empty bin")
    func filterThenBin() {
        let done: Set<StartTip> = [.swipe, .share, .delete]
        #expect(StartTip.onFeed(done: done, canShrinkHere: true, binCount: 1) == [.shrink])
        #expect(StartTip.onFeed(done: done, canShrinkHere: false, binCount: 1) == [.filter])
        let filtered = done.union([.filter])
        #expect(StartTip.onFeed(done: filtered, canShrinkHere: false, binCount: 2) == [.bin])
        #expect(StartTip.onFeed(done: filtered, canShrinkHere: false, binCount: 0) == [.delete])
    }

    // MARK: The store on path B

    @Test("Old B holds the hard price until the You cleared screen is closed")
    func hardPriceOnB() {
        let (_, paths) = savedB()
        #expect(paths.holdsHardPrice)
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        #expect(paths.cleared == StartPathStore.Cleared(bytes: 10, isEstimated: false))
        #expect(paths.holdsHardPrice)
        paths.clearedClosed()
        #expect(paths.cleared == nil)
        #expect(!paths.holdsHardPrice)
    }

    @Test("Old B: after a relaunch on the You cleared screen the hard price is not held")
    func hardPriceAfterRelaunch() {
        let (defaults, paths) = savedB()
        paths.binWasEmptied(bytes: 10, isEstimated: true)
        let next = store(defaults)
        #expect(next.binEmptied)
        #expect(!next.holdsHardPrice)
    }

    @Test("A never holds the hard price, shows no cleared screen and counts no tip")
    func nothingOnA() {
        let defaults = freshDefaults()
        let paths = store(defaults, debugLetter: .a)
        #expect(!paths.holdsHardPrice)
        paths.did(.keep)
        #expect(paths.done.isEmpty)
        #expect(!paths.binWasEmptied(bytes: 10, isEstimated: false))
        #expect(!paths.holdsHardPrice)
        #expect(paths.cleared == nil)
        #expect(defaults.stringArray(forKey: StartPathStore.doneKey) == nil)
    }

    @Test("binWasEmptied is true only the first time")
    func emptiedOnce() {
        let paths = storeB(freshDefaults())
        #expect(paths.binWasEmptied(bytes: 10, isEstimated: false))
        #expect(!paths.binWasEmptied(bytes: 20, isEstimated: false))
        paths.clearedClosed()
        #expect(!paths.binWasEmptied(bytes: 30, isEstimated: false))
        #expect(paths.cleared == nil)
    }

    @Test("Each tip counts once and is saved")
    func tipOnce() {
        let defaults = freshDefaults()
        let paths = storeB(defaults)
        paths.did(.keep)
        paths.did(.keep)
        #expect(paths.done == [.keep])
        #expect(defaults.stringArray(forKey: StartPathStore.doneKey) == ["keep"])
    }
}
