//
//  PayerSafetyTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import Combine
import Foundation
@testable import Cloudfull

/// 1.3.5 payer safety: a person who paid is never locked out by a stale status, an unknown product id, a late
/// refresh, or a cancelled Restore. Pure rows first, StoreKit rows after.
@Suite("Payer safety (1.3.5)")
struct PayerSafetyPureTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!
    private let prodTx = AppTransactionFacts(environment: .production, originalAppVersion: "18",
                                             originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
    private func fact(_ id: String = StoreProducts.monthly, expires: Date?, state: RenewalState?, revoked: Bool = false) -> EntitlementFact {
        EntitlementFact(productID: id, expirationDate: expires, revocationDate: revoked ? now : nil, isIntroOffer: false,
                        renewalState: state, gracePeriodExpiresAt: nil, willAutoRenew: nil)
    }
    private func resolve(_ facts: [EntitlementFact]) -> Access {
        AccessResolver.resolve(isOfficial: true, appTx: prodTx, entitlements: facts, cached: nil, now: now)
    }

    // Item 1
    @Test("1: a stale .expired status with an unrevoked, in-date entitlement is still monthly access")
    func staleExpiredStatusKeepsAccess() {
        let tomorrow = now.addingTimeInterval(86_400)
        let result = resolve([fact(expires: tomorrow, state: .expired)])
        if case .monthly = result {} else { Issue.record("expected monthly, got \(result)") }
        #expect(AccessGate.decide(access: result, factsSettled: true) == .full)
    }

    @Test("1: .expired stays locked when the entitlement is past its date, has no date, or is revoked")
    func expiredStaysLockedWhenReallyExpired() {
        #expect(resolve([fact(expires: now.addingTimeInterval(-60), state: .expired)]) == .locked)
        #expect(resolve([fact(expires: nil, state: .expired)]) == .locked)
        #expect(resolve([fact(expires: now.addingTimeInterval(86_400), state: .expired, revoked: true)]) == .locked)
        #expect(resolve([fact(expires: now.addingTimeInterval(86_400), state: .inBillingRetryPeriod)]) == .locked)
    }

    // Item 2
    @Test("2: unlock products match by prefix, so a future price-test product is an unlock product")
    func unlockProductsByPrefix() {
        for id in ["com.cloudfull.app.unlock.monthly.399", "com.cloudfull.app.unlock.lifetime.1999", StoreProducts.monthly,
                   StoreProducts.legacyLifetime] {
            #expect(StoreProducts.isUnlockProduct(id), "\(id)")
        }
        #expect(!StoreProducts.isUnlockProduct("com.cloudfull.app.tip.small"))
        #expect(!StoreProducts.isUnlockProduct("com.cloudfull.app.unlock"))
        // The resolver already reads by prefix: a future monthly gives access.
        #expect(resolve([fact("com.cloudfull.app.unlock.monthly.399", expires: now.addingTimeInterval(86_400), state: .subscribed)]) != .locked)
    }

    @Test("2: the renewal and refund counter accepts a future unlock product id")
    @MainActor func transactionUsageAcceptsFutureProducts() {
        let kind = TransactionUsage.kind(productID: "com.cloudfull.app.unlock.monthly.399", reason: .renewal, isRevoked: false)
        #expect(kind != nil)
        #expect(TransactionUsage.kind(productID: "com.cloudfull.app.tip.small", reason: .renewal, isRevoked: false) == nil)
    }

    // Item 3
    @Test("3: the purchase floor beats a locked or unknown result, and leaves every other result alone")
    @MainActor func floorRules() {
        let paid = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)
        #expect(Entitlements.applyingFloor(.locked, proven: paid) == paid)
        #expect(Entitlements.applyingFloor(.unknown, proven: .lifetime) == .lifetime)
        #expect(Entitlements.applyingFloor(.legacy, proven: paid) == .legacy)
        #expect(Entitlements.applyingFloor(.locked, proven: nil) == .locked)
    }
}

