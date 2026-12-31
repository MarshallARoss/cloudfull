//
//  StreakReminderTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import UserNotifications
import UIKit
@testable import Cloudfull

@MainActor
final class FakeStreakNotifier: StreakNotifying {
    var status: UNAuthorizationStatus
    var grants = true
    var asked = 0
    var removed: [String] = []
    var removedDelivered: [String] = []
    var added: [(id: String, title: String, fire: DateComponents, info: [String: String])] = []
    init(status: UNAuthorizationStatus) { self.status = status }
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async -> Bool {
        asked += 1
        status = grants ? .authorized : .denied
        return grants
    }
    func removePending(identifier: String) { removed.append(identifier) }
    func removeDelivered(identifier: String) { removedDelivered.append(identifier) }
    func add(identifier: String, title: String, body: String, fireDate: DateComponents, userInfo: [String: String]) {
        added.append((identifier, title, fireDate, userInfo))
    }
}

/// The streak reminder (1.3.15): own id, own keys, one notification for tomorrow, set again on each open.
@Suite("StreakReminderTests", .serialized)
@MainActor
struct StreakReminderTests {
    private func defaults() -> UserDefaults {
        let name = "StreakReminderTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    private func make(_ status: UNAuthorizationStatus, streakDays: Int = 4, d: UserDefaults? = nil)
        -> (StreakReminder, FakeStreakNotifier, StreakStore, UserDefaults) {
        let d = d ?? defaults()
        let notifier = FakeStreakNotifier(status: status)
        let calendar = cal
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 21, minute: 30))!
        // A streak of the wanted length, made through that many days of opens.
        let world = StreakStoreTests.World(2026, 12, 20)
        let s2 = StreakStore(defaults: defaults(), now: { world.now }, calendar: { world.calendar })
        for _ in 0..<streakDays { s2.noteOpen(); world.move(days: 1) }
        let reminder = StreakReminder(defaults: d, notifier: notifier, now: { now }, calendar: { calendar }, streak: s2)
        return (reminder, notifier, s2, d)
    }

    @Test("The id, keys and action are its own, apart from the daily reminder")
    func ownNames() {
        #expect(StreakReminder.notificationIdentifier == "cloudfull.streak.keep")
        #expect(StreakReminder.notificationIdentifier != DailyReminder.notificationIdentifier)
        #expect(StreakReminder.enabledKey == "streakReminder.enabled")
        #expect(StreakReminder.hourKey == "streakReminder.hour")
        #expect(StreakReminder.minuteKey == "streakReminder.minute")
        #expect(StreakReminder.actionStreak == "streak")
    }

    @Test("The fire date is tomorrow at the set time, also at the end of a month and the end of a year")
    func fireDate() {
        let calendar = cal
        let eve = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22))!
        let parts = StreakReminder.fireDate(now: eve, hour: 19, minute: 0, calendar: calendar)
        #expect(parts.year == 2027 && parts.month == 1 && parts.day == 1 && parts.hour == 19 && parts.minute == 0)
        let early = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 6))!
        let today = StreakReminder.fireDate(now: early, hour: 19, minute: 15, calendar: calendar)
        #expect(today.day == 29, "an open at 6 in the morning still sets TOMORROW, never today")
        // The day after the spring DST change.
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let next = StreakReminder.fireDate(now: march, hour: 19, minute: 0, calendar: calendar)
        #expect(next.month == 3 && next.day == 8 && next.hour == 19)
    }

    @Test("The trigger's calendar follows the phone's zone, and the zone of the app only picks tomorrow")
    func triggerFollowsThePhone() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // One instant, two days: Dec 28 21:30 in Los Angeles is Dec 29 14:30 in Tokyo.
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 21, minute: 30))!
        for (calendar, day) in [(cal, 29), (tokyo, 30)] {
            let parts = StreakReminder.fireDate(now: now, hour: 19, minute: 0, calendar: calendar)
            #expect(parts.calendar?.timeZone == TimeZone.autoupdatingCurrent)
            #expect(parts.timeZone == nil, "no fixed zone beside the calendar")
            #expect(parts.day == day && parts.hour == 19 && parts.minute == 0)
        }
    }

    @Test("The default is ON only when iOS already says authorized, and the app never asks by itself")
    func defaultFollowsIOS() async {
        let (on, onNotifier, _, _) = make(.authorized)
        await on.refreshAuthorization()
        #expect(on.isEnabled)
        #expect(onNotifier.asked == 0)
        let (undecided, undecidedNotifier, _, _) = make(.notDetermined)
        await undecided.refreshAuthorization()
        #expect(!undecided.isEnabled)
        #expect(undecidedNotifier.asked == 0)
        let (denied, _, _, _) = make(.denied)
        await denied.refreshAuthorization()
        #expect(!denied.isEnabled)
        #expect(denied.isDenied)
    }

    @Test("A person who turned it off keeps it off, also after a new start")
    func offStaysOff() async {
        let (reminder, _, _, d) = make(.authorized)
        await reminder.refreshAuthorization()
        reminder.disable()
        #expect(!reminder.isEnabled)
        let (again, _, _, _) = make(.authorized, d: d)
        await again.refreshAuthorization()
        #expect(!again.isEnabled)
    }

    @Test("On each open the pending one goes and one is set for tomorrow, once")
    func rescheduleEachOpen() async {
        let (reminder, notifier, _, _) = make(.authorized, streakDays: 4)
        await reminder.refreshAuthorization()
        reminder.setUsable(true)
        let before = notifier.added.count
        reminder.reschedule()
        #expect(notifier.added.count == before + 1)
        let last = notifier.added.last!
        #expect(last.id == "cloudfull.streak.keep")
        #expect(last.fire.day == 29 && last.fire.hour == 19 && last.fire.minute == 0, "default time 19:00, tomorrow")
        #expect(last.info[DailyReminder.actionKey] == "streak")
        #expect(notifier.removed.last == "cloudfull.streak.keep", "the pending one is removed first")
    }

    @Test("A person stuck at a hard price gets none, and one that waited is removed")
    func notWhenUnusable() async {
        let (reminder, notifier, _, _) = make(.authorized)
        await reminder.refreshAuthorization()
        reminder.setUsable(true)
        let count = notifier.added.count
        reminder.setUsable(false)
        #expect(notifier.added.count == count)
        #expect(notifier.removed.last == "cloudfull.streak.keep")
    }

    @Test("Off in Settings removes the pending one and sets none")
    func offCancels() async {
        let (reminder, notifier, _, _) = make(.authorized)
        await reminder.refreshAuthorization()
        reminder.setUsable(true)
        reminder.disable()
        let count = notifier.added.count
        reminder.reschedule()
        #expect(notifier.added.count == count)
        #expect(notifier.removed.last == "cloudfull.streak.keep")
    }

    @Test("The Settings switch asks iOS only when undecided, and a denial keeps it off with the hint")
    func switchAsksWhenUndecided() async {
        let (reminder, notifier, _, _) = make(.notDetermined)
        notifier.grants = false
        let on = await reminder.enable()
        #expect(!on)
        #expect(notifier.asked == 1)
        #expect(reminder.isDenied)
        #expect(reminder.isEnabled, "the wish stays on while iOS denies")
        #expect(!reminder.switchShowsOn, "the switch shows off, as the daily switch does")
        let (granted, grantedNotifier, _, _) = make(.authorized)
        #expect(await granted.enable())
        #expect(grantedNotifier.asked == 0, "no second question when iOS already said yes")
    }

    @Test("The time is saved and defaults to 19:00")
    func timeIsSaved() {
        let (reminder, _, _, d) = make(.authorized)
        let parts = cal.dateComponents([.hour, .minute], from: reminder.time)
        #expect(parts.hour == 19 && parts.minute == 0)
        reminder.time = cal.date(from: DateComponents(hour: 7, minute: 45))!
        #expect(d.integer(forKey: StreakReminder.hourKey) == 7)
        #expect(d.integer(forKey: StreakReminder.minuteKey) == 45)
    }

    // MARK: Fix round 1

    @Test("Fix 3: on each open the delivered reminder is removed too, with our own id only")
    func deliveredIsRemoved() async {
        let (reminder, notifier, _, _) = make(.authorized)
        await reminder.refreshAuthorization()
        #expect(notifier.removedDelivered == ["cloudfull.streak.keep"])
        await reminder.refreshAuthorization()
        #expect(notifier.removedDelivered == ["cloudfull.streak.keep", "cloudfull.streak.keep"])
    }

    @Test("Fix 6: a denial keeps the wish on and counts the tap as on, and an allow later sets it on the next open")
    func deniedKeepsTheWish() async {
        let (reminder, notifier, _, d) = make(.denied)
        reminder.setUsable(true)
        let on = await reminder.enable()
        #expect(!on)
        #expect(reminder.isEnabled)
        #expect(!reminder.switchShowsOn)
        #expect(d.bool(forKey: StreakReminder.enabledKey), "the wish is saved")
        #expect(notifier.added.isEmpty, "nothing is set while iOS denies")
        notifier.status = .authorized            // the person allows it in iOS Settings
        await reminder.refreshAuthorization()    // the next open
        #expect(notifier.added.count == 1, "the reminder is set on the next open")
        #expect(reminder.switchShowsOn)
    }

    @Test("Fix 23: the date is Gregorian, with its calendar set, on a Buddhist or a Japanese phone calendar")
    func gregorianDate() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 21))!
        for identifier in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura] {
            var odd = Calendar(identifier: identifier)
            odd.timeZone = cal.timeZone
            let parts = StreakReminder.fireDate(now: now, hour: 19, minute: 0, calendar: odd)
            #expect(parts.calendar?.identifier == .gregorian)
            #expect(parts.year == 2026 && parts.month == 12 && parts.day == 29 && parts.hour == 19, "\(identifier)")
        }
    }

    @Test("Round 2 point 9: streakReminder.on counts only when the wish changes, not on a tap while iOS denies")
    func onCountsOnlyOnChange() async {
        let (reminder, _, _, _) = make(.denied)
        reminder.setUsable(true)
        func ons() -> Int { Usage.shared.current.counts["streakReminder.on", default: 0] }
        func offs() -> Int { Usage.shared.current.counts["streakReminder.off", default: 0] }
        let start = ons()
        _ = await reminder.enable()                 // the wish goes from off to on
        let first = ons()
        _ = await reminder.enable()                 // a second tap while denied: nothing changes
        #expect(ons() == first, "no second count")
        #expect(first <= start + 1)
        let offBefore = offs()
        reminder.disable()
        reminder.disable()                          // already off: not counted again
        #expect(offs() <= offBefore + 1)
    }

    @Test("Round 2 point 11: evaluate while the app is not in front uses nothing up and keeps tomorrow's reminder")
    func evaluateInTheBackgroundDoesNothing() {
        let (reminder, notifier, streak, _) = make(.authorized)
        reminder.setUsable(true)
        let addedBefore = notifier.added.count
        let removedBefore = notifier.removed.count
        var hardPrice = MessageGate()
        hardPrice.priceWaits = true                 // what a person at a hard price has: it would remove the reminder
        var last: Bool? = true
        for state in [UIApplication.State.background, .inactive] {
            let message = StreakEvaluation.step(appState: state, gate: hardPrice, streak: streak, reminder: reminder, lastUsable: &last)
            #expect(message == nil)
        }
        #expect(last == true, "the usable state did not change")
        #expect(notifier.removed.count == removedBefore, "tomorrow's reminder is not removed")
        #expect(notifier.added.count == addedBefore)
        // In front, with a clear gate, the message of today comes back and is not used up by the step itself.
        var clear = MessageGate()
        let shown = StreakEvaluation.step(appState: .active, gate: clear, streak: streak, reminder: reminder, lastUsable: &last)
        clear.appActive = true
        #expect(shown == streak.messageForToday)
        #expect(streak.messageForToday == shown, "still waiting: the step does not use it up")
        // In front at a hard price: the reminder learns it cannot be set.
        _ = StreakEvaluation.step(appState: .active, gate: hardPrice, streak: streak, reminder: reminder, lastUsable: &last)
        #expect(last == false)
    }

    // MARK: After a flight, and after the price or the onboarding

    @Test("A time zone change between two opens keeps the hour at 19:00, and writes nothing")
    func zoneChangeKeepsTheHour() async {
        let d = defaults()
        let notifier = FakeStreakNotifier(status: .authorized)
        var zone = cal.timeZone
        let calendar: () -> Calendar = {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            return c
        }
        let world = StreakStoreTests.World(2026, 12, 20)
        let streak = StreakStore(defaults: defaults(), now: { world.now }, calendar: { world.calendar })
        streak.noteOpen()
        let reminder = StreakReminder(defaults: d, notifier: notifier, now: { world.now }, calendar: calendar, streak: streak)
        reminder.setUsable(true)
        await reminder.refreshAuthorization()
        #expect(notifier.added.last?.fire.hour == 19)
        zone = TimeZone(identifier: "Asia/Tokyo")!
        await reminder.refreshAuthorization()
        #expect(notifier.added.last?.fire.hour == 19 && notifier.added.last?.fire.minute == 0)
        let shown = calendar().dateComponents([.hour, .minute], from: reminder.time)
        #expect(shown.hour == 19 && shown.minute == 0, "the Settings row shows the saved hour too")
        #expect(d.object(forKey: StreakReminder.hourKey) == nil, "no write: the person chose nothing")
        #expect(d.object(forKey: StreakReminder.minuteKey) == nil)
        #expect(reminder.clockMinutes == 19 * 60)
    }

    @Test("The daily reminder keeps its hour after a time zone change too")
    func dailyZoneChangeKeepsTheHour() {
        let d = defaults()
        var zone = cal.timeZone
        let calendar: () -> Calendar = {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            return c
        }
        let reminder = DailyReminder(defaults: d, calendar: calendar)
        zone = TimeZone(identifier: "Asia/Tokyo")!
        reminder.timeZoneChanged()
        let shown = calendar().dateComponents([.hour, .minute], from: reminder.time)
        #expect(shown.hour == 9 && shown.minute == 2)
        #expect(d.object(forKey: "reminder.hour") == nil, "no write: the person chose nothing")
    }

    @Test("The reminder that the price or the onboarding removed comes back on a later tick, and a quiet tick does nothing")
    func comesBackAfterPriceAndOnboarding() async {
        let (reminder, notifier, _, _) = make(.authorized)
        await reminder.refreshAuthorization()
        var last: Bool?
        func tick(_ gate: MessageGate) {
            StreakEvaluation.syncReminder(appState: .active, gate: gate, reminder: reminder, lastUsable: &last)
        }
        var price = MessageGate()
        price.priceWaits = true
        var onboarding = MessageGate()
        onboarding.onboardingUp = true
        for blocked in [price, onboarding] {
            tick(blocked)
            let added = notifier.added.count
            #expect(notifier.removed.last == "cloudfull.streak.keep")
            tick(MessageGate())
            #expect(notifier.added.count == added + 1, "set again")
            let removed = notifier.removed.count
            tick(MessageGate())
            tick(MessageGate())
            #expect(notifier.added.count == added + 1 && notifier.removed.count == removed, "no work when nothing changed")
        }
    }

    @Test("A price with a close button keeps the reminder also on the last onboarding screen; a hard one removes it")
    func priceOnTheOnboarding() {
        var gate = MessageGate()
        gate.onboardingUp = true
        gate.paywallUp = true
        gate.priceCanClose = true
        #expect(gate.personCanUseApp)
        gate.priceCanClose = false
        #expect(!gate.personCanUseApp)
        gate.priceCanClose = true
        #expect(!gate.isClear, "no message over the price or the onboarding")
        gate.priceWaits = true
        #expect(!gate.personCanUseApp)
    }

    @Test("While the store read of a path B person is open the last answer stays; a hard price is found after it")
    func storeReadOpenKeepsTheReminder() async {
        let paths = StartPathStore(defaults: defaults(), takesPart: true, adFirstItem: {}, adFirstEmpty: {}, usage: nil)
        paths.begin(isNewInstall: true, savedStage: nil)
        let (reminder, notifier, _, _) = make(.authorized)
        await reminder.refreshAuthorization()
        var last: Bool?
        func tick(priceWaits: Bool) {
            var gate = MessageGate()
            gate.readStoreWait(paths)
            gate.priceWaits = priceWaits
            StreakEvaluation.syncReminder(appState: .active, gate: gate, reminder: reminder, lastUsable: &last)
        }
        tick(priceWaits: false)
        let added = notifier.added.count
        let removed = notifier.removed.count
        paths.appWentToBackground()
        tick(priceWaits: true)   // the return: the price is only a guess until the store was read
        #expect(last == true)
        #expect(notifier.added.count == added && notifier.removed.count == removed)
        paths.storeWasRead(after: paths.departures)
        tick(priceWaits: true)
        #expect(last == false)
        #expect(notifier.removed.count == removed + 1 && notifier.added.count == added)
    }

    @Test("Each open makes the daily time again, and the open event reads the saved hour")
    func dailyTimeAtEachOpen() async throws {
        var zone = cal.timeZone
        let calendar: () -> Calendar = {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            return c
        }
        let d = defaults()
        let reminder = DailyReminder(defaults: d, calendar: calendar)
        zone = TimeZone(identifier: "America/New_York")!
        await reminder.refreshAuthorization()   // what an open calls
        let shown = calendar().dateComponents([.hour, .minute], from: reminder.time)
        #expect(shown.hour == 9 && shown.minute == 2)
        #expect(d.object(forKey: "reminder.hour") == nil, "no write: the person chose nothing")

        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull")
        let source = try String(contentsOf: app.appendingPathComponent("Streak/StreakOpen.swift"), encoding: .utf8)
        let noted = source.components(separatedBy: "static func noted()").last
        #expect(noted?.contains("DailyReminder.shared.refreshAuthorization()") == true)
        let gate = try String(contentsOf: app.appendingPathComponent("App/PermissionGateView.swift"), encoding: .utf8)
        #expect(gate.contains("reminderHour: DailyReminder.shared.isEnabled ? DailyReminder.shared.clockMinutes / 60 : nil"))
    }

    @Test("French has a no-break space before the colon and the exclamation mark")
    func frenchSpaces() throws {
        let path = try #require(Bundle.main.path(forResource: "fr", ofType: "lproj"))
        let french = try #require(Bundle(path: path))
        #expect(french.localizedString(forKey: "Best streak: %@", value: nil, table: nil) == "Meilleure série\u{00A0}: %@")
        #expect(french.localizedString(forKey: "Your best streak yet!", value: nil, table: nil).hasSuffix("jour\u{00A0}!"))
    }
}
