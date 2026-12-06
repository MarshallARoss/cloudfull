//
//  PaywallTimingStoreKitTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import Foundation
@testable import Cloudfull

/// The paywall timing keys that need the process-wide state: `Usage.shared`, `AccessOverride.shared`,
/// the cached access, and the simulator's one StoreKit store.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait.
/// The pure timing tests, which build their own `Usage`, stay in `PaywallTimingTests`.
extension EntitlementsStoreKitTests {

    /// The latest verified transaction for `productID`, polled while StoreKit Test catches up.
    private func timingVerification(for productID: String, timeout: TimeInterval = 5) async -> VerificationResult<Transaction>? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let result = await Transaction.latest(for: productID) { return result }
            if Date() >= deadline { return nil }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// Calls `refresh()` until `condition` is true or `timeout` elapses.
    private func timingRefreshUntil(_ entitlements: Entitlements, timeout: TimeInterval = 10, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            await entitlements.refresh()
        }
    }

    private func timingCount(_ key: String) -> Int {
        Usage.shared.current.counts[key] ?? 0
    }

    private func timedCloseCounts() -> (Int, Int, Int, Int) {
        (timingCount("paywall.timedClose.purchased"), timingCount("paywall.timedClose.restored"),
         timingCount("paywall.timedClose.unlockedElsewhere"), timingCount("paywall.timedClose.dismissed"))
    }

    private func timingDelta(from b: (Int, Int, Int, Int)) -> (Int, Int, Int, Int) {
        let n = timedCloseCounts()
        return (n.0 - b.0, n.1 - b.1, n.2 - b.2, n.3 - b.3)
    }

    /// Runs one visit through the real `Entitlements` close hook. `prepare` acts on the open
    /// paywall; the visit then unlocks through a DEBUG override and closes.
    private func outcomeKeys(unlockAs override: AccessOverride.Value, prepare: (Entitlements) async -> Void) async -> (Int, Int, Int, Int) {
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        let before = timedCloseCounts()
        entitlements.require(.keep) {}
        await prepare(entitlements)
        AccessOverride.shared.value = override
        await entitlements.refresh()          // locked -> unlocked drops the cover
        entitlements.clearPaywall()           // no-op if the unlock already closed it
        return timingDelta(from: before)
    }

    @Test("flush() records leftApp in the session that is ending, before it is sealed")
    func flushRecordsLeftAppBeforeSeal() {
        defer { tearDown() }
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

    @Test("Entitlements: dismissPaywall times the visit as dismissed; clearPaywall while locked counts no seconds")
    func entitlementsCloseHook() async {
        defer { tearDown() }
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

    @Test("Entitlements: a purchase in flight when the unlock arrives counts purchased")
    func paywallTimingInFlightPurchaseUnlock() async {
        defer { tearDown() }
        let d = await outcomeKeys(unlockAs: .lifetime) { entitlements in
            guard let lifetimeProduct = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
                Issue.record("Lifetime product did not load")
                return
            }
            entitlements.purchaseStarted(lifetimeProduct)   // the real start, then the `.active` refresh unlocks
        }
        #expect(d == (1, 0, 0, 0))
    }

    @Test("Entitlements: a cancelled purchase clears the in-flight mark, so a later unlock is unlockedElsewhere")
    func paywallTimingCancelledPurchase() async {
        defer { tearDown() }
        let d = await outcomeKeys(unlockAs: .lifetime) { entitlements in
            guard let lifetimeProduct = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
                Issue.record("Lifetime product did not load")
                return
            }
            entitlements.purchaseStarted(lifetimeProduct)
            _ = await entitlements.handlePurchase(lifetimeProduct, .success(.userCancelled))
        }
        #expect(d == (0, 0, 1, 0))
    }

    @Test("Entitlements: a pending purchase (Ask to Buy) approved later counts unlockedElsewhere")
    func paywallTimingPendingPurchase() async {
        defer { tearDown() }
        let d = await outcomeKeys(unlockAs: .lifetime) { entitlements in
            guard let lifetimeProduct = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
                Issue.record("Lifetime product did not load")
                return
            }
            entitlements.purchaseStarted(lifetimeProduct)
            _ = await entitlements.handlePurchase(lifetimeProduct, .success(.pending))
        }
        #expect(d == (0, 0, 1, 0))
    }

    @Test("Entitlements: an unlock with no purchase on this visit counts unlockedElsewhere")
    func entitlementsUnlockedElsewhere() async {
        defer { tearDown() }
        let d = await outcomeKeys(unlockAs: .trial) { _ in }
        #expect(d == (0, 0, 1, 0))
    }

    @Test("Entitlements: a restore that found the unlock counts restored")
    func entitlementsRestored() async {
        defer { tearDown() }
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

    @Test("Entitlements: a real lifetime purchase from a locked paywall counts purchased, with no upgrade keys")
    func paywallTimingRealPurchase() async throws {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        #expect(!entitlements.access.isUnlocked)
        guard let lifetimeProduct = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        Usage.shared.beginSession(cold: false)
        let before = timedCloseCounts()
        let fromMonthly = timingCount("purchase.lifetime.fromMonthly")
        let fromTrial = timingCount("purchase.lifetime.fromTrial")
        entitlements.require(.keep) {}
        entitlements.purchaseStarted(lifetimeProduct)
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        guard let verification = await timingVerification(for: StoreProducts.lifetime) else {
            Issue.record("No VerificationResult<Transaction> found for the lifetime purchase")
            return
        }
        _ = await entitlements.handlePurchase(lifetimeProduct, .success(.success(verification)))
        #expect(timingDelta(from: before) == (1, 0, 0, 0))
        #expect(entitlements.paywallRequest == nil)
        #expect(timingCount("purchase.lifetime.fromMonthly") - fromMonthly == 0)
        #expect(timingCount("purchase.lifetime.fromTrial") - fromTrial == 0)
    }

    @Test("Entitlements: a real lifetime purchase on top of a monthly plan counts fromMonthly and no timed close")
    func paywallTimingRealFromMonthly() async throws {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        guard let lifetimeProduct = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        await timingRefreshUntil(entitlements) {
            if case .monthly = entitlements.access { return true }
            return false
        }
        guard case .monthly = entitlements.access else {
            Issue.record("Access did not become .monthly: \(entitlements.access)")
            return
        }
        Usage.shared.beginSession(cold: false)
        let before = timedCloseCounts()
        let fromMonthly = timingCount("purchase.lifetime.fromMonthly")
        let fromTrial = timingCount("purchase.lifetime.fromTrial")
        entitlements.presentPaywall(from: .settings)
        entitlements.purchaseStarted(lifetimeProduct)
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        guard let verification = await timingVerification(for: StoreProducts.lifetime) else {
            Issue.record("No VerificationResult<Transaction> found for the lifetime purchase")
            return
        }
        _ = await entitlements.handlePurchase(lifetimeProduct, .success(.success(verification)))
        #expect(timingCount("purchase.lifetime.fromMonthly") - fromMonthly == 1)
        #expect(timingCount("purchase.lifetime.fromTrial") - fromTrial == 0)
        #expect(timingDelta(from: before) == (0, 0, 0, 0))   // an unlocked visitor is not timed
        entitlements.clearPaywall()
    }
}
