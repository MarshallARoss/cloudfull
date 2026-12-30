//
//  PlanReminder.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import UserNotifications

/// The two local notifications for a person who has no plan. `trial` comes first, `month` three days later.
enum PlanMessage: String, CaseIterable {
    case trial, month

    var identifier: String { "cloudfull.plan.\(rawValue)" }
    /// The value under `DailyReminder.actionKey` in `userInfo`. Also the `Usage.NotificationKind` word.
    var action: String {
        switch self {
        case .trial: "planTrial"
        case .month: "planMonth"
        }
    }
    /// Time from the anchor to the fire time.
    var delay: TimeInterval {
        switch self {
        case .trial: 24 * 3600
        case .month: 96 * 3600
        }
    }
    var title: String {
        switch self {
        case .trial: String(localized: "Try Cloudfull free for 7 days", comment: "Title of the notification that offers the free trial.")
        case .month: String(localized: "Get a free month of Cloudfull", comment: "Title of the notification that offers a free month.")
        }
    }
    var body: String {
        switch self {
        case .trial: String(localized: "Start your free trial and clean your iCloud.", comment: "Body of the notification that offers the free trial.")
        case .month: String(localized: "Your first month is on us. Tap to start.", comment: "Body of the notification that offers a free month.")
        }
    }

    init?(action: String) {
        guard let match = Self.allCases.first(where: { $0.action == action }) else { return nil }
        self = match
    }
    init?(identifier: String) {
        guard let match = Self.allCases.first(where: { $0.identifier == identifier }) else { return nil }
        self = match
    }
}

/// What the plan messages need from iOS. The app uses the notification center. A test passes a fake.
@MainActor
protocol PlanNotifying: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func removePending(identifier: String)
    func removeDelivered(identifier: String)
    func add(identifier: String, title: String, body: String, interval: TimeInterval, userInfo: [String: String])
}

