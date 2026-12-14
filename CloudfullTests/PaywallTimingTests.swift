//
//  PaywallTimingTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The paywall time keys: `paywall.seconds.*`, `paywall.leftApp`, `paywall.returnedTo`,
/// `paywall.link.tryAgain`, `purchase.lifetime.fromMonthly`, `purchase.lifetime.fromTrial`, `paywall.upgradePrompt.cancelTapped`.
/// Each test builds its own `Usage` on throwaway defaults, and passes the clock in with `at:`.
@Suite("PaywallTimingTests", .serialized)
@MainActor
struct PaywallTimingTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeUsage() -> Usage {
        let name = "PaywallTimingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return Usage(defaults: defaults)
    }

    @Test("A user close adds the whole seconds to paywall.seconds.dismissed")
    func dismissedSeconds() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(7.9))
        #expect(usage.current.counts["paywall.seconds.dismissed"] == 7)
        #expect(usage.current.counts["paywall.timedClose.dismissed"] == 1)
        #expect(usage.current.counts["paywall.seconds.purchased"] == nil)
    }

    @Test("A visit that ends in an unlock adds the seconds to paywall.seconds.purchased")
    func purchasedSeconds() {
        let usage = makeUsage()
        usage.paywallShown(.share, at: t0)
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(12))
        #expect(usage.current.counts["paywall.seconds.purchased"] == 12)
        #expect(usage.current.counts["paywall.timedClose.purchased"] == 1)
        #expect(usage.current.counts["paywall.seconds.dismissed"] == nil)
    }

    @Test("A visit by someone already unlocked, and a lost-photo-access close, count no seconds")
    func untimedVisits() {
        let usage = makeUsage()
        usage.paywallShown(.settings, alreadyUnlocked: true, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(30))
        #expect(usage.current.counts["paywall.seconds.dismissed"] == nil)
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.lost, at: t0.addingTimeInterval(30))
        #expect(usage.current.counts["paywall.seconds.dismissed"] == nil)
        #expect(usage.current.counts["paywall.seconds.purchased"] == nil)
    }

    @Test("A close caused by a restore counts under restored, not purchased")
    func restoredSeconds() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.restored, at: t0.addingTimeInterval(9))
        #expect(usage.current.counts["paywall.seconds.restored"] == 9)
        #expect(usage.current.counts["paywall.timedClose.restored"] == 1)
        #expect(usage.current.counts["paywall.seconds.purchased"] == nil)
        #expect(usage.current.counts["paywall.timedClose.purchased"] == nil)
    }

    @Test("Untimed visits and the lost outcome write no timedClose")
    func untimedNoTimedClose() {
        let usage = makeUsage()
        usage.paywallShown(.settings, alreadyUnlocked: true, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(5))
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.lost, at: t0.addingTimeInterval(5))
        #expect(!usage.current.counts.keys.contains { $0.hasPrefix("paywall.timedClose.") })
    }

    @Test("Leaving within 5 s of a link tap counts viaLink keys instead of the plain leftApp keys")
    func leftViaLink() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeavingViaLink(.terms, at: t0.addingTimeInterval(6))
        usage.paywallLeftApp(at: t0.addingTimeInterval(7))
        #expect(usage.current.counts["paywall.leftApp.viaLink.terms"] == 1)
        #expect(usage.current.counts["paywall.seconds.leftApp.viaLink"] == 7)
        #expect(usage.current.counts["paywall.timedClose.viaLink"] == 1)
        #expect(usage.current.counts["paywall.leftApp"] == nil)
        #expect(usage.current.counts["paywall.seconds.leftApp"] == nil)
        #expect(usage.current.counts["paywall.timedClose.leftApp"] == nil)
        usage.beginSession(cold: false)
        #expect(usage.current.counts["paywall.returnedTo"] == 1)   // the return logic is unchanged
    }

    @Test("A link tap older than 5 s does not count as leaving via a link")
    func staleLinkMarker() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeavingViaLink(.privacy, at: t0.addingTimeInterval(1))
        usage.paywallLeftApp(at: t0.addingTimeInterval(20))
        #expect(usage.current.counts["paywall.leftApp"] == 1)
        #expect(usage.current.counts["paywall.leftApp.viaLink.privacy"] == nil)
    }

    @Test("A close while the app is away counts no seconds, no timedClose, and no later return")
    func closeWhileInBackground() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(3))
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(100))   // e.g. an Ask to Buy approval while away
        #expect(usage.current.counts["paywall.seconds.purchased"] == nil)
        #expect(usage.current.counts["paywall.timedClose.purchased"] == nil)
        usage.beginSession(cold: false)
        #expect(usage.current.counts["paywall.returnedTo"] == nil)
    }

    @Test("Leaving the app counts paywall.leftApp and its seconds in the ending session, and a second close adds nothing")
    func leftApp() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(5))
        #expect(usage.current.counts["paywall.leftApp"] == 1)
        #expect(usage.current.counts["paywall.seconds.leftApp"] == 5)
        #expect(usage.current.counts["paywall.timedClose.leftApp"] == 1)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(500))   // closed while away: no clock
        #expect(usage.current.counts["paywall.seconds.dismissed"] == nil)
    }

    @Test("Coming back to a paywall still up counts paywall.returnedTo and starts a new clock")
    func returnedTo() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(5))
        usage.beginSession(cold: false)   // the next foreground
        #expect(usage.current.counts["paywall.returnedTo"] == 1)
        #expect(usage.current.counts["paywall.seconds.leftApp"] == nil)   // the new session starts clean
        usage.paywallClosed(.dismissed, at: Date().addingTimeInterval(4.5))
        let seconds = usage.current.counts["paywall.seconds.dismissed"] ?? -1
        #expect(seconds >= 4 && seconds <= 5)   // a fresh clock, not the first visit's
    }

    @Test("A foreground with no paywall up counts no return")
    func noReturnWithoutPaywall() {
        let usage = makeUsage()
        usage.paywallLeftApp(at: t0)
        usage.beginSession(cold: false)
        #expect(usage.current.counts["paywall.returnedTo"] == nil)
    }

    @Test("The Try again button counts paywall.link.tryAgain")
    func tryAgainKey() {
        let usage = makeUsage()
        usage.paywallLink(.tryAgain)
        #expect(usage.current.counts["paywall.link.tryAgain"] == 1)
    }

    @Test("The lifetime-from-monthly and cancel-tapped keys count")
    func fromMonthlyAndCancelTapped() {
        let usage = makeUsage()
        usage.lifetimeFromMonthly()
        usage.lifetimeFromTrial()
        usage.upgradePromptCancelTapped()
        #expect(usage.current.counts["purchase.lifetime.fromMonthly"] == 1)
        #expect(usage.current.counts["purchase.lifetime.fromTrial"] == 1)
        #expect(usage.current.counts["paywall.upgradePrompt.cancelTapped"] == 1)
    }

    @Test("closeOutcome: the pure choice")
    func closeOutcomeChoice() {
        #expect(Entitlements.closeOutcome(restored: true, purchased: true, unlocked: true) == .restored)
        #expect(Entitlements.closeOutcome(restored: false, purchased: true, unlocked: true) == .purchased)
        #expect(Entitlements.closeOutcome(restored: false, purchased: false, unlocked: true) == .unlockedElsewhere)
        #expect(Entitlements.closeOutcome(restored: false, purchased: true, unlocked: false) == .lost)
    }

    @Test("unlockedElsewhere adds seconds and a timedClose under its own keys")
    func unlockedElsewhereKeys() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.unlockedElsewhere, at: t0.addingTimeInterval(11))
        #expect(usage.current.counts["paywall.seconds.unlockedElsewhere"] == 11)
        #expect(usage.current.counts["paywall.timedClose.unlockedElsewhere"] == 1)
        #expect(usage.current.counts["paywall.seconds.purchased"] == nil)
    }

    @Test("A clock moved back counts 0 seconds, never negative")
    func clockMovedBack() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(-30))
        #expect(usage.current.counts["paywall.seconds.dismissed"] == 0)
        usage.paywallShown(.keep, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(-30))
        #expect(usage.current.counts["paywall.seconds.leftApp"] == 0)
    }

    @Test("A second paywallShown while the clock runs keeps the first start")
    func reshownKeepsClock() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallShown(.keep, at: t0.addingTimeInterval(10))
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(25))
        #expect(usage.current.counts["paywall.seconds.dismissed"] == 25)
        #expect(usage.current.counts["paywall.shown.keep"] == 2)
    }
    // MARK: - Split by source (K12 to K15)

    @Test("K12: a close counts paywall.dismissed.from.<source> and keeps paywall.dismissed")
    func dismissedFromSource() {
        let usage = makeUsage()
        usage.paywallDismissed(from: .onboardingEnd)
        usage.paywallDismissed()
        #expect(usage.current.counts["paywall.dismissed"] == 2)
        #expect(usage.current.counts["paywall.dismissed.from.onboardingEnd"] == 1)
    }

    @Test("K13: seconds and timedClose are also counted per source and outcome")
    func secondsFromSource() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(8.4))
        #expect(usage.current.counts["paywall.seconds.dismissed.from.onboardingEnd"] == 8)
        #expect(usage.current.counts["paywall.timedClose.dismissed.from.onboardingEnd"] == 1)
        #expect(usage.current.counts["paywall.seconds.dismissed"] == 8)   // the old key is unchanged
        #expect(usage.current.counts["paywall.quickDismiss.from.onboardingEnd"] == nil)
        // The source is gone after the close: an untimed visit adds nothing.
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(20))
        #expect(usage.current.counts["paywall.timedClose.dismissed.from.onboardingEnd"] == 1)
        // The source is gone after the close: leaving and returning does not count a return from it.
        usage.paywallLeftApp(at: t0.addingTimeInterval(30))
        usage.beginSession(cold: false)
        #expect(usage.current.counts["paywall.returnedTo.from.onboardingEnd"] == nil)
    }

    @Test("K15: a close under 3 s counts quickDismiss; 3 s, a purchase and an untimed visit do not")
    func quickDismiss() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(2.9))
        #expect(usage.current.counts["paywall.quickDismiss.from.keep"] == 1)
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(3))
        #expect(usage.current.counts["paywall.quickDismiss.from.keep"] == 1)
        usage.paywallShown(.keep, at: t0)
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(1))
        #expect(usage.current.counts["paywall.quickDismiss.from.keep"] == 1)
        usage.paywallShown(.settings, alreadyUnlocked: true, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(1))
        #expect(usage.current.counts["paywall.quickDismiss.from.settings"] == nil)
    }

    @Test("K15: a visit that left the app and came back is not a quick dismiss")
    func noQuickDismissAfterLeave() {
        let usage = makeUsage()
        usage.paywallShown(.share, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(1))
        usage.beginSession(cold: false)
        usage.paywallClosed(.dismissed, at: Date().addingTimeInterval(1))   // the new clock reads about 1 s
        #expect(usage.current.counts["paywall.timedClose.dismissed.from.share"] == 1)
        #expect(usage.current.counts["paywall.quickDismiss.from.share"] == nil)
        // The next visit starts clean.
        usage.paywallShown(.share, at: t0)
        usage.paywallClosed(.dismissed, at: t0.addingTimeInterval(1))
        #expect(usage.current.counts["paywall.quickDismiss.from.share"] == 1)
    }

    @Test("K14: leaving and returning count the source keys; a link leave does not")
    func leftAndReturnedFromSource() {
        let usage = makeUsage()
        usage.paywallShown(.delete, at: t0)
        usage.paywallLeftApp(at: t0.addingTimeInterval(4))
        #expect(usage.current.counts["paywall.leftApp.from.delete"] == 1)
        usage.beginSession(cold: false)
        #expect(usage.current.counts["paywall.returnedTo.from.delete"] == 1)
        #expect(usage.current.counts["paywall.returnedTo"] == 1)
        usage.paywallClosed(.dismissed)
        usage.paywallShown(.delete, at: t0)
        usage.paywallLeavingViaLink(.terms, at: t0.addingTimeInterval(5))
        usage.paywallLeftApp(at: t0.addingTimeInterval(6))
        #expect(usage.current.counts["paywall.leftApp.from.delete"] == nil)   // a link leave has its own key
        #expect(usage.current.counts["paywall.leftApp.viaLink.terms"] == 1)
    }
}
