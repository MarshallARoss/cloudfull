//
//  StreakStore.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The message of one day: what the person sees on the first open of the day.
enum StreakMessage: Equatable {
    /// The small pill. `day` is the streak length (1 = "Your streak starts today!").
    case pill(day: Int)
    /// The full screen on day 3, 7, 30 and 100.
    case bigDay(Int)
    /// The full screen after a missed day. `best` is the best streak so far.
    case welcomeBack(best: Int)

    /// The days that get the full screen.
    static let bigDays: [Int] = [3, 7, 30, 100]

    /// The message for a state. Pure, for the tests.
    static func choose(current: Int, best: Int, brokeToday: Bool) -> StreakMessage {
        if brokeToday { return .welcomeBack(best: best) }
        if bigDays.contains(current) { return .bigDay(current) }
        return .pill(day: current)
    }

    var isFullScreen: Bool {
        if case .pill = self { return false }
        return true
    }
}

/// Calendar days, as local Gregorian day keys (`yyyy-MM-dd`). Counting whole calendar days, not 24 hours, so a DST
/// change or a new time zone cannot add or remove a day.
enum StreakDay {
    static func key(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// Whole calendar days from `from` to `to` (a negative number when `to` is earlier). Nil when a key is damaged.
    static func daysBetween(_ from: String, _ to: String, calendar: Calendar) -> Int? {
        guard let a = date(from, calendar: calendar), let b = date(to, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }

    /// Noon of the day, so a day that starts with a DST jump still exists.
    private static func date(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

/// The daily streak: one count of days in a row on which the person opened the app. Saved on the phone. Holds no
/// library number.
@MainActor
final class StreakStore: ObservableObject {
    static let shared = StreakStore()

    static let currentKey = "streak.current"
    static let bestKey = "streak.best"
    static let lastDayKey = "streak.lastDay"
    static let brokenCountKey = "streak.brokenCount"
    /// The day the last message was shown or dropped, so each day has one message.
    static let shownDayKey = "streak.messageShownDay"
    /// The day a streak broke, so a message that waited past a relaunch is still the welcome back.
    static let brokenDayKey = "streak.brokenDay"

    @Published private(set) var current: Int
    @Published private(set) var best: Int
    @Published private(set) var brokenCount: Int
    /// The message that waits to show. The host shows it when the app is clear, and calls `shown()`.
    @Published private(set) var pending: StreakMessage?
    /// The day `pending` belongs to. A message of an earlier day is dropped, never stacked.
    private var pendingDay: String?

    /// What the last `noteOpen` found, for the analytics. Zero when the day did not change.
    private(set) var lastBrokenLength = 0
    private(set) var lastDaysAway = 0

    private let defaults: UserDefaults
    private let now: () -> Date
    /// A closure, so the live store follows a new time zone of the phone at once.
    private let calendarNow: () -> Calendar

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
         calendar: @escaping () -> Calendar = { StreakStore.liveCalendar() }) {
        self.defaults = defaults
        self.now = now
        self.calendarNow = calendar
        current = defaults.integer(forKey: Self.currentKey)
        best = defaults.integer(forKey: Self.bestKey)
        brokenCount = defaults.integer(forKey: Self.brokenCountKey)
    }

    /// The phone's own Gregorian calendar and time zone.
    nonisolated static func liveCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        return cal
    }

    private var activeCalendar: Calendar { calendarNow() }
    private var today: String { StreakDay.key(for: now(), calendar: activeCalendar) }

    /// Called on every foreground (`scenePhase` `.active`), never on a background launch. Counts the open.
    func noteOpen() { count(queueMessage: true) }

    /// The local day changed while the app was in front (midnight, or a new time zone). It counts the day as an open
    /// does, but puts no message in the middle of use: the message of that day waits for the next return to the
    /// foreground on the same day (`noteOpen` makes it then).
    func noteDayChangedWhileActive() { count(queueMessage: false) }

    /// The key of today, as the store counts it.
    var todayKey: String { today }
    /// The last day the store counted.
    var lastCountedDay: String? { defaults.string(forKey: Self.lastDayKey) }

    private func count(queueMessage: Bool) {
        let today = self.today
        dropIfStale()
        lastBrokenLength = 0
        lastDaysAway = 0
        guard let last = defaults.string(forKey: Self.lastDayKey) else {
            // The first open (an old install also starts here, at 1).
            start(today: today, broken: false, queueMessage: queueMessage)
            return
        }
        guard let apart = StreakDay.daysBetween(last, today, calendar: activeCalendar) else {
            start(today: today, broken: false, queueMessage: queueMessage)
            return
        }
        switch apart {
        case 0:
            // Same day. A message that waited past a relaunch is made again, once.
            if queueMessage, pending == nil, defaults.string(forKey: Self.shownDayKey) != today, current > 0 {
                let brokeToday = defaults.string(forKey: Self.brokenDayKey) == today
                queue(StreakMessage.choose(current: current, best: best, brokeToday: brokeToday), day: today)
            }
        case 1:
            current += 1
            finish(today: today, broken: false, queueMessage: queueMessage)
        case ..<0:
            // The date went back (Tokyo to Los Angeles). One calendar date counts once: the highest counted day stays
            // and nothing changes, no message repeats. A date far behind (more than 2 days: a clock set too far ahead
            // by mistake) must not freeze the streak for ever: count from today on and keep the count.
            if apart < -Self.clockAheadDays {
                defaults.set(today, forKey: Self.lastDayKey)
            }
        default:
            lastBrokenLength = current
            lastDaysAway = apart
            brokenCount += 1
            defaults.set(brokenCount, forKey: Self.brokenCountKey)
            defaults.set(today, forKey: Self.brokenDayKey)
            current = 1
            finish(today: today, broken: true, queueMessage: queueMessage)
        }
    }

    /// The stored day may be this many days after today (a trip west). More than this is a clock set far ahead.
    static let clockAheadDays = 2

    private func start(today: String, broken: Bool, queueMessage: Bool) {
        current = 1
        finish(today: today, broken: broken, queueMessage: queueMessage)
    }

    private func finish(today: String, broken: Bool, queueMessage: Bool) {
        best = max(best, current)
        defaults.set(current, forKey: Self.currentKey)
        defaults.set(best, forKey: Self.bestKey)
        defaults.set(today, forKey: Self.lastDayKey)
        if queueMessage {
            queue(StreakMessage.choose(current: current, best: best, brokeToday: broken), day: today)
        }
    }

    private func queue(_ message: StreakMessage, day: String) {
        pending = message
        pendingDay = day
    }

    /// The message that may show now: `pending`, when it is still of today.
    var messageForToday: StreakMessage? {
        guard let pending, pendingDay == today else { return nil }
        return pending
    }

    /// The host showed the message (or the day passed and it was dropped).
    func shown() {
        defaults.set(today, forKey: Self.shownDayKey)
        pending = nil
        pendingDay = nil
    }

    /// The day passed while the message waited: drop it.
    func dropIfStale() {
        if pending != nil, pendingDay != today {
            pending = nil
            pendingDay = nil
        }
    }

    /// DEBUG launch argument support: a state made by hand. Returns the message for it.
    func debugSet(current newCurrent: Int, best newBest: Int, brokeToday: Bool, exactBest: Bool = false) {
        let today = self.today
        current = newCurrent
        best = exactBest ? max(newBest, newCurrent) : max(best, newBest, newCurrent)
        defaults.set(current, forKey: Self.currentKey)
        defaults.set(best, forKey: Self.bestKey)
        defaults.set(today, forKey: Self.lastDayKey)
        defaults.removeObject(forKey: Self.shownDayKey)
        queue(StreakMessage.choose(current: current, best: best, brokeToday: brokeToday), day: today)
    }

    /// DEBUG: no message at all.
    func debugClearMessage() {
        pending = nil
        pendingDay = nil
    }
}