@MainActor
final class SystemPlanNotifier: PlanNotifying {
    private let center = UNUserNotificationCenter.current()
    func authorizationStatus() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func removePending(identifier: String) { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
    func removeDelivered(identifier: String) { center.removeDeliveredNotifications(withIdentifiers: [identifier]) }
    func add(identifier: String, title: String, body: String, interval: TimeInterval, userInfo: [String: String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

/// The plan messages: the person's consent to hear about free offers, and the two one-time local notifications.
///
/// The fire times count from one saved anchor date, so setting a message again gives the same time. A message
/// whose time is past is never set again. The store watches `Entitlements.shared` itself, so a plan that starts
/// removes both messages at once.
@MainActor
final class PlanReminder: ObservableObject {
    static let shared = PlanReminder()

    enum ConsentSource: String { case onboarding, replay, settings }

    /// False until the app can count an offer-code month correctly. NOT in this version: that count. A free
    /// month must never count as a paid sale or go to the ad networks as `Paid`. The follow-up uses its own
    /// offer name, `never-paid-month`, and then turns this on.
    nonisolated static let monthIsReady = false
    nonisolated static let codeInfoKey = "CloudfullFreeMonthCode"

    enum Keys {
        static let on = "planReminder.on"
        static let answered = "planReminder.answered"
        static let anchor = "planReminder.anchor"
        static func past(_ message: PlanMessage) -> String { "planReminder.past.\(message.rawValue)" }
        /// Counted as set, one time per install.
        static func set(_ message: PlanMessage) -> String { "planReminder.set.\(message.rawValue)" }
        /// Set, and not removed before its fire time.
        static func armed(_ message: PlanMessage) -> String { "planReminder.armed.\(message.rawValue)" }
        /// The `due` question is closed (counted, or the person had a plan).
        static func due(_ message: PlanMessage) -> String { "planReminder.due.\(message.rawValue)" }
    }

    /// The person agreed to hear about free offers.
    @Published private(set) var isOn: Bool
    /// True when iOS denies permission.
    @Published private(set) var isDenied = false
    /// A tapped message whose screen did not show yet.
    @Published private(set) var opened: PlanMessage?
    /// The person answered the consent line, with yes or no.
    var answered: Bool { defaults.bool(forKey: Keys.answered) }

    private let defaults: UserDefaults
    private let notifier: PlanNotifying
    private let now: () -> Date
    private let facts: @MainActor () -> PlanMessageState
    private let installDate: () -> Date?
    private let monthReady: Bool
    private let code: String?
    private let isOfficialBuild: Bool
    private let usage: Usage
    private var watch: AnyCancellable?

    /// Internal, not private, so a unit test can pass fakes. `shared` is the only instance the app builds.
    init(defaults: UserDefaults = .standard,
         notifier: PlanNotifying? = nil,
         now: @escaping () -> Date = { Date() },
         facts: (@MainActor () -> PlanMessageState)? = nil,
         installDate: (() -> Date?)? = nil,
         monthIsReady: Bool = PlanReminder.monthIsReady,
         code: String? = Bundle.main.object(forInfoDictionaryKey: PlanReminder.codeInfoKey) as? String,
         isOfficialBuild: Bool = StoreProducts.isOfficialBuild,
         usage: Usage? = nil) {
        let usage = usage ?? Usage.shared
        self.defaults = defaults
        self.notifier = notifier ?? SystemPlanNotifier()
        self.now = now
        self.facts = facts ?? { Entitlements.shared.planMessageState }
        self.installDate = installDate ?? { usage.installDate }
        self.monthReady = monthIsReady
        self.code = Self.validCode(code)
        self.isOfficialBuild = isOfficialBuild
        self.usage = usage
        isOn = defaults.bool(forKey: Keys.on)
        if facts == nil {
            // `objectWillChange` fires before the new value is there. The short wait also joins a burst into one read.
            watch = Entitlements.shared.objectWillChange
                .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in
                    Task { @MainActor in await self?.refresh() }
                }
        }
    }

    // MARK: Pure parts, for the tests

    /// Letters and digits only. Anything else counts as no code word.
    nonisolated static func validCode(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return raw
    }

    /// The install time when the consent comes less than 24 h after it, else the consent time.
    nonisolated static func anchor(consent: Date, install: Date?) -> Date {
        guard let install, (0..<86_400).contains(consent.timeIntervalSince(install)) else { return consent }
        return install
    }

    var monthRedeemURL: URL? {
        code.flatMap { URL(string: "https://apps.apple.com/redeem?ctx=offercodes&id=6816547769&code=\($0)") }
    }

    // MARK: Consent

    /// The person said yes, and iOS permission is given already.
    func consent(from source: ConsentSource) {
        turnOn(from: source)
        Task { await refresh() }
    }

    /// The person said no. It does not take back an earlier yes.
    func skipped() {
        defaults.set(true, forKey: Keys.answered)
        if !isOn { usage.planReminderSkipped() }
    }

    /// The switch in Settings. It may ask iOS when the answer is undecided. Returns whether iOS allows it.
    @discardableResult
    func enableFromSettings() async -> Bool {
        var status = await notifier.authorizationStatus()
        if status == .notDetermined {
            let granted = await notifier.requestAuthorization()
            usage.notificationPermissionAnswered(granted: granted)
            status = await notifier.authorizationStatus()
        }
        let granted = status == .authorized || status == .provisional || status == .ephemeral
        // When iOS denies, the wish stays on: the hint shows, and the messages are set when iOS allows it later.
        if granted || status == .denied { turnOn(from: .settings) }
        await refresh()
        return granted
    }

    func turnOff() {
        let wasOn = isOn
        isOn = false
        defaults.set(false, forKey: Keys.on)
        defaults.set(true, forKey: Keys.answered)
        PlanMessage.allCases.forEach(remove)
        if wasOn { usage.planReminderOff() }
        noteSetting()
    }

    private func turnOn(from source: ConsentSource) {
        defaults.set(true, forKey: Keys.answered)
        if defaults.object(forKey: Keys.anchor) == nil {
            defaults.set(Self.anchor(consent: now(), install: installDate()), forKey: Keys.anchor)
        }
        guard !isOn else { return }
        isOn = true
        defaults.set(true, forKey: Keys.on)
        usage.planReminderConsent(source)
        noteSetting()
    }

    // MARK: Scheduling

    /// Sets what is missing, removes what must not be there, or changes nothing. Safe to call often.
    func refresh() async {
        let status = await notifier.authorizationStatus()
        // Nothing suspends below, so a switch or a plan change cannot come between the read and the write.
        if isDenied != (status == .denied) { isDenied = status == .denied }
        noteSetting()
        guard isOn else {
            PlanMessage.allCases.forEach(remove)
            return
        }
        for message in PlanMessage.allCases where isPast(message) {
            defaults.set(true, forKey: Keys.past(message))
        }
        switch isOfficialBuild ? facts() : .notEligible {
        case .unknown:
            return
        case .notEligible:
            for message in PlanMessage.allCases {
                remove(message)
                // A plan at the first open after the fire time: this message never counts as due.
                if isPast(message) { defaults.set(true, forKey: Keys.due(message)) }
            }
        case .eligible(let trial):
            for message in PlanMessage.allCases {
                let wanted = switch message {
                case .trial: trial
                case .month: monthReady && code != nil
                }
                guard wanted else {
                    remove(message)
                    continue
                }
                guard status == .authorized else { continue }
                schedule(message)
                countDue(message)
            }
        }
    }

    private func fireDate(_ message: PlanMessage) -> Date? {
        (defaults.object(forKey: Keys.anchor) as? Date)?.addingTimeInterval(message.delay)
    }

    private func isPast(_ message: PlanMessage) -> Bool {
        fireDate(message).map { $0 <= now() } ?? false
    }

    private func schedule(_ message: PlanMessage) {
        // The saved `past` mark holds when the clock goes back.
        guard !defaults.bool(forKey: Keys.past(message)), let fire = fireDate(message) else { return }
        let interval = fire.timeIntervalSince(now())
        guard interval > 0 else { return }
        notifier.add(identifier: message.identifier, title: message.title, body: message.body,
                     interval: interval, userInfo: [DailyReminder.actionKey: message.action])
        defaults.set(true, forKey: Keys.armed(message))
        if !defaults.bool(forKey: Keys.set(message)) {
            defaults.set(true, forKey: Keys.set(message))
            usage.planReminderSet(message)
        }
    }

    private func countDue(_ message: PlanMessage) {
        guard isPast(message), defaults.bool(forKey: Keys.armed(message)),
              !defaults.bool(forKey: Keys.due(message)) else { return }
        defaults.set(true, forKey: Keys.due(message))
        usage.planReminderDue(message)
    }

    private func remove(_ message: PlanMessage) {
        notifier.removePending(identifier: message.identifier)
        notifier.removeDelivered(identifier: message.identifier)
        if !isPast(message), !defaults.bool(forKey: Keys.past(message)) {
            defaults.set(false, forKey: Keys.armed(message))
        }
    }

    /// `planReminderSetting`, in this session and every later one.
    private func noteSetting() {
        let value = isOn && !isDenied ? "1" : "0"
        if usage.installFact("planReminderSetting") != value { usage.setInstallFact("planReminderSetting", value) }
    }

    // MARK: The tap

    func handleNotificationTap(_ message: PlanMessage) {
        defaults.set(true, forKey: Keys.past(message))
        usage.notificationTap(message == .trial ? .planTrial : .planMonth)
        opened = message
    }

    /// The screen for the tap showed, or the app gave up on it.
    func openedHandled() {
        opened = nil
    }
}
