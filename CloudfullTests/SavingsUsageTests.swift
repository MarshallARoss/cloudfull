//
//  SavingsUsageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The numbers screen analytics (1.3.12): every key of the spec's section 7.4, the `savings.outcome` rule, the trail
/// words, and the first-run versus replay split. Each test builds its own `Usage` on throwaway defaults.
@Suite("SavingsUsageTests", .serialized)
@MainActor
struct SavingsUsageTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeUsage() -> Usage {
        let name = "SavingsUsageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return Usage(defaults: defaults)
    }

    private let offer = SavingsOffer(
        libraryGB: 310, photos: 44_801, videos: 3_412, fits: .tb2, smaller: .gb200, deleteGB: 115,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 120, yearlySaving: 84)

    @Test("savingsDue shown: the counter, the outcome and the four facts; no money amount")
    func dueShown() {
        let usage = makeUsage()
        usage.track(.savingsDue(.shown(offer), replay: false))
        #expect(usage.current.counts["savings.paywallDue"] == 1)
        #expect(usage.current.counts["savings.shown.replay"] == nil)
        #expect(usage.installFact("savings.outcome") == "shown")
        #expect(usage.installFact("savings.tier") == "2TB")
        #expect(usage.installFact("savings.prices") == "USA")
        #expect(usage.installFact("savings.libraryGB") == "310")
        #expect(usage.installFact("savings.deleteGB") == "115")
        #expect(usage.current.facts["savings.outcome"] == "shown", "the open session holds it too")
        // No fact or count holds a money amount.
        for (_, value) in usage.current.facts where value.contains("$") || value == "84" || value == "120" {
            Issue.record("a money amount leaked: \(value)")
        }
    }

    @Test("savingsDue shown in a hard replay adds savings.shown.replay")
    func dueShownReplay() {
        let usage = makeUsage()
        usage.track(.savingsDue(.shown(offer), replay: true))
        #expect(usage.current.counts["savings.paywallDue"] == 1)
        #expect(usage.current.counts["savings.shown.replay"] == 1)
    }

    @Test("savingsDue skipped: one counter per reason and the outcome fact")
    func dueSkipped() {
        for reason in SavingsSkipReason.allCases {
            let usage = makeUsage()
            usage.track(.savingsDue(.skipped(reason), replay: false))
            #expect(usage.current.counts["savings.paywallDue"] == 1, "\(reason)")
            #expect(usage.current.counts["savings.skip.\(reason.rawValue)"] == 1, "\(reason)")
            #expect(usage.installFact("savings.outcome") == "skip.\(reason.rawValue)", "\(reason)")
            #expect(usage.installFact("savings.tier") == nil)
        }
    }

    @Test("savings.outcome: shown replaces a skip, a skip never replaces shown")
    func outcomeUpgradeRule() {
        let usage = makeUsage()
        usage.track(.savingsDue(.skipped(.notReady), replay: false))
        #expect(usage.installFact("savings.outcome") == "skip.notReady")
        usage.track(.savingsDue(.skipped(.underFifty), replay: false))
        #expect(usage.installFact("savings.outcome") == "skip.underFifty", "a skip may replace a skip")
        usage.track(.savingsDue(.shown(offer), replay: false))
        #expect(usage.installFact("savings.outcome") == "shown")
        usage.track(.savingsDue(.skipped(.notReady), replay: true))
        #expect(usage.installFact("savings.outcome") == "shown", "a later skip never replaces shown")
        #expect(usage.current.counts["savings.skip.notReady"] == 2, "the counters still count every skip")
    }

    @Test("Start saving: the years key, and the replay key only in a hard replay")
    func startSaving() {
        let usage = makeUsage()
        usage.track(.savingsStartSaving(years: 5, replay: false))
        usage.track(.savingsStartSaving(years: 10, replay: true))
        usage.track(.savingsStartSaving(years: 1, replay: false))
        #expect(usage.current.counts["savings.startSaving.years.5"] == 1)
        #expect(usage.current.counts["savings.startSaving.years.10"] == 1)
        #expect(usage.current.counts["savings.startSaving.years.1"] == 1)
        #expect(usage.current.counts["savings.startSaving.replay"] == 1)
    }

    @Test("A year change counts savings.years.<n>")
    func yearsKey() {
        let usage = makeUsage()
        usage.track(.savingsYears(10))
        usage.track(.savingsYears(10))
        usage.track(.savingsYears(1))
        #expect(usage.current.counts["savings.years.10"] == 2)
        #expect(usage.current.counts["savings.years.1"] == 1)
        #expect(usage.current.counts["savings.years.5"] == nil)
    }

    @Test("Estimator facts: milliseconds, the 4 s limit and too few samples")
    func estimateKeys() {
        let usage = makeUsage()
        usage.track(.savingsEstimateMs(1834))
        usage.track(.savingsEstimateTimedOut)
        usage.track(.savingsEstimateFewSamples)
        #expect(usage.current.facts["savings.estimateMs"] == "1834")
        #expect(usage.current.counts["savings.estimate.timedOut"] == 1)
        #expect(usage.current.counts["savings.estimate.fewSamples"] == 1)
        usage.track(.savingsEstimateMs(-5))
        #expect(usage.current.facts["savings.estimateMs"] == "0")
    }

    @Test("The band: shown keys by source, the trail word, and the compact drop")
    func bandKeys() {
        let usage = makeUsage()
        usage.savingsBandShown(source: .onboardingEnd)
        usage.savingsBandShown(source: .hardReplay)
        usage.savingsBandDroppedCompact()
        #expect(usage.current.counts["paywall.savingsBand.shown"] == 2)
        #expect(usage.current.counts["paywall.savingsBand.shown.from.onboardingEnd"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.shown.from.hardReplay"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.droppedCompact"] == 1)
    }

    @Test("afterSavings: a trial start and a lifetime sale on a paywall that showed the band")
    func afterSavings() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShown(source: .onboardingEnd)
        usage.purchase(.monthly, .success, from: .onboardingEnd, isTrial: true)
        usage.purchase(.lifetime, .success, from: .onboardingEnd)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1, "the old key keeps its meaning")
        #expect(usage.current.counts["purchase.monthly.trialStart.afterSavings"] == 1)
        #expect(usage.current.counts["purchase.lifetime.success"] == 1)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == 1)
    }

    @Test("afterSavings in the REAL order: band shown, the paywall closes as purchased, then the success runs")
    func afterSavingsRealOrder() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShown(source: .onboardingEnd)
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(12))   // `paywallRequest = nil` closes the visit first
        usage.purchase(.monthly, .success, from: .onboardingEnd, isTrial: true)
        usage.purchase(.lifetime, .success, from: .onboardingEnd)
        #expect(usage.current.counts["purchase.monthly.trialStart.afterSavings"] == 1)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == 1)
    }

    @Test("afterSavings: a sale with no paywall raise (no source) does not count, even when the band flag is still set")
    func afterSavingsNeedsASource() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShown(source: .onboardingEnd)
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(5))
        usage.purchase(.monthly, .success, isTrial: true)
        usage.purchase(.lifetime, .success)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(usage.current.counts["purchase.monthly.trialStart.afterSavings"] == nil)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == nil)

        // A later Settings sale in the same process (the band flag is still set) is not a numbers-screen sale.
        let settings = makeUsage()
        settings.paywallShown(.onboardingEnd, at: t0)
        settings.savingsBandShown(source: .onboardingEnd)
        settings.purchase(.monthly, .success, from: .settings, isTrial: true)
        settings.purchase(.lifetime, .success, from: .settings)
        #expect(settings.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(settings.current.counts["purchase.monthly.trialStart.afterSavings"] == nil)
        #expect(settings.current.counts["purchase.lifetime.success.afterSavings"] == nil)
    }

    @Test("afterSavings: nothing on a paywall without the band, and the band does not carry to the next paywall")
    func afterSavingsNeedsTheBand() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.purchase(.monthly, .success, from: .onboardingEnd, isTrial: true)
        usage.purchase(.lifetime, .success, from: .onboardingEnd)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(usage.current.counts["purchase.monthly.trialStart.afterSavings"] == nil)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == nil)

        let next = makeUsage()
        next.paywallShown(.onboardingEnd, at: t0)
        next.savingsBandShown(source: .onboardingEnd)
        next.paywallClosed(.dismissed, at: t0.addingTimeInterval(5))
        next.paywallShown(.hardGate, at: t0.addingTimeInterval(10))
        next.purchase(.monthly, .success, from: .hardGate, isTrial: true)
        #expect(next.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(next.current.counts["purchase.monthly.trialStart.afterSavings"] == nil, "a new paywall visit resets the band")
    }

    @Test("A paid month (not a trial) is not a trial start after savings")
    func paidMonthIsNotTrialStart() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShown(source: .onboardingEnd)
        usage.purchase(.monthly, .success, from: .onboardingEnd, isTrial: false)
        #expect(usage.current.counts["purchase.monthly.trialStart.afterSavings"] == nil)
    }

    @Test("closedByUnlock on the numbers screen: the generic key and the paywall step result")
    func closedByUnlockOnSavings() {
        let usage = makeUsage()
        usage.track(.closedByUnlock(.savings))
        #expect(usage.current.counts["onboarding.screen.savings.unlocked"] == 1)
        #expect(usage.installFact("onboardingPaywallResult") == "autoSkipped")
    }

    @Test("Generic screen keys work for the new screen and button: shown, startSaving, seconds")
    func genericKeys() {
        let usage = makeUsage()
        usage.onboardingScreenShown(.savings, at: t0)
        usage.onboardingScreenLeft(.savings, via: .startSaving, at: t0.addingTimeInterval(7.4))
        let c = usage.current.counts
        #expect(c["onboarding.screen.savings.shown"] == 1)
        #expect(c["onboarding.screen.savings.startSaving"] == 1)
        #expect(c["onboarding.screen.savings.seconds"] == 7)
        #expect(c["onboarding.screen.savings.timed"] == 1)
    }

    @Test("Trail words: the skip reason, the year, and nothing for the events the generic words cover")
    func trailWords() {
        #expect(OnboardingTrail.word(for: .screenShown(.savings)) == "savings")
        #expect(OnboardingTrail.word(for: .screenLeft(.savings, via: .startSaving)) == "savings.startSaving")
        #expect(OnboardingTrail.word(for: .closedByUnlock(.savings)) == "savings.unlocked")
        for reason in SavingsSkipReason.allCases {
            let word = OnboardingTrail.word(for: .savingsDue(.skipped(reason), replay: false))
            #expect(word == "savings.skip.\(reason.rawValue)")
            #expect((word?.count ?? 99) <= OnboardingTrail.maxWordLength)
            #expect(word == word.map(OnboardingTrail.clean), "a clean word")
        }
        for years in [1, 5, 10] { #expect(OnboardingTrail.word(for: .savingsYears(years)) == "savings.y\(years)") }
        #expect(OnboardingTrail.word(for: .savingsDue(.shown(offer), replay: false)) == nil)
        #expect(OnboardingTrail.word(for: .savingsStartSaving(years: 5, replay: false)) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateMs(10)) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateTimedOut) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateFewSamples) == nil)
    }

    @Test("The existing keys keep their names: a plain paywall visit adds no savings key")
    func existingKeysUnchanged() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.purchase(.monthly, .success, from: .onboardingEnd, isTrial: true)
        #expect(usage.current.counts["paywall.shown.onboardingEnd"] == 1)
        #expect(usage.current.counts["purchase.monthly.trialStart"] == 1)
        #expect(usage.current.counts.keys.allSatisfy { !$0.hasPrefix("savings.") && !$0.hasSuffix(".afterSavings") })
    }
}
