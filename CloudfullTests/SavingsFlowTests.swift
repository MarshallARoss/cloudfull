//
//  SavingsFlowTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The numbers screen in the onboarding flow (1.3.12): where it sits, when it shows, when it is skipped, the start of
/// the estimate, the paywall with the band, and payer safety. The reducer tests are pure (no photo library, no
/// network, no StoreKit). The few store tests pass fake readers.
@Suite("SavingsFlowTests", .serialized)
@MainActor
struct SavingsFlowTests {

    // MARK: Harness

    /// A flow state plus a log of every effect the reducer returned.
    private struct Sim {
        var s: OnboardingFlowState
        var all: [OnboardingEffect] = []
        var last: [OnboardingEffect] = []

        init(stage: OnboardingStage?, photos: PhotosAccess = .full,
             notifications: NotificationAnswer? = .undecided,
             unlock: UnlockKnowledge = .locked, gateHard: Bool = true,
             shortcut: Bool = false, videos: Int? = 0) {
            s = OnboardingFlowState(stage: stage, photos: photos, notifications: notifications,
                                    unlock: unlock, testShortcut: shortcut, videosFound: videos)
            s.gateHard = gateHard
            send(.launched)
        }

        @discardableResult
        mutating func send(_ e: OnboardingEvent) -> [OnboardingEffect] {
            last = OnboardingFlow.reduce(&s, e)
            all += last
            return last
        }

        mutating func tap(_ b: OnboardingButton) {
            guard let screen = s.screen else { Issue.record("tap \(b) with no screen"); return }
            send(.tapped(b, on: screen))
        }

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
        var lastTracks: [OnboardingAnalyticsEvent] {
            last.compactMap { (e: OnboardingEffect) -> OnboardingAnalyticsEvent? in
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
        /// How many times the estimate was asked to start.
        var estimateStarts: Int { all.filter { $0 == .startSavingsEstimate }.count }
        var presentedPaywalls: [OnboardingEffect] {
            all.filter {
                switch $0 {
                case .presentPaywall, .presentSavingsPaywall: return true
                default: return false
                }
            }
        }
    }

    private static let offer = SavingsOffer(
        libraryGB: 85, photos: 44_801, videos: 3_412, fits: .gb200, smaller: .gb50, deleteGB: 40,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 36, yearlySaving: 24)

    /// True for every analytics event that belongs to the numbers screen.
    private static func isSavings(_ e: OnboardingAnalyticsEvent) -> Bool {
        switch e {
        case .savingsDue, .savingsStartSaving, .savingsYears, .savingsEstimateMs, .savingsEstimateTimedOut,
             .savingsEstimateFewSamples:
            return true
        case .screenShown(let screen), .screenLeft(let screen, _), .closedByUnlock(let screen), .autoSkipped(let screen):
            return screen == .savings
        default:
            return false
        }
    }

    /// A first-run person at "Keep the best" with a ready offer, the slide done.
    private func atSubscribe(decision: SavingsDecision? = .show(SavingsFlowTests.offer), gateHard: Bool = true) -> Sim {
        var sim = Sim(stage: .subscribe, photos: .full, unlock: .locked, gateHard: gateHard)
        if let decision { sim.send(.savingsDecided(decision)) }
        sim.send(.slideFinished(.subscribe))
        return sim
    }

    /// A first-run person on the numbers screen, the slide done.
    private func atSavings() -> Sim {
        var sim = atSubscribe()
        sim.tap(.continue)
        sim.send(.slideFinished(.savings))
        return sim
    }

    // MARK: Types

    @Test("The new screen is the eighth, after Keep the best; the raw values never change")
    func screenOrder() {
        #expect(OnboardingScreen.savings.order == 7)
        #expect(OnboardingScreen.savings.rawValue == "savings")
        #expect(OnboardingScreen.subscribe.order == 6)
        #expect(OnboardingScreen.allCases.count == 8)
        #expect(OnboardingButton.startSaving.rawValue == "startSaving")
        #expect(OnboardingScreen.allCases.map(\.rawValue).prefix(7)
                == ["welcome", "whatItDoes", "howItWorks", "allowAccess", "walkthrough", "notifications", "subscribe"])
    }

    // MARK: Flow (spec 10.1 a to l)

