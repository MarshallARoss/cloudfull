//
//  OnboardingPaywallResultStoreKitTests.swift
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

/// F4 (`onboardingPaywallResult`) for a purchase and a restore on the onboarding paywall, and the K24
/// call site in the `Transaction.updates` listener, driven through a real `Entitlements`.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and
/// the one simulated StoreKit store. Each test ends with `tearDown()`, which clears the transactions.
/// Filter with `-only-testing:CloudfullTests/EntitlementsStoreKitTests`: this file's name is not a type.
extension EntitlementsStoreKitTests {

    private func resultCount(_ key: String) -> Int { Usage.shared.current.counts[key] ?? 0 }

    private func resultLockedEntitlements() async -> Entitlements {
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        return entitlements
    }

    private func resultLatest(_ productID: String) async throws -> VerificationResult<Transaction> {
        for _ in 0..<50 {
            if let result = await Transaction.latest(for: productID), case .verified = result { return result }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        struct NeverArrived: Error {}
        throw NeverArrived()
    }

    @Test("F4: a Lifetime purchase on the onboarding paywall drops the cover and stores purchased")
    func onboardingPaywallPurchasedFact() async throws {
        defer { tearDown() }
        let entitlements = await resultLockedEntitlements()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        entitlements.presentOnboardingPaywall()
        #expect(entitlements.paywallRequest == .onboardingEnd)
        entitlements.purchaseStarted(lifetime)
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime)
        let verification = try await resultLatest(StoreProducts.lifetime)
        _ = await entitlements.handlePurchase(lifetime, .success(.success(verification)))
        #expect(entitlements.paywallRequest == nil, "the unlock drops the cover by itself")
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "purchased")
    }

    @Test("F4: a restore that finds the unlock on the onboarding paywall stores restored")
    func onboardingPaywallRestoredFact() async {
        defer { tearDown() }
        let entitlements = await resultLockedEntitlements()
        entitlements.presentOnboardingPaywall()
        AccessOverride.shared.value = .lifetime
        let outcome = await entitlements.restore()
        #expect(outcome == .restored)
        entitlements.clearPaywall()   // the restore alert's OK
        #expect(entitlements.paywallRequest == nil)
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "restored")
    }

    /// Buys Lifetime with `options`, hands the transaction to the listener path, and returns the change of
    /// each K24 owner key. The host app's own listener may also see the transaction, so an owner that
    /// applies counts at least 1 and an owner that does not apply counts exactly 0.
    private func ownerDeltas(_ options: Set<Product.PurchaseOption>) async throws -> [String: Int] {
        let entitlements = await resultLockedEntitlements()
        let owners = ["thisInstall", "otherInstall", "noToken", "familyShared"]
        let before = Dictionary(uniqueKeysWithValues: owners.map { ($0, resultCount("purchaseElsewhere.lifetime.\($0)")) })
        _ = try await session.buyProduct(identifier: StoreProducts.lifetime, options: options)
        await entitlements.handle(try await resultLatest(StoreProducts.lifetime))
        return Dictionary(uniqueKeysWithValues: owners.map { ($0, resultCount("purchaseElsewhere.lifetime.\($0)") - before[$0]!) })
    }

    @Test("K24: a listener purchase with this install's token counts thisInstall")
    func purchaseOwnerThisInstall() async throws {
        defer { tearDown() }
        let d = try await ownerDeltas([.appAccountToken(AdEvents.installAccountToken())])
        #expect(d["thisInstall"]! >= 1)
        #expect(d["otherInstall"] == 0 && d["noToken"] == 0 && d["familyShared"] == 0)
    }

    @Test("K24: a listener purchase with another token counts otherInstall")
    func purchaseOwnerOtherInstall() async throws {
        defer { tearDown() }
        let d = try await ownerDeltas([.appAccountToken(UUID())])
        #expect(d["otherInstall"]! >= 1)
        #expect(d["thisInstall"] == 0 && d["noToken"] == 0 && d["familyShared"] == 0)
    }

    @Test("K24: a listener purchase with no token counts noToken")
    func purchaseOwnerNoToken() async throws {
        defer { tearDown() }
        let d = try await ownerDeltas([])
        #expect(d["noToken"]! >= 1)
        #expect(d["thisInstall"] == 0 && d["otherInstall"] == 0 && d["familyShared"] == 0)
    }
}
