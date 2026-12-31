//
//  SavingsPathUsageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The analytics of the savings path: the new keys, the keys that stop, the band and the trail words. No StoreKit.
@Suite("SavingsPathUsageTests", .serialized)
@MainActor
struct SavingsPathUsageTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let offer = SavingsTest.offer

    private func makeUsage() -> Usage {
        let name = "SavingsPathUsageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return Usage(defaults: defaults)
    }

    /// No key of the old numbers screen: they stop in 1.3.15 and are never reused.
    private func expectNoStoppedKey(_ usage: Usage) {
        let keys = Array(usage.current.counts.keys) + Array(usage.current.facts.keys)
        for key in keys {
            #expect(!key.hasPrefix("savings.paywallDue") && !key.hasPrefix("savings.outcome") && !key.hasPrefix("savings.tier")
                    && !key.hasPrefix("savings.prices") && !key.hasPrefix("savings.libraryGB") && !key.hasPrefix("savings.deleteGB")
                    && !key.hasPrefix("savings.skip.") && !key.hasPrefix("savings.shown") && !key.hasPrefix("savings.startSaving")
                    && !key.hasPrefix("savings.years") && !key.hasPrefix("onboarding.screen.savings.")
                    && !key.hasPrefix("paywall.messageSheet"), "\(key)")
        }
    }

    @Test("Shown: the counters by entry and the four install facts; no money amount and no size")
    func shown() {
        let usage = makeUsage()
        usage.track(.savingsDue(.shown(offer, .pile), replay: false))
        #expect(usage.current.counts["savingsPath.due"] == 1)
        #expect(usage.current.counts["savingsPath.shown"] == 1)
        #expect(usage.current.counts["savingsPath.shown.from.onboardingEnd"] == 1)
        #expect(usage.installFact("savingsPath.variant") == "pile")
        #expect(usage.installFact("savingsPath.plan") == "2TB")
        #expect(usage.installFact("savingsPath.prices") == "USA")
        #expect(usage.installFact("savingsPath.outcome") == "shown")
        #expect(usage.current.facts["savingsPath.variant"] == "pile", "the open session holds it too")
        for (_, value) in usage.current.facts {
            #expect(!value.contains("$") && !["84", "120", "1000", "860"].contains(value), "\(value)")
        }
        expectNoStoppedKey(usage)
    }

    @Test("The variant fact is written once; the plan follows the last path")
    func variantOnce() {
        let usage = makeUsage()
        usage.track(.savingsDue(.shown(offer, .chat), replay: false))
        usage.track(.savingsDue(.shown(offer, .pile), replay: true))
        #expect(usage.installFact("savingsPath.variant") == "chat")
        #expect(usage.current.counts["savingsPath.shown.from.hardReplay"] == 1)
        #expect(usage.current.counts["savingsPath.shown"] == 2)
    }

    @Test("Skipped: one counter per reason and the outcome; a skip never replaces shown; no variant")
    func skipped() {
        for reason in SavingsSkipReason.allCases {
            let usage = makeUsage()
            usage.track(.savingsDue(.skipped(reason), replay: false))
            #expect(usage.current.counts["savingsPath.due"] == 1, "\(reason)")
            #expect(usage.current.counts["savingsPath.skip.\(reason.rawValue)"] == 1, "\(reason)")
            #expect(usage.installFact("savingsPath.outcome") == "skip.\(reason.rawValue)", "\(reason)")
            #expect(usage.installFact("savingsPath.variant") == nil && usage.installFact("savingsPath.plan") == nil)
            usage.track(.savingsDue(.shown(offer, .chat), replay: false))
            usage.track(.savingsDue(.skipped(reason), replay: true))
            #expect(usage.installFact("savingsPath.outcome") == "shown", "\(reason)")
            expectNoStoppedKey(usage)
        }
    }

    @Test("The price behind the last step has its own counter")
    func priceShown() {
        let usage = makeUsage()
        usage.savingsPriceShown()
        #expect(usage.current.counts["savingsPath.priceShown"] == 1)
    }

    @Test("The generic screen keys work for every path screen")
    func genericKeys() {
        for screen in OnboardingScreen.allCases where screen.isSavingsPath {
            let usage = makeUsage()
            usage.onboardingScreenShown(screen, at: t0)
            usage.onboardingScreenLeft(screen, via: .continue, at: t0.addingTimeInterval(7.4))
            let c = usage.current.counts
            #expect(c["onboarding.screen.\(screen.rawValue).shown"] == 1)
            #expect(c["onboarding.screen.\(screen.rawValue).continue"] == 1)
            #expect(c["onboarding.screen.\(screen.rawValue).seconds"] == 7)
            #expect(c["onboarding.screen.\(screen.rawValue).timed"] == 1)
            usage.track(.closedByUnlock(screen))
            #expect(usage.current.counts["onboarding.screen.\(screen.rawValue).unlocked"] == 1)
            #expect(usage.installFact("onboardingPaywallResult") == "autoSkipped")
        }
    }

    @Test("Estimator facts keep their names")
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

    @Test("The band of the path's visit and the later band have separate keys; only the first marks the visit")
    func bandKeys() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShownLater(source: .onboardingEnd)
        usage.purchase(.lifetime, .success, from: .onboardingEnd)
        #expect(usage.current.counts["paywall.savingsBand.later"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.later.from.onboardingEnd"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.shown"] == nil)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == nil)

        usage.paywallShown(.onboardingEnd, at: t0.addingTimeInterval(10))
        usage.savingsBandShown(source: .onboardingEnd)
        usage.savingsBandDroppedCompact()
        usage.purchase(.lifetime, .success, from: .onboardingEnd)
        #expect(usage.current.counts["paywall.savingsBand.shown"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.shown.from.onboardingEnd"] == 1)
        #expect(usage.current.counts["paywall.savingsBand.droppedCompact"] == 1)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == 1)
    }

    @Test("afterSavings needs the paywall source of the path's visit")
    func afterSavingsNeedsASource() {
        let usage = makeUsage()
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.savingsBandShown(source: .onboardingEnd)
        usage.paywallClosed(.purchased, at: t0.addingTimeInterval(5))
        usage.purchase(.lifetime, .success)
        usage.purchase(.lifetime, .success, from: .settings)
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == nil)
        usage.purchase(.lifetime, .success, from: .onboardingEnd)   // the success that runs after the close
        #expect(usage.current.counts["purchase.lifetime.success.afterSavings"] == 1)
    }

    @Test("Trail words: a skip reason, and nothing for the events the generic words cover")
    func trailWords() {
        #expect(OnboardingTrail.word(for: .screenShown(.savingsAmount)) == "savingsAmount")
        #expect(OnboardingTrail.word(for: .screenLeft(.savingsPile, via: .continue)) == "savingsPile.continue")
        for reason in SavingsSkipReason.allCases {
            let word = OnboardingTrail.word(for: .savingsDue(.skipped(reason), replay: false))
            #expect(word == "savingsPath.skip.\(reason.rawValue)")
            #expect((word?.count ?? 99) <= OnboardingTrail.maxWordLength)
            #expect(word == word.map(OnboardingTrail.clean), "a clean word")
        }
        #expect(OnboardingTrail.word(for: .savingsDue(.shown(offer, .chat), replay: false)) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateMs(10)) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateTimedOut) == nil)
        #expect(OnboardingTrail.word(for: .savingsEstimateFewSamples) == nil)
    }
}
