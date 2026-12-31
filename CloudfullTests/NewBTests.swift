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
}
