//
//  PlanReminderTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import UserNotifications
@testable import Cloudfull

@MainActor
final class FakePlanNotifier: PlanNotifying {
    var status: UNAuthorizationStatus = .authorized
    var grants = true
    var asked = 0
    var pending: [String: (interval: TimeInterval, info: [String: String])] = [:]
    var delivered: Set<String> = []
    var adds = 0
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async -> Bool {
        asked += 1
        status = grants ? .authorized : .denied
        return grants
    }
    func removePending(identifier: String) { pending[identifier] = nil }
    func removeDelivered(identifier: String) { delivered.remove(identifier) }
    func add(identifier: String, title: String, body: String, interval: TimeInterval, userInfo: [String: String]) {
        adds += 1
        pending[identifier] = (interval, userInfo)
    }
}

/// The plan messages: who gets them, when, and one time only.
@Suite("PlanReminderTests", .serialized)
@MainActor
struct PlanReminderTests {
    nonisolated private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let trialID = "cloudfull.plan.trial"
    private static let monthID = "cloudfull.plan.month"
    private let hour: TimeInterval = 3600

    @MainActor
    final class World {
        var now = PlanReminderTests.start
        var install: Date? = PlanReminderTests.start
        var state: PlanMessageState = .eligible(trial: true)
        var monthReady = true
        var code: String? = "WORD1"
        var official = true
        let notifier = FakePlanNotifier()
        let defaults = PlanReminderTests.throwaway()
        let usage = Usage(defaults: PlanReminderTests.throwaway())

        /// A new store on the same saved data: also a relaunch.
        func make() -> PlanReminder {
            PlanReminder(defaults: defaults, notifier: notifier, now: { self.now }, facts: { self.state },
                         installDate: { self.install }, monthIsReady: monthReady, code: code,
                         isOfficialBuild: official, usage: usage)
        }
        func count(_ key: String) -> Int { usage.current.counts[key] ?? 0 }
        var ids: Set<String> { Set(notifier.pending.keys) }
    }

    static func throwaway() -> UserDefaults {
        let name = "PlanReminderTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private var both: Set<String> { [Self.trialID, Self.monthID] }

    /// Consent, then one full refresh.
    private func consented(_ world: World) async -> PlanReminder {
        let reminder = world.make()
        reminder.consent(from: .onboarding)
        await reminder.refresh()
        return reminder
    }

    @Test("Consent in the first 24 h counts from the install; both fire times and the tap words")
    func anchorIsInstall() async {
        let world = World()
        world.now = Self.start + 5 * hour
        _ = await consented(world)
        #expect(world.notifier.pending[Self.trialID]?.interval == 19 * hour)
        #expect(world.notifier.pending[Self.monthID]?.interval == 91 * hour)
        #expect(world.notifier.pending[Self.trialID]?.info == [DailyReminder.actionKey: "planTrial"])
        #expect(world.notifier.pending[Self.monthID]?.info == [DailyReminder.actionKey: "planMonth"])
    }

    @Test("Consent after 24 h counts from the consent, and the anchor never moves")
    func anchorIsConsent() async {
        let world = World()
        world.now = Self.start + 24 * hour
        let reminder = await consented(world)
        #expect(world.notifier.pending[Self.trialID]?.interval == 24 * hour)
        #expect(world.notifier.pending[Self.monthID]?.interval == 96 * hour)
        world.now += 10 * hour
        reminder.turnOff()
        reminder.consent(from: .settings)
        await reminder.refresh()
        #expect(world.notifier.pending[Self.trialID]?.interval == 14 * hour)
    }

    @Test("With no consent nothing is set, and a skip takes no earlier yes back")
    func noConsent() async {
        let world = World()
        let reminder = world.make()
        await reminder.refresh()
        #expect(world.ids.isEmpty)
        #expect(!reminder.answered)
        reminder.skipped()
        await reminder.refresh()
        #expect(reminder.answered)
        #expect(!reminder.isOn)
        #expect(world.ids.isEmpty)
        #expect(world.count("planReminder.skipped") == 1)
        reminder.consent(from: .replay)
        reminder.skipped()
        await reminder.refresh()
        #expect(reminder.isOn)
        #expect(world.ids == both)
        #expect(world.count("planReminder.skipped") == 1)
    }

    @Test("iOS must say authorized", arguments: [UNAuthorizationStatus.denied, .notDetermined, .provisional])
    func needsAuthorization(status: UNAuthorizationStatus) async {
        let world = World()
        world.notifier.status = status
        let reminder = await consented(world)
        #expect(world.ids.isEmpty)
        #expect(reminder.isDenied == (status == .denied))
    }

    @Test("A fork, a person with a plan and unread facts get nothing")
    func storeFacts() async {
        let fork = World()
        fork.official = false
        _ = await consented(fork)
        #expect(fork.ids.isEmpty)
        for state in [PlanMessageState.notEligible, .unknown] {
            let world = World()
            world.state = state
            _ = await consented(world)
            #expect(world.ids.isEmpty)
        }
    }

    @Test("No trial offer left: only the month message")
    func noTrialEligibility() async {
        let world = World()
        world.state = .eligible(trial: false)
        _ = await consented(world)
        #expect(world.ids == [Self.monthID])
    }

    @Test("The month message is off while monthIsReady is false, and off with no code word")
    func monthOff() async {
        let notReady = World()
        notReady.monthReady = false
        _ = await consented(notReady)
        #expect(notReady.ids == [Self.trialID])
        let noWord = World()
        noWord.code = ""
        _ = await consented(noWord)
        #expect(noWord.ids == [Self.trialID])
        #expect(!PlanReminder.monthIsReady, "a free month is not counted correctly yet")
    }

    @Test("A code word is letters and digits only")
    func codeWord() {
        for bad in ["", "AB-12", "a b", "word&x=1", "caf\u{e9}", "$(FREE_MONTH_CODE)"] {
            let world = World()
            world.code = bad
            #expect(world.make().monthRedeemURL == nil, "\(bad)")
        }
        #expect(World().make().monthRedeemURL?.absoluteString
                == "https://apps.apple.com/redeem?ctx=offercodes&id=6816547769&code=WORD1")
    }

