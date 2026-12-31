//
//  BinTipTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import Foundation
@testable import Cloudfull

/// The bin tip and the estimate holder (1.3.15).
@Suite("BinTipTests", .serialized)
@MainActor
struct BinTipTests {
    private func defaults() -> UserDefaults {
        let name = "BinTipTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test("The limit is one constant of 10 GB, and the tip needs the limit or more")
    func limit() {
        #expect(BinTipRule.limitBytes == 10_000_000_000)
        #expect(!BinTipRule.shouldShow(pendingBytes: 9_999_999_999, lastShownDay: nil, today: "2026-12-28"))
        #expect(BinTipRule.shouldShow(pendingBytes: 10_000_000_000, lastShownDay: nil, today: "2026-12-28"))
    }

    @Test("At most once per calendar day")
    func oncePerDay() {
        #expect(!BinTipRule.shouldShow(pendingBytes: 12_000_000_000, lastShownDay: "2026-12-28", today: "2026-12-28"))
        #expect(BinTipRule.shouldShow(pendingBytes: 12_000_000_000, lastShownDay: "2026-12-27", today: "2026-12-28"))
    }

    @Test("The store shows the tip once, saves the day, and a new store the same day shows nothing")
    func storeOncePerDay() {
        let d = defaults()
        let world = StreakStoreTests.World(2026, 12, 28)
        let store = BinTipStore(defaults: d, now: { world.now }, calendar: { world.calendar })
        store.hostAppeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(store.isUp)
        #expect(store.bytes == 12_000_000_000)
        store.binOpened()
        #expect(!store.isUp)
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(!store.isUp, "not twice on one day")
        let relaunch = BinTipStore(defaults: d, now: { world.now }, calendar: { world.calendar })
        relaunch.hostAppeared()
        relaunch.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(!relaunch.isUp)
        world.move(days: 1)
        relaunch.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(relaunch.isUp, "the next day it may show again")
    }

    @Test("A start tip, a streak message, a sheet or a price screen holds the tip back, and it does not use up the day")
    func blockedWaits() {
        let d = defaults()
        let world = StreakStoreTests.World(2026, 12, 28)
        let store = BinTipStore(defaults: d, now: { world.now }, calendar: { world.calendar })
        store.hostAppeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: true, appIsActive: { true })
        #expect(!store.isUp)
        var sheet = MessageGate(); sheet.sheetOpen = true
        store.consider(pendingBytes: 12_000_000_000, gate: sheet, blocked: false, appIsActive: { true })
        #expect(!store.isUp)
        var price = MessageGate(); price.paywallUp = true
        store.consider(pendingBytes: 12_000_000_000, gate: price, blocked: false, appIsActive: { true })
        #expect(!store.isUp)
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(store.isUp, "all that waited did not use up the day")
    }

    @Test("A tap counts and closes the tip")
    func tap() {
        let world = StreakStoreTests.World(2026, 12, 28)
        let store = BinTipStore(defaults: defaults(), now: { world.now }, calendar: { world.calendar })
        store.hostAppeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        store.tapped()
        #expect(!store.isUp)
    }

    // MARK: The estimate holder

    /// iCloud GB (binary) as bytes: the unit of a library and a plan.
    private static func gib(_ gigabytes: Int64) -> Int64 { gigabytes * ICloudTier.bytesPerGB }
    private func gib(_ gigabytes: Int64) -> Int64 { Self.gib(gigabytes) }

    /// A finished run with a library of `gigabytes`, or a failed one.
    private static func run(_ gigabytes: Int64?) -> LibraryEstimateRun {
        LibraryEstimateRun(estimate: gigabytes.map { LibraryEstimate(photos: 10, videos: 5, bytes: gib($0)) },
                           failure: gigabytes == nil ? .fewSamples : nil, milliseconds: 1)
    }

