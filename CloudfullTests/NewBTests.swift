//
//  NewBTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import SwiftData
@testable import Cloudfull

/// New B (1.3.15): no price until the first Empty Bin, then the screens after it and a price with a close button for 48
/// hours; a price with none 48 hours after the first feed when the bin was never emptied. Fresh defaults, a fake clock, no network.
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

    @Test("Before the bin no price is due: not after the first part, not after a background, not at a cold start")
    func noPriceBeforeTheBin() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        #expect(!paths.priceIsDue)
        #expect(paths.holdsHardPrice)
        #expect(defaults.object(forKey: StartPathStore.firstFeedKey) as? Date == clock.now)
        paths.appWentToBackground()
        #expect(!paths.priceIsDue)
        #expect(!store(defaults, clock: clock).priceIsDue)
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
        #expect(paths.holdsHardPrice, "the price behind the bin has a close button")
        #expect(!paths.tailIsOwed && !paths.tipsAreUp && !paths.priceIsDue)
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

    // MARK: P2, the flow reducer

    /// A flow state plus a log of every effect the reducer returned.
    private struct Sim {
        var s: OnboardingFlowState
        var all: [OnboardingEffect] = []
        var last: [OnboardingEffect] = []

        init(stage: OnboardingStage?, photos: PhotosAccess = .full, notifications: NotificationAnswer? = .undecided,
             unlock: UnlockKnowledge = .locked, gateHard: Bool = true, videos: Int? = 40,
             newB: Bool = true, path: StartPath = .b, owed: Bool = false, launch: Bool = true) {
            s = OnboardingFlowState(stage: stage, photos: photos, notifications: notifications, unlock: unlock,
                                    testShortcut: false, videosFound: videos)
            s.gateHard = gateHard
            s.startPath = path
            s.isNewB = newB
            s.tailIsOwed = owed
            if launch { send(.launched) }
        }

        @discardableResult
        mutating func send(_ e: OnboardingEvent) -> [OnboardingEffect] {
            last = OnboardingFlow.reduce(&s, e)
            all += last
            return last
        }

        mutating func tap(_ b: OnboardingButton) {
            guard let screen = s.screen else { Issue.record("tap \(b) with no screen"); return }
            send(.tapped(b, on: screen))
            send(.slideFinished(s.screen))
        }

        var tracks: [OnboardingAnalyticsEvent] {
            all.compactMap { if case .track(let t) = $0 { return t } else { return nil } }
        }
        var lastTracks: [OnboardingAnalyticsEvent] {
            last.compactMap { if case .track(let t) = $0 { return t } else { return nil } }
        }
        var persists: [OnboardingStage] {
            all.compactMap { if case .persist(let p) = $0 { return p } else { return nil } }
        }
        var shown: [OnboardingScreen] {
            tracks.compactMap { if case .screenShown(let x) = $0 { return x } else { return nil } }
        }
        func count(_ effect: OnboardingEffect) -> Int { all.filter { $0 == effect }.count }
        func count(_ event: OnboardingAnalyticsEvent) -> Int { tracks.filter { $0 == event }.count }
        var presentedPaywalls: Int {
            all.filter {
                switch $0 {
                case .presentPaywall, .presentSavingsPaywall: return true
                default: return false
                }
            }.count
        }
    }

    private static let offer = SavingsOffer(
        libraryGB: 85, photos: 44_801, videos: 3_412, fits: .gb200, smaller: .gb50, deleteGB: 40,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 36, yearlySaving: 24)

    /// A new B person at the feed, whose first Empty Bin and "You cleared" just ended.
    private func tail(notifications: NotificationAnswer? = .undecided, unlock: UnlockKnowledge = .locked,
                      photos: PhotosAccess = .full, gateHard: Bool = true) -> Sim {
        var sim = Sim(stage: .feed, photos: photos, notifications: notifications, unlock: unlock, gateHard: gateHard)
        sim.send(.firstBinEmptied)
        sim.send(.tailDue)
        sim.send(.slideFinished(sim.s.screen))
        return sim
    }

    /// Part 1 from the first open: Welcome, What it does, Allow access, the grant, the count.
    private func partOne(newB: Bool = true, path: StartPath = .b) -> Sim {
        var sim = Sim(stage: nil, photos: .notDetermined, videos: nil, newB: newB, path: path)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        sim.tap(.continue)
        return sim
    }

    @Test("Part 1 of new B: Welcome, What it does, Allow access, then the feed; nothing of the other screens")
    func newBFirstRun() {
        var sim = partOne()
        #expect(sim.s.screen == .allowAccess, "no How it works")
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        #expect(sim.s.stage == .walkthrough && sim.s.screen == nil)
        sim.send(.videosCounted(40))
        #expect(sim.s.stage == .feed && sim.s.screen == nil && sim.s.busy == nil)
        #expect(!sim.s.isPresented(photos: .full) && sim.s.feedMayStart && !sim.s.holdsFeed && sim.s.albumsMayPrewarm)
        #expect(sim.shown == [.welcome, .whatItDoes, .allowAccess])
        #expect(sim.count(OnboardingAnalyticsEvent.completed) == 1)
        #expect(sim.count(.firstPartDone) == 1)
        #expect(sim.count(.settleFactsQuietly) == 1)
        #expect(sim.presentedPaywalls == 0 && sim.count(.startSavingsEstimate) == 0)
        #expect(!sim.s.savingsEstimateStarted && sim.s.savingsDecision == nil)
        #expect(sim.count(OnboardingAnalyticsEvent.autoSkipped(.walkthrough)) == 0)

        // Fewer than 3 videos: the same end, and the skip is counted as before.
        var few = partOne()
        few.tap(.continue)
        few.send(.photosChanged(.limited))
        few.send(.videosCounted(2))
        #expect(few.s.stage == .feed && few.count(OnboardingAnalyticsEvent.autoSkipped(.walkthrough)) == 1)
        #expect(few.s.savingsDecision == nil)
    }

    @Test("Path A and old B keep their first run, and never ask for the facts early", arguments: [StartPath.a, .b])
    func oldPathsUnchanged(path: StartPath) {
        var sim = partOne(newB: false, path: path)
        #expect(sim.s.screen == .howItWorks)
        sim.tap(.continue)
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        sim.send(.videosCounted(40))
        #expect(sim.s.stage == (path == .a ? .walkthrough : .notifications))
        #expect(sim.count(.settleFactsQuietly) == 0 && sim.count(.firstPartDone) == 0)
        #expect(sim.count(.startSavingsEstimate) == 1)
    }

    @Test("Every stage and every Photos answer: a screen, or no overlay. Never an overlay with no way on")
    func eachStageLaunches() {
        let stages: [OnboardingStage?] = [nil, .photos, .walkthrough, .feed, .notifications, .subscribe, .done]
        for newB in [true, false] {
            for stage in stages {
                for photos in [PhotosAccess.notDetermined, .full, .limited, .denied] {
                    for owed in [false, true] {
                        let sim = Sim(stage: stage, photos: photos, videos: 40, newB: newB, owed: owed)
                        let presented = sim.s.isPresented(photos: photos)
                        #expect(!presented || sim.s.screen != nil,
                                "newB \(newB) stage \(String(describing: stage)) photos \(photos) owed \(owed)")
                    }
                }
            }
        }
        for stage in [OnboardingStage.feed, .notifications, .subscribe] {
            let sim = Sim(stage: stage, photos: .notDetermined)
            #expect(sim.s.screen == .allowAccess && sim.s.stage == stage, "stage \(stage)")
            #expect(sim.persists.isEmpty && sim.shown.isEmpty)
        }
    }

    @Test("The first Empty Bin starts one estimate, and Keep going starts no second one")
    func estimateStartsAtEmptyBin() {
        var sim = Sim(stage: .feed)
        #expect(sim.count(.startSavingsEstimate) == 0)
        sim.send(.firstBinEmptied)
        #expect(sim.count(.startSavingsEstimate) == 1 && sim.s.tailIsOwed && sim.s.screen == nil)
        // The answer comes while "You cleared" is up.
        sim.send(.savingsDecided(.show(Self.offer)))
        sim.send(.tailDue)
        #expect(sim.count(.startSavingsEstimate) == 1)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.skip)
        #expect(sim.s.screen == .subscribe && sim.s.savingsDecision == .show(Self.offer))
        sim.tap(.continue)
        #expect(sim.s.screen == .savings)
        #expect(sim.count(OnboardingAnalyticsEvent.laterStage(.savings)) == 1)

        // A tail that starts at a launch starts its own.
        let resumed = Sim(stage: .feed, owed: true)
        #expect(resumed.s.stage == .notifications && resumed.count(.startSavingsEstimate) == 1)

        // Old B and a person with no first part: the event does nothing.
        var old = Sim(stage: .done, newB: false)
        old.send(.firstBinEmptied)
        #expect(old.count(.startSavingsEstimate) == 0 && !old.s.tailIsOwed)
    }

    @Test("Keep going: the price request is cleared, then Notifications, and its buttons work at once")
    func keepGoingStartsTheTail() {
        var sim = Sim(stage: .feed)
        sim.send(.firstBinEmptied)
        sim.send(.tailDue)
        #expect(sim.s.stage == .notifications && sim.s.screen == .notifications)
        #expect(!sim.s.isTransitioning && !sim.s.tailIsOwed && sim.s.holdsFeed && sim.s.feedMayStart)
        let clear = sim.last.firstIndex(of: .clearPrice)!
        let shown = sim.last.firstIndex(of: .track(.screenShown(.notifications)))!
        #expect(clear < shown)
        #expect(sim.persists == [.notifications])
        #expect(sim.count(OnboardingAnalyticsEvent.laterStarted) == 1)
        #expect(sim.count(OnboardingAnalyticsEvent.laterStage(.notifications)) == 1)
        sim.send(.tailDue)   // the sheet's own close: nothing more
        #expect(sim.count(OnboardingAnalyticsEvent.laterStarted) == 1)
    }

    @Test("The sheet went away before the flow heard of the Empty Bin: the tail starts all the same")
    func sheetGoneStartsTheTail() {
        var sim = Sim(stage: .feed)
        sim.send(.tailDue)
        #expect(sim.s.stage == .notifications && sim.s.screen == .notifications)
        #expect(sim.count(.startSavingsEstimate) == 1)

        var old = Sim(stage: .done, newB: false)
        old.send(.tailDue)
        #expect(old.s.stage == .done && old.s.screen == nil && old.all.allSatisfy { $0 != .clearPrice })
    }

    @Test("The tail: Notifications, Keep the best, Savings, the price, then done once")
    func wholeTail() {
        var sim = tail()
        sim.send(.savingsDecided(.show(Self.offer)))
        sim.tap(.skip)
        sim.tap(.continue)
        sim.tap(.startSaving)
        #expect(sim.presentedPaywalls == 1 && sim.s.busy == .paywall && sim.s.stage == .subscribe)
        #expect(sim.count(OnboardingAnalyticsEvent.laterStage(.subscribe)) == 1)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.s.stage == .done && sim.s.screen == nil)
        #expect(sim.count(OnboardingAnalyticsEvent.laterDone) == 1 && sim.count(.tailFinished) == 1)
        #expect(sim.count(OnboardingAnalyticsEvent.completed) == 0)
        #expect(sim.all.allSatisfy { $0 != .finished(replay: false) })
    }

    @Test("A payer sees Notifications and goes in; with notifications on, no screen at all")
    func tailForAPayer() {
        var sim = tail(unlock: .unlocked, gateHard: false)
        #expect(sim.s.screen == .notifications && sim.count(.startSavingsEstimate) == 0)
        sim.tap(.skip)
        #expect(sim.s.stage == .done && sim.s.screen == nil && sim.presentedPaywalls == 0)
        #expect(sim.count(OnboardingAnalyticsEvent.autoSkipped(.subscribe)) == 1 && sim.count(.tailFinished) == 1)

        let on = tail(notifications: .allowed, unlock: .unlocked, gateHard: false)
        #expect(on.s.stage == .done && on.shown.isEmpty && on.presentedPaywalls == 0)
        #expect(on.count(OnboardingAnalyticsEvent.laterDone) == 1)
    }

    @Test("Limited access: Savings is skipped as noFullAccess")
    func tailLimited() {
        var sim = tail(photos: .limited)
        #expect(sim.s.savingsDecision == .skip(.noFullAccess) && sim.count(.startSavingsEstimate) == 0)
        sim.tap(.skip)
        sim.tap(.continue)
        #expect(sim.count(OnboardingAnalyticsEvent.savingsDue(.skipped(.noFullAccess), replay: false)) == 1)
        #expect(sim.all.contains(.presentPaywall(.onboardingEnd)))
    }

    @Test("A kill in the tail resumes on the same screen, counted as a resume of the tail")
    func resumeTail() {
        let five = Sim(stage: .notifications)
        #expect(five.s.screen == .notifications)
        #expect(five.count(OnboardingAnalyticsEvent.laterResumed(.notifications)) == 1)
        #expect(five.count(OnboardingAnalyticsEvent.resumed) == 0)
        let six = Sim(stage: .subscribe)
        #expect(six.s.screen == .subscribe && six.count(.startSavingsEstimate) == 1)
        #expect(six.count(OnboardingAnalyticsEvent.laterResumed(.subscribe)) == 1)
        #expect(six.count(OnboardingAnalyticsEvent.laterStage(.subscribe)) == 0, "a resume does not set the step back")
        // Old B at 5 or 6 keeps the old resume.
        let old = Sim(stage: .subscribe, newB: false)
        #expect(old.count(OnboardingAnalyticsEvent.resumed) == 1)
        #expect(old.count(OnboardingAnalyticsEvent.resumedAt(.subscribe)) == 1)
    }

    @Test("A Photos reset in the tail asks for access only and counts nothing; the tail then goes on")
    func photosResetInTail() {
        var sim = tail()
        sim.tap(.skip)
        let shownBefore = sim.shown
        sim.send(.photosChanged(.notDetermined))
        sim.send(.slideFinished(sim.s.screen))
        #expect(sim.s.screen == .allowAccess && sim.s.stage == .subscribe)
        sim.tap(.continue)
        #expect(sim.shown == shownBefore, "no first-run screen keys for this Allow access")
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        #expect(sim.s.screen == .subscribe && sim.s.busy == nil)
        #expect(sim.count(OnboardingAnalyticsEvent.completed) == 0)

        var atFeed = Sim(stage: .feed)
        atFeed.send(.photosChanged(.notDetermined))
        #expect(atFeed.s.screen == .allowAccess && atFeed.s.stage == .feed)
        atFeed.send(.slideFinished(.allowAccess))
        atFeed.tap(.continue)
        atFeed.send(.photosChanged(.full))
        atFeed.send(.photoRequestFinished)
        #expect(atFeed.s.screen == nil && atFeed.s.stage == .feed && atFeed.s.busy == nil)
        #expect(atFeed.tracks.allSatisfy { if case .screenShown = $0 { return false } else { return true } })
    }

    @Test("Photos denied, then allowed: the rest of part 1, then the feed, with no price")
    func deniedThenAllowed() {
        var sim = partOne()
        sim.tap(.continue)
        sim.send(.photosChanged(.denied))
        sim.send(.photoRequestFinished)
        #expect(sim.s.screen == nil && sim.s.stage == .photos && !sim.s.isPresented(photos: .denied))
        sim.send(.photosChanged(.full))
        sim.send(.videosCounted(40))
        #expect(sim.s.stage == .feed && sim.count(.firstPartDone) == 1 && sim.presentedPaywalls == 0)

        // iOS restarts the app after the change in Settings.
        var next = Sim(stage: .photos, videos: nil)
        #expect(next.s.stage == .walkthrough)
        next.send(.videosCounted(40))
        #expect(next.s.stage == .feed && next.count(.firstPartDone) == 1 && next.presentedPaywalls == 0)
    }

    @Test("The Settings replay of new B: 1, 2, 4, 5, 6 and back; no How it works, no tutorial, no count, no price")
    func replayOfNewB() {
        for notifications in [NotificationAnswer.undecided, .allowed] {
            var sim = Sim(stage: .feed, notifications: notifications, videos: nil)
            sim.send(.replayRequested)
            var screens = [sim.s.screen]
            for _ in 0..<6 where sim.s.isReplay {
                sim.tap(sim.s.screen == .notifications ? .skip : .continue)
                if sim.s.isReplay { screens.append(sim.s.screen) }
            }
            let five: [OnboardingScreen?] = notifications == .allowed ? [] : [.notifications]
            #expect(screens == [.welcome, .whatItDoes, .allowAccess] + five + [.subscribe])
            #expect(sim.presentedPaywalls == 0 && sim.count(.startSavingsEstimate) == 0)
            #expect(sim.count(.finished(replay: true)) == 1 && sim.s.stage == .feed)
        }
    }

    @Test("onboarding.completed is once, and later.done at most once, over the whole path with kills and resets")
    func completedOnce() {
        var all: [OnboardingAnalyticsEvent] = []
        var one = partOne()
        one.tap(.continue)
        one.send(.photosChanged(.full))
        one.send(.videosCounted(40))
        all += one.tracks
        var stage = one.s.stage
        for (reset, kill) in [(true, false), (false, true)] {
            var sim = Sim(stage: stage, owed: stage == .feed)
            sim.send(.slideFinished(sim.s.screen))
            if reset {
                sim.send(.photosChanged(.notDetermined))
                sim.send(.photosChanged(.full))
                sim.send(.slideFinished(sim.s.screen))
            }
            if kill { sim.tap(.skip) }
            all += sim.tracks
            stage = sim.s.stage
        }
        var last = Sim(stage: stage)
        last.send(.slideFinished(last.s.screen))
        last.tap(.continue)
        last.send(.paywallClosed)
        all += last.tracks
        var after = Sim(stage: last.s.stage)
        after.send(.photosChanged(.notDetermined))
        all += after.tracks
        #expect(all.filter { $0 == .completed }.count == 1)
        #expect(all.filter { $0 == .laterDone }.count == 1)
        #expect(all.filter { $0 == .laterStarted }.count == 1)
    }

    // MARK: P3, the flow store

    private final class Sink: OnboardingAnalyticsSink {
        var events: [OnboardingAnalyticsEvent] = []
        func track(_ event: OnboardingAnalyticsEvent) { events.append(event) }
        func contextChanged(_ context: OnboardingUsageContext) {}
        func flowVersionDecided(_ version: String) {}
    }

    /// What the store asked of the app.
    private final class Log {
        var prices = 0, feeds = 0, clears = 0, settles = 0, prefetches = 0, inBackground = false
    }

    /// One launch of a new B person, from what `defaults` holds.
    private func launch(_ defaults: UserDefaults, _ log: Log, sink: Sink? = nil, owed: Bool = false,
                        photos: PhotosAccess = .full, unlock: UnlockKnowledge = .locked,
                        factsWait: Duration = .seconds(30),
                        tailEnded: @escaping () -> Void = {},
                        price: @escaping @MainActor () -> Void = {}) -> OnboardingFlowStore {
        OnboardingFlowStore(
            defaults: defaults, analytics: sink ?? Sink(),
            inputs: .init(photos: photos, unlock: unlock, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            presentPaywall: { _ in log.prices += 1; price() }, adTutorial: {}, candidatesPrefetch: { log.prefetches += 1 },
            factsWait: factsWait,
            presentSavingsPaywall: { _, _ in log.prices += 1; price() },
            startPath: { .b }, isNewB: true, tailIsOwed: owed,
            firstFeedOpened: { log.feeds += 1 }, tailEnded: tailEnded, quietSettle: { log.settles += 1 }, clearPrice: { log.clears += 1 },
            isInBackground: { log.inBackground })
    }

    /// Ends the slide of the screen on top, then taps.
    private func tap(_ flow: OnboardingFlowStore, _ button: OnboardingButton) {
        guard let screen = flow.state.screen else { Issue.record("tap \(button) with no screen"); return }
        flow.send(.slideFinished(screen))
        flow.send(.tapped(button, on: screen))
    }

    private func savedStage(_ defaults: UserDefaults) -> String? {
        defaults.string(forKey: OnboardingFlowStore.stageKey)
    }

    private func wait(_ done: () -> Bool) async {
        for _ in 0..<600 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("A kill at each step of the tail resumes on the right screen; a kill on the price gives the price with an X")
    func killAtEachStep() async {
        let defaults = freshDefaults(), clock = Clock(), log = Log()
        let paths = atFeed(defaults, clock: clock)
        paths.binWasEmptied(bytes: 10, isEstimated: false)   // "You cleared" is up, then the app is killed

        var next = store(defaults, clock: clock)
        #expect(next.tailIsOwed && next.holdsHardPrice)
        var flow = launch(defaults, log, owed: next.tailIsOwed)
        flow.send(.notificationsKnown(.undecided))
        #expect(flow.state.screen == .notifications && log.prices == 0)

        next = store(defaults, clock: clock)
        #expect(!next.tailIsOwed && next.holdsHardPrice && !next.priceIsDue)
        flow = launch(defaults, log)   // killed on Notifications
        flow.send(.notificationsKnown(.undecided))
        #expect(flow.state.screen == .notifications)
        tap(flow, .skip)
        #expect(flow.state.screen == .subscribe)

        flow = launch(defaults, log)   // killed on Keep the best
        #expect(flow.state.screen == .subscribe && savedStage(defaults) == "subscribe")
        flow.send(.savingsDecided(.show(Self.offer)))
        flow.send(.gateChanged(isHard: true))
        tap(flow, .continue)
        #expect(flow.state.screen == .savings && savedStage(defaults) == "subscribe")

        flow = launch(defaults, log)   // killed on Savings: Keep the best again, then Savings
        #expect(flow.state.screen == .subscribe)
        flow.send(.savingsDecided(.show(Self.offer)))
        flow.send(.gateChanged(isHard: true))
        tap(flow, .continue)
        tap(flow, .startSaving)
        #expect(log.prices == 1 && savedStage(defaults) == "done")
        #expect(flow.state.stage == .subscribe && flow.state.busy == .paywall, "done is on disk only")

        flow = launch(defaults, log)   // killed on the price
        #expect(flow.state.stage == .done && flow.state.screen == nil)
        #expect(!flow.state.isPresented(photos: .full))
        next = store(defaults, clock: clock)
        #expect(next.holdsHardPrice && next.priceIsDue)
    }

    @Test("Offline in the tail: the facts never settle, so the person goes in after the wait, with no price")
    func tailOffline() async {
        let defaults = freshDefaults(), log = Log(), sink = Sink()
        saveStage(.subscribe, defaults)
        var ends = 0
        let flow = launch(defaults, log, sink: sink, unlock: .unknown, factsWait: .milliseconds(50),
                          tailEnded: { ends += 1 })
        tap(flow, .continue)
        #expect(flow.state.busy == .facts)
        await wait { flow.state.stage == .done }
        #expect(flow.state.stage == .done && flow.state.screen == nil && log.prices == 0)
        #expect(sink.events.filter { $0 == .laterDone }.count == 1)
        #expect(sink.events.allSatisfy { $0 != .completed })
        #expect(ends == 1, "no price in this open: it comes at the next one")
    }

    @Test("A price that comes due in the background waits for the front; only then is the stage saved as done")
    func price8WaitsForTheFront() {
        let defaults = freshDefaults(), log = Log(), sink = Sink()
        saveStage(.subscribe, defaults)
        let flow = launch(defaults, log, sink: sink)
        tap(flow, .continue)   // waits for the facts
        log.inBackground = true
        flow.send(.gateChanged(isHard: true))
        #expect(flow.state.busy == .paywall && log.prices == 0 && savedStage(defaults) == "subscribe")
        #expect(sink.events.allSatisfy { $0 != .laterStage(.price) })

        log.inBackground = false
        flow.appCameToFront()
        flow.appCameToFront()
        #expect(log.prices == 1 && savedStage(defaults) == "done")
        #expect(sink.events.filter { $0 == .laterStage(.price) }.count == 1)

        // Bought: the flow ends as always.
        flow.send(.paywallClosed)
        #expect(flow.state.stage == .done && flow.state.screen == nil)
        #expect(sink.events.filter { $0 == .laterDone }.count == 1)
    }

    @Test("A price 8 that waited for the front is counted in the session that the return opens")
    func price8IsCountedInTheNewSession() {
        let usage = Usage(defaults: freshDefaults())
        usage.beginSession(cold: true)
        let defaults = freshDefaults(), log = Log()
        saveStage(.subscribe, defaults)
        let flow = launch(defaults, log, price: { usage.paywallShown(.onboardingEnd) })
        tap(flow, .continue)   // waits for the facts
        log.inBackground = true
        usage.endSession(by: "background")
        flow.send(.gateChanged(isHard: true))
        #expect(log.prices == 0)

        // The order of a return: the new session first, then the price that waited.
        log.inBackground = false
        usage.beginSession(cold: false)
        flow.appCameToFront()
        #expect(usage.current.counts["paywall.shown.onboardingEnd"] == 1)
        #expect(usage.current.counts["paywall.hard.shown"] == nil, "this price can close")
        #expect(usage.current.counts["paywall.shownInSession"] == 1)
    }

    @Test("New B: the feed opens after the filter, and no walk-through video is read")
    func filterBeforeFeed() async {
        let defaults = freshDefaults(), log = Log(), sink = Sink(), gate = FeedStartGate()
        saveStage(.walkthrough, defaults)
        var openWhenFiltered: [Bool] = []
        let flow = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 12 }, adTutorial: {},
            candidatesPrefetch: { log.prefetches += 1 }, feedGate: gate, startPath: { .b },
            firstOpenFilter: {
                try? await Task.sleep(for: .milliseconds(100))
                openWhenFiltered.append(gate.isOpen)
            },
            isNewB: true, firstFeedOpened: { log.feeds += 1 })
        #expect(!gate.isOpen)
        await wait { flow.state.stage == .feed }
        #expect(openWhenFiltered == [false] && gate.isOpen)
        #expect(flow.state.videosFound == 12 && log.feeds == 1 && log.prefetches == 0)
        #expect(sink.events.filter { $0 == .completed }.count == 1)
        #expect(sink.events.allSatisfy { $0 != .walkthroughCountTimedOut })
    }

    @Test("A filter later than the time limit holds nothing up: the count is delivered, not a time-out")
    func lateFilter() async {
        let defaults = freshDefaults(), log = Log(), sink = Sink(), gate = FeedStartGate()
        saveStage(.walkthrough, defaults)
        var openWhenFiltered: [Bool] = []
        let flow = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 12 }, adTutorial: {},
            videoCountTimeout: .milliseconds(100), feedGate: gate, startPath: { .b },
            firstOpenFilter: {
                try? await Task.sleep(for: .milliseconds(600))
                openWhenFiltered.append(gate.isOpen)   // the live filter changes nothing when this is true
            },
            isNewB: true, firstFeedOpened: { log.feeds += 1 })
        await wait { flow.state.stage == .feed }
        #expect(flow.state.videosFound == 12 && openWhenFiltered.isEmpty)
        await wait { !openWhenFiltered.isEmpty }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(openWhenFiltered == [true] && log.feeds == 1)
        #expect(sink.events.allSatisfy { $0 != .walkthroughCountTimedOut })
        #expect(sink.events.filter { if case .walkthroughCountMs = $0 { return true } else { return false } }.count == 1)
    }

    @Test("A count later than the time limit: the feed opens, and the filter still runs, too late to change anything")
    func lateCount() async {
        let defaults = freshDefaults(), sink = Sink(), gate = FeedStartGate()
        saveStage(.walkthrough, defaults)
        var openWhenFiltered: [Bool] = []
        let flow = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { try? await Task.sleep(for: .milliseconds(400)); return 12 }, adTutorial: {},
            videoCountTimeout: .milliseconds(100), feedGate: gate, startPath: { .b },
            firstOpenFilter: { openWhenFiltered.append(gate.isOpen) }, isNewB: true, firstFeedOpened: {})
        await wait { flow.state.stage == .feed }
        #expect(sink.events.filter { $0 == .walkthroughCountTimedOut }.count == 1)
        await wait { !openWhenFiltered.isEmpty }
        #expect(openWhenFiltered == [true])
    }

    @Test("New B asks for the facts quietly, one look at a time")
    func quietLook() async {
        let defaults = freshDefaults(), log = Log()
        saveStage(.feed, defaults)
        let flow = launch(defaults, log)
        flow.settleFactsQuietly()   // one runs already (the launch)
        await wait { log.settles == 1 }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(log.settles == 1 && flow.state.screen == nil && flow.state.busy == nil)
        flow.settleFactsQuietly()
        await wait { log.settles == 2 }
        #expect(log.settles == 2)
    }

    @Test("The replay of new B counts no videos")
    func replayAsksForNoCount() async {
        let defaults = freshDefaults(), log = Log()
        saveStage(.feed, defaults)
        var counts = 0
        let flow = OnboardingFlowStore(
            defaults: defaults, analytics: Sink(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { counts += 1; return 12 }, adTutorial: {},
            candidatesPrefetch: { log.prefetches += 1 }, isNewB: true)
        flow.startReplay()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(flow.state.screen == .welcome && counts == 0 && log.prefetches == 0)
    }

    // MARK: P5, the price screens, the ad event, the deck

    @Test("Before the bin a return raises nothing; the price behind the bin and a later open can close; then none can")
    func closeButtonByMoment() async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        let e = await priced(paths)
        reopen(paths)
        #expect(!paths.priceIsDue)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil, "no price before the bin")

        emptyBinAndTail(paths, defaults)
        e.presentOnboardingPaywall()
        e.paywallAppeared()
        #expect(e.paywallRequest == .onboardingEnd && e.paywallCanClose)
        e.closePaywallByPerson()
        e.paywallDisappeared()

        reopen(paths)
        #expect(paths.priceIsDue)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == .eachOpen && e.paywallCanClose)
        e.paywallAppeared()
        e.closePaywallByPerson()
        e.paywallDisappeared()

        clock.advance(hours: 49)
        reopen(paths)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate && !e.paywallCanClose)
    }

    @Test("A person who had a plan before gets the price with no X at the first feed")
    func pastPayerGetsNoX() async {
        let paths = atFeed(freshDefaults(), clock: Clock())
        let defaults = freshDefaults()
        defaults.set(true, forKey: Entitlements.hadPlanKey)
        let e = await entitlements(defaults, holds: { paths.holdsHardPrice })
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate && !e.paywallCanClose)
    }

    @Test("The price behind the bin, still up after 49 hours, loses its X at the return, and the end is counted once")
    func openPriceTurnsHard() async {
        let name = "NewBTests.usage.\(UUID().uuidString)"
        let usageDefaults = UserDefaults(suiteName: name)!
        usageDefaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: usageDefaults)
        usage.beginSession(cold: true)
        let clock = Clock(), defaults = freshDefaults()
        let paths = atFeed(defaults, clock: clock, usage: usage)
        emptyBinAndTail(paths, defaults)
        let e = await priced(paths)
        e.presentOnboardingPaywall()
        e.paywallAppeared()
        #expect(e.paywallCanClose)

        clock.advance(hours: 49)
        reopen(paths)
        #expect(e.paywallRequest == .onboardingEnd && !e.paywallCanClose)
        #expect(usage.current.counts["start.afterBin.over"] == 1)
        e.closePaywallByPerson()
        #expect(e.paywallRequest == .onboardingEnd)
        #expect(usage.current.counts["start.noBin.hardPrice.shown"] == nil)

        // The price with no X of an install that never emptied the bin counts its own key.
        let noBin = atFeed(freshDefaults(), clock: clock, usage: usage)
        clock.advance(hours: 49)
        reopen(noBin)
        let next = await priced(noBin)
        next.enforceHardGate(canPresent: true)
        next.paywallAppeared()
        #expect(usage.current.counts["start.noBin.hardPrice.shown"] == 1)
    }

    // MARK: The price after the bin

    /// A never-paid person whose price screens start the clocks of `paths`.
    private func priced(_ paths: StartPathStore, defaults: UserDefaults? = nil) async -> Entitlements {
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: defaults ?? freshDefaults(), isOnline: { true },
                             launchArguments: ["-cloudfull-access=none"], startPathHolds: { paths.holdsHardPrice },
                             hardPriceAppeared: { paths.hardPriceAppeared() }, priceAppeared: { paths.priceAppeared() })
        await e.refresh()
        return e
    }

    /// The first Empty Bin, "You cleared" and the screens after it, up to the price.
    private func emptyBinAndTail(_ paths: StartPathStore, _ defaults: UserDefaults) {
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        paths.clearedClosed()
        saveStage(.done, defaults)
        paths.priceCameUp()
    }

    private func binPriceDate(_ defaults: UserDefaults) -> Date? {
        defaults.object(forKey: StartPathStore.binPriceKey) as? Date
    }

    @Test("The clock behind the bin starts when its price is on screen, once; old B has no such clock")
    func clockStartsAtPrice8() async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        let e = await priced(paths)
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        #expect(binPriceDate(defaults) == nil)
        clock.advance(hours: 100)
        _ = store(defaults, clock: clock)
        #expect(binPriceDate(defaults) == nil, "a kill in the tail")
        paths.clearedClosed()
        saveStage(.done, defaults)
        e.presentOnboardingPaywall()
        #expect(binPriceDate(defaults) == nil, "a raise is not yet on screen")
        e.paywallAppeared()
        #expect(binPriceDate(defaults) == clock.now)
        let first = clock.now
        clock.advance(hours: 1)
        e.paywallAppeared()
        paths.priceAppeared()
        #expect(binPriceDate(defaults) == first)

        let old = freshDefaults()
        old.set("B", forKey: StartPathStore.letterKey)
        let oldB = store(old, clock: clock)
        oldB.binWasEmptied(bytes: 10, isEstimated: false)
        oldB.priceAppeared()
        #expect(binPriceDate(old) == nil)
    }

    @Test("48 hours after the price behind the bin the next open has no X; 47:59 still has it")
    func fortyEightHoursAfterPrice8() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        clock.advance(hours: 40)
        emptyBinAndTail(paths, defaults)
        paths.priceAppeared()
        clock.advance(hours: 48 - 1.0 / 60)
        reopen(paths)
        #expect(!paths.freeTimeOver && paths.holdsHardPrice, "the first feed, long ago, does not count here")
        clock.advance(hours: 1.0 / 60)
        #expect(!paths.freeTimeOver, "not in the middle of the use")
        #expect(store(freshCopy(defaults), clock: clock).freeTimeOver, "a cold start has the latch at once")
        reopen(paths)
        #expect(paths.freeTimeOver && !paths.holdsHardPrice)
    }

    /// The same saved values in a store of its own, so a look from a cold start does not set the latch of the first.
    private func freshCopy(_ defaults: UserDefaults) -> UserDefaults {
        let copy = freshDefaults()
        for key in [StartPathStore.letterKey, StartPathStore.newBKey, StartPathStore.emptiedKey,
                    StartPathStore.binPriceKey, StartPathStore.firstFeedKey, OnboardingFlowStore.stageKey] {
            copy.set(defaults.object(forKey: key), forKey: key)
        }
        return copy
    }

    @Test("Closing the price behind the bin opens the feed; no second price until the next open, which can close")
    func closedPrice8OpensTheFeed() async {
        let defaults = freshDefaults(), clock = Clock(), log = Log(), sink = Sink()
        let paths = atFeed(defaults, clock: clock)
        paths.binWasEmptied(bytes: 10, isEstimated: false)
        paths.clearedClosed()
        saveStage(.subscribe, defaults)
        let e = await priced(paths)
        let flow = launch(defaults, log, sink: sink, tailEnded: { paths.priceCameUp() },
                          price: { e.presentOnboardingPaywall() })
        tap(flow, .continue)
        flow.send(.gateChanged(isHard: true))
        e.paywallAppeared()
        #expect(e.paywallCanClose)
        e.closePaywallByPerson()
        e.paywallDisappeared()
        flow.send(.paywallClosed)
        #expect(flow.state.stage == .done && flow.state.screen == nil)
        #expect(sink.events.filter { $0 == .laterDone }.count == 1)
        #expect(!paths.priceIsDue)
        reopen(paths)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == .eachOpen && e.paywallCanClose)
    }

    @Test("A kill on the price behind the bin gives a price with an X, before and after it was on screen",
          arguments: [false, true])
    func killOnPrice8GivesX(appeared: Bool) async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        emptyBinAndTail(paths, defaults)
        if appeared { paths.priceAppeared() }
        let next = store(defaults, clock: clock)
        #expect(next.priceIsDue)
        let e = await priced(next)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == .eachOpen && e.paywallCanClose)
    }

    @Test("A tail that ended offline had no price: the next open raises it, and the clock starts there")
    func offlineTailStartsTheClockLater() async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        emptyBinAndTail(paths, defaults)
        #expect(!paths.priceIsDue && binPriceDate(defaults) == nil)
        clock.advance(hours: 100)
        reopen(paths)
        #expect(!paths.freeTimeOver && paths.priceIsDue)
        let e = await priced(paths)
        e.raiseEachOpenPrice(canPresent: true)
        e.paywallAppeared()
        #expect(e.paywallRequest == .eachOpen && e.paywallCanClose && binPriceDate(defaults) == clock.now)
    }

    @Test("The clock set back after the price behind the bin starts its 48 hours again; after the latch it stays")
    func clockSetBackAfterPrice8() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        emptyBinAndTail(paths, defaults)
        paths.priceAppeared()
        clock.advance(hours: -100)
        reopen(paths)
        #expect(!paths.freeTimeOver && binPriceDate(defaults) == clock.now)
        clock.advance(hours: 49)
        reopen(paths)
        clock.advance(hours: -100)
        reopen(paths)
        #expect(paths.freeTimeOver && !paths.holdsHardPrice)
    }

    @Test("No latch behind the bin while the bin is being emptied; the next open latches")
    func laterEmptyBinHoldsTheLatch() {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        emptyBinAndTail(paths, defaults)
        paths.priceAppeared()
        clock.advance(hours: 49)
        paths.binIsEmptying = true
        reopen(paths)
        #expect(!paths.freeTimeOver && paths.holdsHardPrice)
        paths.binIsEmptying = false
        reopen(paths)
        #expect(paths.freeTimeOver)
    }

    @Test("A person who had a plan before has no X behind the bin")
    func pastPayerPrice8HasNoX() async {
        let defaults = freshDefaults(), clock = Clock()
        let paths = atFeed(defaults, clock: clock)
        emptyBinAndTail(paths, defaults)
        let payer = freshDefaults()
        payer.set(true, forKey: Entitlements.hadPlanKey)
        let e = await priced(paths, defaults: payer)
        e.presentOnboardingPaywall()
        #expect(e.paywallRequest == .onboardingEnd && !e.paywallCanClose)
        e.clearPaywall()
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate && !e.paywallCanClose)
    }

    @Test("The end of the 48 hours behind the bin is counted once, in the new session of a return or of a cold start")
    func afterBinOverIsCounted() {
        func usage() -> Usage {
            let name = "NewBTests.usage.\(UUID().uuidString)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return Usage(defaults: d)
        }
        let clock = Clock()
        let warm = usage()
        warm.beginSession(cold: true)
        let defaults = freshDefaults()
        let paths = atFeed(defaults, clock: clock, usage: warm)
        emptyBinAndTail(paths, defaults)
        paths.priceAppeared()
        clock.advance(hours: 49)
        paths.appWentToBackground()
        warm.endSession(by: "background")
        warm.beginSession(cold: false)
        paths.storeWasRead(after: paths.departures)
        #expect(warm.current.counts["start.afterBin.over"] == 1)
        reopen(paths)
        #expect(warm.current.counts["start.afterBin.over"] == 1)
        #expect(warm.current.counts["start.freeTime.over"] == nil)

        let other = freshDefaults()
        let early = atFeed(other, clock: clock)
        emptyBinAndTail(early, other)
        early.priceAppeared()
        clock.advance(hours: 49)
        let cold = usage()
        _ = store(other, clock: clock, usage: cold)
        cold.beginSession(cold: true)
        #expect(cold.current.counts["start.afterBin.over"] == 1)
        #expect(cold.current.counts["start.freeTime.over"] == nil)
    }

    @Test("The ad price event is not used up for new B before a price showed; an old finished install is seeded")
    func adPriceEventIsNotBurned() async {
        for stage in [OnboardingStage.feed, .done] {
            let newB = freshDefaults()
            newB.set(true, forKey: StartPathStore.newBKey)
            saveStage(stage, newB)
            _ = await entitlements(newB, access: "lifetime", holds: { false })
            #expect(!newB.bool(forKey: Entitlements.adPaywallShownKey), "stage \(stage)")
        }
        let old = freshDefaults()
        saveStage(.done, old)
        _ = await entitlements(old, access: "lifetime", holds: { false })
        #expect(old.bool(forKey: Entitlements.adPaywallShownKey))
    }

    @Test("A filter set before the first deal queues no second library read; after it, a change deals again")
    func oneReadBeforeTheFirstVideo() async throws {
        let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                             PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                                         cloudKitDatabase: .none))
        let deck = DeckViewModel(library: PhotoLibraryService.shared, modelContext: ModelContext(container))
        var changed = FeedOptions.default
        changed.sort = .dateOldest
        deck.apply(options: changed)
        #expect(!deck.isApplyingOptions && deck.options == .default)

        deck.start()
        await wait { deck.hasDealtFirstDeck }
        var next = deck.options
        next.sort = deck.options.sort == .dateOldest ? .dateNewest : .dateOldest
        deck.apply(options: next)
        #expect(deck.isApplyingOptions && deck.options == next)
        await wait { !deck.isApplyingOptions }
    }
}

/// The price of a later open is on time: the facts are asked early (needs the StoreKit test session of this suite).
extension EntitlementsStoreKitTests {
    @Test("New B: after the quiet look the price of the next open comes at once")
    func newBPriceIsOnTime() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = AppTransactionFacts(environment: .production, originalAppVersion: "18",
                                                       originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"),
                                                       isVerified: true)
        let defaults = UserDefaults(suiteName: "NewBPriceIsOnTime.\(UUID().uuidString)")!
        let e = Entitlements(source: fake, defaults: defaults, forcedLookGap: 0.2, isOnline: { true }, launchArguments: [],
                             startPathHolds: { true })
        await e.settleNow()
        #expect(e.verdictSaved && e.gate == .full && e.plainGate == .hardPaywall)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == .eachOpen)
        e.clearPaywall()
    }
}
