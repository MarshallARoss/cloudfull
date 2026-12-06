//
//  OnboardingFlowTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The first-run onboarding as a pure state machine (`OnboardingFlow.reduce`),
/// plus the few store tests that need throwaway `UserDefaults`. No simulator
/// UI is involved. The suite is serialized and main-actor. Each store test
/// owns its `FeedHold`, so no test reads or writes the app's global one.
@Suite("OnboardingFlowTests", .serialized)
@MainActor
struct OnboardingFlowTests {

    // MARK: Harness

    /// A flow state plus a log of every effect the reducer returned.
    private struct Sim {
        var s: OnboardingFlowState
        var all: [OnboardingEffect] = []
        var last: [OnboardingEffect] = []

        init(stage: OnboardingStage?, photos: PhotosAccess,
             notifications: NotificationAnswer? = .undecided,
             unlock: UnlockKnowledge = .locked,
             shortcut: Bool = false, launch: Bool = true) {
            s = OnboardingFlowState(stage: stage, photos: photos, notifications: notifications,
                                    unlock: unlock, testShortcut: shortcut)
            if launch { send(.launched) }
        }

        @discardableResult
        mutating func send(_ e: OnboardingEvent) -> [OnboardingEffect] {
            last = OnboardingFlow.reduce(&s, e)
            all += last
            return last
        }

        /// A tap on the screen that is current, as its own view would send it.
        mutating func tap(_ b: OnboardingButton) {
            guard let screen = s.screen else { Issue.record("tap \(b) with no screen"); return }
            send(.tapped(b, on: screen))
        }

        /// Tap, then the end of the slide the tap started.
        mutating func tapAndSettle(_ b: OnboardingButton) {
            tap(b)
            send(.slideFinished(s.screen))
        }

        var tracks: [OnboardingAnalyticsEvent] {
            all.compactMap { (e: OnboardingEffect) -> OnboardingAnalyticsEvent? in
                if case .track(let t) = e { return t }
                return nil
            }
        }
        var persists: [OnboardingStage] {
            all.compactMap { (e: OnboardingEffect) -> OnboardingStage? in
                if case .persist(let p) = e { return p }
                return nil
            }
        }
        var lastTracks: [OnboardingAnalyticsEvent] {
            last.compactMap { (e: OnboardingEffect) -> OnboardingAnalyticsEvent? in
                if case .track(let t) = e { return t }
                return nil
            }
        }
    }

    private static let allScreens = OnboardingScreen.allCases
    private static let allButtons: [OnboardingButton] = [.continue, .enableNotifications, .skip, .subscribeNow, .tryItFirst]

    // MARK: 1 New install

    @Test("New install: 1 to 4, one Continue on 4 asks Photos once")
    func newInstallWalk() {
        var sim = Sim(stage: nil, photos: .notDetermined)
        #expect(sim.s.screen == .welcome)
        #expect(sim.persists == [.photos])
        #expect(sim.s.isTransitioning == false)
        for expected in [OnboardingScreen.whatItDoes, .howItWorks, .allowAccess] {
            sim.tap(.continue)
            #expect(sim.s.screen == expected)
            #expect(sim.s.isTransitioning)
            sim.send(.slideFinished(sim.s.screen))
            #expect(sim.s.isTransitioning == false)
        }
        sim.tap(.continue)
        #expect(sim.last.contains(.requestPhotoAccess))
        #expect(sim.s.busy == .photos)
        let before = sim.all.count
        sim.tap(.continue)
        #expect(sim.all.count == before, "a second Continue while Photos is being asked does nothing")
        #expect(sim.s.screen == .allowAccess)
    }

