//
//  PaywallSourceUsageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import Foundation
@testable import Cloudfull

/// The paywall and purchase keys that carry the paywall source (K16 to K24) and the install
/// facts F4 and F6. Each test builds its own `Usage` on throwaway defaults.
@Suite("PaywallSourceUsageTests", .serialized)
@MainActor
struct PaywallSourceUsageTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func throwawayDefaults() -> UserDefaults {
        let name = "PaywallSourceUsageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeUsage(_ defaults: UserDefaults? = nil) -> Usage { Usage(defaults: defaults ?? throwawayDefaults()) }

    @Test("K16: the scroll key carries the source")
    func scrolledKey() {
        let usage = makeUsage()
        usage.paywallScrolled(.onboardingEnd)
        #expect(usage.current.counts["paywall.scrolled.from.onboardingEnd"] == 1)
    }

    @Test("K20: each dead end counts under its reason and source; no source counts nothing")
    func deadEndKeys() {
        let usage = makeUsage()
        usage.paywallDeadEnd(.productsFailed, source: .keep)
        usage.paywallDeadEnd(.paymentsOff, source: .onboardingEnd)
        usage.paywallDeadEnd(.askToBuyPending, source: .settings)
        usage.paywallDeadEnd(.productsFailed, source: nil)
        let c = usage.current.counts
        #expect(c["paywall.deadEnd.productsFailed.from.keep"] == 1)
        #expect(c["paywall.deadEnd.paymentsOff.from.onboardingEnd"] == 1)
        #expect(c["paywall.deadEnd.askToBuyPending.from.settings"] == 1)
        #expect(c.keys.filter { $0.hasPrefix("paywall.deadEnd.") }.count == 3)
    }

    @Test("K21 and K22: a card that is unavailable, and plans that are not ready")
    func cardKeys() {
        let usage = makeUsage()
        usage.paywallCardUnavailable(.monthly)
        usage.paywallCardUnavailable(.lifetime)
        usage.paywallCardsNotReady()
        let c = usage.current.counts
        #expect(c["paywall.cardUnavailable.monthly"] == 1)
        #expect(c["paywall.cardUnavailable.lifetime"] == 1)
        #expect(c["paywall.cardsNotReady"] == 1)
    }

    @Test("K17 and K18: the start and the sheet outcomes carry the source and never end in .success or .started")
    func purchaseSourceKeys() {
        let usage = makeUsage()
        usage.purchaseStarted(.lifetime, from: .share)
        usage.purchaseOutcomeFrom(.lifetime, "cancelFrom", .share)
        usage.purchaseOutcomeFrom(.monthly, "pendingFrom", .onboardingEnd)
        usage.purchaseOutcomeFrom(.monthly, "unverifiedFrom", .keep)
        usage.purchaseStarted(.monthly, from: nil)
        usage.purchaseOutcomeFrom(.monthly, "cancelFrom", nil)
        let c = usage.current.counts
        #expect(c["purchase.lifetime.startFrom.share"] == 1)
        #expect(c["purchase.lifetime.cancelFrom.share"] == 1)
        #expect(c["purchase.monthly.pendingFrom.onboardingEnd"] == 1)
        #expect(c["purchase.monthly.unverifiedFrom.keep"] == 1)
        #expect(c.keys.filter { $0.hasPrefix("purchase.") }.count == 4)
        #expect(!c.keys.contains { $0.hasPrefix("purchase.") && ($0.hasSuffix(".success") || $0.hasSuffix(".started")) })
    }

    @Test("K19: a restore outcome carries the source; tapped and no source count nothing")
    func restoreFromKeys() {
        let usage = makeUsage()
        usage.restoreFrom(.restored, .onboardingEnd)
        usage.restoreFrom(.nothingFound, .keep)
        usage.restoreFrom(.failed, .settings)
        usage.restoreFrom(.tapped, .keep)
        usage.restoreFrom(.restored, nil)
        let c = usage.current.counts
        #expect(c["restore.restored.from.onboardingEnd"] == 1)
        #expect(c["restore.nothingFound.from.keep"] == 1)
        #expect(c["restore.failed.from.settings"] == 1)
        #expect(c.keys.filter { $0.hasPrefix("restore.") }.count == 3)
    }

    @Test("K23: the error reason mapping")
    func purchaseErrorReasons() {
        #expect(Entitlements.purchaseErrorReason(StoreKitError.networkError(URLError(.notConnectedToInternet))) == "network")
        #expect(Entitlements.purchaseErrorReason(StoreKitError.notAvailableInStorefront) == "notAvailableInStorefront")
        #expect(Entitlements.purchaseErrorReason(StoreKitError.systemError(NSError(domain: "test", code: 1))) == "systemError")
        #expect(Entitlements.purchaseErrorReason(StoreKitError.notEntitled) == "notEntitled")
        #expect(Entitlements.purchaseErrorReason(StoreKitError.unsupported) == "unsupported")
        #expect(Entitlements.purchaseErrorReason(StoreKitError.unknown) == "other")
        #expect(Entitlements.purchaseErrorReason(NSError(domain: "test", code: 2)) == "other")
        #expect(Entitlements.purchaseErrorReason(nil) == "other")
        let usage = makeUsage()
        usage.purchaseError("network")
        #expect(usage.current.counts["purchaseError.network"] == 1)
    }