    @Test("Unknown facts keep what is set and what arrived")
    func unknownKeeps() async {
        let world = World()
        let reminder = await consented(world)
        world.notifier.delivered = [Self.trialID]
        world.state = .unknown
        await reminder.refresh()
        #expect(world.ids == both)
        #expect(world.notifier.delivered == [Self.trialID])
    }

    @Test("A started plan removes pending and delivered of both, and so does off")
    func removes() async {
        for off in [false, true] {
            let world = World()
            let reminder = await consented(world)
            #expect(world.ids == both)
            world.notifier.delivered = both
            if off {
                reminder.turnOff()
                #expect(world.count("planReminder.off") == 1)
            } else {
                world.state = .notEligible
                await reminder.refresh()
            }
            #expect(world.ids.isEmpty)
            #expect(world.notifier.delivered.isEmpty)
        }
    }

    @Test("A message whose time is past is never set again: relaunch, clock back, off and on")
    func onceOnly() async {
        let world = World()
        let reminder = await consented(world)
        world.notifier.pending = [:]   // iOS delivered the first one
        world.now = Self.start + 30 * hour
        await reminder.refresh()
        #expect(world.ids == [Self.monthID])
        world.now = Self.start + hour
        let again = world.make()
        world.notifier.pending = [:]
        await again.refresh()
        #expect(world.ids == [Self.monthID])
        again.turnOff()
        again.consent(from: .settings)
        await again.refresh()
        #expect(world.ids == [Self.monthID])
    }

    @Test("The set and due counts come one time each")
    func countedOnce() async {
        let world = World()
        let reminder = await consented(world)
        await reminder.refresh()
        #expect(world.count("planReminder.consent.onboarding") == 1)
        #expect(world.count("planReminder.set.trial") == 1)
        #expect(world.count("planReminder.set.month") == 1)
        #expect(world.count("planReminder.due.trial") == 0)
        world.now = Self.start + 25 * hour
        await reminder.refresh()
        await world.make().refresh()
        #expect(world.count("planReminder.due.trial") == 1)
        #expect(world.count("planReminder.due.month") == 0)
    }

    @Test("No due count for a person with a plan at that time, or for a message removed before its time")
    func noDue() async {
        let plan = World()
        let first = await consented(plan)
        plan.now = Self.start + 25 * hour
        plan.state = .notEligible
        await first.refresh()
        plan.state = .eligible(trial: true)
        await first.refresh()
        #expect(plan.count("planReminder.due.trial") == 0)

        let off = World()
        let second = await consented(off)
        second.turnOff()
        off.now = Self.start + 25 * hour
        second.consent(from: .settings)
        await second.refresh()
        #expect(off.count("planReminder.due.trial") == 0)
    }

    @Test("Settings asks iOS when undecided; a yes is consent")
    func settingsSwitch() async {
        let world = World()
        world.notifier.status = .notDetermined
        let reminder = world.make()
        #expect(await reminder.enableFromSettings())
        #expect(world.notifier.asked == 1)
        #expect(reminder.isOn)
        #expect(world.ids == both)
        #expect(world.count("planReminder.consent.settings") == 1)
    }

    @Test("A tap is kept until the screen showed, and a plan message shows no banner over the app")
    func tap() {
        let world = World()
        let reminder = world.make()
        reminder.handleNotificationTap(.month)
        #expect(reminder.opened == .month)
        #expect(world.count("notificationTap.planMonth") == 1)
        reminder.openedHandled()
        #expect(reminder.opened == nil)
        #expect(PlanMessage(action: "planTrial") == .trial)
        #expect(CloudfullAppDelegate.presentation(for: Self.trialID) == [])
        #expect(CloudfullAppDelegate.presentation(for: Self.monthID) == [])
        #expect(CloudfullAppDelegate.presentation(for: DailyReminder.notificationIdentifier) == [.banner, .sound])
    }
}
