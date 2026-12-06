//
//  OnboardingUsageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The onboarding analytics keys and the cold-launch fix for the seconds on
/// the first screens. Each test builds its own `Usage` on throwaway defaults
/// and passes the clock in with `at:`.
@Suite("OnboardingUsageTests", .serialized)
@MainActor
struct OnboardingUsageTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func throwawayDefaults() -> UserDefaults {
        let name = "OnboardingUsageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeUsage() -> Usage { Usage(defaults: throwawayDefaults()) }

    @Test("Screen keys: shown, each button, and whole seconds")
    func screenKeys() {
        let usage = makeUsage()
        usage.onboardingScreenShown(.welcome, at: t0)
        usage.onboardingScreenLeft(.welcome, via: .continue, at: t0.addingTimeInterval(4.9))
        usage.onboardingScreenShown(.notifications, at: t0.addingTimeInterval(20))
        usage.onboardingScreenLeft(.notifications, via: .enableNotifications, at: t0.addingTimeInterval(23.2))
        usage.onboardingScreenShown(.notifications, at: t0.addingTimeInterval(30))
        usage.onboardingScreenLeft(.notifications, via: .skip, at: t0.addingTimeInterval(32))
        usage.onboardingScreenShown(.subscribe, at: t0.addingTimeInterval(40))
        usage.onboardingScreenLeft(.subscribe, via: .subscribeNow, at: t0.addingTimeInterval(41))
        usage.onboardingScreenShown(.subscribe, at: t0.addingTimeInterval(50))
        usage.onboardingScreenLeft(.subscribe, via: .tryItFirst, at: t0.addingTimeInterval(59.9))
        let c = usage.current.counts
        #expect(c["onboarding.screen.welcome.shown"] == 1)
        #expect(c["onboarding.screen.welcome.continue"] == 1)
        #expect(c["onboarding.screen.welcome.seconds"] == 4)
        #expect(c["onboarding.screen.welcome.timed"] == 1, "one visit with seconds: the divisor of the average")
        #expect(c["onboarding.screen.notifications.shown"] == 2)
        #expect(c["onboarding.screen.notifications.enableNotifications"] == 1)
        #expect(c["onboarding.screen.notifications.skip"] == 1)
        #expect(c["onboarding.screen.notifications.seconds"] == 3 + 2)
        #expect(c["onboarding.screen.subscribe.subscribeNow"] == 1)
        #expect(c["onboarding.screen.subscribe.tryItFirst"] == 1)
        #expect(c["onboarding.screen.subscribe.seconds"] == 1 + 9)
    }

    @Test("A tap for a screen that was not the shown one adds the button but no seconds")
    func secondsNeedTheMatchingClock() {
        let usage = makeUsage()
        usage.onboardingScreenShown(.welcome, at: t0)
        usage.onboardingScreenLeft(.whatItDoes, via: .continue, at: t0.addingTimeInterval(8))
        #expect(usage.current.counts["onboarding.screen.whatItDoes.continue"] == 1)
        #expect(usage.current.counts["onboarding.screen.whatItDoes.seconds"] == nil)
        #expect(usage.current.counts["onboarding.screen.whatItDoes.timed"] == nil)
    }

    @Test("Auto-skip, feed reveal, replay finished, and the paywall source")
    func otherKeys() {
        let usage = makeUsage()
        usage.onboardingAutoSkipped(.notifications)
        usage.onboardingAutoSkipped(.subscribe)
        usage.onboardingFeedRevealed(mode: .videos, ready: true)
        usage.onboardingFeedRevealed(mode: .videos, ready: false)
        usage.onboardingFeedRevealed(mode: .photos, ready: true)
        usage.onboardingReplayFinished()
        usage.paywallShown(.onboarding, alreadyUnlocked: false, at: t0)
        let c = usage.current.counts
        #expect(c["onboarding.autoSkip.notifications"] == 1)
        #expect(c["onboarding.autoSkip.subscribe"] == 1)
        #expect(c["onboarding.feedRevealed.videos.ready"] == 1)
        #expect(c["onboarding.feedRevealed.videos.loading"] == 1)
        #expect(c["onboarding.feedRevealed.photos.ready"] == 1)
        #expect(c["onboardingReplay.finished"] == 1)
        #expect(c["paywall.shown.onboarding"] == 1)
    }

    @Test("Cold first launch: gateScreen.welcome.seconds is recorded across the carried session")
    func coldLaunchGateSeconds() {
        let usage = makeUsage()
        usage.gateShown(.welcome, at: t0)              // before the first .active
        usage.beginSession(cold: true)                 // the first .active
        usage.gateLeft(.welcome, via: "continue", at: t0.addingTimeInterval(12.9))
        let c = usage.current.counts
        #expect(c["gateScreen.welcome.shown"] == 1)
        #expect(c["gateScreen.welcome.continue"] == 1)
        #expect(c["gateScreen.welcome.seconds"] == 12)
    }

