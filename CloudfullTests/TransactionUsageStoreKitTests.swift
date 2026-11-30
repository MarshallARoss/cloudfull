//
//  TransactionUsageStoreKitTests.swift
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

/// The renewal and refund counts and the grace-period fact, proved with real StoreKit transactions.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait:
/// both groups use the simulator's one StoreKit store.
extension EntitlementsStoreKitTests {
    private final class UsageKinds {
        var kinds: [TransactionUsage.Kind] = []
    }

    private func makeCounter(_ kinds: UsageKinds) -> TransactionUsage {
        let defaults = UserDefaults(suiteName: "TransactionUsageStoreKitTests.\(UUID().uuidString)")!
        return TransactionUsage(defaults: defaults, record: { kinds.kinds.append($0) })
    }

    /// Calls `refresh()` until `condition` is true or 10 s pass (StoreKit Test updates a subscription's
    /// status asynchronously).
    private func pollRefresh(_ entitlements: Entitlements, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await entitlements.refresh()
        }
    }

    private func latest(_ productID: String, where matches: (Transaction) -> Bool = { _ in true }) async throws -> VerificationResult<Transaction> {
        for _ in 0..<50 {
            if let result = await Transaction.latest(for: productID), case .verified(let t) = result, matches(t) {
                return result
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        struct NeverArrived: Error {}
        throw NeverArrived()
    }

    @Test("A forced monthly renewal counts one renewal with its tier, however often it is handed in; the first purchase counts none")
    func renewalCountedOnce() async throws {
        defer { tearDown() }
        let kinds = UsageKinds()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(kinds))
        await entitlements.refresh()

        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        let first = try await latest(StoreProducts.monthly)
        await entitlements.handle(first)
        #expect(kinds.kinds.isEmpty)   // control: the purchase itself is not a renewal

        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let renewal = try await latest(StoreProducts.monthly) { $0.reason == .renewal }
        await entitlements.handle(renewal)
        await entitlements.handle(renewal)   // the listener may deliver it too: still one
        #expect(kinds.kinds == [.renewal(tier: "299")])
    }

    @Test("A refund counts one refund of its product and tier, and a refunded unlock is not a renewal")
    func refundCountedOnce() async throws {
        defer { tearDown() }
        let kinds = UsageKinds()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(kinds))
        await entitlements.refresh()

        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        let bought = try await latest(StoreProducts.lifetime)
        await entitlements.handle(bought)
        #expect(kinds.kinds.isEmpty)

        guard let record = session.allTransactions().first(where: { $0.productIdentifier == StoreProducts.lifetime }) else {
            Issue.record("No test transaction for the lifetime unlock")
            return
        }
        try session.refundTransaction(identifier: record.identifier)
        let revoked = try await latest(StoreProducts.lifetime) { $0.revocationDate != nil }
        await entitlements.handle(revoked)
        await entitlements.handle(revoked)
        #expect(kinds.kinds == [.refund(product: .lifetime, tier: "999")])
    }

    @Test("A purchase, a restore and a tip count no renewal and no refund")
    func purchaseRestoreTipCountNothing() async throws {
        defer { tearDown() }
        let kinds = UsageKinds()
        let fake = FakeStoreFactsSource()
        let entitlements = Entitlements(source: fake, transactionUsage: makeCounter(kinds))
        await entitlements.refresh()

        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        await entitlements.handle(try await latest(StoreProducts.lifetime))
        // A tip is a consumable: the listener may finish it before a lookup, so use the bought transaction.
        let tip = try await session.buyProduct(identifier: TipJar.productIDs[0])
        await entitlements.handle(.verified(tip))
        _ = await entitlements.restore()
        await entitlements.handle(try await latest(StoreProducts.lifetime))   // a restore hands it back
        try await Task.sleep(nanoseconds: 500_000_000)   // let the listener deliver what it will
        #expect(kinds.kinds.isEmpty)
    }

    @Test("The live counter writes renewal.monthly and its tier twin into the usage record")
    func liveCounterWritesUsage() async throws {
        let defaults = UserDefaults(suiteName: "TransactionUsageStoreKitTests.\(UUID().uuidString)")!
        let counts = Usage.shared.current.counts
        TransactionUsage(defaults: defaults, record: { kind in
            switch kind {
            case .renewal(let tier): Usage.shared.renewal(tier: tier)
            case .refund(let product, let tier): Usage.shared.refund(product, tier: tier)
            }
        }).note(productID: StoreProducts.monthly, id: 1, reason: .renewal, isRevoked: false)
        #expect(Usage.shared.current.counts["renewal.monthly"] == (counts["renewal.monthly"] ?? 0) + 1)
        #expect(Usage.shared.current.counts["renewal.monthly.299"] == (counts["renewal.monthly.299"] ?? 0) + 1)
        Usage.shared.refund(.lifetime, tier: "999")
        #expect(Usage.shared.current.counts["refund.lifetime"] == (counts["refund.lifetime"] ?? 0) + 1)
        #expect(Usage.shared.current.counts["refund.lifetime.999"] == (counts["refund.lifetime.999"] ?? 0) + 1)
    }

    @Test("The grace-period fact is true while the plan is in Apple's grace period and false for a normal monthly plan")
    func gracePeriodFactFromStoreKit() async throws {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(UsageKinds()))
        await entitlements.refresh()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        await pollRefresh(entitlements) { entitlements.access.isUnlocked && entitlements.inGracePeriod == false }
        #expect(entitlements.inGracePeriod == false)
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "false")

        session.billingGracePeriodIsEnabled = true
        session.shouldEnterBillingRetryOnRenewal = true
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        await pollRefresh(entitlements) { entitlements.inGracePeriod == true }
        #expect(entitlements.inGracePeriod == true)
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "true")
    }
}