    @Test("K24: the owner mapping, and the key")
    func purchaseOwners() {
        let mine = UUID()
        #expect(Entitlements.purchaseOwner(isFamilyShared: true, token: mine, installToken: mine) == "familyShared")
        #expect(Entitlements.purchaseOwner(isFamilyShared: false, token: nil, installToken: mine) == "noToken")
        #expect(Entitlements.purchaseOwner(isFamilyShared: false, token: mine, installToken: mine) == "thisInstall")
        #expect(Entitlements.purchaseOwner(isFamilyShared: false, token: UUID(), installToken: mine) == "otherInstall")
        let usage = makeUsage()
        usage.purchaseElsewhere(.monthly, owner: "otherInstall")
        #expect(usage.current.counts["purchaseElsewhere.monthly.otherInstall"] == 1)
    }

    @Test("F4: the onboarding paywall result mapping")
    func onboardingPaywallResultTable() {
        typealias E = Entitlements
        #expect(E.onboardingPaywallResult(.dismissed, deadEnds: []) == "dismissed")
        #expect(E.onboardingPaywallResult(.dismissed, deadEnds: [.productsFailed]) == "dismissedNoPlans")
        #expect(E.onboardingPaywallResult(.dismissed, deadEnds: [.paymentsOff]) == "dismissedNoPlans")
        #expect(E.onboardingPaywallResult(.dismissed, deadEnds: [.askToBuyPending]) == "dismissedPending")
        #expect(E.onboardingPaywallResult(.dismissed, deadEnds: [.productsFailed, .askToBuyPending]) == "dismissedPending")
        #expect(E.onboardingPaywallResult(.purchased, deadEnds: [.askToBuyPending]) == "purchased")
        #expect(E.onboardingPaywallResult(.restored, deadEnds: []) == "restored")
        #expect(E.onboardingPaywallResult(.unlockedElsewhere, deadEnds: []) == "unlockedElsewhere")
        #expect(E.onboardingPaywallResult(.lost, deadEnds: []) == "lost")
    }

    @Test("F4: a settled unlock that skips the paywall step stores autoSkipped, and the other skips do not")
    func autoSkippedFact() {
        let usage = makeUsage()
        usage.onboardingAutoSkipped(.notifications)
        #expect(usage.installFact("onboardingPaywallResult") == nil)
        usage.onboardingAutoSkipped(.subscribe)
        #expect(usage.installFact("onboardingPaywallResult") == "autoSkipped")
        #expect(usage.current.facts["onboardingPaywallResult"] == "autoSkipped")
    }

    @Test("F6: the days to a later rail paywall are set once, and only for a rail source after F4")
    func daysToPaywallAfterOnboarding() {
        let usage = makeUsage()
        usage.paywallShown(.keep, at: t0)   // F4 unknown yet
        usage.paywallClosed(.dismissed, at: t0)
        #expect(usage.installFact("daysToFirst.paywallAfterOnboarding") == nil)
        usage.setInstallFact("onboardingPaywallResult", "dismissed")
        usage.paywallShown(.settings, alreadyUnlocked: false, at: t0)   // not a rail source
        usage.paywallClosed(.dismissed, at: t0)
        usage.paywallShown(.onboardingEnd, at: t0)
        usage.paywallClosed(.dismissed, at: t0)
        #expect(usage.installFact("daysToFirst.paywallAfterOnboarding") == nil)
        usage.paywallShown(.delete, at: t0)
        usage.paywallClosed(.dismissed, at: t0)
        #expect(usage.installFact("daysToFirst.paywallAfterOnboarding") == "0")
        #expect(usage.current.facts["daysToFirst.paywallAfterOnboarding"] == "0")
        usage.setInstallFact("daysToFirst.paywallAfterOnboarding", "7")   // pretend a later day
        usage.paywallShown(.share, at: t0)
        #expect(usage.installFact("daysToFirst.paywallAfterOnboarding") == "7")   // written once
    }

    @Test("Install facts are written into the next session by appOpened, and survive a new Usage")
    func installFactsReachNextSession() {
        let defaults = throwawayDefaults()
        let usage = makeUsage(defaults)
        usage.setInstallFact("onboardingPaywallResult", "purchased")
        usage.beginSession(cold: false)
        #expect(usage.current.facts["onboardingPaywallResult"] == nil)   // a fresh session starts empty
        usage.appOpened(cold: false, defaultTab: "videos", openMuted: true, liveDefaultOn: false, reminderOn: false, reminderHour: nil)
        #expect(usage.current.facts["onboardingPaywallResult"] == "purchased")
        // A new process: the store reads the same dictionary.
        let again = makeUsage(defaults)
        #expect(again.installFact("onboardingPaywallResult") == "purchased")
        #expect(again.installFact("nothingHere") == nil)
        #expect(usage.daysSinceInstallNow() == 0)
    }
}
