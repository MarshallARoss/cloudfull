//
//  PaywallSourceStoreKitTests.swift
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

/// The purchase and paywall keys that carry the paywall source (K17 to K20, K23) and the F4 install
/// fact, driven through a real `Entitlements`.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and
/// the one simulated StoreKit store. Each test ends with `tearDown()`, which clears the transactions.
extension EntitlementsStoreKitTests {

    private func sourceCount(_ key: String) -> Int { Usage.shared.current.counts[key] ?? 0 }

    /// A locked `Entitlements` with the plans loaded and an open `Usage.shared` session.
    private func sourceLockedEntitlements() async -> Entitlements {
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        return entitlements
    }

    @Test("K17: the plan button's start counts purchase.<p>.startFrom.<source>")
    func purchaseStartCountsSource() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        let before = sourceCount("purchase.lifetime.startFrom.share")
        let startedBefore = sourceCount("purchase.lifetime.started")
        entitlements.require(.share) {}
        entitlements.purchaseStarted(lifetime)
        #expect(sourceCount("purchase.lifetime.startFrom.share") - before == 1)
        #expect(sourceCount("purchase.lifetime.started") - startedBefore == 1)   // the old total still counts
        entitlements.clearPaywall()
    }

    @Test("K18: a cancelled sheet and an Ask to Buy count cancelFrom and pendingFrom with the source")
    func purchaseSheetOutcomesCountSource() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        let cancelBefore = sourceCount("purchase.lifetime.cancelFrom.onboardingEnd")
        let pendingBefore = sourceCount("purchase.lifetime.pendingFrom.onboardingEnd")
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.purchaseStarted(lifetime)
        _ = await entitlements.handlePurchase(lifetime, .success(.userCancelled))
        entitlements.purchaseStarted(lifetime)
        _ = await entitlements.handlePurchase(lifetime, .success(.pending))
        #expect(sourceCount("purchase.lifetime.cancelFrom.onboardingEnd") - cancelBefore == 1)
        #expect(sourceCount("purchase.lifetime.pendingFrom.onboardingEnd") - pendingBefore == 1)
        entitlements.clearPaywall()
    }

    @Test("K23: a thrown purchase error counts purchase.<p>.failed and purchaseError.<reason>")
    func purchaseErrorCountsReason() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        guard let lifetime = entitlements.products.first(where: { $0.id == StoreProducts.lifetime }) else {
            Issue.record("Lifetime product did not load")
            return
        }
        let networkBefore = sourceCount("purchaseError.network")
        let otherBefore = sourceCount("purchaseError.other")
        let failedBefore = sourceCount("purchase.lifetime.failed")
        let first = await entitlements.handlePurchase(lifetime, .failure(StoreKitError.networkError(URLError(.notConnectedToInternet))))
        let second = await entitlements.handlePurchase(lifetime, .failure(NSError(domain: "test", code: 3)))
        #expect(first == .failed)
        #expect(second == .failed)
        #expect(sourceCount("purchaseError.network") - networkBefore == 1)
        #expect(sourceCount("purchaseError.other") - otherBefore == 1)
        #expect(sourceCount("purchase.lifetime.failed") - failedBefore == 2)
    }

    @Test("F4 and K12: closing the onboarding paywall stores dismissed and counts the source")
    func onboardingPaywallDismissedFact() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        let dismissedBefore = sourceCount("paywall.dismissed.from.onboardingEnd")
        let secondsBefore = sourceCount("paywall.timedClose.dismissed.from.onboardingEnd")
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "dismissed")
        #expect(sourceCount("paywall.dismissed.from.onboardingEnd") - dismissedBefore == 1)
        #expect(sourceCount("paywall.timedClose.dismissed.from.onboardingEnd") - secondsBefore == 1)
    }

    /// A locked `Entitlements` whose plan load fails (an empty catalog) and an open `Usage.shared` session.
    private func sourceFailedPlansEntitlements() async -> (Entitlements, FakeStoreFactsSource) {
        let fake = FakeStoreFactsSource()
        fake.productsOverride = { [] }
        let entitlements = Entitlements(source: fake)
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        return (entitlements, fake)
    }

    @Test("F4 and K20: a close while the plan load is still failed stores dismissedNoPlans; the dead end counts once per visit")
    func onboardingPaywallNoPlansFact() async {
        defer { tearDown() }
        let (entitlements, fake) = await sourceFailedPlansEntitlements()
        #expect(entitlements.productsLoadFailed)
        let deadEndBefore = sourceCount("paywall.deadEnd.productsFailed.from.onboardingEnd")
        entitlements.paywallDeadEndShown(.productsFailed)   // no paywall up: counts nothing
        #expect(sourceCount("paywall.deadEnd.productsFailed.from.onboardingEnd") == deadEndBefore)
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.paywallDeadEndShown(.productsFailed)
        entitlements.paywallDeadEndShown(.productsFailed)
        #expect(sourceCount("paywall.deadEnd.productsFailed.from.onboardingEnd") - deadEndBefore == 1)
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "dismissedNoPlans")
        // The next visit starts clean, and the plans load now: a plain close is a plain dismissed.
        fake.productsOverride = nil
        await entitlements.refresh()
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "dismissed")
    }

    @Test("F4: Try again worked before the close, so the close is a plain dismissed (K20 still counted)")
    func onboardingPaywallRecoveredFact() async {
        defer { tearDown() }
        let (entitlements, fake) = await sourceFailedPlansEntitlements()
        let deadEndBefore = sourceCount("paywall.deadEnd.productsFailed.from.onboardingEnd")
        entitlements.presentPaywall(from: .onboardingEnd)
        entitlements.paywallDeadEndShown(.productsFailed)
        fake.productsOverride = nil   // Try again works
        await entitlements.refresh()
        #expect(!entitlements.productsLoadFailed)
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "dismissed")
        #expect(sourceCount("paywall.deadEnd.productsFailed.from.onboardingEnd") - deadEndBefore == 1)
    }

    @Test("V4 and F4: presentOnboardingPaywall raises onboardingEnd, not onboarding; its close stores dismissed")
    func presentOnboardingPaywallUsesOnboardingEnd() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        UserDefaults.standard.removeObject(forKey: "usage.installFacts")
        let shownEndBefore = sourceCount("paywall.shown.onboardingEnd")
        let shownOldBefore = sourceCount("paywall.shown.onboarding")
        entitlements.presentOnboardingPaywall()
        #expect(entitlements.paywallRequest == .onboardingEnd)
        #expect(sourceCount("paywall.shown.onboardingEnd") - shownEndBefore == 1)
        #expect(sourceCount("paywall.shown.onboarding") == shownOldBefore, "the old opt-in source keeps its meaning")
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == "dismissed")
        UserDefaults.standard.removeObject(forKey: "usage.installFacts")
    }

    @Test("F4: a paywall from a rail button leaves the onboarding result alone")
    func railPaywallLeavesResultAlone() async {
        defer { tearDown() }
        UserDefaults.standard.removeObject(forKey: "usage.installFacts")
        let entitlements = await sourceLockedEntitlements()
        entitlements.presentPaywall(from: .keep)
        entitlements.dismissPaywall()
        #expect(Usage.shared.installFact("onboardingPaywallResult") == nil)
    }

    @Test("K19: a restore that found the unlock counts restore.restored.from.<source>")
    func restoreCountsSource() async {
        defer { tearDown() }
        let entitlements = await sourceLockedEntitlements()
        let before = sourceCount("restore.restored.from.keep")
        entitlements.require(.keep) {}
        AccessOverride.shared.value = .lifetime
        let outcome = await entitlements.restore()
        #expect(outcome == .restored)
        entitlements.clearPaywall()
        #expect(sourceCount("restore.restored.from.keep") - before == 1)
    }
}
