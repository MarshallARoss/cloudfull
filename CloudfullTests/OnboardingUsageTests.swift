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
        usage.onboardingScreenShown(.subscribe, at: t0.addingTimeInterval(60))
        usage.onboardingScreenLeft(.subscribe, via: .continue, at: t0.addingTimeInterval(63.5))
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
        #expect(c["onboarding.screen.subscribe.continue"] == 1, "V3")
        #expect(c["onboarding.screen.subscribe.seconds"] == 1 + 9 + 3)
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
        var paywalls: [OnboardingPaywallEntry] = []
        var tutorials = 0
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: usage,
            inputs: .init(photos: .notDetermined, unlock: .locked, testShortcut: false, stageOverride: nil,
                          videosFound: 7),
            hold: FeedHold(),
            presentPaywall: { paywalls.append($0) }, adTutorial: { tutorials += 1 })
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
        #expect(store.state.screen == .walkthrough)
        store.send(.walkthrough(.started(firstFrameMs: 350)))
        for step in WalkthroughStep.allCases where step != .end {
            store.send(.walkthrough(.stepReached(step)))
        }
        store.send(.walkthrough(.tapDuringPlay(.emptyBin)))
        store.send(.walkthrough(.tapDuringPlay(.emptyBin)))
        store.send(.walkthrough(.mediaFailed))
        store.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(tutorials == 1)
        store.send(.tapped(.continue, on: .walkthrough))
        store.send(.slideFinished(store.state.screen))
        #expect(store.state.screen == .notifications)
        store.send(.tapped(.skip, on: .notifications))
        store.send(.slideFinished(store.state.screen))
        store.send(.gateChanged(isHard: true))
        store.send(.tapped(.continue, on: .subscribe))
        #expect(paywalls == [.onboardingEnd])
        store.send(.paywallClosed)
        let c = usage.current.counts
        let f = usage.current.facts
        #expect(f["walkthrough.videosFound"] == "3plus", "F1")
        #expect(f["walkthrough.startMs"] == "350", "F2")
        #expect(f["walkthrough.secondsToEnd"] == "26", "F7")
        #expect(c["onboarding.screen.walkthrough.shown"] == 1, "V1")
        #expect(c["onboarding.screen.walkthrough.continue"] == 1, "V1")
        #expect(c["onboarding.screen.walkthrough.timed"] == 1, "V1")
        for step in WalkthroughStep.allCases {
            #expect(c["onboarding.walkthrough.step.\(step.rawValue)"] == 1, "K1 \(step)")
        }
        #expect(c["onboarding.walkthrough.tapDuringPlay.emptyBin"] == 2, "K2")
        #expect(c["onboarding.walkthrough.mediaFailed"] == 1, "K5")
        #expect(c["onboarding.walkthrough.timedContinue"] == 1, "K3")
        #expect(c["onboarding.walkthrough.secondsToContinue"] != nil, "K3")
        #expect(c["onboarding.screen.subscribe.continue"] == 1, "V3")
        #expect(c["onboarding.screen.welcome.shown"] == 1)
        #expect(c["onboarding.screen.welcome.continue"] == 1)
        #expect(c["onboarding.screen.whatItDoes.shown"] == 1)
        #expect(c["onboarding.screen.howItWorks.continue"] == 1)
        #expect(c["onboarding.screen.allowAccess.shown"] == 1)
        #expect(c["onboarding.shown"] == 1)
        #expect(c["onboarding.screen.notifications.skip"] == 1)
        #expect(c["onboarding.screen.subscribe.tryItFirst"] == nil)
        #expect(c["onboarding.completed"] == 1)
        #expect(c["onboarding.resumed"] == nil)
        #expect(c["onboardingReplay.finished"] == nil)
    }

    @Test("The walk-through count keys have their exact names")
    func countKeys() {
        let usage = makeUsage()
        usage.track(.walkthroughCountTimedOut)
        usage.track(.walkthroughCountMs(1234))
        #expect(usage.current.counts["walkthrough.countTimedOut"] == 1)
        #expect(usage.current.facts["walkthrough.countMs"] == "1234")
    }

    @Test("The notification settings keys have their exact names, and are trail words")
    func notificationSettingsKeys() {
        let usage = makeUsage()
        usage.track(.screenShown(.welcome))
        usage.track(.notificationSettingsOpened)
        usage.track(.notificationAllowedFromSettings)
        #expect(usage.current.counts["onboarding.notifications.openedSettings"] == 1)
        #expect(usage.current.counts["onboarding.notifications.allowedFromSettings"] == 1)
        let words = (usage.onboardingTrailLine ?? "").split(separator: ">").map { String($0.split(separator: "@")[0]) }
        #expect(words.contains("notif.settings") && words.contains("notif.allowedFromSettings"))
    }

    @Test("The skip and share link keys have their exact names")
    func skipAndShareLinkKeys() {
        let usage = makeUsage()
        usage.track(.walkthroughSkip(.keep))
        usage.track(.walkthroughSkipSeconds(17))
        usage.track(.walkthroughShareLinkShown)
        usage.track(.walkthroughShareLinkTap)
        let c = usage.current.counts
        #expect(c["onboarding.walkthrough.skip"] == 1)
        #expect(c["onboarding.walkthrough.skipAt.keep"] == 1)
        #expect(usage.current.facts["onboarding.walkthrough.skipSeconds"] == "17")
        #expect(c["onboarding.walkthrough.shareLink.shown"] == 1)
        #expect(c["onboarding.walkthrough.shareLink.tap"] == 1)
    }

    @Test("The store and the sink: resumed, auto-skip, and replay")
    func storeResumeSkipReplay() async {
        let usage = makeUsage()
        let defaults = throwawayDefaults()
        defaults.set("notifications", forKey: OnboardingFlowStore.stageKey)
        // The count is known: a replay waits on the sky while it is not.
        let resumed = OnboardingFlowStore(
            defaults: defaults, analytics: usage,
            inputs: .init(photos: .full, unlock: .unlocked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold())
        resumed.send(.notificationsKnown(.allowed))
        #expect(usage.current.counts["onboarding.resumed"] == 1)
        #expect(usage.current.counts["onboarding.resumedAt.notifications"] == 1, "K11")
        #expect(usage.current.counts["onboarding.autoSkip.notifications"] == 1)
        #expect(usage.current.counts["onboarding.autoSkip.subscribe"] == 1)
        #expect(usage.current.counts["onboarding.completed"] == 1)
        #expect(resumed.state.stage == .done)
        // Replay from the same store: all six screens, one replay key, no screen keys.
        let before = usage.current.counts
        resumed.startReplay()
        for _ in 0..<100 where resumed.state.videosFound == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(resumed.state.videosFound != nil, "the replay counts again")
        for _ in 0..<4 {
            guard let screen = resumed.state.screen else { Issue.record("no screen"); return }
            resumed.send(.tapped(.continue, on: screen))
            resumed.send(.slideFinished(resumed.state.screen))
        }
        #expect(resumed.state.screen == .subscribe, "allowed notifications: the replay skips that screen (1.3.6)")
        resumed.send(.slideFinished(resumed.state.screen))
        resumed.send(.tapped(.continue, on: .subscribe))   // unlocked: the replay ends
        #expect(usage.current.counts["onboardingReplay.finished"] == 1)
        let after = usage.current.counts
        let screenKeys = Set(before.keys).union(after.keys).filter { $0.hasPrefix("onboarding.screen.") }
        for key in screenKeys { #expect(after[key] == before[key], "a replay changed \(key)") }
        for key in ["onboarding.shown", "onboarding.completed", "onboarding.resumed"] {
            #expect(after[key] == before[key], "a replay changed \(key)")
        }
        for key in Set(before.keys).union(after.keys) where key.hasPrefix("onboarding.walkthrough.") {
            #expect(after[key] == before[key], "a replay changed \(key)")
        }
    }

    @Test("K30 and K31: the walk-through share counts its own keys and none of the feed's share keys")
    func walkthroughShareKeys() {
        let usage = makeUsage()
        usage.track(.walkthroughShareOpened)
        usage.track(.walkthroughShare(.cancelled))
        usage.track(.walkthroughShare(.instagram))
        let c = usage.current.counts
        #expect(c["onboarding.walkthrough.shareOpened"] == 1, "K30")
        #expect(c["onboarding.walkthrough.share.cancelled"] == 1, "K31")
        #expect(c["onboarding.walkthrough.share.instagram"] == 1, "K31")
        for key in c.keys {
            #expect(!key.hasPrefix("shareSheetOpened"), "\(key)")
            #expect(!key.hasPrefix("shareTarget"), "\(key)")
            #expect(!key.hasPrefix("shareKind"), "\(key)")
            #expect(!key.hasSuffix(".share") || key.hasPrefix("onboarding."), "\(key)")
        }
        #expect(c["onboarding.walkthrough.step.share"] == nil)
    }

    @Test("K3: seconds from Continue showing to its tap, same session only; V2, K11")
    func walkthroughContinueClock() {
        let usage = makeUsage()
        usage.onboardingScreenShown(.walkthrough, at: t0)
        usage.onboardingWalkthroughStep(.end, at: t0.addingTimeInterval(26))
        usage.onboardingScreenLeft(.walkthrough, via: .continue, at: t0.addingTimeInterval(30.7))
        var c = usage.current.counts
        #expect(c["onboarding.walkthrough.step.end"] == 1)
        #expect(c["onboarding.walkthrough.secondsToContinue"] == 4)
        #expect(c["onboarding.walkthrough.timedContinue"] == 1)
        #expect(c["onboarding.screen.walkthrough.seconds"] == 30)
        // A second Continue with no new end adds no K3.
        usage.onboardingScreenLeft(.walkthrough, via: .continue, at: t0.addingTimeInterval(40))
        c = usage.current.counts
        #expect(c["onboarding.walkthrough.timedContinue"] == 1)
        // A new session clears the K3 clock.
        usage.onboardingWalkthroughStep(.end, at: t0.addingTimeInterval(50))
        usage.beginSession(cold: false)
        usage.onboardingScreenLeft(.walkthrough, via: .continue, at: t0.addingTimeInterval(55))
        c = usage.current.counts
        #expect(c["onboarding.walkthrough.timedContinue"] == nil)
        usage.track(.autoSkipped(.walkthrough))
        usage.track(.resumedAt(.walkthrough))
        usage.track(.walkthroughVideosFound(.two))
        c = usage.current.counts
        #expect(c["onboarding.autoSkip.walkthrough"] == 1, "V2")
        #expect(c["onboarding.resumedAt.walkthrough"] == 1, "K11")
        #expect(usage.current.facts["walkthrough.videosFound"] == "2", "F1")
    }

    // MARK: P8 Leaving and returning, quick taps, the flow cohort

    private func context(_ screen: OnboardingScreen?, replay: Bool = false, busy: OnboardingBusy? = nil,
                         stillAt: Date? = nil, step: WalkthroughStep? = nil) -> OnboardingUsageContext {
        OnboardingUsageContext(screen: screen, isReplay: replay, busy: busy, slideEndedAt: stillAt, walkthroughStep: step)
    }

    @Test("K6, K8, K4: leaving the app on a first-run screen")
    func leftAppKeys() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.onboardingScreenShown(.walkthrough, at: t0)
        usage.contextChanged(context(.walkthrough, step: .emptyBin))
        usage.onboardingLeftApp(at: t0.addingTimeInterval(9.6))
        let c = usage.current.counts
        #expect(c["onboarding.screen.walkthrough.leftApp"] == 1, "K6")
        #expect(c["onboarding.screen.walkthrough.leftAppSeconds"] == 9, "K8")
        #expect(c["onboarding.walkthrough.leftAppAt.emptyBin"] == 1, "K4")
        // No step yet: K6 but no K4.
        let other = makeUsage()
        other.beginSession(cold: true)
        other.contextChanged(context(.walkthrough))
        other.onboardingLeftApp(at: t0)
        #expect(other.current.counts["onboarding.screen.walkthrough.leftApp"] == 1)
        #expect(!other.current.counts.keys.contains { $0.hasPrefix("onboarding.walkthrough.leftAppAt.") })
        #expect(other.current.counts["onboarding.screen.walkthrough.leftAppSeconds"] == nil, "no clock: no seconds")
    }

    @Test("No K6 in a replay, under the paywall, or with no screen")
    func leftAppNotCounted() {
        for ctx in [context(.notifications, replay: true), context(.subscribe, busy: .paywall), context(nil)] {
            let usage = makeUsage()
            usage.beginSession(cold: true)
            usage.contextChanged(ctx)
            usage.onboardingLeftApp(at: t0)
            #expect(!usage.current.counts.keys.contains { $0.contains(".leftApp") }, "\(ctx)")
            usage.beginSession(cold: false)
            #expect(!usage.current.counts.keys.contains { $0.hasSuffix(".returnedTo") }, "\(ctx)")
        }
    }

    @Test("K7 and K9: a return to the same screen, then the seconds after it; another screen gets none")
    func returnedToAndSecondsAfter() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.onboardingScreenShown(.notifications, at: t0)
        usage.contextChanged(context(.notifications))
        usage.onboardingLeftApp(at: t0.addingTimeInterval(5))
        usage.beginSession(cold: false)
        #expect(usage.current.counts["onboarding.screen.notifications.returnedTo"] == 1, "K7")
        usage.onboardingScreenLeft(.notifications, via: .skip, at: Date().addingTimeInterval(4.2))
        var c = usage.current.counts
        #expect(c["onboarding.screen.notifications.secondsAfterReturn"] == 4, "K9")
        #expect(c["onboarding.screen.notifications.timedAfterReturn"] == 1)
        #expect(c["onboarding.screen.notifications.seconds"] == nil, "the screen clock does not cross a session")
        // A leave and a return to a different screen: no K7.
        usage.contextChanged(context(.subscribe))
        usage.onboardingLeftApp(at: Date())
        usage.contextChanged(context(nil))
        usage.beginSession(cold: false)
        c = usage.current.counts
        #expect(c["onboarding.screen.subscribe.returnedTo"] == nil)
        #expect(c["onboarding.screen.subscribe.leftApp"] == nil, "the leave counted in the session before")
    }

    @Test("K8 after a return: the seconds since the return")
    func leftAppSecondsAfterReturn() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.contextChanged(context(.subscribe))
        usage.onboardingLeftApp(at: t0)
        usage.beginSession(cold: false)
        usage.onboardingLeftApp(at: Date().addingTimeInterval(7.5))
        #expect(usage.current.counts["onboarding.screen.subscribe.leftAppSeconds"] == 7)
    }

    @Test("K10: a tap under 2 s after the slide ended is quick; 2.5 s is not")
    func quickTaps() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.contextChanged(context(.notifications, stillAt: t0))
        usage.onboardingScreenLeft(.notifications, via: .skip, at: t0.addingTimeInterval(1.2))
        #expect(usage.current.counts["onboarding.screen.notifications.skip.quick"] == 1)
        usage.contextChanged(context(.subscribe, stillAt: t0))
        usage.onboardingScreenLeft(.subscribe, via: .continue, at: t0.addingTimeInterval(2.5))
        #expect(usage.current.counts["onboarding.screen.subscribe.continue.quick"] == nil)
        // Still sliding (no still time), or another screen: not quick.
        usage.contextChanged(context(.notifications))
        usage.onboardingScreenLeft(.notifications, via: .enableNotifications, at: t0)
        usage.contextChanged(context(.welcome, stillAt: t0))
        usage.onboardingScreenLeft(.notifications, via: .enableNotifications, at: t0)
        #expect(usage.current.counts["onboarding.screen.notifications.enableNotifications.quick"] == nil)
    }

    @Test("The store stamps the still time after the slide and a quick tap counts through the sink")
    func storeQuickTapEndToEnd() {
        let usage = makeUsage()
        usage.beginSession(cold: true)
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: usage,
            inputs: .init(photos: .notDetermined, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold())
        // The first frame shows welcome with no slide: it is still at once.
        store.send(.tapped(.continue, on: .welcome))
        #expect(usage.current.counts["onboarding.screen.welcome.continue.quick"] == 1)
        // While the next screen slides, a tap is blocked; after the slide it is quick.
        store.send(.slideFinished(.whatItDoes))
        store.send(.tapped(.continue, on: .whatItDoes))
        #expect(usage.current.counts["onboarding.screen.whatItDoes.continue.quick"] == 1)
    }

    @Test("F3 table: the flow version from the saved stage and the Photos answer")
    func flowVersionTable() {
        let cases: [(OnboardingStage?, PhotosAccess, String)] = [
            (nil, .full, "1"), (nil, .limited, "1"), (nil, .denied, "1"),   // older than the onboarding
            (.done, .full, "1"),                                              // finished on 1.2
            (.notifications, .full, "1.5"), (.subscribe, .full, "1.5"),       // mid-flow at the update
            (nil, .notDetermined, "2"),                                       // brand new
            (.photos, .notDetermined, "2"), (.photos, .full, "2"),            // stopped before the answer
            (.walkthrough, .full, "2"),
        ]
        for (stage, photos, expected) in cases {
            #expect(OnboardingFlowStore.flowVersion(stage: stage, photos: photos) == expected,
                    "\(String(describing: stage)) \(photos)")
        }
    }

    @Test("F3: the store writes the version once, before the launch step; a second store does not decide again")
    func storeWritesFlowVersionOnce() {
        let usage = makeUsage()
        let defaults = throwawayDefaults()
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        _ = OnboardingFlowStore(
            defaults: defaults, analytics: usage,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold())
        #expect(defaults.string(forKey: FirstPayment.flowVersionKey) == "1.5")
        #expect(usage.installFact("onboardingFlowVersion") == "1.5")
        #expect(usage.current.facts["onboardingFlowVersion"] == "1.5")
        // The next launch (stage now done) keeps the first decision.
        defaults.set("done", forKey: OnboardingFlowStore.stageKey)
        let second = makeUsage()
        _ = OnboardingFlowStore(
            defaults: defaults, analytics: second,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold())
        #expect(defaults.string(forKey: FirstPayment.flowVersionKey) == "1.5")
        #expect(second.current.facts["onboardingFlowVersion"] == nil, "no second decision")
    }

    @Test("F3: the store's decision for each kind of install")
    func storeFlowVersionByInstall() {
        let cases: [(String?, PhotosAccess, String)] = [
            (nil, .full, "1"), ("done", .full, "1"),
            ("notifications", .full, "1.5"), ("subscribe", .full, "1.5"),
            (nil, .notDetermined, "2"), ("photos", .notDetermined, "2"),
        ]
        for (stage, photos, expected) in cases {
            let defaults = throwawayDefaults()
            if let stage { defaults.set(stage, forKey: OnboardingFlowStore.stageKey) }
            let sink = RecordingVersions()
            _ = OnboardingFlowStore(
                defaults: defaults, analytics: sink,
                inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
                hold: FeedHold())
            #expect(sink.versions == [expected], "\(String(describing: stage)) \(photos)")
            #expect(defaults.string(forKey: FirstPayment.flowVersionKey) == expected)
        }
    }

    @Test("F3: the test shortcut writes nothing")
    func testShortcutWritesNoFlowVersion() {
        let defaults = throwawayDefaults()
        let sink = RecordingVersions()
        _ = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .notDetermined, unlock: .locked, testShortcut: true, stageOverride: nil),
            hold: FeedHold())
        #expect(sink.versions.isEmpty)
        #expect(defaults.string(forKey: FirstPayment.flowVersionKey) == nil)
    }

    @Test("The seed waits for F3: no flow version, no check; once the store wrote it, the next access update seeds")
    func seedRunsAfterFlowVersion() {
        let defaults = throwawayDefaults()
        var counts: [String] = []
        let payment = FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { counts.append($0) }, installFact: { _, _ in }, day: { _ in 0 }))
        payment.seedIfNeeded(access: .lifetime)   // an access update before the store ran
        #expect(payment.marker == nil)
        #expect(defaults.bool(forKey: FirstPayment.seedCheckedKey) == false, "the check is not used up")
        defaults.set("done", forKey: OnboardingFlowStore.stageKey)   // a 1.2 install that finished
        _ = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .unlocked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold())
        payment.seedIfNeeded(access: .lifetime)   // the next refresh
        #expect(payment.marker == FirstPayment.preUpdate)
        #expect(counts == ["firstPaid.seededAtUpdate"])
        payment.seedIfNeeded(access: .lifetime)   // a later refresh: the check ran once
        #expect(counts == ["firstPaid.seededAtUpdate"], "K27 counted once")
    }

    @Test("F3 in one step: the defaults key and the install fact hold the same value")
    func flowVersionSameInBothPlaces() {
        for (stage, photos) in [(nil, PhotosAccess.notDetermined), ("done", .full), ("subscribe", .full)] as [(String?, PhotosAccess)] {
            let defaults = throwawayDefaults()
            if let stage { defaults.set(stage, forKey: OnboardingFlowStore.stageKey) }
            let usage = Usage(defaults: defaults)
            _ = OnboardingFlowStore(
                defaults: defaults, analytics: usage,
                inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
                hold: FeedHold())
            let key = defaults.string(forKey: FirstPayment.flowVersionKey)
            #expect(key != nil)
            #expect(usage.installFact("onboardingFlowVersion") == key, "\(String(describing: stage))")
            #expect(usage.current.facts["onboardingFlowVersion"] == key)
        }
    }

    @Test("F4: an unlock that settles while Keep the best shows writes autoSkipped")
    func closedByUnlockWritesF4() {
        let usage = makeUsage()
        usage.track(.closedByUnlock(.subscribe))
        #expect(usage.installFact("onboardingPaywallResult") == "autoSkipped")
        #expect(usage.current.counts["onboarding.screen.subscribe.unlocked"] == 1)
    }

    @Test("A finished person's context says do-not-count: no leftApp keys at Allow access")
    func finishedPersonContextIsNotCounted() {
        let defaults = throwawayDefaults()
        defaults.set("done", forKey: OnboardingFlowStore.stageKey)
        let sink = RecordingContexts()
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold())
        store.send(.photosChanged(.notDetermined))
        #expect(store.state.screen == .allowAccess)
        #expect(sink.contexts.last?.screen == .allowAccess)
        #expect(sink.contexts.last?.isReplay == true, "stage done: not counted")
        let usage = makeUsage()
        usage.beginSession(cold: true)
        usage.onboardingScreenShown(.allowAccess, at: t0)
        usage.contextChanged(sink.contexts.last!)
        usage.onboardingLeftApp(at: t0.addingTimeInterval(5))
        #expect(usage.current.counts["onboarding.screen.allowAccess.leftApp"] == nil)
    }

    private final class RecordingContexts: OnboardingAnalyticsSink {
        private(set) var contexts: [OnboardingUsageContext] = []
        func track(_ event: OnboardingAnalyticsEvent) {}
        func contextChanged(_ context: OnboardingUsageContext) { contexts.append(context) }
        func flowVersionDecided(_ version: String) {}
    }

    /// Records F3 only.
    private final class RecordingVersions: OnboardingAnalyticsSink {
        private(set) var versions: [String] = []
        func track(_ event: OnboardingAnalyticsEvent) {}
        func contextChanged(_ context: OnboardingUsageContext) {}
        func flowVersionDecided(_ version: String) { versions.append(version) }
    }
}

