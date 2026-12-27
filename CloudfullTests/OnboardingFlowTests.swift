//
//  OnboardingFlowTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import UserNotifications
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
        /// The count the store would hand back after a replay asks again.
        /// Nil: the test answers it by hand.
        var replayCount: Int?

        init(stage: OnboardingStage?, photos: PhotosAccess,
             notifications: NotificationAnswer? = .undecided,
             unlock: UnlockKnowledge = .locked,
             shortcut: Bool = false, launch: Bool = true, videos: Int? = 0) {
            s = OnboardingFlowState(stage: stage, photos: photos, notifications: notifications,
                                    unlock: unlock, testShortcut: shortcut, videosFound: videos)
            s.gateHard = true   // the tests below simulate a person the gate keeps out (HARD) unless they say otherwise
            replayCount = videos
            if launch { send(.launched) }
        }

        @discardableResult
        mutating func send(_ e: OnboardingEvent) -> [OnboardingEffect] {
            last = OnboardingFlow.reduce(&s, e)
            all += last
            if e == .replayRequested, let n = replayCount {
                // A replay clears the count; the store asks again and answers.
                let counted = OnboardingFlow.reduce(&s, .videosCounted(n))
                all += counted
                last += counted
            }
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

    @Test("Full access with no videos goes 5, then Skip goes 6, then Continue and the paywall close go to the feed")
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
        sim.tap(.continue)
        #expect(sim.last.contains(.presentPaywall(.onboardingEnd)))
        #expect(sim.s.stage == .subscribe, "the flow waits for the paywall")
        sim.send(.paywallClosed)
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
        let notificationValues: [NotificationAnswer?] = [nil, .undecided, .allowed, .denied]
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
                        .notificationsKnown(.undecided), .notificationsKnown(.allowed), .notificationsKnown(.denied),
                        .accessKnown(.unlocked), .accessKnown(.locked),
                        .slideFinished(nil), .photoRequestFinished, .notificationRequestFinished, .paywallClosed,
                        .videosCounted(5), .walkthrough(.ended(secondsFromFirstFrame: 26)),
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

    @Test("holdsFeed is false for no stage and for done, true for the four stages")
    func holdsFeedByStage() {
        for (stage, expected) in [(nil, false), (.done, false), (.photos, true), (.walkthrough, true), (.notifications, true), (.subscribe, true)] as [(OnboardingStage?, Bool)] {
            let s = OnboardingFlowState(stage: stage, photos: .full, unlock: .locked, testShortcut: false)
            #expect(s.holdsFeed == expected, "stage \(String(describing: stage))")
        }
    }

    @Test("isPresented table")
    func isPresentedTable() {
        let stages: [OnboardingStage?] = [nil, .photos, .walkthrough, .notifications, .subscribe, .done]
        for stage in stages {
            let s = OnboardingFlowState(stage: stage, photos: .full, unlock: .locked, testShortcut: false)
            #expect(s.isPresented(photos: .notDetermined), "notDetermined always presents")
            #expect(s.isPresented(photos: .limited) == (stage == .photos || stage == .walkthrough || stage == .notifications || stage == .subscribe), "limited passes through like full, stage \(String(describing: stage))")
            #expect(!s.isPresented(photos: .denied))
            let inProgress = stage == .photos || stage == .walkthrough || stage == .notifications || stage == .subscribe
            #expect(s.isPresented(photos: .full) == inProgress, "full, stage \(String(describing: stage))")
        }
        var replay = OnboardingFlowState(stage: nil, photos: .full, unlock: .locked, testShortcut: false)
        replay.isReplay = true
        for live in [PhotosAccess.full, .limited, .denied, .notDetermined] {
            #expect(replay.isPresented(photos: live))
        }
    }

    // MARK: 6 Limited or denied, then full later

    @Test("Limited at the Photos answer: the flow goes on like full (walk-through, notifications, subscribe), feed once")
    func limitedPassesThrough() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.limited))
        #expect(sim.s.screen == .notifications)
        #expect(sim.s.stage == .notifications)
        #expect(sim.s.isPresented(photos: .limited))
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.skip)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .done)
        #expect(sim.tracks.filter { $0 == .completed }.count == 1)
        #expect(sim.tracks.filter { $0 == .postPhotosStarted }.count == 1)
        let before = sim.all.count
        sim.send(.photosChanged(.full))
        sim.send(.photosChanged(.limited))
        #expect(sim.all.count == before, "after done the flow never routes again")
        #expect(sim.s.screen == nil)
    }

    @Test("Limited, then full later in the same flow: the stage is not repeated")
    func limitedThenFullKeepsStage() {
        var sim = walkToAllowAccess()
        sim.tap(.continue)
        sim.send(.photosChanged(.limited))
        let stage = sim.s.stage
        sim.send(.photosChanged(.full))
        #expect(sim.s.stage == stage)
        #expect(sim.tracks.filter { $0 == .postPhotosStarted }.count == 1)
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
        sim.tap(.continue)
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .done)
        #expect(sim.tracks.filter { $0 == .postPhotosStarted }.count == 1)
    }

    @Test("A relaunch while limited goes on like full, full later continues")
    func limitedAtLaunchThenFull() {
        var sim = Sim(stage: .photos, photos: .limited)
        #expect(sim.s.screen == .notifications, "limited at launch goes on like full")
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

    @Test("10a: a settled unlock with the paywall up (or about to be) ends the flow; a late close changes nothing")
    func settledUnlockWhilePaywallUp() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.s.busy == .paywall)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.last.contains(.finished(replay: false)), "no dead Continue when the close is never reported")
        #expect(sim.lastTracks == [.completed])
        #expect(sim.s.stage == .done)
        #expect(sim.s.busy == nil)
        sim.send(.paywallClosed)
        #expect(sim.last.isEmpty)
        // A locked replay: the unlock ends the replay.
        var replay = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .locked)
        replay.send(.hardGateRestart)
        replay.send(.videosCounted(0))
        replay.s.screen = .subscribe
        replay.tap(.continue)
        #expect(replay.s.busy == .paywall)
        replay.send(.accessKnown(.unlocked))
        #expect(replay.last.contains(.finished(replay: true)))
        #expect(replay.s.isReplay == false)
        #expect(replay.s.busy == nil)
    }

    @Test("A replay asks for a fresh video count: an old 0 does not skip the walk-through")
    func replayClearsVideoCount() {
        var replay = Sim(stage: .done, photos: .full, unlock: .locked, videos: 0)
        replay.replayCount = nil   // answered by hand
        #expect(replay.s.videosFound == 0)
        replay.send(.replayRequested)
        #expect(replay.s.videosFound == nil)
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

    @Test("10c: Skip on screen 5 with unknown access shows screen 6 at once")
    func unknownAccessSkipShowsScreenSix() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided, unlock: .unknown)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.skip)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.s.screen == .subscribe)
        #expect(sim.lastTracks.contains(.screenShown(.subscribe)))
    }

    @Test("10c: a launch at stage subscribe with unknown access and full photos shows screen 6")
    func unknownAccessLaunchShowsScreenSix() {
        let sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        #expect(sim.s.screen == .subscribe)
        #expect(sim.tracks.contains(.screenShown(.subscribe)))
    }

    @Test("10c: unknown access, screen 6 shown, then a settled unlock closes it")
    func unknownThenUnlockedClosesScreenSix() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        sim.send(.slideFinished(.subscribe))
        sim.send(.accessKnown(.unlocked))
        #expect(sim.lastTracks.contains(.closedByUnlock(.subscribe)))
        #expect(sim.lastTracks.contains(.completed))
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(sim.s.stage == .done)
        #expect(sim.s.screen == nil)
    }

    @Test("10c: unknown access, screen 6 shown, then a settled lock changes nothing")
    func unknownThenLockedChangesNothing() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        sim.send(.slideFinished(.subscribe))
        let before = sim.s
        sim.send(.accessKnown(.locked))
        #expect(sim.last.isEmpty)
        var expected = before
        expected.unlock = .locked
        #expect(sim.s == expected)
        #expect(sim.s.screen == .subscribe)
    }

    @Test("10c: unknown access, paywall up from Continue: a settled lock waits for the close; a settled unlock ends the flow")
    func unknownUnlockDuringPaywallFinishesOnClose() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        sim.send(.slideFinished(.subscribe))
        sim.tap(.continue)
        #expect(sim.s.busy == .paywall)
        sim.send(.accessKnown(.locked))
        #expect(sim.last.isEmpty)
        #expect(sim.s.stage == .subscribe)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.last.contains(.finished(replay: false)))
        #expect(sim.s.stage == .done)
        sim.send(.paywallClosed)
        #expect(sim.last.isEmpty)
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
        var sim = Sim(stage: .notifications, photos: .full, notifications: .allowed)
        #expect(sim.tracks.contains(.autoSkipped(.notifications)))
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.all.contains(.persist(.subscribe)))
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .done)
    }

    // MARK: The Notifications screen follows the iOS status (1.3.6)

    @Test("Status allowed (authorized, provisional, ephemeral): the screen is skipped")
    func statusAllowedSkips() {
        for status in [UNAuthorizationStatus.authorized, .provisional, .ephemeral] {
            #expect(OnboardingFlowStore.notificationAnswer(for: status) == .allowed, "\(status.rawValue)")
        }
        let sim = Sim(stage: .notifications, photos: .full, notifications: .allowed)
        #expect(sim.tracks.contains(.autoSkipped(.notifications)))
        #expect(sim.s.screen == .subscribe)
    }

    @Test("Status not determined: the screen shows, and Enable asks iOS (the popup)")
    func statusUndecidedShowsPopup() {
        #expect(OnboardingFlowStore.notificationAnswer(for: .notDetermined) == .undecided)
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        #expect(sim.s.screen == .notifications)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.requestNotifications))
        #expect(!sim.all.contains(.openNotificationSettings))
    }

    @Test("Status denied (our one popup is used): the screen SHOWS, and Enable opens the notification settings, not the popup")
    func statusDeniedShowsAndOpensSettings() {
        #expect(OnboardingFlowStore.notificationAnswer(for: .denied) == .denied)
        var sim = Sim(stage: .notifications, photos: .full, notifications: .denied)
        #expect(sim.s.screen == .notifications)
        #expect(!sim.tracks.contains(.autoSkipped(.notifications)))
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.openNotificationSettings))
        #expect(!sim.all.contains(.requestNotifications))
        #expect(sim.tracks.contains(.notificationSettingsOpened))
        #expect(sim.s.screen == .notifications, "the person stays on the screen")
        #expect(sim.s.busy == nil, "taps stay possible while the person is away")
    }

    @Test("Back from Settings with notifications on: the flow goes on as allowed, the reminder is turned on, and it is counted")
    func returnFromSettingsAllowed() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .denied)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        sim.send(.notificationsKnown(.allowed))
        #expect(sim.all.contains(.enableReminderAfterSettings))
        #expect(sim.tracks.contains(.notificationAllowedFromSettings))
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.stage == .subscribe)
        #expect(!sim.s.notificationSettingsOpened)
    }

    @Test("Back from Settings with notifications still off: the person stays on the screen, and Skip works")
    func returnFromSettingsStillDenied() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .denied)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        sim.send(.notificationsKnown(.denied))
        #expect(sim.s.screen == .notifications)
        #expect(!sim.tracks.contains(.notificationAllowedFromSettings))
        sim.send(.notificationSettingsOpenFinished)
        sim.tap(.enableNotifications)                      // can open the settings again
        #expect(sim.last.contains(.openNotificationSettings))
        sim.tap(.skip)
        #expect(sim.s.screen == .subscribe)
        #expect(!sim.s.notificationSettingsOpened)
        sim.send(.notificationsKnown(.allowed))            // a later allowed read does nothing now
        #expect(sim.s.screen == .subscribe)
        #expect(!sim.tracks.contains(.notificationAllowedFromSettings))
    }

    @Test("A status read that turns allowed with no Settings visit does not move the flow")
    func allowedWithoutVisitDoesNotMove() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .denied)
        sim.send(.slideFinished(sim.s.screen))
        sim.send(.notificationsKnown(.allowed))
        #expect(sim.s.screen == .notifications)
    }

    // MARK: Replay, a cold launch after Settings, and the double tap (1.3.6 review)

    /// Starts a replay and walks it to the Notifications step with the given status.
    private func replayAtNotifications(_ status: NotificationAnswer) -> Sim {
        var sim = Sim(stage: .done, photos: .full, notifications: status, unlock: .locked)
        sim.send(.replayRequested)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue); sim.send(.slideFinished(sim.s.screen))   // welcome
        sim.tap(.continue); sim.send(.slideFinished(sim.s.screen))   // what it does
        sim.tap(.continue); sim.send(.slideFinished(sim.s.screen))   // how it works
        sim.tap(.continue); sim.send(.slideFinished(sim.s.screen))   // allow access (already full)
        return sim
    }

    @Test("Replay: allowed skips the Notifications screen; not decided shows it (popup); denied shows it (Enable opens Settings)")
    func replayFollowsTheStatus() {
        var allowed = replayAtNotifications(.allowed)
        #expect(allowed.s.screen != .notifications, "allowed: no Notifications screen in the replay")
        _ = allowed.s.screen

        var undecided = replayAtNotifications(.undecided)
        #expect(undecided.s.screen == .notifications)
        undecided.tap(.enableNotifications)
        #expect(undecided.last.contains(.requestNotifications))

        var denied = replayAtNotifications(.denied)
        #expect(denied.s.screen == .notifications)
        denied.tap(.enableNotifications)
        #expect(denied.last.contains(.openNotificationSettings))
        #expect(!denied.all.contains(.requestNotifications))
        denied.send(.notificationsKnown(.allowed))   // back from Settings: the replay goes on to the last screen
        #expect(denied.s.screen == .subscribe)
    }

    @Test("A cold launch after iOS ended the app in Settings: the saved flag, then an allowed read, continues as allowed once")
    func coldLaunchAfterSettings() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: nil)
        sim.s.notificationSettingsOpened = true          // what the store restores from the saved flag
        sim.send(.notificationsKnown(.allowed))
        #expect(sim.all.contains(.enableReminderAfterSettings))
        #expect(sim.tracks.contains(.notificationAllowedFromSettings))
        #expect(sim.all.contains(.persistNotificationSettingsOpened(false)), "the saved flag is cleared")
        #expect(sim.s.stage == .subscribe)
        #expect(!sim.s.notificationSettingsOpened)
        sim.send(.notificationsKnown(.allowed))
        #expect(sim.tracks.filter { $0 == .notificationAllowedFromSettings }.count == 1, "only once")
    }

    @Test("The store saves the flag at the Enable tap and restores it at the next launch; a finished onboarding clears it")
    func storeSavesAndRestoresTheFlag() {
        let d = throwawayDefaults()
        d.set("notifications", forKey: OnboardingFlowStore.stageKey)
        let first = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: FakeReminder(), hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {},
            openNotificationSettings: { _ in })
        first.send(.notificationsKnown(.denied))
        first.send(.slideFinished(first.state.screen))
        first.send(.tapped(.enableNotifications, on: .notifications))
        #expect(d.bool(forKey: OnboardingFlowStore.notificationSettingsKey))
        // A cold launch: a new store over the same defaults.
        let second = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: FakeReminder(), hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {})
        #expect(second.state.notificationSettingsOpened)
        second.send(.notificationsKnown(.allowed))
        #expect(second.state.stage == .subscribe)
        #expect(!d.bool(forKey: OnboardingFlowStore.notificationSettingsKey))
        // A finished onboarding drops a stale flag.
        d.set(true, forKey: OnboardingFlowStore.notificationSettingsKey)
        d.set("done", forKey: OnboardingFlowStore.stageKey)
        _ = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: FakeReminder(), hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {})
        #expect(!d.bool(forKey: OnboardingFlowStore.notificationSettingsKey))
    }

    @Test("A test store has a silent reminder: Enable and the return from Settings never ask iOS for permission")
    func testStoreNeverTouchesRealPermission() async {
        let d = throwawayDefaults()
        d.set("notifications", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {})
        let reminder = Mirror(reflecting: store).children.first { $0.label == "reminder" }?.value
        #expect(reminder is SilentReminder, "the default reminder of a test store must be the silent one")
        #expect(await SilentReminder().enable() == false)
    }

    @Test("A second Enable tap while the Settings open is in flight is ignored; after it finishes, Enable works again")
    func denied_doubleTapIgnored() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .denied)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.enableNotifications)
        #expect(sim.last.contains(.openNotificationSettings))
        let opens = sim.all.filter { $0 == .openNotificationSettings }.count
        sim.tap(.enableNotifications)                         // the second tap, in the same moment
        #expect(sim.all.filter { $0 == .openNotificationSettings }.count == opens, "no second open")
        #expect(sim.tracks.filter { $0 == .notificationSettingsOpened }.count == 1, "counted once")
        sim.send(.notificationSettingsOpenFinished)
        sim.tap(.enableNotifications)
        #expect(sim.all.filter { $0 == .openNotificationSettings }.count == opens + 1, "works again after the open finished")
    }

    @Test("An unread notification answer waits on the sky, then the answer routes")
    func unknownNotificationStatusWaits() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: nil)
        #expect(sim.s.screen == nil)
        #expect(sim.s.isPresented(photos: .full))
        sim.send(.notificationsKnown(.undecided))
        #expect(sim.s.screen == .notifications)
        var skip = Sim(stage: .notifications, photos: .full, notifications: nil)
        skip.send(.notificationsKnown(.allowed))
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

    @Test("Continue on 6 presents the paywall; its close finishes; a stray close is ignored")
    func subscribeNowPaywall() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.send(.paywallClosed)
        #expect(sim.last.isEmpty)
        #expect(sim.s.screen == .subscribe)
        sim.tap(.continue)
        #expect(sim.last.contains(.presentPaywall(.onboardingEnd)))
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

    @Test("Replay: the screens in order, no persist, no screen analytics, replayFinished")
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
        sim.tap(.continue)
        #expect(!sim.all.contains { if case .presentPaywall = $0 { true } else { false } }, "a Settings replay never shows a paywall")
        #expect(sim.last.contains(.finished(replay: true)))
        #expect(sim.lastTracks == [.replayFinished])
        #expect(sim.s.isReplay == false)
        #expect(sim.s.screen == nil)
        #expect(sim.persists.isEmpty, "a replay never writes the stage")
        #expect(sim.tracks == [.replayFinished])
    }

    @Test("Replay: unlocked ends at Continue; answered notifications just go on; Skip goes on")
    func replayBranches() {
        var unlocked = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .unlocked)
        unlocked.send(.replayRequested)
        for _ in 0..<4 { unlocked.tapAndSettle(.continue) }
        #expect(unlocked.s.screen == .subscribe, "allowed: the replay skips the Notifications screen (1.3.6)")
        #expect(!unlocked.all.contains(.requestNotifications))
        unlocked.send(.slideFinished(unlocked.s.screen))
        unlocked.tap(.continue)
        #expect(!unlocked.all.contains { if case .presentPaywall = $0 { true } else { false } })
        #expect(unlocked.last.contains(.finished(replay: true)))

        var skipper = Sim(stage: .done, photos: .full, notifications: .undecided)
        skipper.send(.replayRequested)
        for _ in 0..<4 { skipper.tapAndSettle(.continue) }
        skipper.tap(.skip)
        #expect(skipper.s.screen == .subscribe)
        #expect(!skipper.all.contains(.requestNotifications))
        skipper.send(.slideFinished(skipper.s.screen))
        skipper.tap(.continue)
        #expect(!skipper.all.contains { if case .presentPaywall = $0 { true } else { false } })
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

    @Test("A privacy reset before the flow finished starts it again")
    func privacyReset() {
        var sim = Sim(stage: .subscribe, photos: .full)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.screen == .welcome)
        #expect(sim.last.contains(.persist(.photos)))
        #expect(sim.s.holdsFeed)
    }

    @Test("A finished person after a privacy reset sees Allow access only, then the feed; nothing counts")
    func privacyResetAfterDone() {
        var sim = Sim(stage: .done, photos: .full, unlock: .locked, videos: 5)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.screen == .allowAccess)
        #expect(sim.s.stage == .done)
        #expect(sim.last.isEmpty)
        sim.send(.slideFinished(.allowAccess))
        sim.tap(.continue)
        #expect(sim.last == [.requestPhotoAccess])
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        #expect(sim.s.screen == nil)
        #expect(sim.s.stage == .done)
        #expect(sim.s.busy == nil)
        #expect(!sim.s.isPresented(photos: .full))
        #expect(sim.tracks.isEmpty, "no first-run analytics")
        #expect(sim.persists.isEmpty)
        #expect(!sim.all.contains { if case .presentPaywall = $0 { true } else { false } })
    }

    @Test("Stage done at launch, each Photos answer: Allow access only when not asked, else nothing")
    func doneAtLaunchEachPhotosValue() {
        for photos in [PhotosAccess.notDetermined, .full, .limited, .denied] {
            var sim = Sim(stage: .done, photos: photos, videos: 5)
            #expect(sim.s.screen == (photos == .notDetermined ? .allowAccess : nil), "\(photos)")
            #expect(sim.all.isEmpty, "\(photos): no persist, no analytics")
            #expect(sim.s.holdsFeed == false)
            if photos == .notDetermined {
                sim.tap(.continue)
                sim.send(.photosChanged(.limited))
                #expect(sim.s.screen == nil, "the limited gate shows")
                sim.send(.photosChanged(.full))
                #expect(sim.s.screen == nil)
                #expect(sim.tracks.isEmpty)
                #expect(sim.persists.isEmpty)
            }
        }
    }

    @Test("A privacy reset clears a pending notification ask: its late answer shows nothing")
    func privacyResetClearsBusy() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        sim.send(.slideFinished(.notifications))
        sim.tap(.enableNotifications)
        #expect(sim.s.busy == .notifications)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.busy == nil)
        #expect(sim.s.screen == .welcome)
        sim.send(.notificationRequestFinished)
        #expect(sim.last.isEmpty)
        #expect(sim.s.screen == .welcome, "Keep the best never shows while Photos is not asked")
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
        sim.tap(.continue)
        sim.send(.paywallClosed)
        #expect(sim.tracks == [
            .screenShown(.welcome), .screenLeft(.welcome, via: .continue),
            .screenShown(.whatItDoes), .screenLeft(.whatItDoes, via: .continue),
            .screenShown(.howItWorks), .screenLeft(.howItWorks, via: .continue),
            .screenShown(.allowAccess), .screenLeft(.allowAccess, via: .continue),
            .postPhotosStarted,
            .walkthroughVideosFound(.zero), .autoSkipped(.walkthrough),
            .screenShown(.notifications), .screenLeft(.notifications, via: .enableNotifications),
            .screenShown(.subscribe), .screenLeft(.subscribe, via: .continue),
            // 1.3.12: the paywall is due and no estimate is ready in a pure-flow test: the screen is skipped.
            .savingsDue(.skipped(.notReady), replay: false),
            .completed,
        ])
        #expect(sim.persists == [.photos, .walkthrough, .notifications, .subscribe, .done])
    }

    // MARK: Fix round 1

    @Test("Replay: Photos access drops to denied, the replay ends and the gate shows")
    func replayEndsWhenPhotosDrop() {
        for dropped in [PhotosAccess.denied] {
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

    @Test("Replay: a privacy reset ends the replay; a finished person sees Allow access only")
    func replayEndsWhenPhotosReset() {
        var sim = Sim(stage: .done, photos: .full)
        sim.send(.replayRequested)
        sim.tapAndSettle(.continue)
        sim.send(.photosChanged(.notDetermined))
        #expect(sim.s.isReplay == false)
        #expect(sim.s.screen == .allowAccess)
        #expect(sim.s.stage == .done)
        #expect(!sim.last.contains(.track(.replayFinished)))
    }

    @Test("First run: the paywall closes after Photos dropped: the flow does not finish")
    func paywallClosedAfterPhotosDrop() {
        var sim = Sim(stage: .subscribe, photos: .full)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        // PermissionGateView sends the live Photos answer before .paywallClosed.
        // The first half shows that a Photos drop clears the paywall wait; the
        // .paywallClosed that follows is then ignored (busy is nil).
        sim.send(.photosChanged(.denied))
        #expect(sim.s.busy == nil)
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .subscribe)
        #expect(sim.s.busy == nil)
        #expect(!sim.tracks.contains(.completed))
        // Second half tests the reducer guard alone: busy still set while Photos is not full.
        var guarded = Sim(stage: .subscribe, photos: .full)
        guarded.send(.slideFinished(guarded.s.screen))
        guarded.tap(.continue)
        guarded.s.photos = .denied
        guarded.send(.paywallClosed)
        #expect(guarded.s.stage == .subscribe)
        #expect(guarded.s.busy == nil)
        #expect(!guarded.tracks.contains(.completed))
    }

    @Test("Replay: Continue busy, then Photos drops: the replay ends, the stuck busy flag is gone")
    func replayEndsWhenPhotosDropDuringPaywall() {
        var sim = Sim(stage: .done, photos: .full, notifications: .allowed)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tap(.enableNotifications)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.s.busy == .paywall)
        sim.send(.photosChanged(.denied))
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
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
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
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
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
        var paywalls: [OnboardingPaywallEntry] = []
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: hold, holdReleaseDelay: .milliseconds(150),
            presentPaywall: { paywalls.append($0) }, adTutorial: {})
        #expect(store.state.screen == .subscribe)
        #expect(hold.isHeld)
        store.send(.slideFinished(store.state.screen))
        store.send(.gateChanged(isHard: true))
        store.send(.tapped(.continue, on: .subscribe))
        #expect(paywalls == [.onboardingEnd])
        #expect(hold.isHeld, "held while the paywall is up")
        store.send(.paywallClosed)
        #expect(store.state.stage == .done)
        #expect(hold.isHeld, "still held while the sky fades")
        let released = await pollUntil { hold.isHeld == false }
        #expect(released, "the hold lifts after the fade")
    }

    // MARK: P7 Walk-through, old buttons gone, Continue to the paywall

    /// Walks a new install to the Photos grant with `videos` in the library.
    private func grant(videos: Int?) -> Sim {
        var sim = Sim(stage: nil, photos: .notDetermined, videos: videos)
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        return sim
    }

    @Test("3 videos: the walk-through shows; Continue is blocked until it ends; then Notifications")
    func walkthroughShowsAndContinues() {
        var sim = grant(videos: 3)
        #expect(sim.s.stage == .walkthrough)
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.tracks.contains(.walkthroughVideosFound(.threePlus)))
        #expect(sim.tracks.contains(.screenShown(.walkthrough)))
        #expect(sim.persists == [.photos, .walkthrough])
        sim.send(.slideFinished(.walkthrough))
        sim.tap(.continue)
        #expect(sim.last.isEmpty, "no Continue before the end")
        #expect(sim.s.screen == .walkthrough)
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(sim.s.walkthroughEnded)
        #expect(sim.s.walkthroughStep == .end)
        sim.tap(.continue)
        #expect(sim.lastTracks.first == .screenLeft(.walkthrough, via: .continue))
        #expect(sim.s.stage == .notifications)
        #expect(sim.s.screen == .notifications)
        #expect(sim.persists == [.photos, .walkthrough, .notifications])
    }

    @Test("Unknown video count: the sky waits, then a count of 5 shows the walk-through")
    func walkthroughWaitsForCount() {
        var sim = grant(videos: nil)
        #expect(sim.s.stage == .walkthrough)
        #expect(sim.s.screen == nil)
        #expect(sim.s.isPresented(photos: .full))
        #expect(!sim.tracks.contains { if case .walkthroughVideosFound = $0 { true } else { false } })
        sim.send(.videosCounted(5))
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.lastTracks == [.walkthroughVideosFound(.threePlus), .screenShown(.walkthrough)])
        sim.send(.videosCounted(5))
        #expect(sim.last.isEmpty, "a second count with a screen up changes nothing")
    }

    @Test("Fewer than 3 videos: the walk-through is skipped and F1 says how many")
    func walkthroughSkipped() {
        for (count, bucket) in [(0, VideosFound.zero), (1, .one), (2, .two)] {
            let sim = grant(videos: count)
            #expect(sim.s.screen == .notifications, "\(count)")
            #expect(sim.s.stage == .notifications)
            #expect(sim.tracks.contains(.walkthroughVideosFound(bucket)))
            #expect(sim.tracks.contains(.autoSkipped(.walkthrough)))
            #expect(!sim.tracks.contains(.screenShown(.walkthrough)))
        }
    }

    @Test("A relaunch at stage walkthrough tracks resumed and resumedAt, and shows it again")
    func relaunchAtWalkthrough() {
        let sim = Sim(stage: .walkthrough, photos: .full, videos: 4)
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.tracks.prefix(2) == [.resumed, .resumedAt(.walkthrough)])
        #expect(sim.s.walkthroughEnded == false)
        let waiting = Sim(stage: .walkthrough, photos: .full, videos: nil)
        #expect(waiting.s.screen == nil)
        #expect(waiting.tracks == [.resumed, .resumedAt(.walkthrough)])
    }

    @Test("Stages saved by the old flow land on a valid screen")
    func oldStagesLandOnValidScreens() {
        let five = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        #expect(five.s.screen == .notifications)
        #expect(five.tracks.contains(.resumedAt(.notifications)))
        let six = Sim(stage: .subscribe, photos: .full)
        #expect(six.s.screen == .subscribe)
        #expect(six.tracks.contains(.resumedAt(.subscribe)))
        let done = Sim(stage: .done, photos: .full)
        #expect(done.s.screen == nil)
        #expect(done.all.isEmpty)
        let photos = Sim(stage: .photos, photos: .notDetermined)
        #expect(photos.s.screen == .welcome)
        var granted = Sim(stage: .photos, photos: .full, videos: 3)
        #expect(granted.s.stage == .walkthrough, "access granted outside the app")
        #expect(granted.s.screen == .walkthrough)
        #expect(granted.tracks.contains(.postPhotosStarted))
        granted.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        granted.tap(.continue)
        #expect(granted.s.screen == .notifications)
    }

    @Test("Skip before the end: the skip keys, leaves like Continue, never the tutorial ad event")
    func walkthroughSkip() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.started(firstFrameMs: 420)))
        sim.send(.walkthrough(.stepReached(.delete)))
        sim.send(.walkthrough(.stepReached(.shrink)))
        sim.send(.walkthrough(.skipped(secondsFromFirstFrame: 6)))
        #expect(sim.lastTracks.contains(.walkthroughSkip(.shrink)), "the step at the tap")
        #expect(sim.lastTracks.contains(.walkthroughSkipSeconds(6)))
        #expect(sim.lastTracks.contains(.screenLeft(.walkthrough, via: .skip)))
        #expect(sim.s.stage == .notifications, "the same next stage as Continue")
        #expect(sim.s.screen == .notifications)
        #expect(!sim.all.contains(.tutorialCompleted), "Skip is not a watched-to-the-end tutorial")
        #expect(!sim.tracks.contains(.walkthroughStep(.end)))
        #expect(!sim.tracks.contains { if case .walkthroughSecondsToEnd = $0 { true } else { false } })
    }

    @Test("The ad event 'tutorial complete' never fires on Skip, and fires once when the demo reaches its end")
    func tutorialAdEventOnlyAtEnd() async {
        var tutorials = 0
        let counter = SlowCounter()
        counter.value = 3
        let skipped = countingStore(stage: "walkthrough", photos: .full, counter: counter, adTutorial: { tutorials += 1 })
        #expect(await pollUntil { skipped.state.screen == .walkthrough })
        skipped.send(.slideFinished(.walkthrough))
        skipped.send(.walkthrough(.started(firstFrameMs: 300)))
        skipped.send(.walkthrough(.skipped(secondsFromFirstFrame: 5)))
        #expect(skipped.state.stage == .notifications)
        #expect(tutorials == 0)
        let watched = countingStore(stage: "walkthrough", photos: .full, counter: counter, adTutorial: { tutorials += 1 })
        #expect(await pollUntil { watched.state.screen == .walkthrough })
        watched.send(.walkthrough(.started(firstFrameMs: 300)))
        watched.send(.walkthrough(.ended(secondsFromFirstFrame: 25)))
        #expect(tutorials == 1)
        watched.send(.tapped(.continue, on: .walkthrough))
        #expect(tutorials == 1, "Continue adds nothing")
    }

    @Test("Skip while the screen is still sliding in is ignored, like a tap; the same skip after the slide counts")
    func walkthroughSkipWaitsForTheSlide() {
        var sim = Sim(stage: .done, photos: .full, videos: 3)
        sim.send(.replayRequested)
        for screen in [OnboardingScreen.welcome, .whatItDoes, .howItWorks, .allowAccess] {
            sim.send(.slideFinished(screen)); sim.send(.tapped(.continue, on: screen))
        }
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.s.isTransitioning, "the slide into the walk-through is running")
        sim.send(.walkthrough(.skipped(secondsFromFirstFrame: nil)))
        #expect(sim.s.screen == .walkthrough, "dropped during the slide")
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.skipped(secondsFromFirstFrame: nil)))
        #expect(sim.s.screen == .notifications)
    }

    @Test("Skip before the first frame has no seconds and counts as no step; skip after the end is ignored")
    func walkthroughSkipEdges() {
        var early = Sim(stage: .walkthrough, photos: .full, videos: 3)
        early.send(.slideFinished(.walkthrough))
        early.send(.walkthrough(.skipped(secondsFromFirstFrame: nil)))
        #expect(early.lastTracks.contains(.walkthroughSkip(nil)), "no step yet: skipAt.none")
        #expect(!early.tracks.contains { if case .walkthroughSkipSeconds = $0 { true } else { false } })
        var late = Sim(stage: .walkthrough, photos: .full, videos: 3)
        late.send(.slideFinished(.walkthrough))
        late.send(.walkthrough(.started(firstFrameMs: 300)))
        late.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        late.send(.walkthrough(.skipped(secondsFromFirstFrame: 26)))
        #expect(late.last.isEmpty, "Skip is gone after the end")
        #expect(late.s.screen == .walkthrough)
    }

    @Test("A replay skip leaves to notifications and counts nothing")
    func walkthroughSkipReplay() {
        var sim = Sim(stage: .done, photos: .full, videos: 3)
        sim.send(.replayRequested)
        for screen in [OnboardingScreen.welcome, .whatItDoes, .howItWorks, .allowAccess] {
            sim.send(.slideFinished(screen)); sim.send(.tapped(.continue, on: screen))
        }
        #expect(sim.s.screen == .walkthrough)
        sim.send(.slideFinished(.walkthrough))
        let before = sim.tracks.count
        sim.send(.walkthrough(.skipped(secondsFromFirstFrame: 3)))
        #expect(sim.s.screen == .notifications)
        #expect(sim.tracks.count == before)
    }

    @Test("shareLink.shown counts only when the link was on screen")
    func shareLinkShownOnlyWhenVisible() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.walkthrough(.started(firstFrameMs: 300)))
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 25, linkVisible: false)))
        #expect(!sim.tracks.contains(.walkthroughShareLinkShown), "no link on screen, no count")
        #expect(sim.tracks.contains(.walkthroughStep(.end)), "the end still counts")
    }

    @Test("The share link: shown with the end, a tap counts only after the end, and the tutorial event fires once, at the end")
    func walkthroughShareLink() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.walkthrough(.started(firstFrameMs: 300)))
        sim.send(.walkthrough(.shareLinkTapped))
        #expect(sim.last.isEmpty, "no link before the end")
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 25)))
        #expect(sim.tracks.filter { $0 == .walkthroughShareLinkShown }.count == 1)
        sim.send(.walkthrough(.shareLinkTapped))
        #expect(sim.lastTracks == [.walkthroughShareLinkTap])
        sim.send(.walkthrough(.shareOpened))
        sim.send(.walkthrough(.shareFinished(.messages)))
        #expect(sim.tracks.contains(.walkthroughShareOpened))
        #expect(sim.tracks.contains(.walkthroughShare(.messages)))
        sim.tap(.continue)
        #expect(sim.s.screen == .notifications)
        #expect(sim.all.filter { $0 == .tutorialCompleted }.count == 1)
    }

    @Test("Walk-through reports: K1, K2, K5, F2, F7 on a first run; the end once; tutorialCompleted once")
    func walkthroughReportsFirstRun() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.walkthrough(.started(firstFrameMs: 420)))
        #expect(sim.lastTracks == [.walkthroughStartMs(420)])
        sim.send(.walkthrough(.stepReached(.delete)))
        #expect(sim.lastTracks == [.walkthroughStep(.delete)])
        #expect(sim.s.walkthroughStep == .delete)
        sim.send(.walkthrough(.tapDuringPlay(.delete)))
        #expect(sim.lastTracks == [.walkthroughTap(.delete)])
        sim.send(.walkthrough(.mediaFailed))
        #expect(sim.lastTracks == [.walkthroughMediaFailed])
        sim.send(.walkthrough(.stepReached(.end)))
        #expect(sim.last.isEmpty, "end comes from ended only")
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 27)))
        #expect(sim.last == [.track(.walkthroughStep(.end)), .tutorialCompleted,
                             .track(.walkthroughShareLinkShown), .track(.walkthroughSecondsToEnd(27))])
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 30)))
        #expect(sim.last.isEmpty, "a second end is ignored")
        sim.send(.walkthrough(.tapDuringPlay(.keep)))
        #expect(sim.last.isEmpty, "no K2 after Continue shows")
        sim.send(.walkthrough(.stepReached(.keep)))
        #expect(sim.last.isEmpty)
        #expect(sim.all.filter { $0 == .tutorialCompleted }.count == 1)
    }

    @Test("The real share: K30 and K31 count once on a first run; the end follows the share result; Continue is blocked before it")
    func walkthroughShareReports() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.started(firstFrameMs: 400)))
        sim.tap(.continue)
        #expect(sim.s.screen == .walkthrough, "blocked before the share result")
        sim.send(.walkthrough(.shareOpened))
        #expect(sim.lastTracks == [.walkthroughShareOpened])
        sim.send(.walkthrough(.shareOpened))
        #expect(sim.last.isEmpty, "once per install")
        sim.tap(.continue)
        #expect(sim.s.screen == .walkthrough, "the open sheet is not the end")
        sim.send(.walkthrough(.shareFinished(.cancelled)))
        #expect(sim.lastTracks == [.walkthroughShare(.cancelled)])
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 25)))
        #expect(sim.last == [.track(.walkthroughStep(.end)), .tutorialCompleted,
                             .track(.walkthroughShareLinkShown), .track(.walkthroughSecondsToEnd(25))])
        sim.send(.walkthrough(.shareFinished(.messages)))
        #expect(sim.last.isEmpty, "a second result is not counted")
        #expect(sim.s.walkthroughCounted.shareOpenedWritten && sim.s.walkthroughCounted.shareWritten)
        sim.tap(.continue)
        #expect(sim.s.screen == .notifications)
    }

    @Test("Walk-through reports from another screen are ignored")
    func walkthroughReportsOffScreen() {
        var sim = Sim(stage: .notifications, photos: .full)
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(sim.last.isEmpty)
        #expect(!sim.s.walkthroughEnded)
    }

    @Test("restarted during the demo: no step, F2 or F7 counts twice; after the end a restart is ignored")
    func walkthroughRestart() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.started(firstFrameMs: 400)))
        for step in [WalkthroughStep.delete, .shrink, .emptyBin, .photosSettings, .share] {
            sim.send(.walkthrough(.stepReached(step)))
        }
        // A leave DURING the demo restarts it at video 1.
        sim.send(.walkthrough(.restarted))
        #expect(sim.s.walkthroughEnded == false)
        #expect(sim.s.walkthroughStep == nil)
        #expect(sim.last.isEmpty, "a restart counts nothing")
        sim.tap(.continue)
        #expect(sim.last.isEmpty)
        // The second run: the same steps again, then the end.
        sim.send(.walkthrough(.started(firstFrameMs: 300)))
        #expect(sim.last.isEmpty, "F2 once per install")
        for step in WalkthroughStep.allCases where step != .end {
            sim.send(.walkthrough(.stepReached(step)))
        }
        sim.send(.walkthrough(.tapDuringPlay(.share)))
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(sim.last.contains(.tutorialCompleted))
        for step in WalkthroughStep.allCases {
            #expect(sim.tracks.filter { $0 == .walkthroughStep(step) }.count == 1, "K1 \(step) once")
        }
        #expect(sim.tracks.filter { if case .walkthroughStartMs = $0 { true } else { false } }.count == 1)
        #expect(sim.tracks.filter { if case .walkthroughSecondsToEnd = $0 { true } else { false } }.count == 1)
        #expect(sim.tracks.contains(.walkthroughTap(.share)), "K2 keeps counting per tap")
        // After the end a restart report is ignored: the end and Continue stay.
        sim.send(.walkthrough(.restarted))
        #expect(sim.last.isEmpty)
        #expect(sim.s.walkthroughEnded)
        #expect(sim.s.walkthroughStep == .end)
        sim.tap(.continue)
        #expect(sim.s.screen == .notifications)
        #expect(sim.all.filter { $0 == .tutorialCompleted }.count == 1)
    }

    @Test("Unplayable video 1: K5, the walk-through is skipped like fewer than 3 videos, no ad event")
    func walkthroughUnplayableSkips() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 5)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.unplayable))
        #expect(sim.lastTracks == [.walkthroughMediaFailed, .autoSkipped(.walkthrough), .screenShown(.notifications)])
        #expect(sim.last.contains(.persist(.notifications)))
        #expect(!sim.all.contains(.tutorialCompleted))
        #expect(sim.s.stage == .notifications)
        #expect(sim.s.screen == .notifications)
        // Notifications already answered: the route goes on to 6.
        var answered = Sim(stage: .walkthrough, photos: .full, notifications: .allowed, videos: 5)
        answered.send(.walkthrough(.unplayable))
        #expect(answered.s.screen == .subscribe)
        // A replay just shows Notifications and counts nothing.
        var replay = Sim(stage: .done, photos: .full, videos: 3)
        replay.send(.replayRequested)
        for _ in 0..<4 { replay.tapAndSettle(.continue) }
        #expect(replay.s.screen == .walkthrough)
        replay.send(.walkthrough(.unplayable))
        #expect(replay.s.screen == .notifications)
        #expect(replay.lastTracks.isEmpty)
        #expect(replay.persists.isEmpty)
    }

    @Test("VoiceOver: Continue works from the start; no K1 end, no F7, no K3 clock, no ad event")
    func walkthroughVoiceOverContinue() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.continueAvailable))
        #expect(sim.last.isEmpty, "the early Continue counts nothing")
        #expect(sim.s.walkthroughCanContinue)
        #expect(!sim.s.walkthroughEnded)
        sim.send(.walkthrough(.stepReached(.shrink)))
        sim.tap(.continue)
        #expect(sim.lastTracks.first == .screenLeft(.walkthrough, via: .continue))
        #expect(sim.s.screen == .notifications)
        #expect(!sim.tracks.contains(.walkthroughStep(.end)))
        #expect(!sim.tracks.contains { if case .walkthroughSecondsToEnd = $0 { true } else { false } })
        #expect(!sim.all.contains(.tutorialCompleted))
        // A restart clears the early Continue; the view sends it again.
        var again = Sim(stage: .walkthrough, photos: .full, videos: 3)
        again.send(.walkthrough(.continueAvailable))
        again.send(.walkthrough(.restarted))
        #expect(!again.s.walkthroughCanContinue)
        // A real end under VoiceOver still sends the ad event once.
        again.send(.walkthrough(.continueAvailable))
        again.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(again.last.contains(.tutorialCompleted))
    }

    @Test("Replay with an unknown count waits on the sky, then the count decides")
    func replayWaitsForCount() {
        for (count, expected) in [(4, OnboardingScreen.walkthrough), (1, .notifications)] {
            var sim = Sim(stage: .done, photos: .full, videos: nil)
            sim.send(.replayRequested)
            for _ in 0..<3 { sim.tapAndSettle(.continue) }
            #expect(sim.s.screen == .allowAccess)
            sim.tap(.continue)
            #expect(sim.s.screen == nil, "sky until the count arrives")
            #expect(sim.s.isReplay)
            #expect(sim.s.isPresented(photos: .full))
            sim.send(.videosCounted(count))
            #expect(sim.s.screen == expected, "\(count)")
            #expect(sim.tracks.isEmpty, "a replay counts nothing")
        }
        // A count that arrives while a replay screen shows changes nothing.
        var shown = Sim(stage: .done, photos: .full, videos: nil)
        shown.send(.replayRequested)
        shown.send(.videosCounted(5))
        #expect(shown.s.screen == .welcome)
    }

    @Test("Replay plays the walk-through with 3+ videos and counts nothing")
    func replayPlaysWalkthrough() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .unlocked, videos: 3)
        sim.send(.replayRequested)
        for _ in 0..<4 { sim.tapAndSettle(.continue) }
        #expect(sim.s.screen == .walkthrough)
        sim.tap(.continue)
        #expect(sim.s.screen == .walkthrough, "blocked before the end")
        for r: WalkthroughReport in [.started(firstFrameMs: 300), .stepReached(.delete), .tapDuringPlay(.delete),
                                     .mediaFailed, .shareOpened, .shareFinished(.messages),
                                     .ended(secondsFromFirstFrame: 26)] {
            sim.send(.walkthrough(r))
            #expect(sim.last.isEmpty, "\(r)")
        }
        #expect(sim.s.walkthroughEnded)
        sim.tap(.continue)
        #expect(sim.s.screen == .notifications)
        sim.send(.slideFinished(.notifications))
        sim.tap(.skip)
        sim.send(.slideFinished(.subscribe))
        sim.tap(.continue)
        #expect(sim.last.contains(.finished(replay: true)))
        #expect(sim.tracks == [.replayFinished])
        #expect(!sim.all.contains(.tutorialCompleted))
        #expect(sim.persists.isEmpty)
        var few = Sim(stage: .done, photos: .full, videos: 2)
        few.send(.replayRequested)
        for _ in 0..<4 { few.tapAndSettle(.continue) }
        #expect(few.s.screen == .notifications, "fewer than 3 videos: no walk-through in a replay")
    }

    @Test("Continue on 6: a HARD person gets onboardingEnd; a Settings replay always just ends")
    func subscribeContinueEntries() {
        for unlock in [UnlockKnowledge.locked, .unknown] {
            var sim = Sim(stage: .subscribe, photos: .full, unlock: unlock)
            sim.send(.slideFinished(.subscribe))
            sim.tap(.continue)
            #expect(sim.last == [.track(.screenLeft(.subscribe, via: .continue)),
                                 .track(.savingsDue(.skipped(.notReady), replay: false)),
                                 .presentPaywall(.onboardingEnd)])
            #expect(sim.s.busy == .paywall)
        }
        var replayLocked = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .locked)
        replayLocked.send(.replayRequested)
        replayLocked.s.screen = .subscribe
        replayLocked.tap(.continue)
        #expect(replayLocked.last.contains(.finished(replay: true)), "a Settings replay ends at Continue, with no paywall")
        #expect(!replayLocked.all.contains { if case .presentPaywall = $0 { true } else { false } })
        var replayUnlocked = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .unlocked)
        replayUnlocked.send(.replayRequested)
        replayUnlocked.s.screen = .subscribe
        replayUnlocked.tap(.continue)
        #expect(replayUnlocked.last.contains(.finished(replay: true)))
        #expect(!replayUnlocked.all.contains { if case .presentPaywall = $0 { true } else { false } })
    }

    @Test("The old buttons of screen 6 do nothing now")
    func oldSubscribeButtonsIgnored() {
        for b in [OnboardingButton.subscribeNow, .tryItFirst] {
            var sim = Sim(stage: .subscribe, photos: .full)
            sim.send(.slideFinished(.subscribe))
            sim.tap(b)
            #expect(sim.last.isEmpty, "\(b)")
            #expect(sim.s.screen == .subscribe)
        }
    }

    /// A video counter a test resolves by hand.
    @MainActor
    private final class Counter {
        var calls = 0
        var value = 0
    }

    @Test("Store: counts videos at launch with full photos, routes the walk-through, runs the recorded effects")
    func storeCountsAndRecordsEffects() async {
        let defaults = throwawayDefaults()
        defaults.set("walkthrough", forKey: OnboardingFlowStore.stageKey)
        let counter = Counter()
        counter.value = 3
        var paywalls: [OnboardingPaywallEntry] = []
        var tutorials = 0
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { counter.calls += 1; return counter.value },
            presentPaywall: { paywalls.append($0) }, adTutorial: { tutorials += 1 })
        #expect(store.state.screen == nil, "sky until the count arrives")
        #expect(await pollUntil { store.state.screen == .walkthrough })
        #expect(counter.calls == 1)
        store.send(.slideFinished(.walkthrough))
        store.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(tutorials == 1)
        store.send(.tapped(.continue, on: .walkthrough))
        #expect(store.state.screen == nil, "the test store has no notification answer: the sky waits")
        #expect(store.state.stage == .notifications)
        #expect(defaults.string(forKey: OnboardingFlowStore.stageKey) == "notifications")
        store.send(.notificationsKnown(.undecided))
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.skip, on: .notifications))
        store.send(.slideFinished(.subscribe))
        store.send(.gateChanged(isHard: true))
        store.send(.tapped(.continue, on: .subscribe))
        #expect(paywalls == [.onboardingEnd])
        #expect(paywalls.count == 1)
        store.send(.paywallClosed)
        #expect(store.state.stage == .done)
        // A replay counts again, plays the walk-through to its end, and
        // never sends the ad event.
        store.startReplay()
        #expect(await pollUntil { store.state.videosFound == 3 }, "a replay counts again")
        for screen in [OnboardingScreen.welcome, .whatItDoes, .howItWorks, .allowAccess] {
            store.send(.slideFinished(screen))
            store.send(.tapped(.continue, on: screen))
        }
        #expect(store.state.screen == .walkthrough)
        store.send(.slideFinished(.walkthrough))
        store.send(.walkthrough(.started(firstFrameMs: 200)))
        store.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(store.state.walkthroughEnded)
        #expect(tutorials == 1, "the replay's end sends no ad event")
        #expect(counter.calls == 2, "a replay counts again")
    }

    @Test("Store: a test store with no counter counts 0 and skips the walk-through")
    func storeDefaultCounterIsZero() async {
        let defaults = throwawayDefaults()
        defaults.set("walkthrough", forKey: OnboardingFlowStore.stageKey)
        let sink = RecordingSink()
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero)
        #expect(await pollUntil { store.state.stage == .notifications })
        #expect(sink.events.contains(.walkthroughVideosFound(.zero)))
        #expect(sink.events.contains(.autoSkipped(.walkthrough)))
    }

    // MARK: Review round: count once, timeout, no double counts, edge routes

    @Test("F7 only after a real first frame in this run; K1 end still counts")
    func f7NeedsFirstFrame() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.walkthrough(.mediaFailed))   // the poster path: no .started
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(sim.lastTracks == [.walkthroughStep(.end), .walkthroughShareLinkShown])
        #expect(sim.last.contains(.tutorialCompleted))
        #expect(!sim.s.walkthroughCounted.endWritten)
    }

    @Test("Photos dropped and returned at stage walkthrough: the demo starts over")
    func photosDropAtWalkthrough() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 3)
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(sim.s.walkthroughEnded)
        sim.send(.photosChanged(.denied))
        #expect(sim.s.screen == nil)
        sim.send(.photosChanged(.full))
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.s.walkthroughEnded == false)
        #expect(sim.s.walkthroughCounted.steps.contains(.end), "what was counted stays")
    }

    @Test("Launch with denied access at walkthrough, notifications or subscribe: the gate, nothing else")
    func gateAtLaunchForEachStage() {
        for stage in [OnboardingStage.walkthrough, .notifications, .subscribe] {
            for photos in [PhotosAccess.denied] {
                let sim = Sim(stage: stage, photos: photos, videos: 3)
                #expect(sim.s.screen == nil, "\(stage) \(photos)")
                #expect(sim.all.isEmpty)
                #expect(sim.s.holdsFeed)
                #expect(!sim.s.isPresented(photos: photos))
            }
        }
    }

    @Test("A new count while the walk-through shows changes nothing")
    func newCountWhileShown() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: nil)
        sim.send(.videosCounted(5))
        #expect(sim.s.screen == .walkthrough)
        sim.send(.videosCounted(2))
        #expect(sim.s.screen == .walkthrough)
        #expect(sim.last.isEmpty)
    }

    @Test("An unlocked new person with 3 videos: walk-through, then no Keep the best and no paywall")
    func unlockedNewPersonWithVideos() {
        var sim = Sim(stage: nil, photos: .notDetermined, unlock: .unlocked, videos: 3)
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tap(.continue)
        sim.send(.photosChanged(.full))
        sim.send(.photoRequestFinished)
        #expect(sim.s.screen == .walkthrough)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        sim.tap(.continue)
        sim.send(.slideFinished(.notifications))
        sim.tap(.skip)
        #expect(sim.s.stage == .done)
        #expect(sim.tracks.contains(.autoSkipped(.subscribe)))
        #expect(!sim.tracks.contains(.screenShown(.subscribe)))
        #expect(!sim.all.contains { if case .presentPaywall = $0 { true } else { false } })
    }

    @Test("Walk-through Continue with notifications already answered goes straight to Keep the best")
    func walkthroughContinueAnswered() {
        var sim = Sim(stage: .walkthrough, photos: .full, notifications: .allowed, videos: 3)
        sim.send(.slideFinished(.walkthrough))
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        sim.tap(.continue)
        #expect(sim.lastTracks.contains(.autoSkipped(.notifications)))
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.stage == .subscribe)
    }

    @Test("A late notification answer after a Photos drop is ignored")
    func lateNotificationAnswerAfterPhotosDrop() {
        var sim = Sim(stage: .notifications, photos: .full, notifications: .undecided)
        sim.send(.slideFinished(.notifications))
        sim.tap(.enableNotifications)
        sim.send(.photosChanged(.denied))
        #expect(sim.s.busy == nil)
        sim.send(.notificationRequestFinished)
        #expect(sim.last.isEmpty)
        #expect(sim.s.stage == .notifications)
        #expect(sim.s.screen == nil)
    }

    /// Counts calls; answers after `delay`.
    @MainActor
    private final class SlowCounter {
        var calls = 0
        var delay: Duration = .zero
        var value = 0
        /// When set, the Nth call answers `sequence[N]` (the last one repeats).
        var sequence: [Int]?
        /// The delay of every call after the first, when set.
        var laterDelay: Duration?
        func count() async -> Int {
            calls += 1
            let index = calls - 1
            let wait = index > 0 ? (laterDelay ?? delay) : delay
            if wait > .zero { try? await Task.sleep(for: wait) }
            if let sequence { return sequence[min(index, sequence.count - 1)] }
            return value
        }
    }

    private func countingStore(stage: String?, photos: PhotosAccess, counter: SlowCounter,
                               defaults: UserDefaults? = nil, sink: OnboardingAnalyticsSink? = nil,
                               timeout: Duration = OnboardingFlowStore.defaultVideoCountTimeout,
                               spinnerDelay: Duration = OnboardingFlowStore.defaultSpinnerDelay,
                               recount: Duration? = nil,
                               prefetch: (() -> Void)? = nil, restart: (() -> Void)? = nil,
                               adTutorial: @escaping () -> Void = {}) -> OnboardingFlowStore {
        let d = defaults ?? throwawayDefaults()
        if let stage { d.set(stage, forKey: OnboardingFlowStore.stageKey) }
        return OnboardingFlowStore(
            defaults: d, analytics: sink ?? NoOpOnboardingAnalytics(),
            inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { await counter.count() },
            presentPaywall: { _ in }, adTutorial: adTutorial, videoCountTimeout: timeout,
            spinnerDelay: spinnerDelay, recountDelay: recount, candidatesRestart: restart, candidatesPrefetch: prefetch)
    }

    // MARK: A first count of 0 is counted again (1.3.5)

    @Test("Recount: first 0 then 3 shows the walk-through; the second answer is used; one recount event")
    func recountZeroThenThree() async {
        let counter = SlowCounter()
        counter.sequence = [0, 3]
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink, recount: .milliseconds(80))
        #expect(await pollUntil(deadline: .seconds(3)) { store.state.screen == .walkthrough })
        #expect(store.state.videosFound == 3)
        #expect(counter.calls == 2)
        #expect(sink.events.contains(.walkthroughRecount(.threePlus)))
        #expect(!sink.events.contains(.walkthroughCountTimedOut))
        #expect(sink.events.contains(.walkthroughVideosFound(.threePlus)))
        let ms = sink.events.compactMap { e -> Int? in if case .walkthroughCountMs(let v) = e { return v } else { return nil } }
        #expect(ms.count == 1 && (ms.first ?? 999) < 70, "countMs is the first count's time, not the wait")
    }

    @Test("Recount: the candidate read is started again when the recount finds videos, and not otherwise")
    func recountRestartsTheCandidateRead() async {
        func run(_ values: [Int]) async -> Int {
            final class Box { var n = 0 }
            let box = Box()
            let counter = SlowCounter()
            counter.sequence = values
            let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, recount: .milliseconds(60),
                                      prefetch: {}, restart: { box.n += 1 })
            _ = await pollUntil(deadline: .seconds(2)) { store.state.videosFound != nil }
            try? await Task.sleep(nanoseconds: 200_000_000)
            return box.n
        }
        #expect(await run([0, 3]) == 1)
        #expect(await run([0, 0]) == 0)
        #expect(await run([4]) == 0)
    }

    @Test("Recount: an empty first candidate read (library not loaded yet) is replaced, so the walk-through gets the second read")
    func recountReplacesEmptyCandidates() async {
        final class Calls: @unchecked Sendable {
            private let lock = NSLock(); private var n = 0
            func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
        }
        let calls = Calls()
        let p = WalkthroughCandidatesPrefetch(fetch: {
            calls.next() == 1 ? [] : ["a", "b", "c"].map { WalkthroughPicker.Candidate(id: $0, isLocal: false) }
        })
        let counter = SlowCounter()
        counter.sequence = [0, 3]
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, recount: .milliseconds(60),
                                  prefetch: { p.start() }, restart: { p.restart() })
        #expect(await pollUntil(deadline: .seconds(3)) { store.state.videosFound == 3 })
        #expect(await p.take().map(\.id) == ["a", "b", "c"], "the stale empty read must not reach the walk-through")
    }

    @Test("Recount: with less than the recount wait left before the time-out, the 0 is delivered as before (no recount, no time-out event)")
    func noRecountWhenTooLittleTimeIsLeft() async {
        let counter = SlowCounter()
        counter.sequence = [0, 3]
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink,
                                  timeout: .milliseconds(300), recount: .milliseconds(500))
        #expect(await pollUntil(deadline: .seconds(1)) { store.state.videosFound == 0 })
        try? await Task.sleep(nanoseconds: 700_000_000)
        #expect(counter.calls == 1)
        #expect(store.state.videosFound == 0)
        #expect(!sink.events.contains(.walkthroughCountTimedOut))
        #expect(!sink.events.contains { if case .walkthroughRecount = $0 { true } else { false } })
    }

    @Test("Recount: first 0 then 0 skips the walk-through, after exactly two counts")
    func recountZeroThenZero() async {
        let counter = SlowCounter()
        counter.sequence = [0, 0]
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink, recount: .milliseconds(80))
        #expect(await pollUntil(deadline: .seconds(3)) { store.state.videosFound == 0 })
        #expect(store.state.screen != .walkthrough)
        #expect(counter.calls == 2)
        #expect(sink.events.contains(.walkthroughRecount(.zero)))
        #expect(sink.events.contains(.walkthroughVideosFound(.zero)))
    }

    @Test("Recount: a non-zero first count does not count again")
    func noRecountForNonZero() async {
        let counter = SlowCounter()
        counter.sequence = [2, 9]
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink, recount: .milliseconds(80))
        #expect(await pollUntil { store.state.videosFound == 2 })
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(counter.calls == 1)
        #expect(store.state.videosFound == 2)
        #expect(!sink.events.contains { if case .walkthroughRecount = $0 { true } else { false } })
    }

    @Test("Recount: the total time-out still holds (a slow second count is cut at the time-out)")
    func recountTimeoutStillHolds() async {
        let counter = SlowCounter()
        counter.sequence = [0, 9]
        counter.laterDelay = .milliseconds(900)
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink,
                                  timeout: .milliseconds(300), recount: .milliseconds(80))
        #expect(await pollUntil(deadline: .milliseconds(700)) { store.state.videosFound == 0 })
        #expect(sink.events.contains(.walkthroughCountTimedOut))
        try? await Task.sleep(nanoseconds: 900_000_000)
        #expect(store.state.videosFound == 0, "the late second answer is ignored")
    }

    @Test("The video count runs only when needed: finished 0 calls, new install 1, replay 1")
    func videoCountOnlyWhenNeeded() async {
        // Finished onboarding: no count at launch, after a paywall close, or a Photos change.
        let done = SlowCounter()
        let finished = countingStore(stage: "done", photos: .full, counter: done)
        finished.send(.paywallClosed)
        finished.send(.photosChanged(.limited))
        finished.send(.photosChanged(.full))
        try? await Task.sleep(for: Self.settle)
        #expect(done.calls == 0)
        // A fresh install that grants full access: one count.
        let fresh = SlowCounter()
        fresh.value = 4
        let new = countingStore(stage: nil, photos: .notDetermined, counter: fresh)
        #expect(fresh.calls == 0, "no count before the Photos answer")
        new.send(.photosChanged(.full))
        #expect(await pollUntil { new.state.screen == .walkthrough })
        new.send(.photosChanged(.limited))
        new.send(.photosChanged(.full))
        try? await Task.sleep(for: Self.settle)
        #expect(fresh.calls == 1)
        // Access granted outside the app: one count at launch.
        let outside = SlowCounter()
        _ = countingStore(stage: "photos", photos: .full, counter: outside)
        #expect(await pollUntil { outside.calls == 1 })
        // A replay of a finished person: one count.
        let replayCounter = SlowCounter()
        let replay = countingStore(stage: "done", photos: .full, counter: replayCounter)
        replay.startReplay()
        #expect(await pollUntil { replay.state.videosFound != nil })
        replay.send(.tapped(.continue, on: .welcome))
        try? await Task.sleep(for: Self.settle)
        #expect(replayCounter.calls == 1)
    }

    /// The wait that proves something does NOT happen: long enough that a
    /// wrong, late count would arrive inside it. Waits for something that
    /// DOES happen use `pollUntil`.
    private static let settle: Duration = .milliseconds(150)

    @Test("A replay counts the videos again, also after an earlier 0")
    func replayCountsAgain() async {
        let counter = SlowCounter()
        counter.value = 3
        let defaults = throwawayDefaults()
        defaults.set("done", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil, videosFound: 0),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { await counter.count() }, presentPaywall: { _ in }, adTutorial: {})
        store.startReplay()
        #expect(await pollUntil { store.state.videosFound == 3 })
        #expect(counter.calls == 1)
    }

    @Test("Under the UI-test shortcut a launch counts nothing, but a replay still counts")
    func shortcutReplayCounts() async {
        let counter = SlowCounter()
        counter.value = 3
        let store = OnboardingFlowStore(
            defaults: throwawayDefaults(), analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: true, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { await counter.count() }, presentPaywall: { _ in }, adTutorial: {})
        try? await Task.sleep(for: Self.settle)
        #expect(counter.calls == 0)
        store.startReplay()
        #expect(await pollUntil { store.state.videosFound == 3 })
        #expect(counter.calls == 1)
    }

    @Test("A count that never answers times out to 0: the walk-through is skipped, the late answer is ignored")
    func videoCountTimeout() async {
        let slow = SlowCounter()
        slow.value = 9
        slow.delay = .milliseconds(600)
        let store = countingStore(stage: "walkthrough", photos: .full, counter: slow, timeout: .milliseconds(60))
        #expect(store.state.screen == nil)
        #expect(await pollUntil(deadline: .milliseconds(500)) { store.state.videosFound == 0 })
        #expect(store.state.stage == .notifications, "the flow goes on")
        try? await Task.sleep(for: .milliseconds(800))
        #expect(store.state.videosFound == 0, "the late answer is ignored")
        #expect(slow.calls == 1)
        // A replay that waits on the sky is not stuck either.
        let replayCounter = SlowCounter()
        replayCounter.delay = .seconds(5)
        let replay = countingStore(stage: "done", photos: .full, counter: replayCounter, timeout: .milliseconds(60))
        replay.startReplay()
        for screen in [OnboardingScreen.welcome, .whatItDoes, .howItWorks] {
            replay.send(.slideFinished(screen))
            replay.send(.tapped(.continue, on: screen))
        }
        replay.send(.slideFinished(.allowAccess))
        replay.send(.tapped(.continue, on: .allowAccess))
        #expect(await pollUntil(deadline: .seconds(1)) { replay.state.screen == .notifications })
    }

    @Test("The count time-out defaults to 5 seconds and the spinner delay to 0.5 seconds")
    func countDefaults() {
        #expect(OnboardingFlowStore.defaultVideoCountTimeout == .seconds(5))
        #expect(OnboardingFlowStore.defaultSpinnerDelay == .milliseconds(500))
    }

    @Test("A timed-out count tracks countTimedOut, still tracks videosFound 0, and no countMs")
    func countTimeoutAnalytics() async {
        let slow = SlowCounter()
        slow.value = 9
        slow.delay = .milliseconds(600)
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: slow, sink: sink,
                                  timeout: .milliseconds(60))
        #expect(await pollUntil(deadline: .milliseconds(500)) { store.state.videosFound == 0 })
        #expect(sink.events.contains(.walkthroughCountTimedOut))
        #expect(sink.events.contains(.walkthroughVideosFound(.zero)))
        #expect(!sink.events.contains { if case .walkthroughCountMs = $0 { true } else { false } })
    }

    @Test("A count that arrives tracks countMs and no time-out")
    func countArrivesAnalytics() async {
        let counter = SlowCounter()
        counter.value = 3
        counter.delay = .milliseconds(30)
        let sink = RecordingSink()
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter, sink: sink)
        #expect(await pollUntil { store.state.screen == .walkthrough })
        #expect(!sink.events.contains(.walkthroughCountTimedOut))
        let ms = sink.events.compactMap { event -> Int? in
            if case .walkthroughCountMs(let v) = event { return v } else { return nil }
        }
        #expect(ms.count == 1)
        #expect((ms.first ?? -1) >= 25)
    }

    @Test("The spinner shows only after its delay and hides when the count arrives")
    func countSpinner() async {
        let counter = SlowCounter()
        counter.value = 3
        counter.delay = .milliseconds(1600)
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter,
                                  timeout: .seconds(10), spinnerDelay: .seconds(1))
        #expect(!store.isCountSpinnerVisible, "no spinner at the start")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!store.isCountSpinnerVisible, "no spinner before the delay")
        #expect(await pollUntil(deadline: .seconds(3)) { store.isCountSpinnerVisible },
                "the spinner shows after the delay")
        #expect(await pollUntil(deadline: .seconds(5)) { store.state.videosFound == 3 })
        #expect(await pollUntil(deadline: .seconds(3)) { !store.isCountSpinnerVisible },
                "the spinner hides after the count arrives (and its minimum time)")
    }

    @Test("A replay records neither countMs nor countTimedOut")
    func replayCountNoAnalytics() async {
        let counter = SlowCounter()
        counter.value = 3
        let sink = RecordingSink()
        let store = countingStore(stage: "done", photos: .full, counter: counter, sink: sink)
        store.startReplay()
        #expect(await pollUntil { store.state.videosFound == 3 })
        // And a replay whose count times out.
        let slow = SlowCounter()
        slow.delay = .seconds(2)
        let sink2 = RecordingSink()
        let store2 = countingStore(stage: "done", photos: .full, counter: slow, sink: sink2,
                                   timeout: .milliseconds(60))
        store2.startReplay()
        #expect(await pollUntil { store2.state.videosFound == 0 })
        for events in [sink.events, sink2.events] {
            #expect(!events.contains(.walkthroughCountTimedOut))
            #expect(!events.contains { if case .walkthroughCountMs = $0 { true } else { false } })
        }
    }

    @Test("A fast count never shows the spinner")
    func fastCountNoSpinner() async {
        let counter = SlowCounter()
        counter.value = 3
        let store = countingStore(stage: "walkthrough", photos: .full, counter: counter)
        #expect(await pollUntil { store.state.videosFound == 3 })
        try? await Task.sleep(for: .milliseconds(700))
        #expect(!store.isCountSpinnerVisible)
    }

    // MARK: Feed start gate and album prewarm

    private func gateStore(stage: String?, photos: PhotosAccess = .full, counter: SlowCounter? = nil,
                           defaults: UserDefaults? = nil, prewarm: @escaping () -> Void = {}) -> OnboardingFlowStore {
        let d = defaults ?? throwawayDefaults()
        if let stage { d.set(stage, forKey: OnboardingFlowStore.stageKey) }
        let c = counter ?? SlowCounter()
        return OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { await c.count() }, presentPaywall: { _ in }, adTutorial: {},
            albumPrewarm: prewarm)
    }

    @Test("feedMayStart per stage: closed at photos and walkthrough, open from notifications on")
    func feedMayStartTable() {
        func state(_ stage: OnboardingStage?, photos: PhotosAccess = .full,
                   replay: Bool = false, shortcut: Bool = false) -> OnboardingFlowState {
            var s = OnboardingFlowState(stage: stage, photos: photos, testShortcut: shortcut)
            s.isReplay = replay
            return s
        }
        #expect(!state(.photos).feedMayStart)
        #expect(!state(.walkthrough).feedMayStart)
        #expect(state(.notifications).feedMayStart)
        #expect(state(.subscribe).feedMayStart)
        #expect(state(.done).feedMayStart, "a finished person starts at once")
        #expect(state(nil).feedMayStart, "a person this build never started a flow for")
        #expect(state(.walkthrough, replay: true).feedMayStart, "a replay never stops the feed")
        #expect(state(.photos, shortcut: true).feedMayStart, "the UI-test shortcut")
        // Photos access is not part of the rule: a Limited to Full switch in
        // Settings mid-walk-through must not open the gate for a moment.
        #expect(!state(.walkthrough, photos: .limited).feedMayStart, "limited behaves like full: same rule")
        #expect(!state(.walkthrough, photos: .denied).feedMayStart)
        #expect(state(.notifications, photos: .limited).feedMayStart)
    }

    @Test("albumsMayPrewarm: only for a finished person, or one this build never started")
    func albumsMayPrewarmTable() {
        func state(_ stage: OnboardingStage?, shortcut: Bool = false) -> OnboardingFlowState {
            OnboardingFlowState(stage: stage, photos: .full, testShortcut: shortcut)
        }
        for stage in [OnboardingStage.photos, .walkthrough, .notifications, .subscribe] {
            #expect(!state(stage).albumsMayPrewarm, "\(stage)")
        }
        #expect(state(.done).albumsMayPrewarm)
        #expect(state(nil).albumsMayPrewarm)
        #expect(state(.photos, shortcut: true).albumsMayPrewarm)
    }

    @Test("The store gate at launch: closed at walkthrough, open at notifications, subscribe, done and nil")
    func storeGateAtLaunch() {
        #expect(!gateStore(stage: "walkthrough", counter: SlowCounter(), defaults: nil).feedGate.isOpen)
        #expect(gateStore(stage: "notifications").feedGate.isOpen, "a relaunch at notifications")
        #expect(gateStore(stage: "subscribe").feedGate.isOpen, "a relaunch at subscribe")
        #expect(gateStore(stage: "done").feedGate.isOpen)
        #expect(gateStore(stage: nil).feedGate.isOpen)
        #expect(!gateStore(stage: "walkthrough", photos: .limited).feedGate.isOpen, "limited behaves like full")
        #expect(!gateStore(stage: "walkthrough", photos: .denied).feedGate.isOpen)
    }

    @Test("A skipped walk-through (fewer than 3 videos) opens the gate at once")
    func gateOpensWhenWalkthroughSkipped() async {
        let counter = SlowCounter()
        counter.value = 1
        counter.delay = .milliseconds(400)
        let store = gateStore(stage: "walkthrough", counter: counter)
        #expect(store.state.stage == .walkthrough)
        #expect(!store.feedGate.isOpen, "closed while the count runs")
        try? await Task.sleep(for: .milliseconds(150))
        #expect(!store.feedGate.isOpen, "still closed before the count answers")
        #expect(await pollUntil { store.state.stage == .notifications })
        #expect(store.feedGate.isOpen, "open exactly when the stage reaches notifications")
    }

    @Test("A shown walk-through keeps the gate closed until its Continue")
    func gateOpensAfterWalkthroughContinue() async {
        let counter = SlowCounter()
        counter.value = 3
        let store = gateStore(stage: "walkthrough", counter: counter)
        #expect(await pollUntil { store.state.screen == .walkthrough })
        #expect(!store.feedGate.isOpen, "the walk-through has the phone to itself")
        store.send(.slideFinished(.walkthrough))
        store.send(.walkthrough(.started(firstFrameMs: 300)))
        store.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(!store.feedGate.isOpen)
        store.send(.tapped(.continue, on: .walkthrough))
        #expect(store.feedGate.isOpen, "Continue moves the stage to notifications")
    }

    @Test("An answered notification skip keeps the gate open and moves on to subscribe")
    func gateStaysOpenWhenNotificationsSkipped() async {
        let store = gateStore(stage: "notifications")
        #expect(store.feedGate.isOpen)
        store.send(.notificationsKnown(.allowed))
        #expect(store.state.stage == .subscribe)
        #expect(store.feedGate.isOpen)
    }

    @Test("A replay never closes the gate")
    func replayKeepsGateOpen() async {
        let store = gateStore(stage: "done")
        #expect(store.feedGate.isOpen)
        store.startReplay()
        #expect(store.feedGate.isOpen)
        #expect(await pollUntil { store.state.videosFound != nil })
        #expect(store.feedGate.isOpen)
    }

    @Test("The album list prewarms once, when the flow finishes, and not for an unfinished flow")
    func albumPrewarmAtFinish() async {
        var prewarms = 0
        let store = gateStore(stage: "subscribe", prewarm: { prewarms += 1 })
        #expect(prewarms == 0, "not at launch of an unfinished flow")
        store.send(.gateChanged(isHard: true))
        store.send(.tapped(.continue, on: .subscribe))
        store.send(.paywallClosed)
        #expect(store.state.stage == .done)
        #expect(prewarms == 1, "once, at the feed reveal")
    }

    @Test("An empty bin skips the resolver priming read only when the video deck primes it")
    func emptyBinSkip() {
        #expect(TrashService.skipsEmptyBinReads(deckPrimesResolver: true, binIsEmpty: true))
        #expect(!TrashService.skipsEmptyBinReads(deckPrimesResolver: true, binIsEmpty: false), "rows: unchanged")
        #expect(!TrashService.skipsEmptyBinReads(deckPrimesResolver: false, binIsEmpty: true), "photo feed still primes")
        #expect(!TrashService.skipsEmptyBinReads(deckPrimesResolver: false, binIsEmpty: false))
    }

    @Test("The candidate prefetch starts with the video count, only for full access at stage walkthrough")
    func candidatesPrefetchWithCount() async {
        func store(stage: String?, photos: PhotosAccess, _ starts: @escaping () -> Void) -> OnboardingFlowStore {
            let d = throwawayDefaults()
            if let stage { d.set(stage, forKey: OnboardingFlowStore.stageKey) }
            let c = SlowCounter()
            return OnboardingFlowStore(
                defaults: d, analytics: NoOpOnboardingAnalytics(),
                inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil),
                hold: FeedHold(), holdReleaseDelay: .zero,
                videoCounter: { await c.count() }, presentPaywall: { _ in }, adTutorial: {},
                candidatesPrefetch: starts)
        }
        var full = 0
        let a = store(stage: "walkthrough", photos: .full) { full += 1 }
        _ = a
        #expect(full == 1, "once, with the count, for full access")
        var limited = 0
        _ = store(stage: "walkthrough", photos: .limited) { limited += 1 }
        #expect(limited == 1, "limited behaves like full (1.3.8)")
        var denied = 0
        _ = store(stage: "walkthrough", photos: .denied) { denied += 1 }
        #expect(denied == 0, "never for denied")
        var notStarted = 0
        _ = store(stage: "notifications", photos: .full) { notStarted += 1 }
        _ = store(stage: "done", photos: .full) { notStarted += 1 }
        #expect(notStarted == 0, "no count, no prefetch")
    }

    @Test("A replay starts the candidate prefetch for full access only (the guard in requestVideoCount)")
    func replayPrefetchFullOnly() async {
        func replayStarts(photos: PhotosAccess) -> Int {
            var starts = 0
            let d = throwawayDefaults()
            d.set("done", forKey: OnboardingFlowStore.stageKey)
            let c = SlowCounter()
            let store = OnboardingFlowStore(
                defaults: d, analytics: NoOpOnboardingAnalytics(),
                inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil),
                hold: FeedHold(), holdReleaseDelay: .zero,
                videoCounter: { await c.count() }, presentPaywall: { _ in }, adTutorial: {},
                candidatesPrefetch: { starts += 1 })
            store.send(.replayRequested)
            return starts
        }
        // Fails when `if state.photos == .full` is removed from requestVideoCount():
        // a replay reaches that call with limited access too.
        #expect(replayStarts(photos: .full) == 1, "a full-access replay starts one prefetch")
        #expect(replayStarts(photos: .limited) == 1, "a limited-access replay starts one, like full (1.3.8)")
        #expect(replayStarts(photos: .denied) == 0, "a denied-access replay starts none")
    }

    @Test("A relaunch counts nothing twice: K1 steps, the end, F2, F7 and the ad event once per install")
    func relaunchNoDoubleCount() async {
        let defaults = throwawayDefaults()
        let firstSink = RecordingSink()
        var tutorials = 0
        let counter = SlowCounter()
        counter.value = 3
        let first = countingStore(stage: "walkthrough", photos: .full, counter: counter, defaults: defaults,
                                  sink: firstSink, adTutorial: { tutorials += 1 })
        #expect(await pollUntil { first.state.screen == .walkthrough })
        first.send(.walkthrough(.started(firstFrameMs: 300)))
        for step in WalkthroughStep.allCases where step != .end { first.send(.walkthrough(.stepReached(step))) }
        first.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        #expect(tutorials == 1)
        // A kill before Continue: the stage is still walkthrough.
        let secondSink = RecordingSink()
        let second = countingStore(stage: nil, photos: .full, counter: counter, defaults: defaults,
                                   sink: secondSink, adTutorial: { tutorials += 1 })
        #expect(await pollUntil { second.state.screen == .walkthrough })
        second.send(.walkthrough(.started(firstFrameMs: 250)))
        for step in WalkthroughStep.allCases where step != .end { second.send(.walkthrough(.stepReached(step))) }
        second.send(.walkthrough(.tapDuringPlay(.keep)))
        second.send(.walkthrough(.ended(secondsFromFirstFrame: 27)))
        #expect(tutorials == 1, "the ad event once per install")
        let again = secondSink.events.filter {
            switch $0 {
            case .walkthroughStep, .walkthroughStartMs, .walkthroughSecondsToEnd: return true
            default: return false
            }
        }
        #expect(again.isEmpty, "counted again: \(again)")
        #expect(secondSink.events.contains(.walkthroughTap(.keep)), "K2 counts per tap")
        #expect(second.state.walkthroughEnded, "the relaunched demo still ends and shows Continue")
    }

    // MARK: Helpers

    /// Records every analytics event the store sends.
    private final class RecordingSink: OnboardingAnalyticsSink {
        private(set) var events: [OnboardingAnalyticsEvent] = []
        func track(_ event: OnboardingAnalyticsEvent) { events.append(event) }
        private(set) var contexts: [OnboardingUsageContext] = []
        private(set) var versions: [String] = []
        func contextChanged(_ context: OnboardingUsageContext) { contexts.append(context) }
        func flowVersionDecided(_ version: String) { versions.append(version) }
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

    @Test("A privacy reset during a replay on welcome does not leave taps blocked")
    func replayPrivacyResetKeepsTapsWorking() async {
        // No stage (an install from before the onboarding): a privacy reset
        // starts the whole flow, on the same welcome screen.
        let defaults = throwawayDefaults()
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .unlocked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero, slideFallbackDelay: .milliseconds(100))
        store.startReplay()
        #expect(store.state.screen == .welcome)
        #expect(!store.state.isTransitioning)
        // welcome -> nil -> welcome inside one reducer step: same screen, transitioning.
        store.send(.photosChanged(.notDetermined))
        #expect(store.state.screen == .welcome)
        #expect(await pollUntil { !store.state.isTransitioning }, "the fallback must end the slide")
        store.send(.tapped(.continue, on: .welcome))
        #expect(store.state.screen == .whatItDoes, "a tap must move on")
    }

    // MARK: Hard paywall restart (1.3.3): never paid at a cold launch sees the onboarding again

    @Test("Hard restart: welcome to the money part, no Allow access screen with full Photos, ends on the onboarding-end paywall")
    func hardGateRestartWalk() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        #expect(sim.s.isReplay && sim.s.hardReplay)
        #expect(sim.s.screen == .welcome)
        #expect(sim.tracks.isEmpty, "nothing is counted at the launch: onboarding.replay counts when the end paywall shows")
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .whatItDoes)
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .howItWorks)
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen != .allowAccess, "Photos is already full: no Allow access screen")
        #expect(!sim.all.contains(.requestPhotoAccess))
        #expect(sim.s.screen == .notifications)   // 0 videos: the walk-through is skipped, as in a replay
        sim.tap(.enableNotifications)
        sim.send(.notificationRequestFinished)
        #expect(sim.s.screen == .subscribe)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.last.contains(.presentPaywall(.hardReplay)), "its own paywall source, not the Settings one and not the 1.2 onboardingEnd one")
        #expect(sim.persists.isEmpty, "a restart never writes the stage")
        sim.send(.paywallClosed)
        #expect(!sim.s.isReplay)
        // 1.3.12: `savingsDue` counts when the restart's paywall is due (here no estimate: skipped as notReady).
        #expect(sim.tracks == [.hardGateReplay, .savingsDue(.skipped(.notReady), replay: true)],
                "a hard restart never counts replayFinished or any onboarding screen key")
    }

    @Test("Hard restart: a payment found while it is up ends it on any screen")
    func hardGateRestartEndsOnPayment() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        sim.tapAndSettle(.continue)
        #expect(sim.s.screen == .whatItDoes)
        sim.send(.accessKnown(.unlocked))
        #expect(!sim.s.isReplay && !sim.s.hardReplay)
        #expect(sim.s.screen == nil)
        #expect(sim.tracks.isEmpty, "an ended restart that never reached the paywall counts nothing")
    }

    @Test("Hard restart: voided at once when a paid record appears or a verdict clears; refused for an unlocked person")
    func hardGateRestartVoidedAndGuard() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        sim.tapAndSettle(.continue)
        sim.send(.hardReplayVoided)
        #expect(!sim.s.isReplay && !sim.s.hardReplay && sim.s.screen == nil)
        sim.send(.hardReplayVoided)   // nothing running: no effect
        #expect(!sim.s.isReplay)
        var paid = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .unlocked)
        paid.send(.hardGateRestart)
        #expect(!paid.s.isReplay, "an unlocked person never gets the restart")
    }

    @Test("Hard restart with 3 or more videos shows the walk-through, as the first run does")
    func hardGateRestartShowsWalkthrough() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(5))
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        #expect(sim.s.screen == .walkthrough)
    }

    @Test("Hard restart is refused while the first run is still going, without full Photos, and under the UI-test shortcut")
    func hardGateRestartRefusals() {
        var midFlow = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        midFlow.send(.hardGateRestart)
        #expect(!midFlow.s.isReplay)
        var denied = Sim(stage: .done, photos: .denied, unlock: .locked)
        denied.send(.hardGateRestart)
        #expect(!denied.s.isReplay)
        var limited = Sim(stage: .done, photos: .limited, unlock: .locked)
        limited.send(.hardGateRestart)
        #expect(limited.s.isReplay, "limited restarts like full (1.3.8)")
        var shortcut = Sim(stage: .done, photos: .full, shortcut: true)
        shortcut.send(.hardGateRestart)
        #expect(!shortcut.s.isReplay)
    }

    @Test("Hard restart: only a person with no current plan replays (expired, retry, refunded, family ended and never paid are all `locked`); every active or unsettled state does not")
    func onlyHardGateReplays() {
        func replays(_ access: Access, settled: Bool = true) -> Bool {
            AccessGate.decide(access: access, factsSettled: settled) == .hardPaywall
        }
        let trial = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)
        let paid = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)
        #expect(replays(.locked))                                  // never paid, settled
        #expect(!replays(.legacy) && !replays(trial) && !replays(paid) && !replays(.lifetime))
        #expect(replays(.locked))                                  // lapsed: a plan that ended is no plan
        #expect(!replays(.locked, settled: false))                 // unsettled
        #expect(!replays(.unknown))
    }

    private func hardStore(stage: String?, photos: PhotosAccess = .full, verdict: Bool?) -> OnboardingFlowStore {
        let d = throwawayDefaults()
        if let stage { d.set(stage, forKey: OnboardingFlowStore.stageKey) }
        return OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: photos, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {},
            candidatesPrefetch: {}, neverPaidVerdict: verdict)
    }

    @Test("A cold launch with a never-paid verdict and stage done shows Welcome at the first frame, before the feed")
    func coldLaunchWithVerdictShowsWelcomeFirst() {
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let store = hardStore(stage: "done", verdict: true)
        #expect(store.state.screen == .welcome)
        #expect(store.state.isReplay && store.state.hardReplay)
        #expect(store.state.holdsFeed, "the feed stays held behind the onboarding")
        #expect(!store.restartForHardGate(), "already started in this process")
    }

    @Test("No verdict, no restart at launch; a verdict alone does not restart a person who is mid first run or without full Photos")
    func coldLaunchWithoutVerdict() {
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        #expect(hardStore(stage: "done", verdict: false).state.screen == nil)
        #expect(hardStore(stage: "notifications", verdict: true).state.isReplay == false)
        #expect(hardStore(stage: nil, verdict: true).state.isReplay == false, "a stage that was never saved is not done")
        #expect(hardStore(stage: "done", photos: .denied, verdict: true).state.isReplay == false)
        // The settled-gate restart also needs stage done at launch.
        let mid = hardStore(stage: "subscribe", verdict: false)
        #expect(!mid.restartForHardGate())
        let done = hardStore(stage: "done", verdict: false)
        #expect(done.restartForHardGate())
    }

    @Test("The launch verdict: saved verdict, or (DEBUG) -cloudfull-access=none; never from other access arguments")
    func verdictAtLaunch() {
        let d = throwawayDefaults()
        #expect(!Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: []))
        #expect(!Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: ["-cloudfull-access=lapsed"]))
        #expect(!Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: ["-cloudfull-access=legacy"]))
        #if DEBUG
        #expect(Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: ["-cloudfull-access=none"]))
        #endif
        d.set(true, forKey: Entitlements.neverPaidVerdictKey)
        #expect(Entitlements.neverPaidVerdictAtLaunch(defaults: d, arguments: []))
    }

    @Test("Hard restart: once per process, so a return from the background never repeats it")
    func hardGateRestartOncePerProcess() {
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let d = throwawayDefaults()
        d.set("done", forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {},
            candidatesPrefetch: {})
        #expect(store.restartForHardGate())
        #expect(store.state.isReplay && store.state.hardReplay)
        store.send(.videosCounted(0))
        #expect(!store.restartForHardGate(), "already running")
        // The replay ends (Photos dropped). A later gate change in the same process starts nothing.
        store.send(.photosChanged(.denied))
        #expect(!store.state.isReplay)
        store.send(.photosChanged(.full))
        #expect(!store.restartForHardGate(), "once per process: a return from the background never repeats it")
    }

    // MARK: "The money part" waits for the settled facts (1.3.3 binary rule)

    @Test("The money part: a clean look that settles FULL ends the wait at once; a hard gate is not ended by it; no wait, no effect")
    func moneyPartEndsWhenFactsSettleFull() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .unknown)
        sim.s.gateHard = false
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.s.busy == .facts)
        sim.send(.factsSettledFull)
        #expect(sim.s.busy == nil)
        #expect(sim.s.stage == .done)
        #expect(sim.tracks.contains(.moneyPartFailOpen), "unknown: counted as fail open")

        var known = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        known.s.gateHard = false
        known.send(.slideFinished(known.s.screen))
        known.tap(.continue)
        known.send(.factsSettledFull)
        #expect(known.s.stage == .done)
        #expect(!known.tracks.contains(.moneyPartFailOpen), "only an unknown person is counted as fail open")
        #expect(!sim.all.contains { if case .presentPaywall = $0 { true } else { false } })

        var hard = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        hard.s.gateHard = true
        hard.send(.slideFinished(hard.s.screen))
        hard.tap(.continue)
        hard.send(.factsSettledFull)                  // the hard path is unchanged
        #expect(hard.s.busy == .paywall)

        var idle = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        idle.send(.factsSettledFull)                  // nothing is waiting
        #expect(idle.s.stage == .subscribe)
    }

    @Test("The money part: facts not settled => spinner wait; HARD arrives => the paywall; timeout => the person stays FULL")
    func moneyPartWaitsForFacts() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.s.gateHard = false
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.s.busy == .facts)
        #expect(sim.last.contains(.waitForFacts))
        #expect(!sim.all.contains { if case .presentPaywall = $0 { true } else { false } })
        sim.send(.gateChanged(isHard: true))          // the facts settle: never paid
        #expect(sim.last.contains(.presentPaywall(.onboardingEnd)))
        #expect(sim.s.busy == .paywall)

        var slow = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        slow.s.gateHard = false
        slow.send(.slideFinished(slow.s.screen))
        slow.tap(.continue)
        #expect(slow.s.busy == .facts)
        slow.send(.factsWaitTimedOut)                 // still unknown after the wait: fail open
        #expect(slow.tracks.contains(.moneyPartFailOpen))
        #expect(slow.s.stage == .done)
        #expect(slow.s.busy == nil)
        #expect(!slow.all.contains { if case .presentPaywall = $0 { true } else { false } })

        var paid = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        paid.s.gateHard = false
        paid.send(.slideFinished(paid.s.screen))
        paid.tap(.continue)
        paid.send(.accessKnown(.unlocked))            // a payment shows up while waiting
        #expect(paid.s.stage == .done)
        paid.send(.factsWaitTimedOut)                 // a late timeout does nothing
        #expect(paid.s.stage == .done)
    }

    @Test("The money part: a settled HARD person gets the paywall at once, no wait")
    func moneyPartHardAtOnce() {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        sim.send(.slideFinished(sim.s.screen))
        sim.tap(.continue)
        #expect(sim.last.contains(.presentPaywall(.onboardingEnd)))
        #expect(!sim.all.contains(.waitForFacts))
    }

    @Test("The money part: the store runs the 10 s wait and lets the person in when it ends")
    func moneyPartStoreTimeout() async {
        let d = throwawayDefaults()
        d.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        var paywalls: [OnboardingPaywallEntry] = []
        let store = OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { paywalls.append($0) }, adTutorial: {}, candidatesPrefetch: {},
            factsWait: .milliseconds(100))
        store.send(.slideFinished(store.state.screen))
        store.send(.tapped(.continue, on: .subscribe))
        #expect(store.state.busy == .facts)
        #expect(await pollUntil { store.state.stage == .done }, "unknown after the wait: fail open")
        #expect(paywalls.isEmpty)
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
