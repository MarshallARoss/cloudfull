//
//  FirstPaymentStoreKitTests.swift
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

/// The first-payment marker, driven through a real `Entitlements` and the simulated StoreKit store.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and
/// the one simulated StoreKit store. Each test ends with `tearDown()`, which clears the transactions.
extension EntitlementsStoreKitTests {

    private func clearFirstPaymentKeys() {
        FirstPayment.debugReset(defaults: .standard)
        UserDefaults.standard.removeObject(forKey: "usage.installFacts")
    }

    @Test("K25, K26, F5: a real lifetime purchase sets the marker to its transaction id and counts once")
    func lifetimePurchaseSetsMarker() async throws {
        defer {
            tearDown()
            clearFirstPaymentKeys()
        }
        clearFirstPaymentKeys()
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        Usage.shared.beginSession(cold: false)
        let counts = { (key: String) in Usage.shared.current.counts[key] ?? 0 }
        let paid = counts("firstPaid.lifetime")
        let fromSource = counts("firstPaid.lifetime.from.onboardingEnd")
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.purchaseStarted(lifetime)
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        guard let verification = await Transaction.latest(for: StoreProducts.lifetime),
              case .verified(let transaction) = verification else {
            Issue.record("No verified lifetime transaction found")
            return
        }
        _ = await entitlements.handlePurchase(lifetime, .success(.success(verification)))
        #expect(UserDefaults.standard.string(forKey: FirstPayment.markerKey) == String(transaction.id))
        #expect(counts("firstPaid.lifetime") - paid == 1)
        #expect(counts("firstPaid.lifetime.from.onboardingEnd") - fromSource == 1)
        #expect(Usage.shared.installFact("daysToFirst.paid") != nil)
        entitlements.clearPaywall()
    }
}
