//
//  NewBTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// New B (1.3.15): no price on the first feed, a price with a close button for 48 hours, then none, and the screens
/// after the first Empty Bin. Fresh defaults, a fake clock, no network.
@Suite("NewBTests", .serialized)
@MainActor
struct NewBTests {

    // MARK: Harness

    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(hours: Double) { now += hours * 3600 }
    }

    private final class Counter { var firstItem = 0; var firstEmpty = 0 }

    private func freshDefaults() -> UserDefaults {
        let name = "NewBTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func store(_ defaults: UserDefaults, clock: Clock = Clock(), ads: Counter = Counter(),
                       debugLetter: StartPath? = nil, usage: Usage? = nil) -> StartPathStore {
        StartPathStore(defaults: defaults, takesPart: true, debugLetter: debugLetter, now: { clock.now },
                       adFirstItem: { ads.firstItem += 1 }, adFirstEmpty: { ads.firstEmpty += 1 }, usage: usage)
    }

    private func saveStage(_ stage: OnboardingStage, _ defaults: UserDefaults) {
        defaults.set(stage.rawValue, forKey: OnboardingFlowStore.stageKey)
    }

    /// A new B person whose first part just ended: the feed is open.
    private func atFeed(_ defaults: UserDefaults, clock: Clock, ads: Counter = Counter(), usage: Usage? = nil) -> StartPathStore {
        let paths = store(defaults, clock: clock, ads: ads, usage: usage)
        paths.begin(isNewInstall: true, savedStage: nil)
        saveStage(.feed, defaults)
        paths.firstFeedOpened()
        return paths
    }

    /// The app leaves and comes back, and the store was read.
    private func reopen(_ paths: StartPathStore) {
        paths.appWentToBackground()
        paths.storeWasRead(after: paths.departures)
    }

    private func entitlements(_ defaults: UserDefaults, access: String = "none",
                              holds: @escaping @MainActor () -> Bool) async -> Entitlements {
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: defaults, isOnline: { true },
                             launchArguments: ["-cloudfull-access=\(access)"], startPathHolds: holds)
        await e.refresh()
        return e
    }

    // MARK: P1, the letter

    @Test("A new install is new B at once: letter B, the mark and the source word all, in one call")
    func newInstallIsNewBAtOnce() {
        let defaults = freshDefaults()
        let name = "NewBTests.usage.\(UUID().uuidString)"
        let usageDefaults = UserDefaults(suiteName: name)!
        usageDefaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: usageDefaults)
        let paths = store(defaults, usage: usage)
        #expect(!paths.isNewB && paths.letter == nil)
        paths.begin(isNewInstall: true, savedStage: nil)
        #expect(paths.letter == .b && paths.isNewB)
        #expect(paths.letterNow() == .b)
        #expect(defaults.string(forKey: StartPathStore.letterKey) == "B")
        #expect(defaults.bool(forKey: StartPathStore.newBKey))
        #expect(usage.current.facts["start.path"] == "B")
        #expect(usage.current.facts["start.pathSource"] == "all")
        let next = store(defaults)
        #expect(next.letter == .b && next.isNewB)
    }

    @Test("A saved letter never changes, and with no mark it is not new B", arguments: [StartPath.a, .b])
    func savedLetterNeverChanges(letter: StartPath) {
        let defaults = freshDefaults()
        defaults.set(letter.rawValue, forKey: StartPathStore.letterKey)
        defaults.set(true, forKey: StartPathStore.newInstallKey)
        let paths = store(defaults)
        paths.begin(isNewInstall: false, savedStage: .walkthrough)
        paths.begin(isNewInstall: true, savedStage: nil)
        #expect(paths.letter == letter)
        #expect(!paths.isNewB)
        #expect(!defaults.bool(forKey: StartPathStore.newBKey))
    }

    @Test("A 1.3.14 install that stopped before it had a letter becomes new B; a finished or old install gets none")
    func noLetterFrom1314() {
        let stopped = freshDefaults()
        stopped.set(true, forKey: StartPathStore.newInstallKey)
        let paths = store(stopped)
        paths.begin(isNewInstall: false, savedStage: .photos)
        #expect(paths.letter == .b && paths.isNewB)

        for stage in [OnboardingStage.notifications, .subscribe, .done, .feed] {
            let defaults = freshDefaults()
            defaults.set(true, forKey: StartPathStore.newInstallKey)
            let late = store(defaults)
            late.begin(isNewInstall: false, savedStage: stage)
            #expect(late.letter == nil && !late.isNewB, "stage \(stage)")
        }

        let old = store(freshDefaults())
        old.begin(isNewInstall: false, savedStage: .photos)
        #expect(old.letter == nil && !old.isNewB)
        #expect(old.letterNow() == .a)
    }

    // MARK: P1, the first feed and the 48 hours

    @Test("After the first part no price is due; after a background it is")
    func noPriceOnFirstFeed() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        #expect(!paths.priceIsDue)
        #expect(paths.holdsHardPrice)
        #expect(defaults.object(forKey: StartPathStore.firstFeedKey) as? Date == clock.now)
        paths.appWentToBackground()
        #expect(paths.priceIsDue)
        // A second end of part 1 does not move the date.
        clock.advance(hours: 1)
        paths.firstFeedOpened()
        #expect(defaults.object(forKey: StartPathStore.firstFeedKey) as? Date == clock.now - 3600)
    }

    @Test("47:59 holds, 48:00 at the next open does not, and the close button never goes in the middle of the use")
    func fortyEightHours() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 48 - 1.0 / 60)
        reopen(paths)
        #expect(!paths.freeTimeOver && paths.holdsHardPrice)

        // 48 hours pass while the app is in front: nothing decides.
        clock.advance(hours: 1.0 / 60)
        #expect(!paths.freeTimeOver && paths.holdsHardPrice)
        paths.storeWasRead(after: paths.departures)   // the 5 second limit of the SAME return
        #expect(!paths.freeTimeOver && paths.holdsHardPrice)

        reopen(paths)
        #expect(paths.freeTimeOver && !paths.holdsHardPrice)
        #expect(defaults.bool(forKey: StartPathStore.freeTimeOverKey))
        #expect(paths.tipsAreUp, "the reminder card still waits for the tail")

        // The clock set back keeps the latch.
        clock.advance(hours: -100)
        reopen(paths)
        #expect(paths.freeTimeOver && !paths.holdsHardPrice)
        #expect(!store(defaults, clock: clock).holdsHardPrice)
    }

    @Test("A cold start after 48 hours has the latch before the first frame")
    func coldStartAfter48Hours() {
        let defaults = freshDefaults(), clock = Clock()
        _ = atFeed(defaults, clock: clock)
        clock.advance(hours: 48)
        let next = store(defaults, clock: clock)
        #expect(next.freeTimeOver && !next.holdsHardPrice)
    }

    @Test("An emptied bin never latches; a first-feed date in the future becomes now; a missing date is repaired")
    func datesAndEmptiedBin() {
        let clock = Clock()
        let emptied = freshDefaults()
        let paths = atFeed(emptied, clock: clock)
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        clock.advance(hours: 100)
        reopen(paths)
        #expect(!paths.freeTimeOver)

        let ahead = freshDefaults()
        let early = atFeed(ahead, clock: clock)
        ahead.set(clock.now + 7 * 24 * 3600, forKey: StartPathStore.firstFeedKey)
        reopen(early)
        #expect(!early.freeTimeOver)
        #expect(ahead.object(forKey: StartPathStore.firstFeedKey) as? Date == clock.now)

        let missing = freshDefaults()
        let repaired = atFeed(missing, clock: clock)
        missing.removeObject(forKey: StartPathStore.firstFeedKey)
        reopen(repaired)
        #expect(missing.object(forKey: StartPathStore.firstFeedKey) as? Date == clock.now)

        // Not in part 1: no date is made up before the feed opened.
        let partOne = freshDefaults()
        let early1 = store(partOne, clock: clock)
        early1.begin(isNewInstall: true, savedStage: nil)
        saveStage(.walkthrough, partOne)
        reopen(early1)
        #expect(partOne.object(forKey: StartPathStore.firstFeedKey) == nil)
    }

    @Test("After 48 hours the hold stays until the store was read, and a read that finds a plan raises no price")
    func noWallBeforeTheStoreRead() async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 49)
        paths.appWentToBackground()
        #expect(paths.holdsHardPrice && paths.waitsForStoreRead)

        let payer = await entitlements(freshDefaults(), access: "lifetime", holds: { paths.holdsHardPrice })
        paths.storeWasRead(after: paths.departures)
        #expect(!paths.holdsHardPrice)
        payer.enforceHardGate(canPresent: true)
        #expect(payer.paywallRequest == nil)

        let noPlan = await entitlements(freshDefaults(), holds: { paths.holdsHardPrice })
        noPlan.enforceHardGate(canPresent: true)
        #expect(noPlan.paywallRequest == .hardGate)
    }

    @Test("No latch while the bin is being emptied; a cancelled delete latches at the next open")
    func noWallDuringEmptyBin() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 49)
        paths.binIsEmptying = true
        reopen(paths)
        #expect(!paths.freeTimeOver && paths.holdsHardPrice)
        paths.binIsEmptying = false
        #expect(!paths.freeTimeOver, "the end of the delete decides nothing by itself")
        reopen(paths)
        #expect(paths.freeTimeOver)
    }

    @Test("The end of the 48 hours is counted: in the new session on a return, in the first one at a cold start")
    func freeTimeOverIsCounted() {
        func usage() -> Usage {
            let name = "NewBTests.usage.\(UUID().uuidString)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return Usage(defaults: d)
        }
        let clock = Clock()
        let warm = usage()
        warm.beginSession(cold: true)
        let paths = atFeed(freshDefaults(), clock: clock, usage: warm)
        clock.advance(hours: 49)
        paths.appWentToBackground()
        warm.endSession(by: "background")
        warm.beginSession(cold: false)
        paths.storeWasRead(after: paths.departures)
        #expect(warm.current.counts["start.freeTime.over"] == 1)
        reopen(paths)
        #expect(warm.current.counts["start.freeTime.over"] == 1)

        let defaults = freshDefaults()
        _ = atFeed(defaults, clock: clock)
        clock.advance(hours: 49)
        let cold = usage()
        _ = store(defaults, clock: clock, usage: cold)
        cold.beginSession(cold: true)
        #expect(cold.current.counts["start.freeTime.over"] == 1)
    }

    @Test("Control Center is no open: with no background nothing is decided and no price is due")
    func controlCenterIsNoOpen() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 49)
        paths.storeWasRead(after: paths.departures)   // active, inactive, active: no departure
        #expect(!paths.freeTimeOver && !paths.priceIsDue && paths.holdsHardPrice)
    }

    // MARK: P1, the bin

    @Test("The first Empty Bin holds the price until the tail starts; Keep going says the tail is due, once")
    func holdThroughYouCleared() {
        let defaults = freshDefaults(), ads = Counter()
        let paths = atFeed(defaults, clock: Clock(), ads: ads)
        var estimates = 0, tails = 0
        paths.onFirstEmpty = { estimates += 1 }
        paths.onTailDue = { tails += 1 }
        #expect(!paths.tailIsOwed)
        paths.itemWasQueued()
        #expect(ads.firstItem == 1)
        #expect(paths.binWasEmptied(bytes: 10, isEstimated: false))
        #expect(ads.firstEmpty == 1 && estimates == 1)
        #expect(paths.holdsHardPrice && paths.tailIsOwed)
        paths.clearedClosed()
        #expect(tails == 1)
        #expect(paths.holdsHardPrice && paths.tipsAreUp, "the hold stays until the tail saved its stage")
        paths.clearedClosed()
        #expect(tails == 1)
        saveStage(.notifications, defaults)
        #expect(!paths.holdsHardPrice && !paths.tailIsOwed && !paths.tipsAreUp)
    }

    @Test("Old B stays as before: a price it can close at hour 1,000, a hard one after the first Empty Bin, no ad event")
    func oldBUnchanged() {
        let defaults = freshDefaults(), clock = Clock(), ads = Counter()
        defaults.set("B", forKey: StartPathStore.letterKey)
        defaults.set(true, forKey: StartPathStore.newInstallKey)
        let paths = store(defaults, clock: clock, ads: ads)
        var tails = 0
        paths.onTailDue = { tails += 1 }
        saveStage(.done, defaults)
        paths.firstFeedOpened()
        clock.advance(hours: 1_000)
        reopen(paths)
        #expect(paths.holdsHardPrice && paths.priceIsDue && !paths.freeTimeOver)
        #expect(defaults.object(forKey: StartPathStore.firstFeedKey) == nil)
        paths.itemWasQueued()
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        paths.clearedClosed()
        #expect(!paths.holdsHardPrice && !paths.tailIsOwed && !paths.tipsAreUp)
        #expect(tails == 0 && ads.firstItem == 0 && ads.firstEmpty == 0)
    }

    @Test("A person who has a plan gets no reminder card before the tail, also after 48 hours")
    func reminderCardWaits() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 49)
        reopen(paths)
        #expect(!paths.holdsHardPrice && paths.tipsAreUp)
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        paths.clearedClosed()
        #expect(paths.tipsAreUp)
        saveStage(.notifications, defaults)
        #expect(!paths.tipsAreUp)
    }

    @Test("The launch word newB is for tests: it is new B with no saved mark")
    func forcedNewBSavesNothing() {
        let defaults = freshDefaults()
        let paths = StartPathStore(defaults: defaults, takesPart: true, debugNewB: true, adFirstItem: {}, adFirstEmpty: {},
                                   usage: nil)
        #expect(paths.letter == .b && paths.isNewB && paths.isNewInstall)
        #expect(!defaults.bool(forKey: StartPathStore.newBKey))
        defaults.set("newBKeep", forKey: StartPathStore.debugPathKey)
        let kept = StartPathStore(defaults: defaults, takesPart: true, adFirstItem: {}, adFirstEmpty: {}, usage: nil)
        #expect(kept.letter == .b && kept.isNewB)
    }
}
