//
//  StreakReminder.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import UserNotifications

/// What the streak reminder needs from iOS. The app uses the notification center. A test passes a fake.
@MainActor
protocol StreakNotifying: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func removePending(identifier: String)
    func removeDelivered(identifier: String)
    func add(identifier: String, title: String, body: String, fireDate: DateComponents, userInfo: [String: String])
}

@MainActor
final class SystemStreakNotifier: StreakNotifying {
    private let center = UNUserNotificationCenter.current()
    func authorizationStatus() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func removePending(identifier: String) { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
    func removeDelivered(identifier: String) { center.removeDeliveredNotifications(withIdentifiers: [identifier]) }
    func add(identifier: String, title: String, body: String, fireDate: DateComponents, userInfo: [String: String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        // One notification, not a repeat: it fires once, tomorrow, if the person did not open the app.
        let trigger = UNCalendarNotificationTrigger(dateMatching: fireDate, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

/// The streak reminder: "You are on a 12-day streak. Open Cloudfull today to keep it." It has its own id, its own
/// keys and its own switch in Settings. On each open the pending one goes and a new one is set for TOMORROW at the
/// set time, so it never fires on a day with an open, and it fires once.
@MainActor
final class StreakReminder: ObservableObject {
    static let shared = StreakReminder()

    static let notificationIdentifier = "cloudfull.streak.keep"
    static let actionStreak = "streak"
    static let enabledKey = "streakReminder.enabled"
    static let hourKey = "streakReminder.hour"
    static let minuteKey = "streakReminder.minute"
    static let defaultHour = 19
    static let defaultMinute = 0

    /// What iOS says now. The default of the switch follows it while the person made no choice.
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var storedChoice: Bool?
    /// True when iOS denies permission. Settings then shows the same hint as the daily reminder.
    @Published private(set) var isDenied = false
    /// The time of day as a `Date`, for the `DatePicker`. Only hour and minute are kept. The saved hour and minute
    /// are the truth: this `Date` is made again from them when the time zone changes.
    @Published var time: Date {
        didSet {
            guard !remakingTime else { return }
            let parts = calendarNow().dateComponents([.hour, .minute], from: time)
            defaults.set(parts.hour ?? Self.defaultHour, forKey: Self.hourKey)
            defaults.set(parts.minute ?? 0, forKey: Self.minuteKey)
            if isEnabled { reschedule() }
        }
    }

    /// True while `time` is made again from the saved values, so `didSet` writes nothing.
    private var remakingTime = false
    private let defaults: UserDefaults
    private let notifier: StreakNotifying
    private let now: () -> Date
    private let calendarNow: () -> Calendar
    private let streak: StreakStore
    /// Set by the host: can the person use the app now? Not while stuck at a hard price.
    private var usable = false

    init(defaults: UserDefaults = .standard, notifier: StreakNotifying? = nil, now: @escaping () -> Date = { Date() },
         calendar: @escaping () -> Calendar = { StreakStore.liveCalendar() }, streak: StreakStore? = nil) {
        self.defaults = defaults
        self.notifier = notifier ?? SystemStreakNotifier()
        self.now = now
        self.calendarNow = calendar
        self.streak = streak ?? StreakStore.shared
        storedChoice = defaults.object(forKey: Self.enabledKey) as? Bool
        let clock = Self.savedClock(defaults)
        time = calendar().date(from: DateComponents(hour: clock.hour, minute: clock.minute)) ?? Date()
    }

    private static func savedClock(_ defaults: UserDefaults) -> (hour: Int, minute: Int) {
        (defaults.object(forKey: hourKey) as? Int ?? defaultHour, defaults.object(forKey: minuteKey) as? Int ?? defaultMinute)
    }

    /// The saved time of day in minutes. It changes only when the person changes it.
    var clockMinutes: Int {
        let clock = Self.savedClock(defaults)
        return clock.hour * 60 + clock.minute
    }

    /// After a flight the old `Date` reads as another hour. Makes it again from the saved values, for the Settings row.
    private func remakeTimeIfNeeded() {
        let clock = Self.savedClock(defaults)
        let cal = calendarNow()
        let shown = cal.dateComponents([.hour, .minute], from: time)
        guard shown.hour != clock.hour || shown.minute != clock.minute,
              let fresh = cal.date(from: DateComponents(hour: clock.hour, minute: clock.minute)) else { return }
        remakingTime = true
        time = fresh
        remakingTime = false
    }

    /// The time zone changed while the app is in front.
    func timeZoneChanged() {
        remakeTimeIfNeeded()
        reschedule()
    }

    /// The switch: the person's own choice, else ON only when iOS already says `.authorized`.
    var isEnabled: Bool { storedChoice ?? (authorization == .authorized) }

    /// What the Settings switch shows. Same as the daily switch: while iOS denies, it shows off, though the wish is kept.
    var switchShowsOn: Bool { isEnabled && !isDenied }

    // MARK: Pure parts, for the tests

    /// The date parts of the one notification: TOMORROW (a calendar day) at the set time. The parts are Gregorian and
    /// carry their calendar, so a phone with a Buddhist or Japanese calendar still gets the right day. The calendar in
    /// the parts follows the phone's time zone: after a flight with no open, it still fires at the set hour there. The
    /// fixed zone of `calendar` only says which day is tomorrow.
    nonisolated static func fireDate(now: Date, hour: Int, minute: Int, calendar: Calendar) -> DateComponents {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let tomorrow = gregorian.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        var parts = gregorian.dateComponents([.year, .month, .day], from: tomorrow)
        var followsPhone = gregorian
        followsPhone.timeZone = .autoupdatingCurrent
        parts.calendar = followsPhone
        parts.hour = hour
        parts.minute = minute
        return parts
    }

    nonisolated static func body() -> String { String(localized: "Open Cloudfull today to keep it.", comment: "Body of the streak reminder notification.") }
    nonisolated static func title(days: Int) -> String {
        String(localized: "You are on a \(days)-day streak", comment: "Title of the streak reminder notification. The number is the days in a row.")
    }

    // MARK: Reading iOS

    /// Re-reads iOS's answer. Never asks.
    func refreshAuthorization() async {
        remakeTimeIfNeeded()
        // An open: the reminder that already arrived (and still sits in the lock screen or the list) goes too.
        notifier.removeDelivered(identifier: Self.notificationIdentifier)
        authorization = await notifier.authorizationStatus()
        isDenied = authorization == .denied
        Usage.shared.streakReminderSetting(on: isEnabled && authorization == .authorized)
        reschedule()
    }

    // MARK: The switch in Settings

    /// Turning it on may ask iOS when the answer is undecided (as `DailyReminder.enable()`). Returns whether it is on.
    @discardableResult
    func enable() async -> Bool {
        let wishBefore = isEnabled
        let status = await notifier.authorizationStatus()
        var granted = status == .authorized || status == .provisional || status == .ephemeral
        if status == .notDetermined {
            granted = await notifier.requestAuthorization()
            Usage.shared.notificationPermissionAnswered(granted: granted)
        }
        if granted { AdEvents.shared.notificationsAllowed() }
        authorization = await notifier.authorizationStatus()
        isDenied = authorization == .denied
        // The tap counts as ON. When iOS denies, the wish stays on: the hint shows, and when iOS allows it later the
        // reminder is set on the next open. The switch itself shows what the daily switch shows then (off).
        let wish = granted || authorization == .denied
        storedChoice = wish
        defaults.set(wish, forKey: Self.enabledKey)
        // Counted only when the wish changes (a tap while iOS denies and the wish is already on counts nothing).
        if wish != wishBefore { Usage.shared.streakReminderSwitched(on: wish) }
        Usage.shared.streakReminderSetting(on: granted)
        reschedule()
        return granted
    }

    func disable() {
        let wishBefore = isEnabled
        storedChoice = false
        defaults.set(false, forKey: Self.enabledKey)
        if wishBefore { Usage.shared.streakReminderSwitched(on: false) }
        Usage.shared.streakReminderSetting(on: false)
        notifier.removePending(identifier: Self.notificationIdentifier)
    }

    // MARK: Scheduling

    /// The host says whether the person can use the app now, and the pending notification is set again.
    func setUsable(_ value: Bool) {
        usable = value
        reschedule()
    }

    /// Removes the pending notification and, when all is right, sets one for tomorrow. Safe to call often.
    func reschedule() {
        notifier.removePending(identifier: Self.notificationIdentifier)
        guard isEnabled, authorization == .authorized, usable, streak.current > 0 else { return }
        let clock = Self.savedClock(defaults)
        let fire = Self.fireDate(now: now(), hour: clock.hour, minute: clock.minute, calendar: calendarNow())
        notifier.add(identifier: Self.notificationIdentifier,
                     title: Self.title(days: streak.current),
                     body: Self.body(),
                     fireDate: fire,
                     userInfo: [DailyReminder.actionKey: Self.actionStreak])
    }

    // MARK: The tap

    /// A tap opens the app. It changes no filter and no tab.
    func handleNotificationTap() {
        Usage.shared.notificationTap(.streak)
    }
}