extension EntitlementsStoreKitTests {
    private var payerTx: AppTransactionFacts {
        AppTransactionFacts(environment: .production, originalAppVersion: "18",
                            originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
    }
    private func payerDefaults() -> UserDefaults { UserDefaults(suiteName: "PayerSafety.\(UUID().uuidString)")! }

    /// Refreshes until the gate is hard, up to 5 s: two clean looks need `secondLookDelay` between them, and a loaded
    /// machine can be slow, so no fixed sleep decides it.
    private func settleHard(_ e: Entitlements) async {
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while e.gate != .hardPaywall, ContinuousClock.now < end {
            await e.refresh()
            if e.gate != .hardPaywall { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
    }

    /// Refreshes until `access` is `expected`, up to 5 s (StoreKit's entitlement list can lag a purchase).
    private func waitForAccess(_ e: Entitlements, _ expected: Access) async {
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while e.access != expected, ContinuousClock.now < end {
            await e.refresh()
            if e.access != expected { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
    }

    @Test("3: a refresh stuck reading the payment history never applies .locked after a purchase finished")
    func inFlightRefreshNeverLocksAfterPurchase() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = payerTx
        let e = Entitlements(source: fake, defaults: payerDefaults(), secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        await e.refresh()
        #expect(e.access == .locked)

        fake.holdPaymentHistory = true
        let stuck = Task { await e.refresh() }
        for _ in 0..<100 where !fake.isHoldingPaymentHistory { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(fake.isHoldingPaymentHistory)

        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        for _ in 0..<50 where await Transaction.latest(for: StoreProducts.lifetime) == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        let verified = try #require(await Transaction.latest(for: StoreProducts.lifetime))
        let product = try #require(e.products.first { $0.id == StoreProducts.lifetime })
        var seen: [Access] = []
        let sink = e.$access.dropFirst().sink { seen.append($0) }
        defer { sink.cancel() }
        let purchase = Task { await e.handlePurchase(product, .success(.success(verified))) }
        for _ in 0..<100 where e.access != .lifetime { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(e.access == .lifetime)
        fake.releasePaymentHistory()
        await stuck.value
        _ = await purchase.value
        #expect(!seen.contains(.locked), "access must never read locked after the purchase: \(seen)")
        #expect(e.access == .lifetime)
    }

    @Test("4: a cancelled Restore with the cover up drops the cover when the person unlocked during the hold")
    func cancelledRestoreDropsCoverWhenUnlocked() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = payerTx
        let e = Entitlements(source: fake, defaults: payerDefaults(), secondLookDelay: 0.2, isOnline: { true }, launchArguments: [])
        await settleHard(e)
        #expect(e.gate == .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)

        fake.holdSync = true
        fake.syncError = StoreKitError.userCancelled
        let restoring = Task { await e.restore() }
        for _ in 0..<100 where !fake.isHoldingSync { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(fake.isHoldingSync)

        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)   // unlocks while Apple's sheet is up
        await waitForAccess(e, .lifetime)
        #expect(e.access == .lifetime)
        #expect(e.paywallRequest == .hardGate, "the hold keeps the cover up while the restore runs")

        fake.releaseSync()
        let outcome = await restoring.value
        if case .cancelled = outcome {} else { Issue.record("outcome \(outcome)") }
        #expect(e.paywallRequest == nil, "a cancelled restore must not leave the cover over a person who has access")
    }

    @Test("4: a cancelled Restore for a person with no plan keeps the cover")
    func cancelledRestoreKeepsCoverWhenLocked() async throws {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = payerTx
        let e = Entitlements(source: fake, defaults: payerDefaults(), secondLookDelay: 0.2, isOnline: { true }, launchArguments: [])
        await settleHard(e)
        #expect(e.gate == .hardPaywall)
        e.enforceHardGate(canPresent: true)
        fake.syncError = StoreKitError.userCancelled
        _ = await e.restore()
        #expect(e.paywallRequest == .hardGate)
    }
}