    @Test("1a: a tap from a screen that is not current does nothing")
    func staleScreenTap() {
        var sim = Sim(stage: nil, photos: .notDetermined)
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .whatItDoes)
        let before = sim
        sim.send(.tapped(.continue, on: .welcome))
        #expect(sim.last.isEmpty)
        #expect(sim.s == before.s)
    }

    @Test("1c: test shortcut first frame is screen 4 and its Continue works at once")
    func shortcutFirstFrame() {
        var sim = Sim(stage: nil, photos: .notDetermined, shortcut: true)
        #expect(sim.s.screen == .allowAccess)
        #expect(sim.s.isTransitioning == false)
        sim.send(.tapped(.continue, on: .allowAccess))
        #expect(sim.last.contains(.requestPhotoAccess))
    }

    @Test("1b: a double tap during the slide does not skip a screen")
    func doubleTapDuringSlide() {
        var sim = Sim(stage: nil, photos: .notDetermined)
        sim.tap(.continue)
        #expect(sim.s.screen == .whatItDoes)
        #expect(sim.s.isTransitioning)
        sim.send(.tapped(.continue, on: .whatItDoes))
        #expect(sim.last.isEmpty, "the new view is blocked until the slide ends")
        #expect(sim.s.screen == .whatItDoes)
        sim.send(.tapped(.continue, on: .welcome))
        #expect(sim.last.isEmpty, "the old view reports a stale screen")
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.s.screen == .howItWorks)
    }

    @Test("1b: a fast double tap on 3 does not raise the Photos alert")
    func doubleTapOnThreeDoesNotAskPhotos() {
        var sim = Sim(stage: nil, photos: .notDetermined)
        sim.tapAndSettle(.continue)
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .howItWorks)
        sim.tap(.continue)
        #expect(sim.s.screen == .allowAccess)
        sim.send(.tapped(.continue, on: .allowAccess))
        #expect(!sim.last.contains(.requestPhotoAccess))
        sim.send(.tapped(.continue, on: .howItWorks))
        #expect(sim.last.isEmpty)
        #expect(sim.s.busy == nil)
        let shown = sim.tracks.filter { if case .screenShown = $0 { true } else { false } }
        let left = sim.tracks.filter { if case .screenLeft = $0 { true } else { false } }
        #expect(shown.count == 4)
        #expect(left.count == 3)
    }

    // MARK: 2 Order after the Photos answer

    @Test("Full access goes 5, then Skip goes 6, then Try it first goes to the feed")
    func fullAccessFivePathSix() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        #expect(sim.s.stage == .notifications)
        #expect(sim.s.screen == .notifications)
        #expect(sim.lastTracks.contains(.postPhotosStarted))
        sim.send(.photoRequestFinished)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.skip)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.s.screen == .subscribe)
        #expect(!sim.last.contains(.requestNotifications), "Skip never raises the iOS box")
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.tryItFirst)
        #expect(sim.s.stage == .done)
        #expect(sim.s.screen == nil)
        #expect(sim.last.contains(.persist(.done)))
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(sim.lastTracks.contains(.completed))
        #expect(sim.s.holdsFeed == false)
    }

    // MARK: 3 and 4 Older build

    @Test("Older build: a person who answered Photos on an older build never sees a screen")
    func olderBuildMatrix() {
        let notificationValues: [NotificationAnswer?] = [nil, .undecided, .answered]
        for photos in [PhotosAccess.full, .limited, .denied] {
            for notifications in notificationValues {
                for unlock in [UnlockKnowledge.unlocked, .locked] {
                    var sim = Sim(stage: nil, photos: photos, notifications: notifications, unlock: unlock)
                    let tag = "\(photos) \(String(describing: notifications)) unlock=\(unlock)"
                    #expect(sim.s.screen == nil, "launched: \(tag)")
                    #expect(sim.all.isEmpty, "launched effects: \(tag)")
                    #expect(!sim.s.isPresented(photos: photos), "presented: \(tag)")
                    var events: [OnboardingEvent] = [
                        .photosChanged(.full), .photosChanged(.limited), .photosChanged(.denied),
                        .notificationsKnown(.undecided), .notificationsKnown(.answered),
                        .accessKnown(.unlocked), .accessKnown(.locked),
                        .slideFinished(nil), .photoRequestFinished, .notificationRequestFinished, .paywallClosed,
                    ]
                    for screen in Self.allScreens {
                        for button in Self.allButtons { events.append(.tapped(button, on: screen)) }
                    }
                    for e in events {
                        sim.send(e)
                        #expect(sim.s.stage == nil, "\(e) set a stage: \(tag)")
                        #expect(sim.s.screen == nil, "\(e) showed a screen: \(tag)")
                        #expect(sim.last.isEmpty, "\(e) returned effects \(sim.last): \(tag)")
                        #expect(!sim.s.isPresented(photos: sim.s.photos), "\(e) presented: \(tag)")
                    }
                }
            }
        }
    }

    @Test("Older build: the retired flag onboarding.hasCompleted changes nothing")
    func olderBuildFlagInStore() {
        for flag in [nil, false, true] as [Bool?] {
            let defaults = throwawayDefaults()
            if let flag { defaults.set(flag, forKey: "onboarding.hasCompleted") }
            let hold = FeedHold()
            let store = OnboardingFlowStore(
                defaults: defaults, analytics: NoOpOnboardingAnalytics(),
                inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
                hold: hold)
            #expect(store.state.screen == nil)
            #expect(!store.state.isPresented(photos: .full))
            #expect(store.state.stage == nil)
            #expect(defaults.string(forKey: OnboardingFlowStore.stageKey) == nil)
            #expect(hold.isHeld == false)
            store.send(.notificationsKnown(.undecided))
            store.send(.accessKnown(.locked))
            #expect(store.state.screen == nil)
        }
    }

    @Test("A new install writes the stage to the defaults, and the next store resumes from it")
    func storePersistsAndResumes() {
        let defaults = throwawayDefaults()
        let hold = FeedHold()
        let first = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .notDetermined, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: hold)
        #expect(first.state.screen == .welcome)
        #expect(defaults.string(forKey: OnboardingFlowStore.stageKey) == "photos")
        #expect(hold.isHeld, "the feed is held from the first frame of a flow")
        // A quit on screen 5: Photos full, stage notifications.
        defaults.set("notifications", forKey: OnboardingFlowStore.stageKey)
        let second = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: hold)
        #expect(second.state.stage == .notifications)
        #expect(second.state.screen == nil, "waits for the iOS notification answer")
        second.send(.notificationsKnown(.undecided))
        #expect(second.state.screen == .notifications)
        #expect(hold.isHeld)
        defaults.set("done", forKey: OnboardingFlowStore.stageKey)
        let third = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: hold)
        #expect(third.state.screen == nil)
        #expect(hold.isHeld == false, "a finished flow never holds the feed")
    }

    // MARK: 5 holdsFeed, 18 isPresented

    @Test("holdsFeed is false for no stage and for done, true for the three stages")
    func holdsFeedByStage() {
        for (stage, expected) in [(nil, false), (.done, false), (.photos, true), (.notifications, true), (.subscribe, true)] as [(OnboardingStage?, Bool)] {
            let s = OnboardingFlowState(stage: stage, photos: .full, unlock: .locked, testShortcut: false)
            #expect(s.holdsFeed == expected, "stage \(String(describing: stage))")
        }
    }

    @Test("isPresented table")
    func isPresentedTable() {
        let stages: [OnboardingStage?] = [nil, .photos, .notifications, .subscribe, .done]
        for stage in stages {
            let s = OnboardingFlowState(stage: stage, photos: .full, unlock: .locked, testShortcut: false)
            #expect(s.isPresented(photos: .notDetermined), "notDetermined always presents")
            #expect(!s.isPresented(photos: .limited), "limited shows the gate, stage \(String(describing: stage))")
            #expect(!s.isPresented(photos: .denied))
            let inProgress = stage == .photos || stage == .notifications || stage == .subscribe
            #expect(s.isPresented(photos: .full) == inProgress, "full, stage \(String(describing: stage))")
        }
        var replay = OnboardingFlowState(stage: nil, photos: .full, unlock: .locked, testShortcut: false)
        replay.isReplay = true
        for live in [PhotosAccess.full, .limited, .denied, .notDetermined] {
            #expect(replay.isPresented(photos: live))
        }
    }

    // MARK: 6 Limited or denied, then full later

    @Test("Limited, then full later: 5, 6, feed once")
    func limitedThenFull() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.limited))
        #expect(sim.s.screen == nil)
        #expect(sim.s.busy == nil)
        #expect(!sim.s.isPresented(photos: .limited))
        #expect(sim.s.stage == .photos)
        #expect(sim.s.holdsFeed)
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == .notifications)
        #expect(sim.s.stage == .notifications)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.skip)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.tryItFirst)
        #expect(sim.s.stage == .done)
        let completed = sim.tracks.filter { $0 == .completed }.count
        #expect(completed == 1)
        let before = sim.all.count
        sim.send(.photosChanged(.limited))
        sim.send(.photosChanged(.full))
        #expect(sim.all.count == before, "after done the flow never routes again")
        #expect(sim.s.screen == nil)
    }

    @Test("Denied, then full later: 5, 6, feed once")
    func deniedThenFull() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.denied))
        #expect(sim.s.screen == nil)
        #expect(sim.s.stage == .photos)
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == .notifications)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.requestNotifications))
        sim.send(.notificationRequestFinished)
        #expect(sim.s.screen == .subscribe)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.tryItFirst)
        #expect(sim.s.stage == .done)
        #expect(sim.tracks.filter { $0 == .postPhotosStarted }.count == 1)
    }

    @Test("A relaunch while limited keeps the stage and the gate, full later continues")
    func limitedAtLaunchThenFull() {
        var sim = Sim(stage: .photos, photos: .limited)
        #expect(sim.s.screen == nil)
        #expect(sim.all.isEmpty)
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == .notifications)
    }

    // MARK: 7 to 9 Quit and relaunch

    @Test("Quit on 1-4: the flow starts again at screen 1")
    func quitOnOneToFour() {
        let sim = Sim(stage: .photos, photos: .notDetermined)
        #expect(sim.s.screen == .welcome)
        #expect(sim.lastTracks.contains(.screenShown(.welcome)))
        #expect(!sim.tracks.contains(.postPhotosStarted))
    }

    @Test("Quit on 5: the next launch shows 5, then 6, never 1-4")
    func quitOnFive() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        #expect(sim.s.screen == .notifications)
        #expect(sim.tracks.contains(.resumed))
        #expect(!sim.tracks.contains(.screenShown(.welcome)))
        sim.tap(.skip)
        #expect(sim.s.screen == .subscribe)
    }

    @Test("Quit on 6: the next launch shows 6 only, even when notifications are undecided")
    func quitOnSix() {
        let sim = Sim(stage: .subscribe, photos: .full, notifications: .undecided)
        #expect(sim.s.screen == .subscribe)
        #expect(sim.tracks.contains(.resumed))
        #expect(!sim.tracks.contains(.screenShown(.notifications)))
        #expect(!sim.tracks.contains(.screenShown(.welcome)))
    }

    // MARK: 10 to 14 Skips, enable, paywall

    @Test("An unlocked person skips 6; a locked person sees it")
    func unlockedSkipsSix() {
        let unlocked = Sim(stage: .subscribe, photos: .full, unlock: .unlocked)
        #expect(unlocked.s.screen == nil)
        #expect(unlocked.tracks.contains(.autoSkipped(.subscribe)))
        #expect(unlocked.all.contains(.finished(replay: false)))
        #expect(unlocked.s.stage == .done)
        let locked = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        #expect(locked.s.screen == .subscribe)
    }

    @Test("10a: a settled unlock while 6 shows leaves 6, with no screenLeft")
    func settledUnlockWhileOnSix() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.send(.accessKnown(.unlocked))
        #expect(sim.lastTracks.contains(.closedByUnlock(.subscribe)))
        #expect(sim.last.contains(.persist(.done)))
        #expect(sim.lastTracks.contains(.completed))
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(!sim.tracks.contains { if case .screenLeft = $0 { true } else { false } })
        #expect(sim.s.screen == nil)
    }

    @Test("10a: with the paywall up only the flag changes, and the close finishes")
    func settledUnlockWhilePaywallUp() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.subscribeNow)
        #expect(sim.s.busy == .paywall)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.last.isEmpty)
        #expect(sim.s.isUnlocked)
        #expect(sim.s.screen == .subscribe)
        sim.send(.paywallClosed)
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(sim.s.stage == .done)
    }

    @Test("10a: in a replay and on other screens an unlock does not re-route")
    func unlockElsewhereDoesNotRoute() {
        var replay = Sim(stage: .done, photos: .full, unlock: .locked)
        replay.send(.replayRequested)
        for _ in 0..<5 { replay.tapAndSettle(.continue) ; if replay.s.screen == .notifications { break } }
        replay.send(.accessKnown(.unlocked))
        #expect(replay.last.isEmpty)
        #expect(replay.s.isReplay)
        var five = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        five.send(.accessKnown(.unlocked))
        #expect(five.last.isEmpty)
        #expect(five.s.screen == .notifications)
    }

    @Test("10c: unknown access shows the sky only, then routes on the first settled answer")
    func unknownAccessWaitsForSettledAnswer() {
        var locked = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        #expect(locked.s.screen == nil)
        #expect(locked.s.isPresented(photos: .full), "the sky stays up")
        #expect(!locked.tracks.contains(.screenShown(.subscribe)))
        locked.send(.accessKnown(.locked))
        #expect(locked.s.screen == .subscribe)
        #expect(locked.lastTracks.contains(.screenShown(.subscribe)))
        var unlocked = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        unlocked.send(.accessKnown(.unlocked))
        #expect(unlocked.s.screen == nil)
        #expect(unlocked.s.stage == .done)
        #expect(unlocked.lastTracks.contains(.autoSkipped(.subscribe)))
        #expect(unlocked.last.contains(.finished(replay: false)))
        // Skip on 5 with unknown access: the sky, not screen 6.
        var five = Sim(stage: .notifications, photos: .full, notifications: .undecided, unlock: .unknown)
        five.tap(.skip)
        #expect(five.s.stage == .subscribe)
        #expect(five.s.screen == nil)
    }

    @Test("10c: when the wait runs out, screen 6 shows; a later unlock still leaves it")
    func unknownAccessWaitExpires() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        sim.send(.accessWaitExpired)
        #expect(sim.s.screen == .subscribe)
        sim.send(.slideFinished(.subscribe))
        sim.send(.accessKnown(.unlocked))
        #expect(sim.s.stage == .done)
        #expect(sim.s.screen == nil)
        // The expiry changes nothing in other states.
        var other = Sim(stage: .notifications, photos: .full, notifications: .undecided, unlock: .unknown)
        other.send(.accessWaitExpired)
        #expect(other.s.screen == .notifications)
        var done = Sim(stage: .done, photos: .full, unlock: .unknown)
        done.send(.accessWaitExpired)
        #expect(done.s.screen == nil)
    }

    @Test("10c: store, unknown access: sky first, screen 6 after the wait")
    func storeUnknownAccessWait() async {
        let defaults = throwawayDefaults()
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .unknown, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, accessWait: .milliseconds(100))
        #expect(store.state.screen == nil)
        let shown = await pollUntil { store.state.screen == .subscribe }
        #expect(shown, "screen 6 shows after the wait")
        // A settled answer inside the wait cancels it.
        let quick = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .unknown, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, accessWait: .milliseconds(100))
        quick.send(.accessKnown(.locked))
        #expect(quick.state.screen == .subscribe)
    }

    @Test("10c: a settled answer cancels the pending wait (screen 6 is shown exactly once)")
    func settledAnswerCancelsWait() async {
        let defaults = throwawayDefaults()
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        let sink = RecordingSink()
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .unknown, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, accessWait: .milliseconds(100))
        #expect(store.state.screen == nil)
        store.send(.accessKnown(.locked))
        #expect(store.state.screen == .subscribe)
        // Wait well past `accessWait`: an expiry that was not cancelled would
        // fire now. It would be ignored by the reducer, so the proof is the
        // recorded events, and that the wait is no longer armed.
        try? await Task.sleep(for: .milliseconds(500))
        #expect(sink.events.filter { $0 == .screenShown(.subscribe) }.count == 1)
        #expect(store.state.screen == .subscribe)
    }

    @Test("10c: the resolver tri-state")
    func unlockKnowledgeMapping() {
        #expect(Access.unknown.unlockKnowledge == .unknown)
        #expect(Access.locked.unlockKnowledge == .locked)
        #expect(Access.lifetime.unlockKnowledge == .unlocked)
        #expect(Access.fork.unlockKnowledge == .unlocked)
    }

    @Test("10b: only a settled access counts as unlocked for screen 6")
    func accessMapping() {
        #expect(Access.unknown.isUnlockedForOnboarding == false)
        #expect(Access.locked.isUnlockedForOnboarding == false)
        #expect(Access.legacy.isUnlockedForOnboarding)
        #expect(Access.lifetime.isUnlockedForOnboarding)
        #expect(Access.fork.isUnlockedForOnboarding)
        #expect(Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false).isUnlockedForOnboarding)
    }

    @Test("A notification answer already present skips 5")
    func answeredSkipsFive() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .answered)
        #expect(sim.tracks.contains(.autoSkipped(.notifications)))
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.all.contains(.persist(.subscribe)))
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.tryItFirst)
        #expect(sim.s.stage == .done)
    }

    @Test("An unread notification answer waits on the sky, then the answer routes")
    func unknownNotificationStatusWaits() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: nil)
        #expect(sim.s.screen == nil)
        #expect(sim.s.isPresented(photos: .full))
        sim.send(.notificationsKnown(.undecided))
        #expect(sim.s.screen == .notifications)
        var skip = Sim(stage: .notifications, photos: .full, notifications: nil)
        skip.send(.notificationsKnown(.answered))
        #expect(skip.s.screen == .subscribe)
    }

    @Test("Enable notifications asks iOS, then goes to 6 whatever the answer")
    func enableNotifications() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.requestNotifications))
        #expect(sim.s.busy == .notifications)
        sim.tap(.skip)
        #expect(sim.last.isEmpty, "a tap while iOS is being asked does nothing")
        sim.send(.notificationRequestFinished)
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.s.busy == nil)
        sim.send(.notificationRequestFinished)
        #expect(sim.last.isEmpty, "a duplicate finish is ignored")
    }

    @Test("Subscribe now presents the paywall; its close finishes; a stray close is ignored")
    func subscribeNowPaywall() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.send(.paywallClosed)
        #expect(sim.last.isEmpty)
        #expect(sim.s.screen == .subscribe)
        sim.tap(.subscribeNow)
        #expect(sim.last.contains(.presentPaywall(.onboarding)))
        #expect(sim.s.busy == .paywall)
        sim.send(.paywallClosed)
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(sim.last.contains(.persist(.done)))
        #expect(sim.s.screen == nil)
    }

    // MARK: 15 Test shortcut

    @Test("Test shortcut: screen 4 only, stage done, then the feed; later launches show nothing")
    func testShortcut() {
        var sim = Sim(stage: nil, photos: .notDetermined, shortcut: true)
        #expect(sim.s.screen == .allowAccess)
        #expect(sim.s.stage == .done)
        #expect(sim.persists == [.done])
        sim.tap(.continue)
        #expect(sim.last.contains(.requestPhotoAccess))
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == nil)
        #expect(sim.s.busy == nil)
        #expect(!sim.s.isPresented(photos: .full))
        #expect(!sim.tracks.contains(.postPhotosStarted))
        #expect(!sim.tracks.contains(.screenShown(.notifications)))
        let again = Sim(stage: .done, photos: .full)
        #expect(again.s.screen == nil)
        #expect(again.all.isEmpty)
        let shortcutFull = Sim(stage: .done, photos: .full, shortcut: true)
        #expect(shortcutFull.s.screen == nil)
    }

    // MARK: 16 Replay

    @Test("Replay: six screens in order, no persist, no screen analytics, replayFinished")
    func replayWalk() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.replayRequested)
        #expect(sim.s.isReplay)
        #expect(sim.s.screen == .welcome)
        #expect(sim.s.isTransitioning == false)
        var seen: [OnboardingScreen] = [.welcome]
        for _ in 0..<3 {
            sim.tapAndSettle(.continue)
            seen.append(sim.s.screen!)
        }
        #expect(seen == [.welcome, .whatItDoes, .howItWorks, .allowAccess])
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .notifications, "Photos is full: Continue on 4 just goes on")
        #expect(!sim.all.contains(.requestPhotoAccess))
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.requestNotifications), "iOS has no answer yet: the button does its real job")
        sim.send(.notificationRequestFinished)
        #expect(sim.s.screen == .subscribe)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.subscribeNow)
        #expect(sim.last.contains(.presentPaywall(.settings)))
        sim.send(.paywallClosed)
        #expect(sim.last.contains(.finished(replay: true)))
        #expect(sim.lastTracks == [.replayFinished])
        #expect(sim.s.isReplay == false)
        #expect(sim.s.screen == nil)
        #expect(sim.persists.isEmpty, "a replay never writes the stage")
        #expect(sim.tracks == [.replayFinished])
    }

    @Test("Replay: unlocked ends at Subscribe now; answered notifications just go on; Skip goes on")
    func replayBranches() {
        var unlocked = Sim(stage: .done, photos: .full, notifications: .answered, unlock: .unlocked)
        unlocked.send(.replayRequested)
        for _ in 0..<4 { unlocked.tapAndSettle(.continue) }
        #expect(unlocked.s.screen == .notifications)
        unlocked.tap(.enableNotifications)
        #expect(!unlocked.last.contains(.requestNotifications))
        #expect(unlocked.s.screen == .subscribe)
        unlocked.send(.slideFinished(unlocked.s.screen))
        unlocked.tap(.subscribeNow)
        #expect(!unlocked.all.contains(.presentPaywall(.settings)))
        #expect(unlocked.last.contains(.finished(replay: true)))

        var skipper = Sim(stage: .done, photos: .full, notifications: .undecided)
        skipper.send(.replayRequested)
        for _ in 0..<4 { skipper.tapAndSettle(.continue) }
        skipper.tap(.skip)
        #expect(skipper.s.screen == .subscribe)
        #expect(!skipper.all.contains(.requestNotifications))
        skipper.send(.slideFinished(skipper.s.screen))
        skipper.tap(.tryItFirst)
        #expect(skipper.last.contains(.finished(replay: true)))
        #expect(skipper.s.isReplay == false)
    }

    @Test("A replay request while a first run is presented is ignored")
    func replayWhilePresented() {
        var sim = Sim(stage: nil, photos: .notDetermined)
        let before = sim.s
        sim.send(.replayRequested)
        #expect(sim.s == before)
        #expect(sim.last.isEmpty)
        var resumed = Sim(stage: .subscribe, photos: .full)
        let before2 = resumed.s
        resumed.send(.replayRequested)
        #expect(resumed.s == before2)
    }

    // MARK: 17 Privacy reset

    @Test("A privacy reset while the app runs starts the flow again")
    func privacyReset() {
        var sim = Sim(stage: .done, photos: .full)
        #expect(sim.s.screen == nil)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.screen == .welcome)
        #expect(sim.last.contains(.persist(.photos)))
        #expect(sim.s.holdsFeed)
    }

    // MARK: 19 Analytics order

    @Test("Analytics for the full path: a shown and left pair per screen, one postPhotosStarted, one completed")
    func analyticsOrder() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        sim.send(.notificationRequestFinished)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.subscribeNow)
        sim.send(.paywallClosed)
        #expect(sim.tracks == [
            .screenShown(.welcome), .screenLeft(.welcome, via: .continue),
            .screenShown(.whatItDoes), .screenLeft(.whatItDoes, via: .continue),
            .screenShown(.howItWorks), .screenLeft(.howItWorks, via: .continue),
            .screenShown(.allowAccess), .screenLeft(.allowAccess, via: .continue),
            .postPhotosStarted,
            .screenShown(.notifications), .screenLeft(.notifications, via: .enableNotifications),
            .screenShown(.subscribe), .screenLeft(.subscribe, via: .subscribeNow),
            .completed,
        ])
        #expect(sim.persists == [.photos, .notifications, .subscribe, .done])
    }

    // MARK: Fix round 1

    @Test("Replay: Photos access drops to limited or denied, the replay ends and the gate shows")
    func replayEndsWhenPhotosDrop() {
        for dropped in [PhotosAccess.limited, .denied] {
            var sim = Sim(stage: .done, photos: .full)
            sim.send(.replayRequested)
            sim.tapAndSettle(.continue)
            sim.send(.photosChanged(dropped))
            #expect(sim.s.screen == nil, "\(dropped)")
            #expect(sim.s.isReplay == false)
            #expect(sim.s.busy == nil)
            #expect(sim.last.contains(.finished(replay: true)))
            #expect(!sim.last.contains(.track(.replayFinished)), "an interrupted replay is not a finished replay")
            #expect(!sim.s.isPresented(photos: dropped))
        }
    }

    @Test("Replay: a privacy reset ends the replay and the first-run welcome shows")
    func replayEndsWhenPhotosReset() {
        var sim = Sim(stage: .done, photos: .full)
        sim.send(.replayRequested)
        sim.tapAndSettle(.continue)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.isReplay == false)
        #expect(sim.s.screen == .welcome)
        #expect(sim.s.stage == .photos)
        #expect(!sim.last.contains(.track(.replayFinished)))
    }

    @Test("First run: the paywall closes after Photos dropped: the flow does not finish")
    func paywallClosedAfterPhotosDrop() {
        var sim = Sim(stage: .subscribe, photos: .full)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.subscribeNow)
        // PermissionGateView sends the live Photos answer before .paywallClosed.
        // The first half shows that a Photos drop clears the paywall wait; the
        // .paywallClosed that follows is then ignored (busy is nil).
        sim.send(.photosChanged(.limited))
        #expect(sim.s.busy == nil)
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.s.busy == nil)
        #expect(!sim.tracks.contains(.completed))
        // Second half tests the reducer guard alone: busy still set while Photos is not full.
        var guarded = Sim(stage: .subscribe, photos: .full)
        guarded.send(.slideFinished(guarded.s.screen))
        guarded.tap(.subscribeNow)
        guarded.s.photos = .limited
        guarded.send(.paywallClosed)
        #expect(guarded.s.stage == .subscribe)
        #expect(guarded.s.busy == nil)
        #expect(!guarded.tracks.contains(.completed))
    }

    @Test("Replay: Subscribe now busy, then Photos drops: the replay ends, the stuck busy flag is gone")
    func replayEndsWhenPhotosDropDuringPaywall() {
        var sim = Sim(stage: .done, photos: .full, notifications: .answered)
        sim.send(.replayRequested)
        for _ in 0..<4 { sim.tapAndSettle(.continue) }
        sim.tap(.enableNotifications)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.subscribeNow)
        #expect(sim.s.busy == .paywall)
        sim.send(.photosChanged(.limited))
        #expect(sim.s.busy == nil)
        #expect(sim.s.isReplay == false)
        #expect(sim.s.screen == nil)
    }

    @Test("A stale slide completion does not unblock taps during a newer slide")
    func staleSlideFinished() {
        var sim = Sim(stage: .photos, photos: .notDetermined)
        sim.send(.slideFinished(sim.s.screen))
        // A grant moves 4 -> sky only -> 5 inside one animation period.
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == .notifications)
        #expect(sim.s.isTransitioning)
        sim.send(.slideFinished(nil))
        #expect(sim.s.isTransitioning, "the slide to the sky is not the slide to screen 5")
        let before = sim.s
        sim.send(.tapped(.skip, on: .notifications))
        #expect(sim.s == before)
        sim.send(.slideFinished(.notifications))
        #expect(sim.s.isTransitioning == false)
    }

    /// Records the calls of the store to the reminder, in order.
    @MainActor
    private final class FakeReminder: OnboardingReminder {
        var calls: [String] = []
        func markAskAnsweredByOnboarding() { calls.append("markAskAnswered") }
        func enable() async -> Bool { calls.append("enable"); return true }
    }

    @Test("Store: Enable notifications silences the ask card before the iOS box, then screen 6 shows")
    func storeEnableNotificationsOrder() async {
        let fake = FakeReminder()
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: fake, hold: FeedHold(), holdReleaseDelay: .zero)
        store.send(.notificationsKnown(.undecided))
        // The stage on disk is photos (a new flow): put it on 5 the way a grant does.
        store.send(.photosChanged(.notDetermined))
        store.send(.photosChanged(.full))
        store.send(.slideFinished(store.state.screen))
        #expect(store.state.screen == .notifications)
        store.send(.tapped(.enableNotifications, on: .notifications))
        for _ in 0..<100 where store.state.screen != .subscribe { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(fake.calls == ["markAskAnswered", "enable"])
        #expect(store.state.screen == .subscribe)
        #expect(store.state.stage == .subscribe)
    }

    @Test("Store: Skip on screen 5 never touches the reminder")
    func storeSkipLeavesTheReminder() async {
        let fake = FakeReminder()
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: fake, hold: FeedHold(), holdReleaseDelay: .zero)
        store.send(.notificationsKnown(.undecided))
        store.send(.photosChanged(.notDetermined))
        store.send(.photosChanged(.full))
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.skip, on: .notifications))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(fake.calls.isEmpty)
        #expect(store.state.screen == .subscribe)
    }

    @Test("Store: the feed hold lifts only after the overlay has faded out")
    func storeHoldReleaseWaitsForFade() async {
        let hold = FeedHold()
        let defaults = throwawayDefaults()
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: hold, holdReleaseDelay: .milliseconds(150))
        #expect(store.state.screen == .subscribe)
        #expect(hold.isHeld)
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.tryItFirst, on: .subscribe))
        #expect(store.state.stage == .done)
        #expect(hold.isHeld, "still held while the sky fades")
        let released = await pollUntil { hold.isHeld == false }
        #expect(released, "the hold lifts after the fade")
    }

    // MARK: Helpers

    /// Records every analytics event the store sends.
    private final class RecordingSink: OnboardingAnalyticsSink {
        private(set) var events: [OnboardingAnalyticsEvent] = []
        func track(_ event: OnboardingAnalyticsEvent) { events.append(event) }
    }

    /// Polls in 50 ms steps until `condition` holds or the deadline passes.
    private func pollUntil(deadline: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: deadline)
        while clock.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func walkToAllowAccess() -> Sim {
        var sim = Sim(stage: nil, photos: .notDetermined)
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        #expect(sim.s.screen == .allowAccess)
        return sim
    }

    private func throwawayDefaults() -> UserDefaults {
        let name = "OnboardingFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
