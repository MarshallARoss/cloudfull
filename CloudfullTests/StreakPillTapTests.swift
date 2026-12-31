//
//  StreakPillTapTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The tap on the small streak message: Settings opens, the message is used up, and the tap is counted once.
@Suite("StreakPillTapTests", .serialized)
@MainActor
struct StreakPillTapTests {
    private final class Counts { var seen = 0; var tapped = 0; var settings = 0 }

    private func cover(_ counts: Counts) -> StreakCover {
        StreakCover(countPillSeen: { counts.seen += 1 }, countPillTap: { counts.tapped += 1 },
                    openSettings: { counts.settings += 1 })
    }

    @Test("A tap before the 0.5 s: seen once, tapped once, Settings once, the pill is down; a second tap does nothing")
    func earlyTap() {
        let c = Counts()
        let cover = cover(c)
        cover.setPill(true)
        cover.tapPill()
        #expect(!cover.pillUp)
        cover.tapPill()
        cover.countPill()   // the late 0.5 s timer
        #expect(c.seen == 1 && c.tapped == 1 && c.settings == 1)
    }

    @Test("A tap after the 0.5 s does not count the message a second time, and the next pill counts again")
    func lateTap() {
        let c = Counts()
        let cover = cover(c)
        cover.setPill(true)
        cover.countPill()
        cover.tapPill()
        #expect(c.seen == 1 && c.tapped == 1)
        cover.setPill(true)
        cover.countPill()
        #expect(c.seen == 2 && c.tapped == 1)
    }

    @Test("The real tap: the mode becomes Settings, today's message is used up, and each key counts once")
    func realRoute() {
        let store = StreakStore.shared
        let before = AppModeStore.shared.mode
        defer { AppModeStore.shared.select(before) }
        AppModeStore.shared.select(.videos)
        store.debugSet(current: 5, best: 5, brokeToday: false, exactBest: true)
        #expect(store.messageForToday == .pill(day: 5))
        let shown = Usage.shared.current.counts["streak.pill.shown"] ?? 0
        let tapped = Usage.shared.current.counts["streak.pill.tapped"] ?? 0
        let cover = StreakCover()
        cover.setPill(true)
        cover.tapPill()
        cover.tapPill()
        #expect(AppModeStore.shared.mode == .settings)
        #expect(store.messageForToday == nil)
        #expect(Usage.shared.current.counts["streak.pill.shown"] == shown + 1)
        #expect(Usage.shared.current.counts["streak.pill.tapped"] == tapped + 1)
    }

    @Test("The new key is in the analytics document")
    func documented() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ANALYTICS_DOC.md")
        #expect(try String(contentsOf: url, encoding: .utf8).contains("`streak.pill.tapped`"))
    }
}
