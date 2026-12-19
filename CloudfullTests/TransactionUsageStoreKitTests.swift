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

    private static let token = UUID()

    private func makeCounter(_ kinds: UsageKinds) -> TransactionUsage {
        let defaults = UserDefaults(suiteName: "TransactionUsageStoreKitTests.\(UUID().uuidString)")!
        return TransactionUsage(defaults: defaults, record: { kinds.kinds.append($0) }, installToken: { Self.token })
    }

    private var ownToken: Set<Product.PurchaseOption> { [.appAccountToken(Self.token)] }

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

        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: ownToken)
        let first = try await latest(StoreProducts.legacyMonthly)
        await entitlements.handle(first)
        #expect(kinds.kinds.isEmpty)   // control: the purchase itself is not a renewal

        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        let renewal = try await latest(StoreProducts.legacyMonthly) { $0.reason == .renewal }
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

        _ = try await session.buyProduct(identifier: StoreProducts.legacyLifetime, options: ownToken)
        let bought = try await latest(StoreProducts.legacyLifetime)
        await entitlements.handle(bought)
        #expect(kinds.kinds.isEmpty)

        guard let record = session.allTransactions().first(where: { $0.productIdentifier == StoreProducts.legacyLifetime }) else {
            Issue.record("No test transaction for the lifetime unlock")
            return
        }
        try session.refundTransaction(identifier: record.identifier)
        let revoked = try await latest(StoreProducts.legacyLifetime) { $0.revocationDate != nil }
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

        _ = try await session.buyProduct(identifier: StoreProducts.legacyLifetime)
        await entitlements.handle(try await latest(StoreProducts.legacyLifetime))
        // A tip is a consumable: the listener may finish it before a lookup, so use the bought transaction.
        let tip = try await session.buyProduct(identifier: TipJar.productIDs[0])
        await entitlements.handle(.verified(tip))
        _ = await entitlements.restore()
        await entitlements.handle(try await latest(StoreProducts.legacyLifetime))   // a restore hands it back
        try await Task.sleep(nanoseconds: 500_000_000)   // let the listener deliver what it will
        #expect(kinds.kinds.isEmpty)
    }

    @Test("A renewal of a purchase made with no token counts only in renewalNoToken, never in renewal.monthly")
    func noTokenRenewalCountsApart() async throws {
        defer { tearDown() }
        let kinds = UsageKinds()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(kinds))
        await entitlements.refresh()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly)   // no appAccountToken
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        let renewal = try await latest(StoreProducts.legacyMonthly) { $0.reason == .renewal }
        await entitlements.handle(renewal)
        await entitlements.handle(renewal)
        #expect(kinds.kinds == [.renewalNoToken])
    }

    @Test("A renewal handed to finishUnfinished is counted, once, also when handle sees it too")
    func unfinishedRenewalCounted() async throws {
        defer { tearDown() }
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: ownToken)
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        let renewal = try await latest(StoreProducts.legacyMonthly) { $0.reason == .renewal }
        // The instance is made after the renewal, and the call below runs before its listener can
        // start (no suspension in between), so only this path can count it.
        let kinds = UsageKinds()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(kinds))
        await entitlements.finishUnfinishedTransaction(renewal)
        #expect(kinds.kinds == [.renewal(tier: "299")])
        await entitlements.handle(renewal)
        #expect(kinds.kinds == [.renewal(tier: "299")])   // and still once when the listener has it too
    }

    @Test("The grace-period fact is true while the plan is in Apple's grace period and false for a normal monthly plan")
    func gracePeriodFactFromStoreKit() async throws {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource(), transactionUsage: makeCounter(UsageKinds()))
        await entitlements.refresh()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly)
        await pollRefresh(entitlements) { entitlements.access.isUnlocked && entitlements.inGracePeriod == false }
        #expect(entitlements.inGracePeriod == false)
        // The fact is read right after this instance's own refresh, with no suspension between, so
        // the host app's own listener cannot write over it.
        await entitlements.refresh()
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "false")

        session.billingGracePeriodIsEnabled = true
        session.shouldEnterBillingRetryOnRenewal = true
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        await pollRefresh(entitlements) { entitlements.inGracePeriod == true }
        #expect(entitlements.inGracePeriod == true)
        await entitlements.refresh()
        #expect(entitlements.inGracePeriod == true)
        #expect(Usage.shared.current.facts["subscription.inGracePeriod"] == "true")
    }
}