    @Test("The estimate is made when asked, in memory, and an empty takes the freed bytes from it with no new estimate")
    func estimateHolder() async throws {
        var runs = 0
        let store = NextPlanStore(defaults: defaults(), estimator: { _ in runs += 1; return Self.run(80) }, isFullAccess: { true })
        #expect(store.estimate == nil)
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.estimate == gib(80))
        store.binWasEmptied(freed: gib(12))
        #expect(store.estimate == gib(68))
        #expect(runs == 1, "no new estimate on the screen after Empty Bin")
        store.binWasEmptied(freed: gib(100))
        #expect(store.estimate == 0)
    }

    @Test("Limited access has no estimate")
    func limitedHasNone() {
        let store = NextPlanStore(defaults: defaults(), estimator: { _ in Self.run(80) }, isFullAccess: { false })
        store.startEstimate()
        #expect(store.estimate == nil)
    }

    @Test("Only the plan names are saved, and a plan is reached once")
    func reachedIsSavedByName() {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { _ in Self.run(nil) }, isFullAccess: { true })
        #expect(store.reachedTiers.isEmpty)
        store.markReached(.gb50)
        store.markReached(.gb50)
        #expect(d.stringArray(forKey: NextPlanStore.reachedKey) == ["50GB"])
        #expect(NextPlanStore(defaults: d, estimator: { _ in Self.run(nil) }, isFullAccess: { true }).reachedTiers == ["50GB"])
        // No library number reaches the disk.
        for key in d.dictionaryRepresentation().keys { #expect(!key.lowercased().contains("estimate")) }
    }

    // MARK: Fix round 1

    @Test("Fix 19: the tip is not used up while the app is not in front, and shows when it is")
    func notInTheBackground() {
        let world = StreakStoreTests.World(2026, 12, 28)
        let store = BinTipStore(defaults: defaults(), now: { world.now }, calendar: { world.calendar })
        store.hostAppeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { false })
        #expect(!store.isUp)
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(store.isUp, "the day was not used up in the background")
        var background = MessageGate(); background.appActive = false
        #expect(!background.isClear && !background.isClearForPill)
        #expect(!ForegroundRule.mayRun(.background) && !ForegroundRule.mayRun(.inactive) && ForegroundRule.mayRun(.active))
    }

    @Test("Fix 5: a pose with no bin button that can hold the bubble never runs, counts or speaks")
    func noHostNoTip() {
        let world = StreakStoreTests.World(2026, 12, 28)
        let d = defaults()
        let store = BinTipStore(defaults: d, now: { world.now }, calendar: { world.calendar })
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(!store.isUp)
        #expect(d.string(forKey: BinTipStore.lastDayKey) == nil, "the day is not used up")
        store.hostAppeared(); store.hostDisappeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(!store.isUp, "the host went away again")
        store.hostAppeared()
        store.consider(pendingBytes: 12_000_000_000, gate: MessageGate(), blocked: false, appIsActive: { true })
        #expect(store.isUp)
    }

    @Test("Fix 24: the cheap checks come first, so the gate is not read when the tip is not due")
    func lazyGate() {
        let world = StreakStoreTests.World(2026, 12, 28)
        let store = BinTipStore(defaults: defaults(), now: { world.now }, calendar: { world.calendar })
        store.hostAppeared()
        var reads = 0
        func gate() -> MessageGate { reads += 1; return MessageGate() }
        store.consider(pendingBytes: 1_000_000_000, gate: gate(), blocked: false, appIsActive: { true })
        #expect(reads == 0, "a small bin: no gate read")
        store.consider(pendingBytes: 12_000_000_000, gate: gate(), blocked: false, appIsActive: { true })
        #expect(reads == 1)
        store.binOpened()
        store.consider(pendingBytes: 12_000_000_000, gate: gate(), blocked: false, appIsActive: { true })
        #expect(reads == 1, "shown today: no gate read")
    }

    @Test("Fix 10: the ready-to-go bubble is no button, the tip under the bin button is")
    func bubbleTrait() {
        #expect(BinTipBubble(text: "x").isButton)
        #expect(!BinTipBubble(text: "x", isButton: false).isButton)
    }

    @Test("Fix 15: one estimate is kept for an hour, minus what was emptied, and a new bin open does not estimate again")
    func estimateKeptAnHour() async throws {
        var runs = 0
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = NextPlanStore(defaults: defaults(), estimator: { _ in runs += 1; return Self.run(80) },
                                  isFullAccess: { true }, now: { clock })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        store.binWasEmptied(freed: gib(10))
        store.startEstimate()                                    // the bin opens again
        try await Task.sleep(for: .milliseconds(50))
        #expect(runs == 1)
        #expect(store.estimate == gib(70), "minus what was emptied")
        clock = clock.addingTimeInterval(3_599)
        store.startEstimate()
        #expect(runs == 1)
        clock = clock.addingTimeInterval(2)                      // over the hour
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        #expect(runs == 2)
        #expect(store.estimate == gib(80))
    }

    @Test("Fix 1: an empty while the estimate runs keeps the crossing, so the next empty can reach the plan")
    func lateEstimateKeepsTheCrossing() async throws {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { _ in
            try? await Task.sleep(for: .milliseconds(150))
            return Self.run(53)          // S + C: the library before the empty of 2 GB
        }, isFullAccess: { true })
        store.startEstimate()
        store.binWasEmptied(freed: gib(2))
        #expect(store.screen(clearedNow: gib(2), reclaimedTotal: gib(2)) == .total, "no estimate yet")
        try await Task.sleep(for: .milliseconds(350))
        #expect(store.estimate == gib(51))
        #expect(store.aim == .gb50, "the plan that was crossed is known from the answer")
        store.binWasEmptied(freed: gib(2))                      // 49: it fits the plan, not yet by 5 percent
        guard case .plan(.gb50, let toGo, _) = store.screen(clearedNow: gib(2), reclaimedTotal: gib(4)) else {
            Issue.record("expected a full bar"); return
        }
        #expect(toGo == 0)
        store.binWasEmptied(freed: gib(2))
        guard case .reached(.gb50, _) = store.screen(clearedNow: gib(2), reclaimedTotal: gib(6)) else {
            Issue.record("expected You did it"); return
        }
    }

    @Test("Fix 1: 51 GB, clear 2, clear 2, clear 2 gives something to go, then a full bar, then You did it, once; the aim is a name only")
    func smallStepsReachThePlan() {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { _ in Self.run(nil) }, isFullAccess: { true })
        store.debugSetEstimate(gib(53))
        store.binWasEmptied(freed: gib(2))                                   // S = 51
        guard case .plan(.gb50, let first, _) = store.screen(clearedNow: gib(2), reclaimedTotal: gib(2)) else {
            Issue.record("first empty is a plan screen"); return
        }
        #expect(first == gib(1))
        #expect(d.string(forKey: NextPlanStore.aimKey) == "50GB", "the aim is the tier name, never a size")
        store.binWasEmptied(freed: gib(2))                                   // S = 49
        guard case .plan(.gb50, let second, _) = store.screen(clearedNow: gib(2), reclaimedTotal: gib(4)) else {
            Issue.record("second empty is a full bar"); return
        }
        #expect(second == 0, "the library fits the plan: nothing to go")
        store.binWasEmptied(freed: gib(2))                                   // S = 47
        guard case .reached(.gb50, .gb200) = store.screen(clearedNow: gib(2), reclaimedTotal: gib(6)) else {
            Issue.record("third empty reaches the plan"); return
        }
        store.markReached(.gb50)                                                    // the screen was shown
        #expect(store.aim == nil, "reached clears the aim")
        #expect(store.reachedTiers == ["50GB"])
        store.binWasEmptied(freed: gib(2))                                   // S = 45
        if case .reached = store.screen(clearedNow: gib(2), reclaimedTotal: gib(8)) { Issue.record("once per tier") }
        for key in d.dictionaryRepresentation().keys where key.hasPrefix("nextPlan") {
            #expect(["nextPlan.reached", "nextPlan.aim"].contains(key))
        }
    }

    // MARK: One answer for the two screens

    @Test("While the run goes on, \"You cleared\" shows the total only: no plan, no You did it, no aim from an early round")
    func noClaimFromAnUnfinishedRun() async throws {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { progress in
            progress.publish(LibraryEstimate(photos: 10, videos: 5, bytes: Self.gib(52)))   // an early round, too low
            try? await Task.sleep(for: .milliseconds(300))
            return Self.run(58)
        }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.estimate == gib(52), "the bin card may show it")
        store.binWasEmptied(freed: gib(5))
        #expect(store.screen(clearedNow: gib(5), reclaimedTotal: gib(5)) == .total)
        #expect(store.aim == nil)
        await store.waitForRun()
        #expect(store.estimate == gib(53))
        #expect(store.aim == .gb50, "the finished answer saves the aim")
        #expect(store.reachedTiers.isEmpty)
    }

    @Test("\"You cleared\" and the savings screen name the same plan: both use the finished run")
    func theTwoScreensAgree() async throws {
        let store = NextPlanStore(defaults: defaults(), estimator: { progress in
            progress.publish(LibraryEstimate(photos: 10, videos: 5, bytes: Self.gib(206)))
            try? await Task.sleep(for: .milliseconds(200))
            return Self.run(199)
        }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(50))
        store.binWasEmptied(freed: gib(4))
        await store.waitForRun()
        // 195 GB is over 50 GB away from the 50 GB plan: a near goal, and the plan is saved to walk to.
        guard case .near = store.screen(clearedNow: gib(4), reclaimedTotal: gib(4)) else {
            Issue.record("a near screen"); return
        }
        let shared = await store.sharedRun()
        #expect(store.aim == .gb50, "195 GB: the next stop is under the 200 GB plan that holds it")
        #expect(shared?.estimate?.bytes == gib(195))
        let run = try #require(shared?.estimate)
        let offer = try SavingsMath.offer(estimate: run, prices: ICloudPriceTable.shared.fallback, pricesKey: "USA").get()
        #expect(offer.smaller == store.aim)
    }

    @Test("The wait for a run ends at its limit")
    func waitHasALimit() async {
        let store = NextPlanStore(defaults: defaults(), estimator: { _ in
            try? await Task.sleep(for: .seconds(2))
            return Self.run(80)
        }, isFullAccess: { true })
        store.startEstimate()
        let clock = ContinuousClock()
        let started = clock.now
        await store.waitForRun(upTo: .milliseconds(100))
        #expect(started.duration(to: clock.now) < .seconds(1))
        #expect(store.estimate == nil)
    }

    @Test("The first Empty Bin is saved at once, also while a run is on its way, and the late answer loses what was emptied")
    func emptyIsSavedAtOnce() async throws {
        let d = defaults()
        let paths = StartPathStore(defaults: d, takesPart: true, adFirstItem: {}, adFirstEmpty: {}, usage: nil)
        paths.begin(isNewInstall: true, savedStage: nil)
        let store = NextPlanStore(defaults: d, estimator: { _ in
            try? await Task.sleep(for: .milliseconds(600))
            return Self.run(80)
        }, isFullAccess: { true })
        store.startEstimate()
        let isFirst = AfterEmptyBin.save(freed: Self.gib(2), gone: [], isEstimated: false, nextPlan: store, startPath: paths)
        #expect(isFirst)
        #expect(store.isEstimating, "nothing waited for the run")
        #expect(d.bool(forKey: StartPathStore.emptiedKey))
        #expect(paths.cleared != nil, "the price is held")
        await store.waitForRun()
        #expect(store.estimate == gib(78), "the answer minus what was emptied")
    }

    @Test("A run that saw an Empty Bin goes on after the bin closed, and saves the plan that this empty reached")
    func runGoesOnAfterAQuickKeepGoing() async throws {
        final class Box { var progress: LibraryEstimateProgress? }
        for empties in [true, false] {
            let box = Box()
            let store = NextPlanStore(defaults: defaults(), estimator: { progress in
                await MainActor.run { box.progress = progress }
                try? await Task.sleep(for: .milliseconds(300))
                return Self.run(51)
            }, isFullAccess: { true })
            store.startEstimate()
            try await Task.sleep(for: .milliseconds(50))
            if empties { store.binWasEmptied(freed: gib(3)) }
            store.binClosed()
            let progress = try #require(box.progress)
            #expect(progress.isPaused == !empties)
            #expect(progress.workers == (empties ? 1 : nil))
            guard empties else { continue }
            try await Task.sleep(for: .milliseconds(500))
            #expect(store.aim == .gb50, "51 GB before this empty: the next empty can show \"You did it!\"")
        }
    }

    @Test("No bar waits for a small library: the first round already says that there is no plan to go down to")
    func smallLibraryHasNoWaitingBar() async throws {
        for (library, bar) in [(Int64(20), false), (60, true)] {
            let store = NextPlanStore(defaults: defaults(), estimator: { progress in
                try? await Task.sleep(for: .milliseconds(100))
                progress.publish(LibraryEstimate(photos: 10, videos: 5, bytes: Self.gib(library)))
                try? await Task.sleep(for: .milliseconds(400))
                return Self.run(library)
            }, isFullAccess: { true })
            store.startEstimate()
            #expect(store.mayGetABar(clearedNow: gib(2), reclaimedTotal: gib(2)), "no round yet")
            try await Task.sleep(for: .milliseconds(250))
            store.binWasEmptied(freed: gib(2))
            #expect(store.isEstimating)
            #expect(store.mayGetABar(clearedNow: gib(2), reclaimedTotal: gib(2)) == bar)
            await store.waitForRun()
        }
    }

    private func cleared(_ screen: NextPlanScreen, bar: ClearedContent.PlanBar = .known, reached: ICloudTier? = nil,
                         band: String? = nil) -> ClearedContent {
        ClearedContent(bytes: 2_000_000_000, isEstimated: false, total: 2_000_000_000, screen: screen, showsShare: false,
                       reachedTier: reached, toGoBand: band, planBar: bar)
    }

    @Test("A late plan fills the bar of the screen that is up; a late \"You did it!\" does not replace it")
    func latePlanFillsTheBar() {
        let waiting = cleared(.total, bar: .waiting)
        let plan = NextPlanScreen.plan(tier: .gb50, toGoBytes: 5_000_000_000, fraction: 0.3)
        #expect(waiting.filled(with: cleared(plan, band: "0-10")) == cleared(plan, bar: .late, band: "0-10"))
        #expect(waiting.filled(with: cleared(.total)) == cleared(.total, bar: .late), "no answer: the bar goes away")
        let reached = cleared(.reached(tier: .gb50, fitsBefore: .gb200), reached: .gb50)
        #expect(waiting.filled(with: reached) == cleared(.plan(tier: .gb50, toGoBytes: 0, fraction: 1), bar: .late),
                "a full bar, and the plan is not used up")
        #expect(waiting.filled(with: cleared(plan)).id == waiting.id, "the same screen, not a new one")
    }

    @Test("Shots: \"You cleared\" with a bar that waits, then with its plan")
    func shotClearedWaiting() async {
        guard SavingsShots.directory != nil else { return }
        let waiting = cleared(.total, bar: .waiting)
        let states = [("waiting", waiting),
                      ("plan", waiting.filled(with: cleared(.plan(tier: .gb50, toGoBytes: 5_000_000_000, fraction: 0.3)))),
                      ("none", waiting.filled(with: cleared(.total)))]
        for (name, content) in states {
            for (size, text) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                await SavingsShots.draw("cleared-\(name)-\(size).png", phone: SavingsShots.designed, textSize: text) {
                    YouClearedView(content: content, onKeepGoing: {})
                }
            }
        }
    }

    @Test("A screen that waits for its plan counts one time: with the plan, or as the total when it closes first")
    func waitingScreenCountsOnce() {
        let d = defaults()
        let plan = NextPlanStore(defaults: d, estimator: { _ in Self.run(80) }, isFullAccess: { true })
        let waiting = cleared(.total, bar: .waiting)
        let filled = waiting.filled(with: cleared(.plan(tier: .gb50, toGoBytes: 5_000_000_000, fraction: 0.3), band: "0-10"))
        func counts(_ steps: (ClearedCounter, Usage) -> Void) -> [String: Int] {
            let usage = Usage(defaults: defaults())
            let counter = ClearedCounter()
            counter.start()
            steps(counter, usage)
            return usage.current.counts.filter { $0.key.hasPrefix("cleared.shown.") }
        }
        #expect(counts { c, u in
            c.shown(waiting, nextPlan: plan, usage: u)
            c.changed(filled, nextPlan: plan, usage: u)
            c.closes(filled, nextPlan: plan, usage: u)
            c.closes(filled, nextPlan: plan, usage: u)
        } == ["cleared.shown.plan": 1])
        #expect(counts { c, u in
            c.shown(waiting, nextPlan: plan, usage: u)
            c.closes(waiting, nextPlan: plan, usage: u)
        } == ["cleared.shown.total": 1])
        #expect(counts { c, u in   // the app went away in the wait, and the plan came after that
            c.shown(waiting, nextPlan: plan, usage: u)
            c.closes(waiting, nextPlan: plan, usage: u)
            c.changed(filled, nextPlan: plan, usage: u)
        } == ["cleared.shown.total": 1])
        #expect(counts { c, u in   // the plan came before the screen was up
            c.changed(filled, nextPlan: plan, usage: u)
            c.shown(filled, nextPlan: plan, usage: u)
        } == ["cleared.shown.plan": 1])
        #expect(counts { c, u in c.closes(nil, nextPlan: plan, usage: u) }.isEmpty, "a screen that nobody saw")
    }

    @Test("While Empty Bin works the bin never shows as empty")
    func noEmptyStateWhileEmptying() {
        #expect(!TrashView.showsEmptyState(hasEntries: false, isEmptying: true))
        #expect(!TrashView.showsEmptyState(hasEntries: true, isEmptying: true))
        #expect(!TrashView.showsEmptyState(hasEntries: true, isEmptying: false))
        #expect(TrashView.showsEmptyState(hasEntries: false, isEmptying: false))
    }

    @Test("The sizes before the delete: at most 100 items and half a second, and only when an estimate takes them")
    func binSizeReadLimits() {
        #expect(TrashService.emptiedSizeReads == 100)
        #expect(TrashService.emptiedSizeReadLimit == .milliseconds(500))
        let none = NextPlanStore(defaults: defaults(), estimator: { _ in Self.run(80) }, isFullAccess: { true })
        #expect(!none.wantsEmptiedSizes, "no estimate and no run")
        none.debugSetEstimate(gib(80))
        #expect(none.wantsEmptiedSizes)
        let limited = NextPlanStore(defaults: defaults(), estimator: { _ in Self.run(80) }, isFullAccess: { false })
        limited.debugSetEstimate(gib(80))
        #expect(!limited.wantsEmptiedSizes, "no full access")
    }

    @Test("A size read that hangs is not waited for: what arrived in time counts, and a late read is dropped")
    func binSizeReadsEndAtTheLimit() async {
        let release = DispatchSemaphore(value: 0)
        final class Late: @unchecked Sendable { var accepted: Bool? }
        let late = Late()
        let ended = DispatchSemaphore(value: 0)
        let clock = ContinuousClock()
        let started = clock.now
        let sizes = await TrashService.sizes(of: [["a"], ["b"]], within: .milliseconds(200)) { part, box in
            if part == ["b"] {
                release.wait()
                late.accepted = box.add("b", 2)
                ended.signal()
            } else {
                box.add("a", 1)
            }
        }
        #expect(started.duration(to: clock.now) < .seconds(2))
        #expect(sizes == ["a": 1])
        release.signal()
        await Task.detached { _ = ended.wait(timeout: .now() + 2) }.value
        #expect(late.accepted == false)
    }

    @Test("The run pauses during the size reads, also when the bin is open or a screen waits")
    func sizeReadsPauseTheRun() async throws {
        var seen: LibraryEstimateProgress?
        let store = NextPlanStore(defaults: defaults(), estimator: { progress in
            seen = progress
            try? await Task.sleep(for: .milliseconds(400))
            return Self.run(80)
        }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(50))
        store.readingBinSizes(true)
        #expect(seen?.isPaused == true)
        store.startEstimate()                                   // the bin opens again
        #expect(seen?.isPaused == true)
        store.readingBinSizes(false)
        #expect(seen?.isPaused == false)
    }

    @Test("A run that ended itself leaves no early answer, and the next bin open starts a new one")
    func endedRunStartsAgain() async throws {
        var runs = 0
        let store = NextPlanStore(defaults: defaults(), estimator: { progress in
            runs += 1
            guard runs == 1 else { return Self.run(80) }
            progress.publish(LibraryEstimate(photos: 10, videos: 5, bytes: Self.gib(60)))
            try? await Task.sleep(for: .milliseconds(100))
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 1)
        }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.estimate == nil)
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        #expect(runs == 2)
        #expect(store.estimate == gib(80))
    }

    @Test("The bin closes: the run pauses, until the bin opens again or a screen waits for the answer")
    func closedBinPausesTheRun() async throws {
        var seen: LibraryEstimateProgress?
        let store = NextPlanStore(defaults: defaults(), estimator: { progress in
            seen = progress
            try? await Task.sleep(for: .milliseconds(400))
            return Self.run(80)
        }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen?.isPaused == false)
        store.binClosed()
        #expect(seen?.isPaused == true)
        store.startEstimate()
        #expect(seen?.isPaused == false)
        store.binClosed()
        let waiter = Task { await store.sharedRun() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(seen?.isPaused == false, "a screen waits for the answer")
        waiter.cancel()
        let cancelled = await waiter.value
        #expect(cancelled == nil)
        #expect(seen?.isPaused == true, "nobody waits any more")
    }

    @Test("The library loses every resource of a deleted asset; a copy made before the run is in the estimate already")
    func libraryLoss() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let live = EmptiedAsset(libraryBytes: gib(7), replacementBytes: 0, queuedAt: start.addingTimeInterval(-100))
        let shrunkBefore = EmptiedAsset(libraryBytes: gib(24), replacementBytes: gib(6), queuedAt: start.addingTimeInterval(-100))
        let shrunkDuring = EmptiedAsset(libraryBytes: gib(24), replacementBytes: gib(6), queuedAt: start.addingTimeInterval(100))
        #expect(NextPlanStore.libraryLoss([live, shrunkBefore], runStarted: start) == gib(31))
        #expect(NextPlanStore.libraryLoss([shrunkDuring], runStarted: start) == gib(18))
        #expect(NextPlanStore.libraryLoss([shrunkBefore], runStarted: nil) == gib(18))
    }

    @Test("Empty Bin takes what the library lost from the estimate, not the number the screen says")
    func emptyTakesTheLibraryBytes() async throws {
        let store = NextPlanStore(defaults: defaults(), estimator: { _ in Self.run(240) }, isFullAccess: { true })
        store.startEstimate()
        try await Task.sleep(for: .milliseconds(100))
        let shrunk = EmptiedAsset(libraryBytes: gib(24), replacementBytes: gib(6), queuedAt: .distantPast)
        store.binWasEmptied(freed: gib(18), gone: [shrunk])
        #expect(store.estimate == gib(216))
    }

    @Test("The sizes read before a delete: measured ones as they are, the others scaled by their ratio")
    func binSizesAreFilled() {
        #expect(TrashService.libraryBytes(entryBytes: [10, 20], measured: [0: 25, 1: 40]) == [25, 40])
        // Twice the one-resource size in the sample: the others too, and an entry with no size gets the mean.
        #expect(TrashService.libraryBytes(entryBytes: [10, 30, 0], measured: [0: 20]) == [20, 60, 20])
        #expect(TrashService.libraryBytes(entryBytes: [10, 30], measured: [:]) == [10, 30])
    }

    @Test("Fix 1: the computed target wins when it is larger than the aim, and the aim holds when it is not")
    func aimAndComputedTarget() {
        func screen(_ s: Double, _ c: Double, aim: ICloudTier?) -> NextPlanScreen {
            NextPlanMath.screen(librarySize: Int64(s * Double(ICloudTier.bytesPerGB)), clearedTotal: Int64(c * 1e9), clearedNow: Int64(c * 1e9), aim: aim)
        }
        // The library grew past 200 GB: the computed 200 GB plan wins over an old 50 GB aim.
        guard case .plan(.gb200, _, _) = screen(230, 5, aim: .gb50) else { Issue.record("computed target wins"); return }
        // No computed target (the library is under 50 GB before the empty) but an aim: the aim is the target.
        guard case .reached(.gb50, _) = screen(46, 2, aim: .gb50) else { Issue.record("aim is the target"); return }
        // No aim: a library that was already under the plan before the empty has no plan screen.
        #expect(screen(46, 2, aim: nil) == .total)
    }

    @Test("Fix 21 and 13: the screen is made only while the bin sheet is up")
    func screenOnlyWhileSheetUp() {
        #expect(NextPlanMath.mayMakeScreen(freedBytes: 5, firstOfPathB: false, binSheetIsUp: true))
        #expect(!NextPlanMath.mayMakeScreen(freedBytes: 5, firstOfPathB: false, binSheetIsUp: false))
        #expect(!NextPlanMath.mayMakeScreen(freedBytes: 0, firstOfPathB: false, binSheetIsUp: true))
        #expect(NextPlanMath.mayMakeScreen(freedBytes: 0, firstOfPathB: true, binSheetIsUp: true))
        #expect(!NextPlanMath.mayMakeScreen(freedBytes: 0, firstOfPathB: true, binSheetIsUp: false))
    }

    @Test("Round 2 point 1: path B's first empty shows a full bar, keeps the tier as the aim, and the next empty says You did it")
    func pathBFirstEmptyKeepsTheAim() {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { _ in Self.run(nil) }, isFullAccess: { true })
        store.debugSetEstimate(gib(55))
        store.binWasEmptied(freed: gib(10))                                  // S = 45
        guard case .reached(.gb50, _) = store.screen(clearedNow: gib(10), reclaimedTotal: gib(10)) else {
            Issue.record("reached"); return
        }
        store.saveAimIfLarger(.gb50)                                                // what TrashView does for path B's first
        #expect(store.reachedTiers.isEmpty, "the tier is not marked as reached")
        #expect(store.aim == .gb50)
        store.binWasEmptied(freed: gib(1))                                   // S = 44
        guard case .reached(.gb50, _) = store.screen(clearedNow: gib(1), reclaimedTotal: gib(11)) else {
            Issue.record("You did it on the next empty"); return
        }
    }

    @Test("Round 2 point 5: a late estimate does not replace a larger live aim")
    func lateEstimateKeepsLargerAim() async throws {
        let d = defaults()
        let store = NextPlanStore(defaults: d, estimator: { _ in
            try? await Task.sleep(for: .milliseconds(100))
            return Self.run(53)
        }, isFullAccess: { true })
        store.saveAimIfLarger(.gb200)
        store.startEstimate()
        store.binWasEmptied(freed: gib(2))
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.aim == .gb200, "the larger live aim stays")
        store.markReached(.gb200)
        store.saveAimIfLarger(.gb50)
        #expect(store.aim == .gb50, "no live aim: the new tier is saved")
    }

    @Test("Round 2 point 8: the bin card uses the same goal as the next screen (the aim)")
    func binCardUsesAim() {
        let none = NextPlanMath.binCard(librarySize: gib(46), clearedTotal: 0, pendingBytes: gib(2))
        #expect(none == nil, "no computed target and no aim: no card")
        let withAim = NextPlanMath.binCard(librarySize: gib(46), clearedTotal: 0, pendingBytes: gib(2), aim: .gb50)
        #expect(withAim?.tier == .gb50)
        #expect(withAim?.isPlan == true)
        let larger = NextPlanMath.binCard(librarySize: gib(230), clearedTotal: 0, pendingBytes: gib(2), aim: .gb50)
        #expect(larger?.tier == .gb200, "the computed plan wins when larger")
    }
}
