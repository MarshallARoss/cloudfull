//
//  StreakOpen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// DEBUG launch arguments of the streak and the next plan. Always nil in Release.
enum StreakLaunch {
    /// `-cloudfull-streak=<n>`: the streak is `n` days, today counted, and the message for day `n` shows.
    static let streakArgument = "-cloudfull-streak="
    /// `-cloudfull-streak-broken=<best>`: a streak broke today. The best streak was `best`.
    static let brokenArgument = "-cloudfull-streak-broken="
    /// `-cloudfull-streak-off`: no streak message.
    static let offArgument = "-cloudfull-streak-off"
    /// `-cloudfull-nextplan=<libraryGB>,<clearedTotalGB>,<clearedNowGB>`: shows the matching screen after launch.
    static let nextPlanArgument = "-cloudfull-nextplan="

    /// `-cloudfull-streak-best=<n>` (with `-cloudfull-streak=`): the best streak is exactly `n`, not the older best.
    static let bestArgument = "-cloudfull-streak-best="
    /// `-cloudfull-streak-cleared=<GB>`: the streak screens show this as the all-time cleared total (display only).
    static let clearedArgument = "-cloudfull-streak-cleared="
    /// `-cloudfull-saved-gb=<GB>`: the Settings top card shows this as the all-time saved total (display only).
    static let savedArgument = "-cloudfull-saved-gb="

    /// `-cloudfull-streak-after-return`: no screen of the message gate comes before the app left the screen one time.
    /// For the UI test of the gate after a return from the background.
    static let afterReturnArgument = "-cloudfull-streak-after-return"

    #if DEBUG
    private static func value(of prefix: String) -> String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// A GB argument as bytes. Nil for text that is no number, for nan, inf, negative and huge values.
    private static func bytes(of prefix: String) -> Int64? {
        guard let gb = value(of: prefix).flatMap({ Double($0) }), gb.isFinite, gb >= 0, gb <= 1e9 else { return nil }
        return Int64(gb * 1e9)
    }
    #endif

    static var waitsForReturn: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(afterReturnArgument)
        #else
        return false
        #endif
    }

    static var streak: Int? {
        #if DEBUG
        return value(of: streakArgument).flatMap { Int($0) }
        #else
        return nil
        #endif
    }

    static var broken: Int? {
        #if DEBUG
        return value(of: brokenArgument).flatMap { Int($0) }
        #else
        return nil
        #endif
    }

    static var bestExact: Int? {
        #if DEBUG
        return value(of: bestArgument).flatMap { Int($0) }
        #else
        return nil
        #endif
    }

    /// Bytes shown as the cleared total on the streak screens, or nil.
    static var clearedBytes: Int64? {
        #if DEBUG
        return bytes(of: clearedArgument)
        #else
        return nil
        #endif
    }

    /// Bytes shown as the saved total in the Settings top card, or nil.
    static var savedBytes: Int64? {
        #if DEBUG
        return bytes(of: savedArgument)
        #else
        return nil
        #endif
    }

    /// How long the pill stays. A hand-made DEBUG streak keeps it longer, so a picture can be taken.
    static var pillSeconds: Double {
        #if DEBUG
        return streak != nil ? 8 : 2.5
        #else
        return 2.5
        #endif
    }

    static var isOff: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(offArgument)
        #else
        return false
        #endif
    }

    /// Library GB, cleared total GB, cleared now GB.
    static var nextPlan: (library: Double, total: Double, now: Double)? {
        #if DEBUG
        guard let text = value(of: nextPlanArgument) else { return nil }
        let parts = text.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
        #else
        return nil
        #endif
    }
}

@MainActor
enum StreakOpen {
    /// The local day changed while the app was in front. The day counts as an open does, with no message now: the
    /// message of that day waits for the next return to the foreground on the same day.
    static func dayChangedWhileActive() {
        let store = StreakStore.shared
        let lastDay = store.lastCountedDay
        guard lastDay != nil, lastDay != store.todayKey else { return }   // already counted (or nothing counted yet: the open does it)
        store.noteDayChangedWhileActive()
        Usage.shared.streakFacts(current: store.current, best: store.best, brokenCount: store.brokenCount)
        if store.lastBrokenLength > 0 { Usage.shared.streakBroke(length: store.lastBrokenLength, daysAway: store.lastDaysAway) }
        Task { await StreakReminder.shared.refreshAuthorization() }
    }

    /// One open of the app (every `.active`). Counts the day, writes the facts into the session, and sets the reminders.
    static func noted() {
        let store = StreakStore.shared
        store.noteOpen()
        #if DEBUG
        if StreakLaunch.isOff {
            store.debugClearMessage()
        } else if let broken = StreakLaunch.broken {
            store.debugSet(current: 1, best: broken, brokeToday: true, exactBest: true)
        } else if let n = StreakLaunch.streak {
            store.debugSet(current: n, best: StreakLaunch.bestExact ?? n, brokeToday: false, exactBest: StreakLaunch.bestExact != nil)
        }
        #endif
        Usage.shared.streakFacts(current: store.current, best: store.best, brokenCount: store.brokenCount)
        if store.lastBrokenLength > 0 { Usage.shared.streakBroke(length: store.lastBrokenLength, daysAway: store.lastDaysAway) }
        // Reads iOS's answer on each open, then sets the notification and writes the session fact.
        Task { await StreakReminder.shared.refreshAuthorization() }
        // The daily reminder too: after a flight with the app in memory, its time is made again from the saved values.
        Task { await DailyReminder.shared.refreshAuthorization() }
    }
}
