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
/// `paywall.link.tryAgain`, `purchase.lifetime.fromMonthly`, `paywall.upgradePrompt.cancelTapped`.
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

    @Test("flush() records leftApp in the session that is ending, before it is sealed")
    func flushRecordsLeftAppBeforeSeal() {
        let usage = Usage.shared
        usage.beginSession(cold: false)   // a fresh, open session for the shared instance
        usage.paywallShown(.keep)
        let id = usage.current.id
        usage.flush()                     // background: the seal happens later, off this turn
        #expect(usage.current.id == id)
        #expect(usage.current.endedAt == nil)
        #expect(usage.current.counts["paywall.leftApp"] == 1)
        #expect(usage.current.counts["paywall.timedClose.leftApp"] == 1)
        usage.beginSession(cold: false)   // leave an open session for the tests that follow
        usage.paywallClosed(.lost)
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
        usage.upgradePromptCancelTapped()
        #expect(usage.current.counts["purchase.lifetime.fromMonthly"] == 1)
        #expect(usage.current.counts["paywall.upgradePrompt.cancelTapped"] == 1)
    }

    @Test("Entitlements: dismissPaywall times the visit as dismissed; clearPaywall while locked counts no seconds")
    func entitlementsCloseHook() async {
        // A DEBUG build unlocks a sandbox app transaction unless the override reads `.real`.
        let savedOverride = AccessOverride.shared.value
        AccessOverride.shared.value = .real
        defer { AccessOverride.shared.value = savedOverride }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        #expect(!entitlements.access.isUnlocked)
        let usage = Usage.shared
        usage.beginSession(cold: false)   // an open session: an earlier test may have sealed the last one
        entitlements.require(.keep) {}
        entitlements.dismissPaywall()
        let after = usage.current.counts["paywall.seconds.dismissed"]
        #expect(after != nil)
        let dismissedCloses = usage.current.counts["paywall.timedClose.dismissed"]
        entitlements.require(.keep) {}
        entitlements.clearPaywall()   // locked: the photo-access-lost path
        #expect(usage.current.counts["paywall.seconds.dismissed"] == after)
        #expect(usage.current.counts["paywall.timedClose.dismissed"] == dismissedCloses)
    }

    /// Runs one visit through the real `Entitlements` close hook. `prepare` acts on
    /// the open paywall; the visit then unlocks through a DEBUG override and closes.
    private func outcomeKeys(unlockAs override: AccessOverride.Value, prepare: (Entitlements) async -> Void) async -> (Int, Int, Int, Int) {
        let savedOverride = AccessOverride.shared.value
        AccessOverride.shared.value = .real
        defer { AccessOverride.shared.value = savedOverride }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        let usage = Usage.shared
        usage.beginSession(cold: false)
        func n(_ k: String) -> Int { usage.current.counts["paywall.timedClose." + k] ?? 0 }
        let b = (n("purchased"), n("restored"), n("unlockedElsewhere"), n("dismissed"))
        entitlements.require(.keep) {}
        await prepare(entitlements)
        AccessOverride.shared.value = override
        await entitlements.refresh()          // locked -> unlocked drops the cover
        entitlements.clearPaywall()           // no-op if the unlock already closed it
        return (n("purchased") - b.0, n("restored") - b.1, n("unlockedElsewhere") - b.2, n("dismissed") - b.3)
    }

    @Test("Entitlements: an unlock after a purchase on this visit counts purchased")
    func entitlementsPurchased() async {
        let d = await outcomeKeys(unlockAs: .lifetime) { $0.notePurchaseForTiming() }
        #expect(d == (1, 0, 0, 0))
    }

    @Test("Entitlements: an unlock with no purchase on this visit counts unlockedElsewhere")
    func entitlementsUnlockedElsewhere() async {
        let d = await outcomeKeys(unlockAs: .trial) { _ in }
        #expect(d == (0, 0, 1, 0))
    }

    @Test("Entitlements: a restore that found the unlock counts restored")
    func entitlementsRestored() async {
        let savedOverride = AccessOverride.shared.value
        AccessOverride.shared.value = .real
        defer { AccessOverride.shared.value = savedOverride }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        let usage = Usage.shared
        usage.beginSession(cold: false)
        let before = usage.current.counts["paywall.timedClose.restored"] ?? 0
        entitlements.require(.keep) {}
        AccessOverride.shared.value = .lifetime
        let outcome = await entitlements.restore()
        #expect(outcome == .restored)
        entitlements.clearPaywall()
        #expect((usage.current.counts["paywall.timedClose.restored"] ?? 0) - before == 1)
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
}
