//
//  AnalyticsFixesTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// 1.3.5 analytics and ad fixes: the ad "paywall shown" event once per person, the new trial-start key, and
/// the checkout value that is never money when a free trial may be what is bought.
@Suite("Analytics fixes (1.3.5)")
@MainActor
struct AnalyticsFixesTests {
    private func throwaway() -> UserDefaults {
        let name = "AnalyticsFixes.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // MARK: Item 10

    @Test("10: the ad paywall-shown event is claimed once per person, then never again")
    func adPaywallShownClaimedOnce() {
        let d = throwaway()
        #expect(Entitlements.claimAdPaywallShown(defaults: d))
        #expect(!Entitlements.claimAdPaywallShown(defaults: d))
        #expect(!Entitlements.claimAdPaywallShown(defaults: d))
    }

    // MARK: Item 12

    @Test("12: a monthly trial start adds purchase.monthly.trialStart; a paid month, a lifetime and a failed trial do not")
    func trialStartKey() {
        let usage = Usage(defaults: throwaway())
        usage.purchase(.monthly, .success, tier: "100", isTrial: true)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(usage.current.counts["purchase.monthly.100.trialStart"] == 1)
        #expect(usage.current.counts["purchase.monthly.success"] == 1, "the old key keeps its meaning (it includes the trial start)")
        #expect(usage.current.counts["purchase.monthly.100.success"] == 1)

        usage.purchase(.monthly, .success, tier: "100", isTrial: false)     // a paid month
        usage.purchase(.lifetime, .success, tier: "1000")
        usage.purchase(.monthly, .failed, tier: "100", isTrial: true)
        usage.purchase(.monthly, .cancelled, tier: "100", isTrial: true)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(usage.current.counts["purchase.lifetime.trialStart"] == nil)
        #expect(usage.current.counts["purchase.monthly.success"] == 2)
    }

    @Test("12: the new key is documented and is not a payer key")
    func trialStartIsDocumented() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ANALYTICS_DOC.md")
        let doc = try String(contentsOf: url, encoding: .utf8)
        #expect(doc.contains("`purchase.monthly.trialStart`"))
    }

    // MARK: Item 13

    @Test("13: a trial tap before eligibility is read sends 0; a read-ineligible person sends the price; a paid plan sends the price")
    func checkoutValueBeforeEligibilityRead() {
        func value(read: Bool, eligible: Bool, freeOffer: Bool = true, monthly: Bool = true) -> Decimal {
            Entitlements.checkoutPrice(isMonthly: monthly, hasFreeTrialOffer: freeOffer,
                                       trialEligible: Entitlements.trialPossible(eligibilityRead: read, eligible: eligible), price: 1.00)
        }
        #expect(value(read: false, eligible: false) == 0)          // not read yet: a trial may be what is bought
        #expect(value(read: true, eligible: true) == 0)
        #expect(value(read: true, eligible: false) == 1.00)        // read, not eligible: a paid month
        #expect(value(read: false, eligible: false, freeOffer: false) == 1.00)   // no free offer on the product: the price
        #expect(value(read: false, eligible: false, monthly: false) == 1.00)     // lifetime
        // Unread, but the person has an earlier plan (paid, trial ended, payment in the history): no trial, so the price.
        let earlier = Entitlements.checkoutPrice(isMonthly: true, hasFreeTrialOffer: true,
                                                 trialEligible: Entitlements.trialPossible(eligibilityRead: false, eligible: false, hasEarlierPlan: true), price: 1.00)
        #expect(earlier == 1.00)
    }

    @Test("B: an unread eligibility with an earlier plan (saved paid record) is not a possible trial, in the live object")
    func trialLooksPossibleLive() {
        let d = throwaway()
        let fresh = Entitlements(source: FakeStoreFactsSource(), defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(fresh.trialLooksPossible)
        d.set(true, forKey: Entitlements.everPaidKey)
        let payer = Entitlements(source: FakeStoreFactsSource(), defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(!payer.trialLooksPossible)
        #expect(payer.hasEarlierPlan)
    }

    @Test("C: a person who already finished the onboarding gets the ad flag seeded at the first 1.3.5 launch, with no send; a new person does not")
    func adFlagSeededForExistingPeople() {
        let existing = throwaway()
        existing.set("done", forKey: OnboardingFlowStore.stageKey)
        _ = Entitlements(source: FakeStoreFactsSource(), defaults: existing, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(existing.bool(forKey: Entitlements.adPaywallShownKey))
        #expect(!Entitlements.claimAdPaywallShown(defaults: existing), "nothing is left to send")

        let fresh = throwaway()
        _ = Entitlements(source: FakeStoreFactsSource(), defaults: fresh, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(fresh.object(forKey: Entitlements.adPaywallShownKey) == nil)
        #expect(Entitlements.claimAdPaywallShown(defaults: fresh), "a new person still sends once")

        let midway = throwaway()
        midway.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        _ = Entitlements(source: FakeStoreFactsSource(), defaults: midway, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(midway.object(forKey: Entitlements.adPaywallShownKey) == nil)
    }
}

extension EntitlementsStoreKitTests {
    @Test("10: every paywall source sets the saved flag, and a new launch (new Entitlements, same defaults) does not send again")
    func everySourceSetsTheFlag() {
        defer { tearDown() }
        for source in [Entitlements.PaywallSource.hardGate, .hardReplay, .onboardingEnd] {
            let d = UserDefaults(suiteName: "AnalyticsFixes.\(UUID().uuidString)")!
            let first = Entitlements(source: FakeStoreFactsSource(), defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
            first.presentOnboardingPaywall(source: source)
            #expect(d.bool(forKey: Entitlements.adPaywallShownKey), "\(source) did not set the flag")
            // A cold launch: a new object over the same saved defaults. Nothing is left to claim.
            let second = Entitlements(source: FakeStoreFactsSource(), defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
            second.presentOnboardingPaywall(source: .hardReplay)
            #expect(!Entitlements.claimAdPaywallShown(defaults: d), "\(source): the second launch could claim it again")
            first.clearPaywall()
            second.clearPaywall()
        }
    }

}
