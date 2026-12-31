//
//  StreakStoreTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The daily streak (1.3.15): the day count, the message of the day, and when the app may show it.
@Suite("StreakStoreTests", .serialized)
@MainActor
struct StreakStoreTests {

    /// A clock the test moves, and a calendar it can switch to another time zone.
    final class World {
        var now: Date
        var zone: TimeZone
        init(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10, zone: String = "America/Los_Angeles") {
            self.zone = TimeZone(identifier: zone)!
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = self.zone
            now = cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        var calendar: Calendar {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            return cal
        }
        func move(days: Int, hour: Int? = nil) {
            var next = calendar.date(byAdding: .day, value: days, to: now)!
            if let hour { next = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: next)! }
            now = next
        }
    }

    private func defaults() -> UserDefaults {
        let name = "StreakStoreTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func store(_ world: World, _ d: UserDefaults) -> StreakStore {
        StreakStore(defaults: d, now: { world.now }, calendar: { world.calendar })
    }

    @Test("First run: the count starts at 1, the best is 1, and the message is the first day")
    func firstRun() {
        let world = World(2026, 12, 1)
        let s = store(world, defaults())
        s.noteOpen()
        #expect(s.current == 1)
        #expect(s.best == 1)
        #expect(s.brokenCount == 0)
        #expect(s.messageForToday == .pill(day: 1))
    }

    @Test("Same day: a second open changes nothing")
    func sameDay() {
        let world = World(2026, 12, 1)
        let d = defaults()
        let s = store(world, d)
        s.noteOpen()
        s.shown()
        world.now.addTimeInterval(3 * 3600)
        s.noteOpen()
        #expect(s.current == 1)
        #expect(s.messageForToday == nil, "one message per day")
    }

