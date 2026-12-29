//
//  StreakUsageKeysTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The new analytics keys of 1.3.15, and the old keys that must not change.
@Suite("StreakUsageKeysTests", .serialized)
@MainActor
struct StreakUsageKeysTests {
    private func usage() -> Usage {
        let name = "StreakUsageKeysTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return Usage(defaults: d)
    }

    @Test("The streak facts go into the session as install facts, so every later session carries them")
    func streakFacts() {
        let u = usage()
        u.streakFacts(current: 12, best: 30, brokenCount: 2)
        #expect(u.current.facts["streak.current"] == "12")
        #expect(u.current.facts["streak.best"] == "30")
        #expect(u.current.facts["streak.brokenCount"] == "2")
        #expect(u.installFact("streak.current") == "12")
    }

    @Test("A broken streak writes the length and the days away as session facts, and one count")
    func broken() {
        let u = usage()
        u.streakBroke(length: 9, daysAway: 4)
        #expect(u.current.facts["streak.brokenLength"] == "9")
        #expect(u.current.facts["streak.daysAway"] == "4")
        #expect(u.current.counts["streak.broken"] == 1)
    }

    @Test("The streak message keys")
    func streakMessages() {
        let u = usage()
        u.streakPillShown()
        u.streakBigDayShown(7)
        u.streakBigDayShown(100)
        u.streakBigDayShare()
        u.streakWelcomeBackShown()
        #expect(u.current.counts["streak.pill.shown"] == 1)
        #expect(u.current.counts["streak.bigDay.shown.7"] == 1)
        #expect(u.current.counts["streak.bigDay.shown.100"] == 1)
        #expect(u.current.counts["streak.bigDay.share"] == 1)
        #expect(u.current.counts["streak.welcomeBack.shown"] == 1)
    }

    @Test("The bin tip, the bin card, and the screen after Empty Bin")
    func clearedKeys() {
        let u = usage()
        u.binTipShown(); u.binTipTapped(); u.binCardShown()
        for kind in ["plan", "near", "total", "reached"] { u.clearedShown(kind: kind) }
        u.clearedClosed(); u.clearedShare()
        u.clearedGBToGo(band: "25-50")
        u.nextPlanReached("50GB"); u.nextPlanShowMeHow(); u.nextPlanPlanLink()
        for link in ["direct", "subscriptions", "steps"] { u.nextPlanLink(link) }
        let counts = u.current.counts
        for key in ["binTip.shown", "binTip.tapped", "binCard.shown", "cleared.shown.plan", "cleared.shown.near",
                    "cleared.shown.total", "cleared.shown.reached", "cleared.closed", "cleared.share",
                    "nextPlan.reached.50GB", "nextPlan.showMeHow", "nextPlan.planLink",
                    "nextPlan.link.direct", "nextPlan.link.subscriptions", "nextPlan.link.steps"] {
            #expect(counts[key] == 1, "\(key)")
        }
        #expect(u.current.facts["cleared.gbToGo"] == "25-50")
    }

    @Test("The reminder keys: the tap kind, the switch and the session fact")
    func reminderKeys() {
        let u = usage()
        u.notificationTap(.streak)
        u.streakReminderSwitched(on: true)
        u.streakReminderSwitched(on: false)
        u.streakReminderSetting(on: true)
        u.settingChanged("streakReminderTime")
        #expect(u.current.counts["notificationTap.streak"] == 1)
        #expect(u.current.counts["streakReminder.on"] == 1)
        #expect(u.current.counts["streakReminder.off"] == 1)
        #expect(u.current.counts["setting.streakReminderTime"] == 1)
        #expect(u.current.facts["streakReminderOn"] == "1")
        #expect(u.current.facts["notificationKind"] == "streak")
        // The daily kind keeps its meaning.
        u.notificationTap(.daily)
        #expect(u.current.counts["notificationTap.daily"] == 1)
        #expect(Usage.NotificationKind.daily.rawValue == "daily")
    }

    @Test("The new keys are in the analytics document")
    func documented() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ANALYTICS_DOC.md")
        let doc = try String(contentsOf: url, encoding: .utf8)
        for key in ["streak.current", "streak.pill.shown", "binTip.shown", "cleared.gbToGo", "nextPlan.showMeHow", "streakReminder.on"] {
            #expect(doc.contains(key), "\(key)")
        }
    }
}