    @Test("(a) A hard gate and a ready offer: the numbers screen shows first, no paywall yet")
    func hardWithOfferShowsScreen() {
        var sim = atSubscribe()
        sim.tap(.continue)
        #expect(sim.s.screen == .savings)
        #expect(sim.s.busy == nil)
        #expect(sim.s.isTransitioning)
        #expect(sim.presentedPaywalls.isEmpty)
        #expect(sim.s.pendingPaywall == .onboardingEnd)
        #expect(sim.lastTracks == [.screenLeft(.subscribe, via: .continue),
                                   .savingsDue(.shown(Self.offer), replay: false),
                                   .screenShown(.savings)])
        #expect(sim.s.savingsOffer == Self.offer)
        #expect(sim.s.stage == .subscribe, "no new stage: a kill resumes on Keep the best")
    }

    @Test("(b) Start saving raises the paywall with the band; the screen stays under the cover")
    func startSavingRaisesPaywallWithBand() {
        var sim = atSavings()
        sim.tap(.startSaving)
        #expect(sim.last == [.track(.screenLeft(.savings, via: .startSaving)),
                             .track(.savingsStartSaving(years: 5, replay: false)),
                             .presentSavingsPaywall(entry: .onboardingEnd, band: Self.offer.savingText(years: 5))])
        #expect(sim.s.busy == .paywall)
        #expect(sim.s.screen == .savings)
        // A second tap while the paywall is up does nothing.
        sim.tap(.startSaving)
        #expect(sim.presentedPaywalls.count == 1)
        // The close of the paywall ends the flow.
        sim.send(.paywallClosed)
        #expect(sim.s.stage == .done)
        #expect(sim.s.screen == nil)
        #expect(sim.last.contains(.finished(replay: false)))
    }

    @Test("The price band has the amount of the numbers screen for 1, 5 and 10 years; 5 is the default")
    func bandIsTheHeadlineAmount() {
        for (years, amount) in [(1, Decimal(24)), (5, Decimal(120)), (10, Decimal(240))] {
            var sim = atSavings()
            #expect(sim.s.savingsYears == 5)
            if years != 5 { sim.send(.savingsYearsChanged(years)) }
            sim.tap(.startSaving)
            // `savingText(years:)` is what the headline of the numbers screen draws.
            #expect(Self.offer.savingText(years: years) == Self.offer.money(amount))
            #expect(sim.presentedPaywalls == [.presentSavingsPaywall(entry: .onboardingEnd,
                                                                     band: Self.offer.savingText(years: years))])
        }
    }

    @Test("(b) Start saving reports the selected years")
    func startSavingCountsSelectedYears() {
        var sim = atSavings()
        sim.send(.savingsYearsChanged(10))
        #expect(sim.lastTracks == [.savingsYears(10)])
        #expect(sim.s.savingsYears == 10)
        sim.tap(.startSaving)
        #expect(sim.lastTracks.contains(.savingsStartSaving(years: 10, replay: false)))
    }

    @Test("(c) A hard gate and no decision: the paywall at once, skipped as notReady, no band")
    func noDecisionSkipsAsNotReady() {
        var sim = atSubscribe(decision: nil)
        sim.tap(.continue)
        #expect(sim.s.screen == .subscribe)
        #expect(sim.s.busy == .paywall)
        #expect(sim.last == [.track(.screenLeft(.subscribe, via: .continue)),
                             .track(.savingsDue(.skipped(.notReady), replay: false)),
                             .presentPaywall(.onboardingEnd)])
    }

    @Test("(d) The facts are pending at the tap: the gate turns hard later and the numbers screen shows")
    func factsPendingThenHard() {
        var sim = atSubscribe(gateHard: false)
        sim.tap(.continue)
        #expect(sim.s.busy == .facts)
        #expect(sim.last.contains(.waitForFacts))
        #expect(sim.tracks.allSatisfy { !Self.isSavings($0) })
        sim.send(.gateChanged(isHard: true))
        #expect(sim.s.screen == .savings)
        #expect(sim.s.busy == nil)
        #expect(sim.lastTracks == [.savingsDue(.shown(Self.offer), replay: false), .screenShown(.savings)])
        #expect(sim.presentedPaywalls.isEmpty)
    }

    @Test("(d) The facts are pending and no decision exists when the gate turns hard: the paywall, skipped")
    func factsPendingThenHardNoDecision() {
        var sim = atSubscribe(decision: nil, gateHard: false)
        sim.tap(.continue)
        sim.send(.gateChanged(isHard: true))
        #expect(sim.s.screen == .subscribe)
        #expect(sim.last == [.track(.savingsDue(.skipped(.notReady), replay: false)), .presentPaywall(.onboardingEnd)])
        #expect(sim.s.busy == .paywall)
    }

    @Test("(e) Facts settle FULL or time out: the person goes in, the screen never shows, no savings key")
    func factsFullNeverShowsScreen() {
        for ending in [OnboardingEvent.factsSettledFull, .factsWaitTimedOut] {
            var sim = atSubscribe(gateHard: false)
            sim.tap(.continue)
            sim.send(ending)
            #expect(sim.s.screen == nil, "\(ending)")
            #expect(sim.s.stage == .done)
            #expect(sim.last.contains(.finished(replay: false)))
            #expect(sim.tracks.allSatisfy { !Self.isSavings($0) }, "\(ending)")
            #expect(sim.presentedPaywalls.isEmpty)
        }
    }

    @Test("(f) A settled unlock on the numbers screen closes it and finishes the flow")
    func unlockOnSavingsScreen() {
        var sim = atSavings()
        sim.send(.accessKnown(.unlocked))
        #expect(sim.lastTracks.contains(.closedByUnlock(.savings)))
        #expect(sim.s.screen == nil)
        #expect(sim.s.stage == .done)
        #expect(sim.last.contains(.finished(replay: false)))
    }

    @Test("(g) A settled unlock while the band paywall is up finishes the flow")
    func unlockWhileBandPaywallUp() {
        var sim = atSavings()
        sim.tap(.startSaving)
        #expect(sim.s.busy == .paywall)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.s.screen == nil)
        #expect(sim.s.busy == nil)
        #expect(sim.s.stage == .done)
        #expect(sim.last.contains(.finished(replay: false)))
    }

    @Test("(g) A settled unlock while the facts wait on the numbers screen finishes the flow")
    func unlockWhileFactsWaitOnSavings() {
        var sim = atSavings()
        sim.s.gateHard = false
        sim.tap(.startSaving)
        #expect(sim.s.busy == .facts)
        sim.send(.accessKnown(.unlocked))
        #expect(sim.s.screen == nil)
        #expect(sim.s.stage == .done)
    }

    @Test("(h) A hard replay shows the numbers screen and raises the paywall with the hardReplay entry, with replay keys")
    func hardReplayShowsScreen() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        sim.send(.savingsDecided(.show(Self.offer)))
        sim.tapAndSettle(.continue)   // welcome
        sim.tapAndSettle(.continue)   // what it does
        sim.tapAndSettle(.continue)   // how it works: Photos is already allowed
        #expect(sim.s.screen == .notifications)
        sim.tapAndSettle(.skip)
        #expect(sim.s.screen == .subscribe)
        sim.tap(.continue)
        #expect(sim.s.screen == .savings)
        #expect(sim.s.busy == nil)
        #expect(sim.lastTracks == [.hardGateReplay, .savingsDue(.shown(Self.offer), replay: true)])
        sim.send(.slideFinished(.savings))
        sim.tap(.startSaving)
        #expect(sim.last == [.track(.savingsStartSaving(years: 5, replay: true)),
                             .presentSavingsPaywall(entry: .hardReplay, band: Self.offer.savingText(years: 5))])
        #expect(sim.persists.isEmpty, "a restart never writes the stage")
        sim.send(.paywallClosed)
        #expect(!sim.s.isReplay)
        #expect(sim.tracks.filter(Self.isSavings) == [.savingsDue(.shown(Self.offer), replay: true),
                                                      .savingsStartSaving(years: 5, replay: true)],
                "a replay counts no generic onboarding.screen.savings key")
    }

    @Test("(h) A hard replay without a decision raises the plain hardReplay paywall, skipped")
    func hardReplayNoDecision() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tapAndSettle(.skip)
        sim.tap(.continue)
        #expect(sim.last == [.track(.hardGateReplay), .track(.savingsDue(.skipped(.notReady), replay: true)),
                             .presentPaywall(.hardReplay)])
    }

    @Test("(i) A Settings replay never shows the numbers screen and never raises a paywall")
    func settingsReplayNeverShowsScreen() {
        var sim = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .locked)
        sim.send(.replayRequested)
        sim.send(.savingsDecided(.show(Self.offer)))
        sim.s.screen = .subscribe
        sim.tap(.continue)
        #expect(sim.last.contains(.finished(replay: true)))
        #expect(sim.s.screen == nil)
        #expect(sim.tracks.allSatisfy { !Self.isSavings($0) })
        #expect(sim.presentedPaywalls.isEmpty)
    }

    @Test("(j) A kill on the numbers screen resumes on Keep the best, with no decision")
    func killOnSavingsResumesOnSubscribe() {
        let sim = atSavings()
        #expect(sim.s.stage == .subscribe)
        #expect(!sim.persists.contains(.done))
        let relaunch = Sim(stage: .subscribe, photos: .full, unlock: .locked)
        #expect(relaunch.s.screen == .subscribe)
        #expect(relaunch.s.savingsDecision == nil)
        #expect(relaunch.s.savingsYears == 5)
        #expect(relaunch.estimateStarts == 1, "the estimate starts again at the resume")
    }

    @Test("(k) Each skip reason gives exactly one skip event and the plain paywall")
    func eachSkipReason() {
        for reason in SavingsSkipReason.allCases {
            var sim = atSubscribe(decision: .skip(reason))
            sim.tap(.continue)
            let due = sim.tracks.filter { if case .savingsDue = $0 { true } else { false } }
            #expect(due == [.savingsDue(.skipped(reason), replay: false)], "\(reason)")
            #expect(sim.last.contains(.presentPaywall(.onboardingEnd)), "\(reason)")
            #expect(sim.s.screen == .subscribe, "\(reason)")
            #expect(sim.s.busy == .paywall)
            #expect(!sim.all.contains { if case .presentSavingsPaywall = $0 { true } else { false } })
        }
    }

    @Test("(l) The same year again, or a year that is not 1, 5 or 10, counts nothing")
    func yearChanges() {
        var sim = atSavings()
        let before = sim.all.count
        sim.send(.savingsYearsChanged(5))
        sim.send(.savingsYearsChanged(3))
        sim.send(.savingsYearsChanged(0))
        sim.send(.savingsYearsChanged(11))
        #expect(sim.all.count == before)
        #expect(sim.s.savingsYears == 5)
        sim.send(.savingsYearsChanged(1))
        #expect(sim.lastTracks == [.savingsYears(1)])
        sim.send(.savingsYearsChanged(1))
        #expect(sim.last.isEmpty)
        sim.send(.savingsYearsChanged(10))
        sim.send(.savingsYearsChanged(5))
        #expect(sim.tracks.filter { if case .savingsYears = $0 { true } else { false } }
                == [.savingsYears(1), .savingsYears(10), .savingsYears(5)])
    }

    @Test("A year change off the numbers screen sets the state but counts nothing")
    func yearChangeOffScreen() {
        var sim = atSubscribe()
        sim.send(.savingsYearsChanged(10))
        #expect(sim.s.savingsYears == 10)
        #expect(sim.last.isEmpty)
    }

    @Test("The first decision wins; a later one is dropped")
    func firstDecisionWins() {
        var sim = atSubscribe(decision: .skip(.underFifty))
        sim.send(.savingsDecided(.show(Self.offer)))
        #expect(sim.s.savingsDecision == .skip(.underFifty))
    }

    @Test("Start saving after the gate stopped being hard waits for the facts instead of raising the paywall")
    func startSavingWhenGateNotHard() {
        var sim = atSavings()
        sim.send(.gateChanged(isHard: false))
        sim.tap(.startSaving)
        #expect(sim.s.busy == .facts)
        #expect(sim.last.contains(.waitForFacts))
        #expect(sim.presentedPaywalls.isEmpty)
        sim.send(.factsSettledFull)
        #expect(sim.s.stage == .done)
    }

    @Test("S2: Start saving waited for the facts and the gate turns hard: the band paywall, with one count for the visit")
    func hardWhileFactsWaitOnSavingsRaisesBand() {
        var sim = atSavings()
        sim.send(.gateChanged(isHard: false))
        sim.tap(.startSaving)
        #expect(sim.s.busy == .facts)
        sim.send(.gateChanged(isHard: true))
        #expect(sim.s.busy == .paywall)
        #expect(sim.last.contains(.presentSavingsPaywall(entry: .onboardingEnd, band: Self.offer.savingText(years: 5))))
        #expect(!sim.last.contains(.presentPaywall(.onboardingEnd)), "not the plain paywall")
        // The numbers screen showed earlier and counted the visit then: the band paywall adds no second count.
        #expect(!sim.lastTracks.contains { if case .savingsDue = $0 { return true } else { return false } })
    }

    // MARK: Start of the estimate

    @Test("The estimate starts at the access grant, before the video count, on A and on B", arguments: [StartPath.a, .b])
    func startsAtGrant(path: StartPath) {
        var sim = Sim(stage: nil, photos: .notDetermined, videos: nil)
        #expect(sim.estimateStarts == 0)
        sim.send(.startPathKnown(path))
        sim.send(.photosChanged(.full))
        #expect(sim.s.videosFound == nil)
        #expect(sim.last == [.startSavingsEstimate, .persist(.walkthrough), .track(.postPhotosStarted)])
        sim.send(.videosCounted(5))
        sim.send(.walkthrough(.started(firstFrameMs: 300)))
        #expect(sim.estimateStarts == 1, "the later start points add nothing")
    }

    @Test("A first run that resumes with access on starts the estimate at launch, at every stage",
          arguments: [OnboardingStage.photos, .walkthrough, .notifications, .subscribe])
    func startsAtResume(stage: OnboardingStage) {
        let sim = Sim(stage: stage, photos: .full, videos: nil)
        #expect(sim.estimateStarts == 1)
        #expect(Sim(stage: stage, photos: .full, unlock: .unknown, videos: nil).estimateStarts == 1)
        #expect(Sim(stage: stage, photos: .full, unlock: .unlocked, videos: nil).estimateStarts == 0)
    }

    @Test("Limited access that becomes full starts the estimate at once, before the video count and in a hard replay")
    func limitedToFullStartsAtOnce() {
        var first = Sim(stage: nil, photos: .notDetermined, videos: nil)
        first.send(.photosChanged(.limited))
        #expect(first.s.savingsDecision == .skip(.noFullAccess))
        #expect(first.estimateStarts == 0)
        first.send(.photosChanged(.full))
        #expect(first.last.contains(.startSavingsEstimate))
        #expect(first.s.savingsDecision == nil)

        var replay = Sim(stage: .done, photos: .limited, unlock: .locked)
        replay.send(.hardGateRestart)
        replay.send(.videosCounted(0))
        for _ in 0..<3 { replay.tapAndSettle(.continue) }
        #expect(replay.s.savingsDecision == .skip(.noFullAccess))
        replay.send(.photosChanged(.full))
        #expect(replay.last == [.startSavingsEstimate])
    }

    @Test("The estimate starts when the walk-through is skipped because the library holds fewer than 3 videos")
    func startsAtAutoSkip() {
        let sim = Sim(stage: .walkthrough, photos: .full, videos: 0)
        #expect(sim.s.stage == .notifications)
        #expect(sim.estimateStarts == 1)
        #expect(sim.s.savingsEstimateStarted)
    }

    @Test("The estimate starts when the stage notifications is reached by Continue or Skip, and only once")
    func startsAtNotificationsStage() {
        var sim = Sim(stage: .walkthrough, photos: .full, videos: 5)
        sim.send(.walkthrough(.started(firstFrameMs: 300)))
        sim.send(.walkthrough(.ended(secondsFromFirstFrame: 26)))
        sim.send(.slideFinished(.walkthrough))
        sim.tap(.continue)
        #expect(sim.s.stage == .notifications)
        #expect(sim.estimateStarts == 1, "the first frame started it; the stage change adds nothing")
    }

    @Test("A hard replay starts the estimate at the restart, with Photos already allowed, and only once")
    func hardReplayStartsEstimate() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        #expect(sim.estimateStarts == 0)
        sim.send(.hardGateRestart)
        #expect(sim.last == [.startSavingsEstimate])
        sim.send(.videosCounted(0))
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        #expect(sim.estimateStarts == 1, "the Continue on How it works adds nothing")
    }

    @Test("A Settings replay, the UI-test shortcut and a settled unlock never start the estimate")
    func noEstimateWhereNotWanted() {
        var replay = Sim(stage: .done, photos: .full, notifications: .allowed, unlock: .locked, videos: 5)
        replay.send(.replayRequested)
        replay.send(.videosCounted(5))
        for _ in 0..<4 { replay.tapAndSettle(.continue) }   // welcome, what it does, how it works, allow access
        #expect(replay.s.screen == .walkthrough)
        replay.send(.walkthrough(.started(firstFrameMs: 300)))
        #expect(replay.estimateStarts == 0)
        #expect(!replay.s.savingsEstimateStarted)

        let shortcut = Sim(stage: .notifications, photos: .full, shortcut: true)
        #expect(shortcut.estimateStarts == 0)

        let paid = Sim(stage: .subscribe, photos: .full, unlock: .unlocked)
        #expect(paid.estimateStarts == 0)
        let paidNotifications = Sim(stage: .notifications, photos: .full, unlock: .unlocked)
        #expect(paidNotifications.estimateStarts == 0)
    }

    @Test("Limited access decides noFullAccess at once and reads nothing")
    func limitedDecidesNoFullAccess() {
        let sim = Sim(stage: .subscribe, photos: .limited)
        #expect(sim.s.savingsDecision == .skip(.noFullAccess))
        #expect(sim.estimateStarts == 0)
        var tap = sim
        tap.send(.slideFinished(.subscribe))
        tap.tap(.continue)
        #expect(tap.lastTracks.contains(.savingsDue(.skipped(.noFullAccess), replay: false)))
        #expect(tap.last.contains(.presentPaywall(.onboardingEnd)))
    }

    @Test("Limited access that becomes full clears the noFullAccess decision, and the estimate starts again")
    func limitedBecomesFull() {
        var sim = Sim(stage: .subscribe, photos: .limited)
        #expect(sim.s.savingsDecision == .skip(.noFullAccess))
        sim.send(.photosChanged(.full))
        #expect(sim.s.savingsDecision == nil)
        #expect(sim.estimateStarts == 1)
    }

    // MARK: Payer safety (release blocker)

    @Test("Every access kind that is not a settled never-paid person: the screen never shows, no band, no savings key")
    func payerSafetyPure() {
        let accesses: [(String, Access)] = [
            ("trial", .monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)),
            ("monthly", .monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)),
            ("grace", .monthly(expiresAt: nil, isTrial: false, willAutoRenew: false, inGracePeriod: true)),
            ("lifetime", .lifetime),
            ("legacy", .legacy),
            ("fork", .fork),
            ("unknown", .unknown),
        ]
        for (name, access) in accesses {
            // The state the view feeds the flow: the gate and the unlock knowledge, both from the access.
            let hard = AccessGate.decide(access: access, factsSettled: true) == .hardPaywall
            #expect(!hard, "\(name): the gate is not hard")
            // Case 1: a launch that resumes at Keep the best.
            var sim = Sim(stage: .subscribe, photos: .full, unlock: access.unlockKnowledge, gateHard: hard)
            sim.send(.savingsDecided(.show(Self.offer)))   // even a ready offer must not show
            sim.send(.slideFinished(sim.s.screen))
            if sim.s.screen == .subscribe {
                sim.tap(.continue)
                sim.send(.factsSettledFull)
            }
            sim.send(.accessKnown(access.unlockKnowledge))
            #expect(sim.s.screen != .savings, "\(name)")
            #expect(sim.s.busy != .paywall, "\(name)")
            #expect(sim.presentedPaywalls.isEmpty, "\(name)")
            #expect(sim.tracks.allSatisfy { !Self.isSavings($0) }, "\(name)")
            #expect(sim.s.stage == .done, "\(name)")
            // Case 2: the facts settle as unlocked while the numbers screen is up (a late entitlement).
            var late = atSavings()
            late.send(.accessKnown(access.unlockKnowledge))
            if access.unlockKnowledge == .unlocked {
                #expect(late.s.screen == nil, "\(name)")
                #expect(late.s.stage == .done, "\(name)")
            }
        }
    }

    @Test("A hard replay is voided by a payment on the numbers screen")
    func hardReplayVoidedOnSavings() {
        var sim = Sim(stage: .done, photos: .full, notifications: .undecided, unlock: .locked)
        sim.send(.hardGateRestart)
        sim.send(.videosCounted(0))
        sim.send(.savingsDecided(.show(Self.offer)))
        for _ in 0..<3 { sim.tapAndSettle(.continue) }
        sim.tapAndSettle(.skip)
        sim.tap(.continue)
        #expect(sim.s.screen == .savings)
        sim.send(.accessKnown(.unlocked))
        #expect(!sim.s.isReplay && !sim.s.hardReplay)
        #expect(sim.s.screen == nil)
    }

    // MARK: Store (fake readers: no photo library, no StoreKit)

    private func throwawayDefaults() -> UserDefaults {
        let name = "SavingsFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private final class RecordingSink: OnboardingAnalyticsSink {
        private(set) var events: [OnboardingAnalyticsEvent] = []
        func track(_ event: OnboardingAnalyticsEvent) { events.append(event) }
        func contextChanged(_ context: OnboardingUsageContext) {}
        func flowVersionDecided(_ version: String) {}
    }

    private final class Calls {
        var estimator = 0
        var paywalls: [OnboardingPaywallEntry] = []
        var bands: [(OnboardingPaywallEntry, String)] = []
    }

    private func price(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? -1 }

    private var table: ICloudPriceTable {
        let us = ICloudPriceEntry(currency: "USD", monthly: [.gb50: price("0.99"), .gb200: price("2.99"), .tb2: price("9.99"),
                                                              .tb6: price("29.99"), .tb12: price("59.99")])
        let jp = ICloudPriceEntry(currency: "JPY", monthly: [.gb50: price("150"), .gb200: price("450"), .tb2: price("1500"),
                                                              .tb6: price("4500"), .tb12: price("9000")])
        return ICloudPriceTable(source: "test", readOn: "test", fallback: us, storefronts: ["USA": us, "JPN": jp])
    }

    private func readyRun(_ gigabytes: Double, ms: Int = 1200) -> LibraryEstimateRun {
        LibraryEstimateRun(estimate: LibraryEstimate(photos: 44_801, videos: 3_412, bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB))),
                           failure: nil, milliseconds: ms)
    }

    private func store(photos: PhotosAccess = .full, calls: Calls = Calls(), sink: RecordingSink? = nil,
                       storefrontWait: Duration = .seconds(4), limit: Duration = .seconds(30),
                       unlock: UnlockKnowledge = .locked, recount: Duration? = nil,
                       factsWait: Duration = .seconds(10),
                       prices: ICloudPriceTable? = nil, productCurrency: (() -> String?)? = nil,
                       progress: ((LibraryEstimateProgress) -> Void)? = nil,
                       shared: NextPlanStore? = nil,
                       estimator: @escaping () async -> LibraryEstimateRun,
                       storefront: @escaping () async -> SavingsStorefrontRead = { SavingsStorefrontRead(countryCode: "USA") }) -> OnboardingFlowStore {
        let d = throwawayDefaults()
        d.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        // A default argument cannot call the main-actor initializer, so the sink is made here.
        let sink = sink ?? RecordingSink()
        return OnboardingFlowStore(
            defaults: d, analytics: sink,
            inputs: .init(photos: photos, unlock: unlock, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { calls.paywalls.append($0) }, adTutorial: {},
            recountDelay: recount,
            candidatesPrefetch: {},
            factsWait: factsWait,
            savingsEstimator: { read in calls.estimator += 1; progress?(read); return await estimator() },
            sharedEstimate: shared,
            savingsStorefront: storefront,
            savingsPrices: prices ?? table,
            savingsStorefrontWait: storefrontWait,
            savingsEstimateLimit: limit,
            savingsProductCurrency: productCurrency,
            presentSavingsPaywall: { calls.bands.append(($0, $1)) })
    }

    private func pollUntil(deadline: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: deadline)
        while clock.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return condition()
    }

    @Test("Store: a ready estimate and the storefront make the offer, in the storefront's currency")
    func storeDecidesShow() async {
        let sink = RecordingSink()
        let s = store(sink: sink, estimator: { self.readyRun(87) }, storefront: { SavingsStorefrontRead(countryCode: "jpn") })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        guard case .show(let offer)? = s.state.savingsDecision else {
            Issue.record("expected an offer, got \(String(describing: s.state.savingsDecision))")
            return
        }
        #expect(offer.libraryGB == 85)
        #expect(offer.currency == "JPY")
        #expect(offer.pricesKey == "JPN")
        #expect(sink.events.contains(.savingsEstimateMs(1200)))
        // The tap on Continue then shows the screen.
        s.send(.gateChanged(isHard: true))
        s.send(.slideFinished(.subscribe))
        s.send(.tapped(.continue, on: .subscribe))
        #expect(s.state.screen == .savings)
    }

    @Test("Store: an unknown storefront uses the default row, never a skip")
    func storeUnknownStorefrontUsesDefault() async {
        let s = store(estimator: { self.readyRun(87) }, storefront: { SavingsStorefrontRead(countryCode: "ZZZ") })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        if case .show(let offer)? = s.state.savingsDecision {
            #expect(offer.pricesKey == "default")
            #expect(offer.currency == "USD")
        } else {
            Issue.record("expected an offer")
        }
    }

    @Test("Store: a library of 50 GB or less is a skip, underFifty")
    func storeUnderFifty() async {
        let s = store(estimator: { self.readyRun(4) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsDecision == .skip(.underFifty))
    }

    @Test("Store: too few samples is notReady and counts fewSamples")
    func storeFewSamples() async {
        let sink = RecordingSink()
        let s = store(sink: sink, estimator: {
            LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 300)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(sink.events.contains(.savingsEstimateFewSamples))
        #expect(sink.events.contains(.savingsEstimateMs(300)))
    }

    private func timedOutCount(_ sink: RecordingSink) -> Int {
        sink.events.filter { $0 == .savingsEstimateTimedOut }.count
    }

    /// The person taps Continue on Keep the best with a hard gate.
    private func makePaywallDue(_ s: OnboardingFlowStore) {
        s.send(.gateChanged(isHard: true))
        s.send(.slideFinished(.subscribe))
        s.send(.tapped(.continue, on: .subscribe))
    }

    @Test("Store: an estimate that takes longer than the storefront limit still shows the numbers screen")
    func storeSlowEstimateStillShows() async {
        let sink = RecordingSink()
        let s = store(sink: sink, storefrontWait: .milliseconds(60), estimator: {
            try? await Task.sleep(for: .milliseconds(300))
            return self.readyRun(87)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        if case .show? = s.state.savingsDecision {} else { Issue.record("expected an offer") }
        makePaywallDue(s)
        #expect(s.state.screen == .savings)
        #expect(timedOutCount(sink) == 0)
    }

    @Test("Store: an estimate past the safety limit is notReady, counts timedOut once, and its late answer is dropped")
    func storeSafetyLimit() async {
        let sink = RecordingSink()
        let s = store(sink: sink, limit: .milliseconds(60), estimator: {
            try? await Task.sleep(for: .milliseconds(400))
            return self.readyRun(87)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(timedOutCount(sink) == 1)
        makePaywallDue(s)
        #expect(timedOutCount(sink) == 1, "the paywall adds no second count")
        try? await Task.sleep(for: .milliseconds(600))
        #expect(s.state.savingsDecision == .skip(.notReady), "the late answer changes nothing")
    }

    @Test("Store: a late answer after the paywall was due changes nothing, and timedOut is counted once")
    func storeLateAfterPaywallDue() async {
        final class Box { var started = false; var answered = false }
        let box = Box()
        let calls = Calls()
        let sink = RecordingSink()
        let s = store(calls: calls, sink: sink, limit: .milliseconds(500), estimator: {
            box.started = true
            // Ignores the cancel, as a slow PhotoKit call does.
            await withCheckedContinuation { done in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done.resume() }
            }
            box.answered = true
            return self.readyRun(87)
        })
        #expect(await pollUntil { box.started }, "a read that has not started is not started after the cancel")
        makePaywallDue(s)
        #expect(calls.paywalls == [.onboardingEnd])
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(timedOutCount(sink) == 1)
        #expect(await pollUntil { box.answered })
        try? await Task.sleep(for: .milliseconds(500))   // past the safety limit too
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(s.state.screen == .subscribe)
        #expect(calls.bands.isEmpty)
        #expect(timedOutCount(sink) == 1)
        let due = sink.events.filter { if case .savingsDue = $0 { true } else { false } }
        #expect(due == [.savingsDue(.skipped(.notReady), replay: false)])
    }

    @Test("Store: the reads stop when the paywall is due")
    func estimatorCancelledAtPaywall() async {
        final class Box { var cancelled = false }
        let box = Box()
        let s = store(estimator: {
            do { try await Task.sleep(for: .seconds(5)) } catch { box.cancelled = true }
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!box.cancelled)
        makePaywallDue(s)
        #expect(await pollUntil { box.cancelled })
    }

    @Test("Store: access that becomes known as unlocked stops the reads and counts nothing")
    func unlockStopsEstimate() async {
        final class Box { var cancelled = false }
        let box = Box()
        let sink = RecordingSink()
        let s = store(sink: sink, unlock: .unknown, estimator: {
            do { try await Task.sleep(for: .seconds(5)) } catch { box.cancelled = true }
            return self.readyRun(87)
        })
        try? await Task.sleep(for: .milliseconds(50))
        s.send(.accessKnown(.unlocked))
        #expect(await pollUntil { box.cancelled })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(s.state.savingsDecision == nil)
        #expect(!sink.events.contains { $0 == .savingsEstimateMs(1200) || $0 == .savingsEstimateTimedOut })
    }

    @Test("Store: while access is unknown the estimate facts wait; a payer gets none, a locked person gets them",
          arguments: [UnlockKnowledge.unlocked, .locked])
    func factsWaitForAccess(answer: UnlockKnowledge) async {
        let sink = RecordingSink()
        let s = store(sink: sink, unlock: .unknown, estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(!sink.events.contains(.savingsEstimateMs(1200)))
        s.send(.accessKnown(answer))
        #expect(sink.events.contains(.savingsEstimateMs(1200)) == (answer == .locked))
    }

    private func firstThenGood(_ first: LibraryEstimateRun) async {
        let calls = Calls()
        let sink = RecordingSink()
        let s = store(calls: calls, sink: sink, recount: .milliseconds(20), estimator: {
            calls.estimator == 1 ? first : self.readyRun(87)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(calls.estimator == 2)
        if case .show? = s.state.savingsDecision {} else { Issue.record("expected an offer") }
        #expect(!sink.events.contains(.savingsEstimateFewSamples))
    }

    @Test("Store: an empty first answer right after the grant is read once more")
    func emptyLibraryIsReadAgain() async {
        await firstThenGood(LibraryEstimateRun(estimate: LibraryEstimate(photos: 0, videos: 0, bytes: 0),
                                               failure: nil, milliseconds: 1))
    }

    @Test("Store: a first answer with no photos but some videos is read once more")
    func noPhotosIsReadAgain() async {
        await firstThenGood(LibraryEstimateRun(estimate: LibraryEstimate(photos: 0, videos: 3_412, bytes: 4_000_000_000),
                                               failure: nil, milliseconds: 1))
    }

    @Test("Store: a first answer with too few samples is read once more")
    func fewSamplesIsReadAgain() async {
        await firstThenGood(LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 1))
    }

    @Test("Store: too few samples twice stops after the second read")
    func permanentFewSamplesReadsTwice() async {
        let calls = Calls()
        let sink = RecordingSink()
        let s = store(calls: calls, sink: sink, recount: .milliseconds(20), estimator: {
            LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 300)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(calls.estimator == 2)
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(sink.events.filter { $0 == .savingsEstimateFewSamples }.count == 1)
    }

    @Test("Store: a run cancelled during the wait for the second read counts no time and no fewSamples")
    func cancelledDuringSecondReadWait() async {
        let calls = Calls()
        let sink = RecordingSink()
        let s = store(calls: calls, sink: sink, recount: .seconds(5), estimator: {
            LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 300)
        })
        #expect(await pollUntil { calls.estimator == 1 })
        try? await Task.sleep(for: .milliseconds(50))
        makePaywallDue(s)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(calls.estimator == 1)
        #expect(!sink.events.contains(.savingsEstimateMs(300)))
        #expect(!sink.events.contains(.savingsEstimateFewSamples))
        #expect(timedOutCount(sink) == 1)
    }

    @Test("Store: a flow that ends with no paywall stops the reads and counts no timedOut")
    func finishStopsEstimate() async {
        final class Box { var started = false; var cancelled = false }
        let box = Box()
        let sink = RecordingSink()
        let s = store(sink: sink, limit: .milliseconds(400), estimator: {
            box.started = true
            do { try await Task.sleep(for: .seconds(5)) } catch { box.cancelled = true }
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        #expect(await pollUntil { box.started })
        s.send(.slideFinished(.subscribe))
        s.send(.tapped(.continue, on: .subscribe))
        s.send(.factsSettledFull)
        #expect(s.state.stage == .done)
        #expect(await pollUntil(deadline: .milliseconds(300)) { box.cancelled }, "cancelled by the finish, before the limit")
        try? await Task.sleep(for: .milliseconds(500))
        #expect(timedOutCount(sink) == 0)
        #expect(s.state.savingsDecision == nil)
    }

    @Test("Store: a ready estimate with a slow storefront read still shows at the limit, with the default row")
    func storeSlowStorefront() async {
        let s = store(storefrontWait: .milliseconds(80), estimator: { self.readyRun(87) }, storefront: {
            try? await Task.sleep(for: .milliseconds(500))
            return SavingsStorefrontRead(countryCode: "JPN")
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        if case .show(let offer)? = s.state.savingsDecision {
            #expect(offer.pricesKey == "default")
        } else {
            Issue.record("expected an offer at the limit, got \(String(describing: s.state.savingsDecision))")
        }
    }

    @Test("Store: Limited access reads nothing")
    func storeLimitedReadsNothing() async {
        let calls = Calls()
        let s = store(photos: .limited, calls: calls, estimator: { self.readyRun(87) })
        #expect(s.state.savingsDecision == .skip(.noFullAccess))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(calls.estimator == 0)
    }

    @Test("Store: Start saving raises the paywall through the band closure with the entry and the band text")
    func storeStartSaving() async {
        let calls = Calls()
        let s = store(calls: calls, estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        s.send(.gateChanged(isHard: true))
        s.send(.slideFinished(.subscribe))
        s.send(.tapped(.continue, on: .subscribe))
        s.send(.slideFinished(.savings))
        #expect(calls.paywalls.isEmpty)
        s.send(.tapped(.startSaving, on: .savings))
        #expect(calls.paywalls.isEmpty, "the band closure raises the paywall, not the plain one")
        #expect(calls.bands.count == 1)
        #expect(calls.bands.first?.0 == .onboardingEnd)
        if case .show(let offer)? = s.state.savingsDecision { #expect(calls.bands.first?.1 == offer.savingText(years: 5)) }
        #expect(s.state.busy == .paywall)
    }

    @Test("Store: an old facts timer does not end a later wait early")
    func oldFactsTimerIgnored() async {
        let clock = ContinuousClock()
        let s = store(factsWait: .seconds(1), estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        s.send(.slideFinished(.subscribe))
        let start = clock.now
        s.send(.tapped(.continue, on: .subscribe))         // wait 1 starts (timer 1 ends at 1000 ms)
        #expect(s.state.busy == .facts)
        try? await Task.sleep(for: .milliseconds(100))
        s.send(.gateChanged(isHard: true))                 // the numbers screen shows
        #expect(s.state.screen == .savings)
        s.send(.slideFinished(.savings))
        s.send(.gateChanged(isHard: false))
        try? await Task.sleep(for: .milliseconds(100))
        s.send(.tapped(.startSaving, on: .savings))        // wait 2 starts (timer 2 ends at about 1200 ms)
        #expect(s.state.busy == .facts)
        // Wait on the clock, not by a sum of sleeps: check at 1060 ms after wait 1 began.
        // Timer 1 has fired (1000 ms) and timer 2 has not (about 1200 ms). Without the token, wait 1's timer ends wait 2.
        try? await Task.sleep(until: start + .milliseconds(1060), clock: clock)
        #expect(s.state.busy == .facts, "the old timer must not end the new wait")
        #expect(s.state.stage != .done)
        #expect(await pollUntil { s.state.stage == .done }, "the new timer still fails open")
    }

    @Test("Store: the estimator is cancelled at the safety limit")
    func estimatorCancelledAtLimit() async {
        final class Box { var cancelled = false }
        let box = Box()
        let s = store(limit: .milliseconds(60), estimator: {
            do { try await Task.sleep(for: .seconds(5)) } catch { box.cancelled = true }
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsDecision == .skip(.notReady))
        #expect(await pollUntil { box.cancelled }, "the reads must stop at the limit")
    }

    @Test("Store: the product currency is read again at decision time (Bulgaria: products load late, the store charges euro)")
    func productCurrencyReadAtDecision() async {
        let us = ICloudPriceEntry(currency: "USD", monthly: [.gb50: price("0.99"), .gb200: price("2.99"), .tb2: price("9.99"),
                                                              .tb6: price("29.99"), .tb12: price("59.99")])
        let bgn = ICloudPriceEntry(currency: "BGN", monthly: [.gb50: price("1.99"), .gb200: price("5.99"), .tb2: price("19.99"),
                                                               .tb6: price("59.99"), .tb12: price("119.99")])
        let eur = ICloudPriceEntry(currency: "EUR", monthly: [.gb50: price("0.99"), .gb200: price("2.99"), .tb2: price("9.99"),
                                                               .tb6: price("29.99"), .tb12: price("59.99")])
        let prices = ICloudPriceTable(source: "test", readOn: "test", fallback: us, storefronts: ["USA": us, "BGR": bgn, "DEU": eur])
        var loaded = false
        // The storefront read has no currency (the products were not loaded then); at decision time they are.
        let s = store(prices: prices, productCurrency: { loaded ? "EUR" : nil }, estimator: {
            try? await Task.sleep(for: .milliseconds(150))
            return self.readyRun(87)
        }, storefront: { SavingsStorefrontRead(countryCode: "BGR", productCurrency: nil) })
        loaded = true
        #expect(await pollUntil { s.state.savingsDecision != nil })
        if case .show(let offer)? = s.state.savingsDecision {
            #expect(offer.currency == "EUR")
            #expect(offer.pricesKey == ICloudPriceTable.euroKey)
        } else {
            Issue.record("expected an offer, got \(String(describing: s.state.savingsDecision))")
        }
    }

    @Test("A damaged or missing price file (readOn empty) shows only to a US storefront, and skips notReady for any other")
    func damagedPriceFile() {
        let us = ICloudPriceEntry(currency: "USD", monthly: [.gb50: price("0.99"), .gb200: price("2.99"), .tb2: price("9.99"),
                                                              .tb6: price("29.99"), .tb12: price("59.99")])
        let damaged = ICloudPriceTable(source: "", readOn: "", fallback: us, storefronts: [:])
        let run = readyRun(87)
        #expect(SavingsDecision.make(run: run, storefront: SavingsStorefrontRead(countryCode: "JPN"), table: damaged) == .skip(.notReady))
        #expect(SavingsDecision.make(run: run, storefront: nil, table: damaged) == .skip(.notReady))
        if case .show = SavingsDecision.make(run: run, storefront: SavingsStorefrontRead(countryCode: "USA"), table: damaged) {} else {
            Issue.record("a US storefront still shows the built-in US prices")
        }
        // A good table is not affected.
        if case .show = SavingsDecision.make(run: run, storefront: SavingsStorefrontRead(countryCode: "JPN"), table: table) {} else {
            Issue.record("a good table shows")
        }
    }

    @Test("Store: Photos going Limited and back to Full after an offer was made runs no second estimate")
    func storeEstimatesOnce() async {
        let calls = Calls()
        let s = store(calls: calls, estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        s.send(.photosChanged(.limited))
        s.send(.photosChanged(.full))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(calls.estimator == 1)
        if case .show? = s.state.savingsDecision {} else { Issue.record("the offer must stay") }
    }

    @Test("Store: a paywall due before the end of the run shows the numbers screen from what is read so far")
    func storeEarlyAnswer() async {
        final class Box { var cancelled = false }
        let box = Box()
        let sink = RecordingSink()
        let early = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: 87 * ICloudTier.bytesPerGB)
        let s = store(sink: sink, progress: { $0.publish(early) }, estimator: {
            do { try await Task.sleep(for: .seconds(5)) } catch { box.cancelled = true }
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        try? await Task.sleep(for: .milliseconds(100))   // the storefront read
        #expect(s.state.savingsDecision == nil, "no decision before it is needed")
        makePaywallDue(s)
        #expect(s.state.screen == .savings)
        #expect(s.state.savingsOffer?.libraryGB == 85)
        #expect(timedOutCount(sink) == 0)
        #expect(await pollUntil { box.cancelled })
    }

    @Test("Store: at the safety limit what is read so far is the answer")
    func storeEarlyAnswerAtLimit() async {
        let sink = RecordingSink()
        let early = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: 87 * ICloudTier.bytesPerGB)
        let s = store(sink: sink, limit: .milliseconds(150), progress: { $0.publish(early) }, estimator: {
            try? await Task.sleep(for: .seconds(5))
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsOffer?.libraryGB == 85)
        #expect(timedOutCount(sink) == 0)
    }

    @Test("Store: an early answer is shown but not kept, so the bin makes its own full run")
    func storeEarlyAnswerIsNotShared() async {
        var runs = 0
        let plan = NextPlanStore(defaults: throwawayDefaults(), estimator: { _ in runs += 1; return self.readyRun(300) },
                                 isFullAccess: { true })
        let early = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: 87 * ICloudTier.bytesPerGB)
        let s = store(limit: .milliseconds(150), progress: { $0.publish(early) }, shared: plan, estimator: {
            try? await Task.sleep(for: .seconds(5))
            return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0)
        })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(s.state.savingsOffer?.libraryGB == 85)
        #expect(plan.estimate == nil)
        plan.startEstimate()
        #expect(await pollUntil { plan.estimate == 300 * ICloudTier.bytesPerGB })
        #expect(runs == 1)
    }

    @Test("Store: the bin and the numbers screen share one run, minus what was emptied, with the counts taken again")
    func storeSharesTheBinRun() async {
        var runs = 0
        let plan = NextPlanStore(defaults: throwawayDefaults(), estimator: { _ in
            runs += 1
            try? await Task.sleep(for: .milliseconds(100))
            return self.readyRun(300)
        }, counter: { (photos: 100, videos: 7) }, isFullAccess: { true })
        plan.startEstimate()
        plan.binWasEmptied(freed: 100 * ICloudTier.bytesPerGB)     // the run is still on its way
        let calls = Calls()
        let s = store(calls: calls, shared: plan, estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(runs == 1)
        #expect(calls.estimator == 0, "no second run")
        #expect(s.state.savingsOffer?.libraryGB == 200)
        #expect(s.state.savingsOffer?.photos == 100)
        #expect(s.state.savingsOffer?.videos == 7)
        #expect(plan.estimate == 200 * ICloudTier.bytesPerGB)
    }

    @Test("Store: with no bin run, the store reads once and the bin then shows the same library")
    func storeOwnRunIsShared() async {
        var runs = 0
        let plan = NextPlanStore(defaults: throwawayDefaults(), estimator: { _ in runs += 1; return self.readyRun(300) },
                                 isFullAccess: { true })
        let calls = Calls()
        let s = store(calls: calls, shared: plan, estimator: { self.readyRun(87) })
        #expect(await pollUntil { s.state.savingsDecision != nil })
        #expect(calls.estimator == 1)
        plan.startEstimate()
        #expect(runs == 0)
        #expect(plan.estimate == 87 * ICloudTier.bytesPerGB)
    }
}