    @Test("Cold first launch: the onboarding screen clock also crosses the carry")
    func coldLaunchScreenSeconds() {
        let usage = makeUsage()
        usage.onboardingScreenShown(.welcome, at: t0)
        usage.beginSession(cold: true)
        usage.onboardingScreenLeft(.welcome, via: .continue, at: t0.addingTimeInterval(6.4))
        #expect(usage.current.counts["onboarding.screen.welcome.shown"] == 1)
        #expect(usage.current.counts["onboarding.screen.welcome.seconds"] == 6)
    }

    @Test("A reopen clears both clocks: no seconds when shown in one session and left in the next")
    func reopenClearsClocks() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.gateShown(.limited, at: t0)
        usage.onboardingScreenShown(.howItWorks, at: t0)
        usage.beginSession(cold: false)
        usage.gateLeft(.limited, via: "openSettings", at: t0.addingTimeInterval(9))
        usage.onboardingScreenLeft(.howItWorks, via: .continue, at: t0.addingTimeInterval(9))
        let c = usage.current.counts
        #expect(c["gateScreen.limited.openSettings"] == 1)
        #expect(c["gateScreen.limited.seconds"] == nil)
        #expect(c["onboarding.screen.howItWorks.continue"] == 1)
        #expect(c["onboarding.screen.howItWorks.seconds"] == nil)
        #expect(c["onboarding.screen.howItWorks.timed"] == nil, "a reopened visit is not timed")
    }

    @Test("The store and the Usage sink: every analytics event lands on the right key")
    func storeAndSink() {
        let usage = makeUsage()
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: usage,
            inputs: .init(photos: .notDetermined, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold())
        store.send(.notificationsKnown(.undecided))
        for _ in 0..<3 {
            guard let screen = store.state.screen else { Issue.record("no screen"); return }
            store.send(.tapped(.continue, on: screen))
            store.send(.slideFinished(store.state.screen))
        }
        #expect(store.state.screen == .allowAccess)
        // The real Continue on 4 would ask Photos, so the answer is injected.
        store.send(.photosChanged(.full))
        store.send(.slideFinished(store.state.screen))
        #expect(store.state.screen == .notifications)
        store.send(.tapped(.skip, on: .notifications))
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.tryItFirst, on: .subscribe))
        let c = usage.current.counts
        #expect(c["onboarding.screen.welcome.shown"] == 1)
        #expect(c["onboarding.screen.welcome.continue"] == 1)
        #expect(c["onboarding.screen.whatItDoes.shown"] == 1)
        #expect(c["onboarding.screen.howItWorks.continue"] == 1)
        #expect(c["onboarding.screen.allowAccess.shown"] == 1)
        #expect(c["onboarding.shown"] == 1)
        #expect(c["onboarding.screen.notifications.skip"] == 1)
        #expect(c["onboarding.screen.subscribe.tryItFirst"] == 1)
        #expect(c["onboarding.completed"] == 1)
        #expect(c["onboarding.resumed"] == nil)
        #expect(c["onboardingReplay.finished"] == nil)
    }

    @Test("The store and the sink: resumed, auto-skip, and replay")
    func storeResumeSkipReplay() {
        let usage = makeUsage()
        let defaults = throwawayDefaults()
        defaults.set("notifications", forKey: OnboardingFlowStore.stageKey)
        let resumed = OnboardingFlowStore(
            defaults: defaults, analytics: usage,
            inputs: .init(photos: .full, unlock: .unlocked, testShortcut: false, stageOverride: nil),
            hold: FeedHold())
        resumed.send(.notificationsKnown(.answered))
        #expect(usage.current.counts["onboarding.resumed"] == 1)
        #expect(usage.current.counts["onboarding.autoSkip.notifications"] == 1)
        #expect(usage.current.counts["onboarding.autoSkip.subscribe"] == 1)
        #expect(usage.current.counts["onboarding.completed"] == 1)
        #expect(resumed.state.stage == .done)
        // Replay from the same store: all six screens, one replay key, no screen keys.
        let before = usage.current.counts
        resumed.startReplay()
        for _ in 0..<4 {
            guard let screen = resumed.state.screen else { Issue.record("no screen"); return }
            resumed.send(.tapped(.continue, on: screen))
            resumed.send(.slideFinished(resumed.state.screen))
        }
        #expect(resumed.state.screen == .notifications)
        resumed.send(.tapped(.skip, on: .notifications))
        resumed.send(.slideFinished(resumed.state.screen))
        resumed.send(.tapped(.tryItFirst, on: .subscribe))
        #expect(usage.current.counts["onboardingReplay.finished"] == 1)
        let after = usage.current.counts
        let screenKeys = Set(before.keys).union(after.keys).filter { $0.hasPrefix("onboarding.screen.") }
        for key in screenKeys { #expect(after[key] == before[key], "a replay changed \(key)") }
        for key in ["onboarding.shown", "onboarding.completed", "onboarding.resumed"] {
            #expect(after[key] == before[key], "a replay changed \(key)")
        }
    }
}