/// The Limited-access bar (1.3.8): its text and its two new Usage keys.
@Suite("LimitedAccessBarTests", .serialized)
@MainActor
struct LimitedAccessBarTests {

    @Test("The bar text: 1 item for one, N items otherwise, exact owner words")
    func barText() {
        #expect(LimitedAccessBar.text(count: 1) == "You shared 1 item. Give Full Access to see everything.")
        #expect(LimitedAccessBar.text(count: 0) == "You shared 0 items. Give Full Access to see everything.")
        #expect(LimitedAccessBar.text(count: 37) == "You shared 37 items. Give Full Access to see everything.")
    }

    @Test("The bar keys: shown once for each session with the item count, tapped for each tap; no old key changes")
    func barKeys() {
        let name = "LimitedAccessBarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: defaults)
        usage.beginSession(cold: true)
        usage.limitedBarShown(items: 12)
        usage.limitedBarShown(items: 13)
        usage.limitedBarTapped()
        #expect(usage.current.counts["limitedBar.shown"] == 1)
        #expect(usage.current.counts["limitedBar.tapped"] == 1)
        #expect(usage.current.facts["limitedBarItems"] == "13")
        #expect(usage.current.counts["gateScreen.limited.shown"] == nil)
    }

    @Test("PhotosAccess.canReadPhotos: full and limited read, denied and notDetermined do not")
    func canRead() {
        #expect(PhotosAccess.full.canReadPhotos)
        #expect(PhotosAccess.limited.canReadPhotos)
        #expect(!PhotosAccess.denied.canReadPhotos)
        #expect(!PhotosAccess.notDetermined.canReadPhotos)
    }
}