    @Test("Next day: +1, and the best follows")
    func nextDay() {
        let world = World(2026, 12, 1)
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 1)
        s.noteOpen()
        #expect(s.current == 2)
        #expect(s.best == 2)
        #expect(s.messageForToday == .pill(day: 2))
    }

    @Test("A missed day: the streak is 1 again, the broken count goes up, the best stays, the message is welcome back")
    func missedDay() {
        let world = World(2026, 12, 1)
        let s = store(world, defaults())
        for _ in 0..<5 { s.noteOpen(); s.shown(); world.move(days: 1) }
        #expect(s.current == 5)
        world.move(days: 1)   // one day with no open
        s.noteOpen()
        #expect(s.current == 1)
        #expect(s.best == 5)
        #expect(s.brokenCount == 1)
        #expect(s.lastBrokenLength == 5)
        #expect(s.lastDaysAway == 2)
        #expect(s.messageForToday == .welcomeBack(best: 5))
    }

    @Test("Old installs also start at 1 (no stored day, an old count of 0)")
    func oldInstall() {
        let world = World(2026, 12, 20)
        let s = store(world, defaults())
        s.noteOpen()
        #expect(s.current == 1)
    }

    @Test("Spring forward and fall back: the next calendar day is +1, never a break")
    func daylightSaving() {
        // 2026-03-08 has 23 hours and 2026-11-01 has 25 hours in Los Angeles.
        for (month, day) in [(3, 7), (10, 31)] {
            let world = World(2026, month, day, hour: 23)
            let s = store(world, defaults())
            s.noteOpen(); s.shown()
            world.move(days: 1, hour: 0)
            s.noteOpen()
            #expect(s.current == 2, "the day after \(month)/\(day)")
            #expect(s.brokenCount == 0)
        }
    }

    @Test("A new time zone: the day is the local day, so a flight east does not break the streak")
    func timeZoneChange() {
        let world = World(2026, 6, 10, hour: 20)          // 20:00 in Los Angeles
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.zone = TimeZone(identifier: "Asia/Tokyo")!   // the same instant is already June 11 in Tokyo
        s.noteOpen()
        #expect(s.current == 2)
        #expect(s.brokenCount == 0)
    }

    @Test("A clock set back: the count stays, no message, and the count goes on from that day")
    func clockWentBack() {
        let world = World(2026, 12, 10)
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 1); s.noteOpen(); s.shown()
        #expect(s.current == 2)
        world.move(days: -5)
        s.noteOpen()
        #expect(s.current == 2)
        #expect(s.messageForToday == nil)
        world.move(days: 1)
        s.noteOpen()
        #expect(s.current == 3, "the day after the set-back day counts")
    }

    @Test("The count is saved: a new store reads it, and a same-day relaunch before the message showed makes it again")
    func savedAndRelaunch() {
        let world = World(2026, 12, 1)
        let d = defaults()
        let first = store(world, d)
        first.noteOpen()                 // the message waits, never shown
        let second = store(world, d)
        #expect(second.current == 1)
        second.noteOpen()
        #expect(second.messageForToday == .pill(day: 1))
        second.shown()
        let third = store(world, d)
        third.noteOpen()
        #expect(third.messageForToday == nil)
    }

    @Test("A message that waited past midnight is dropped, never stacked")
    func staleMessageIsDropped() {
        let world = World(2026, 12, 1)
        let s = store(world, defaults())
        s.noteOpen()
        world.move(days: 1)
        #expect(s.messageForToday == nil)
        s.dropIfStale()
        #expect(s.pending == nil)
    }

    @Test("Message choice: pill, big days 3, 7, 30, 100, and welcome back")
    func messageChoice() {
        #expect(StreakMessage.choose(current: 1, best: 1, brokeToday: false) == .pill(day: 1))
        #expect(StreakMessage.choose(current: 2, best: 2, brokeToday: false) == .pill(day: 2))
        for day in [3, 7, 30, 100] {
            #expect(StreakMessage.choose(current: day, best: day, brokeToday: false) == .bigDay(day))
        }
        #expect(StreakMessage.choose(current: 4, best: 9, brokeToday: false) == .pill(day: 4))
        #expect(StreakMessage.choose(current: 1, best: 12, brokeToday: true) == .welcomeBack(best: 12))
        #expect(StreakMessage.choose(current: 3, best: 3, brokeToday: false).isFullScreen)
        #expect(!StreakMessage.choose(current: 5, best: 5, brokeToday: false).isFullScreen)
    }

    @Test("Day keys count whole calendar days")
    func dayKeys() {
        let cal = World(2026, 1, 1).calendar
        #expect(StreakDay.daysBetween("2026-02-28", "2026-03-01", calendar: cal) == 1)
        #expect(StreakDay.daysBetween("2026-12-31", "2027-01-01", calendar: cal) == 1)
        #expect(StreakDay.daysBetween("2026-12-05", "2026-12-05", calendar: cal) == 0)
        #expect(StreakDay.daysBetween("2026-12-05", "2026-12-01", calendar: cal) == -4)
        #expect(StreakDay.daysBetween("bad", "2026-12-01", calendar: cal) == nil)
    }

    // MARK: The waiting rule

    @Test("The message waits while anything else asks for the person")
    func waitingRule() {
        #expect(MessageGate().isClear)
        #expect(MessageGate().isClearForPill)
        func blocked(_ change: (inout MessageGate) -> Void) -> Bool {
            var gate = MessageGate()
            change(&gate)
            return !gate.isClear
        }
        #expect(blocked { $0.photosReadable = false })
        #expect(blocked { $0.feedUp = false })
        #expect(blocked { $0.onboardingUp = true })
        #expect(blocked { $0.paywallUp = true })
        #expect(blocked { $0.priceWaits = true })
        #expect(blocked { $0.accessReadSettled = false })
        #expect(blocked { $0.sheetOpen = true })
        #expect(blocked { $0.reminderCardUp = true })
        #expect(blocked { $0.onSettingsTab = true })
        #expect(blocked { $0.appActive = false }, "fix 19: nothing shows in the background")
        #expect(blocked { $0.ratingDue = true }, "fix 7: a streak message waits for the rating question")
        var tip = MessageGate()
        tip.startTipUp = true
        #expect(!tip.isClear, "fix 20: the full screen waits for a start tip too")
        #expect(!tip.isClearForPill, "the pill never covers a start tip")
    }

    @Test("A person stuck at a hard price cannot use the app, so no reminder is set")
    func usableRule() {
        #expect(MessageGate().personCanUseApp)
        var hard = MessageGate()
        hard.priceWaits = true
        #expect(!hard.personCanUseApp)
        var noPhotos = MessageGate()
        noPhotos.photosReadable = false
        #expect(!noPhotos.personCanUseApp)
    }

    // MARK: Fix round 1

    @Test("Fix 9: the date goes back one day (Tokyo to Los Angeles): the date counts once, nothing changes, no message repeats")
    func tokyoToLosAngeles() {
        let world = World(2026, 12, 10, hour: 9, zone: "Asia/Tokyo")
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 1); s.noteOpen(); s.shown()                 // 11 Dec in Tokyo: day 2
        #expect(s.current == 2)
        world.zone = TimeZone(identifier: "America/Los_Angeles")!    // the same instant is 10 Dec in Los Angeles
        s.noteOpen()
        #expect(s.current == 2)
        #expect(s.messageForToday == nil, "no message repeats")
        world.move(days: 1)                                          // 11 Dec in Los Angeles: counted already
        s.noteOpen()
        #expect(s.current == 2, "one calendar date counts once")
        #expect(s.messageForToday == nil)
        world.move(days: 1)                                          // 12 Dec: the next date counts
        s.noteOpen()
        #expect(s.current == 3)
    }

    @Test("Fix 9: a clock set far ahead by mistake does not freeze the streak for ever")
    func clockFarAhead() {
        let world = World(2026, 12, 10)
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 40); s.noteOpen(); s.shown()                 // a broken clock: a streak of 1 again
        let current = s.current
        world.move(days: -40)                                         // the clock is right again: 40 days behind
        s.noteOpen()
        #expect(s.current == current, "the count is kept")
        #expect(s.messageForToday == nil)
        world.move(days: 1)
        s.noteOpen()
        #expect(s.current == current + 1, "the streak goes on from today, it is not frozen")
    }

    @Test("Fix 4: a day that changes while the app is in front counts, with no message in the middle of use")
    func dayChangeWhileActive() {
        let world = World(2026, 12, 10, hour: 23)
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 1, hour: 0)
        s.noteDayChangedWhileActive()
        #expect(s.current == 2, "the new day is counted")
        #expect(s.messageForToday == nil, "no pill or screen in the middle of use")
        // The next return to the foreground on the same day brings the message of that day.
        s.noteOpen()
        #expect(s.messageForToday == .pill(day: 2))
        s.shown()
        s.noteOpen()
        #expect(s.messageForToday == nil, "once")
    }

    @Test("Fix 4: a missed day found at midnight counts as broken, and the welcome back waits for the next return")
    func dayChangeAfterAGap() {
        let world = World(2026, 12, 10)
        let s = store(world, defaults())
        s.noteOpen(); s.shown()
        world.move(days: 3, hour: 0)
        s.noteDayChangedWhileActive()
        #expect(s.current == 1 && s.brokenCount == 1)
        #expect(s.messageForToday == nil)
        s.noteOpen()
        #expect(s.messageForToday == .welcomeBack(best: 1))
    }

    @Test("Fix 2: the full screen of an earlier day closes when the day changes, and a screen of today stays")
    func staleFullScreenCloses() {
        let cover = StreakCover()
        cover.present(.bigDay(7), day: "2026-12-10")
        cover.dismissIfNotOf(day: "2026-12-10")
        #expect(cover.isUp && cover.message == .bigDay(7))
        cover.dismissIfNotOf(day: "2026-12-11")
        #expect(!cover.isUp && cover.message == nil)
    }

    @Test("Fix 12: a message counts only after 0.5 s on screen with the app in front")
    func seenRule() {
        #expect(SeenRule.seconds == 0.5)
        #expect(SeenRule.counts(onScreenFor: 0.5, appActive: true))
        #expect(!SeenRule.counts(onScreenFor: 0.2, appActive: true))
        #expect(!SeenRule.counts(onScreenFor: 0.5, appActive: false))
    }

    @Test("Fix 8: the access read of THIS return holds the message, ends when done, and an old end does not end a new read")
    func foregroundAccessRead() {
        let read = ForegroundAccessRead()
        #expect(!read.isPending)
        let first = read.begin()
        #expect(read.isPending)
        let second = read.begin()                    // a new return before the first read ended
        read.finish(first)
        #expect(read.isPending, "the old read ended, the new one did not")
        read.finish(second)
        #expect(!read.isPending)
        #expect(ForegroundAccessRead.limitSeconds == 5, "the same limit as the path B price")
    }

    @Test("Round 2 point 6: a start tip blocks only the day 1 message; the bin tip still waits for it")
    func startTipBlocksOnlyDayOne() {
        var tip = MessageGate()
        tip.startTipUp = true
        #expect(!tip.isClear(forMessage: .pill(day: 1)))
        #expect(tip.isClear(forMessage: .pill(day: 2)))
        #expect(tip.isClear(forMessage: .bigDay(3)))
        #expect(tip.isClear(forMessage: .welcomeBack(best: 9)))
        #expect(!tip.isClear, "the bin tip and the rest still wait for a start tip")
        tip.priceWaits = true
        #expect(!tip.isClear(forMessage: .pill(day: 2)), "the price still comes first")
    }

    @Test("Round 2 point 4: a close inside the first 0.5 s counts the message once, and uses it up")
    func closeInsideHalfSecondCounts() {
        var counted: [StreakMessage] = []
        let cover = StreakCover(count: { counted.append($0) })
        cover.present(.bigDay(3), day: "2026-12-28")
        cover.closeByPerson()
        #expect(counted == [.bigDay(3)])
        #expect(cover.message == nil && !cover.isUp)
        cover.countShown(.bigDay(3))
        #expect(counted.count == 1, "the 0.5 s check finds nothing to count again")
        cover.present(.bigDay(3), day: "2026-12-28")
        cover.countShown(.bigDay(3))
        cover.closeByPerson()
        #expect(counted.count == 2, "a new screen counts once, not twice")
    }

    @Test("Round 2 point 11: when the read never comes, the message may show after the time limit")
    func readThatNeverComesEndsAtTheLimit() async throws {
        let read = ForegroundAccessRead()
        read.track(limit: 0.1) { try? await Task.sleep(for: .seconds(30)) }
        #expect(read.isPending)
        var gate = MessageGate()
        gate.accessReadSettled = !read.isPending
        #expect(!gate.isClear, "the price comes first while the read runs")
        try await Task.sleep(for: .milliseconds(400))
        #expect(!read.isPending)
        gate.accessReadSettled = !read.isPending
        #expect(gate.isClear(forMessage: .pill(day: 2)), "after the limit the last known state is used")
    }

    @Test("After a trip to the background only path B waits for its own store read",
          arguments: [StartPath.a, .b, nil])
    func returnFromBackgroundDoesNotCloseTheGate(path: StartPath?) {
        let name = "GateReturn.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        let paths = StartPathStore(defaults: d, takesPart: false, debugLetter: path, usage: nil)
        func settled(returnReadPending: Bool = false) -> Bool {
            MessageGate.accessReadSettled(firstReadDone: true, startPath: paths, returnReadPending: returnReadPending)
        }
        #expect(settled())
        paths.appWentToBackground()
        #expect(!settled(returnReadPending: true), "every letter waits for the read of this return")
        #expect(settled() == (path != .b), "nobody but path B ever hears that its read is done")
        paths.storeWasRead(after: paths.departures)
        #expect(settled())
    }

    @Test("Round 2 point 11: cleared.shown.* is written once when the screen shows, and zero times when the sheet closed first")
    func clearedShownCountsOnce() {
        let name = "ClearedCount.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        let usage = Usage(defaults: d)
        let plan = NextPlanStore(defaults: d, estimator: { _ in LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 0) },
                                 isFullAccess: { true })
        let content = ClearedContent(bytes: 2_000_000_000, isEstimated: false, total: 2_000_000_000,
                                     screen: .plan(tier: .gb50, toGoBytes: 5_000_000_000, fraction: 0.3), showsShare: true,
                                     reachedTier: nil, toGoBand: "0-10")
        // The sheet closed first: the screen was never made, so nothing counts.
        ClearedCounting.shown(nil, nextPlan: plan, usage: usage)
        #expect(usage.current.counts["cleared.shown.plan"] == nil)
        #expect(usage.current.facts["cleared.gbToGo"] == nil)
        // The screen shows once.
        ClearedCounting.shown(content, nextPlan: plan, usage: usage)
        #expect(usage.current.counts["cleared.shown.plan"] == 1)
        #expect(usage.current.facts["cleared.gbToGo"] == "0-10")
        // A reached screen uses the plan up when it shows, not before.
        let reached = ClearedContent(bytes: 2_000_000_000, isEstimated: false, total: 6_000_000_000,
                                     screen: .reached(tier: .gb50, fitsBefore: .gb200), showsShare: true, reachedTier: .gb50)
        #expect(plan.reachedTiers.isEmpty)
        ClearedCounting.shown(reached, nextPlan: plan, usage: usage)
        #expect(plan.reachedTiers == ["50GB"])
        #expect(usage.current.counts["nextPlan.reached.50GB"] == 1)
        #expect(usage.current.counts["cleared.shown.reached"] == 1)
    }
}
