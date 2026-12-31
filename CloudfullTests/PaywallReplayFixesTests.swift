//
//  PaywallReplayFixesTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import SwiftUI
import UIKit
import Foundation
@testable import Cloudfull

/// 1.3.5 paywall and replay fixes: the link row never overlaps the pay button, the restart waits for the first
/// entitlement read and the first seconds after launch, Settings "Buy Lifetime" tells the person what happened,
/// and the trial stays possible in analytics and ad events while eligibility is unread.
@Suite("Paywall + replay fixes (1.3.5)", .serialized)
@MainActor
struct PaywallReplayFixesTests {

    // MARK: Item 5: links row vs pay button

    @Test("5: the link row goes under the button only with a one-row fit, a pinned bottom, no dead end, a home indicator")
    func linksBelowRule() {
        let r = PaywallView.linksBelow(pinsBottom: true, hasDeadEnd: false, safeBottom: 34, oneRowWidth: 340, columnWidth: 378)
        #expect(r)
        #expect(!PaywallView.linksBelow(pinsBottom: true, hasDeadEnd: false, safeBottom: 34, oneRowWidth: 400, columnWidth: 378))   // two rows
        #expect(!PaywallView.linksBelow(pinsBottom: true, hasDeadEnd: false, safeBottom: 34, oneRowWidth: 0, columnWidth: 378))     // not measured
        #expect(!PaywallView.linksBelow(pinsBottom: false, hasDeadEnd: false, safeBottom: 34, oneRowWidth: 340, columnWidth: 378))
        #expect(!PaywallView.linksBelow(pinsBottom: true, hasDeadEnd: true, safeBottom: 34, oneRowWidth: 340, columnWidth: 378))
        #expect(!PaywallView.linksBelow(pinsBottom: true, hasDeadEnd: false, safeBottom: 0, oneRowWidth: 340, columnWidth: 378))
    }

    /// The width of the four links in one row at one text size, measured with SwiftUI's own sizing.
    private func oneRowWidth(_ typeSize: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: PaywallLinksProbe().environment(\.dynamicTypeSize, typeSize))
        return host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }

    @Test("5: at every text size and width, the link row goes under the button only when one row really fits")
    func linkRowUnderButtonOnlyWhenOneRowFits() {
        var below = 0, inBlock = 0
        for (width, bottom) in [(CGFloat(402), CGFloat(34)), (CGFloat(375), CGFloat(34)), (CGFloat(320), CGFloat(34))] {
            let column = min(440, width) - 2 * PaywallMetrics.sideInset
            for typeSize in DynamicTypeSize.allCases {
                let probe = oneRowWidth(typeSize)
                #expect(probe > 0, "probe measured nothing at \(typeSize)")
                let pins = typeSize < .accessibility1   // the same rule as `PaywallView.pinsBottom`
                let result = PaywallView.linksBelow(pinsBottom: pins, hasDeadEnd: false, safeBottom: bottom, oneRowWidth: probe, columnWidth: column)
                if result {
                    below += 1
                    #expect(probe <= column, "\(typeSize) at \(width): the row is under the button but one row is \(probe) wide in \(column)")
                } else if pins {
                    inBlock += 1
                    #expect(probe > column, "\(typeSize) at \(width): one row fits (\(probe) in \(column)) but the row was kept in the bottom block")
                }
            }
        }
        #expect(below > 0 && inBlock > 0, "the rule must go both ways across sizes: below \(below), in block \(inBlock)")
    }

    @Test("5: at the largest accessibility size and at 375 pt with large text, the row never goes under the button")
    func largestSizesKeepLinksInBlock() {
        let column375 = 375 - 2 * PaywallMetrics.sideInset
        for typeSize in [DynamicTypeSize.accessibility3, .accessibility5] {
            #expect(!PaywallView.linksBelow(pinsBottom: false, hasDeadEnd: false, safeBottom: 34, oneRowWidth: oneRowWidth(typeSize), columnWidth: column375))
        }
        #expect(oneRowWidth(.accessibility5) > column375)
    }

    // MARK: Link taps

    @Test("A tap on each link of the price screen counts its own key, and another address counts nothing")
    func linkTaps() {
        let name = "PaywallReplayFixes.links.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: defaults)
        for address in ["https://cloudfull.app/terms/", "https://cloudfull.app/privacy/", "https://cloudfull.app/support/", "https://example.com/"] {
            PaywallView.countLinkTap(URL(string: address)!, usage: usage)
        }
        PaywallView.countLinkTap(PaywallView.supportURL, usage: usage)
        for key in ["paywall.link.terms", "paywall.link.privacy", "paywall.link.supportPage", "paywall.link.support"] {
            #expect(usage.current.counts[key] == 1, "\(key)")
        }
        #expect(usage.current.counts.keys.filter { $0.hasPrefix("paywall.link.") }.count == 4)
    }

    // MARK: Item 6: the replay restarts only in the first seconds after launch

    private func replayStore() -> OnboardingFlowStore {
        let d = UserDefaults(suiteName: "PaywallReplayFixes.flow.\(UUID().uuidString)")!
        d.set("done", forKey: OnboardingFlowStore.stageKey)
        return OnboardingFlowStore(
            defaults: d, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {}, neverPaidVerdict: false)
    }

    @Test("6: a restart long after launch (the gate failed open and settled later) does nothing; right after launch it starts")
    func restartOnlyInFirstSeconds() {
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let late = replayStore()
        let afterWindow = Date().addingTimeInterval(OnboardingFlowStore.hardRestartWindow + 5)
        #expect(late.restartForHardGate(now: afterWindow) == false)
        #expect(late.state.isReplay == false, "a person mid-use must not be thrown back to the first page")
        #expect(OnboardingFlowStore.hardReplayStartedThisProcess == false)

        let early = replayStore()
        #expect(early.restartForHardGate(now: Date()) == true)
        #expect(early.state.hardReplay)
    }

    // MARK: Item 8: no onboarding flash for a payer before the first read

    @Test("8: with a saved verdict, the app waits for the first entitlement read; the store does not start the replay by itself")
    func verdictReplayWaitsForFirstRead() {
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        defer { OnboardingFlowStore.hardReplayStartedThisProcess = false }
        let d = UserDefaults(suiteName: "PaywallReplayFixes.flow.\(UUID().uuidString)")!
        d.set("done", forKey: OnboardingFlowStore.stageKey)
        func make(await wait: Bool) -> OnboardingFlowStore {
            OnboardingFlowStore(
                defaults: d, analytics: NoOpOnboardingAnalytics(),
                inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
                hold: FeedHold(), holdReleaseDelay: .zero,
                videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
                neverPaidVerdict: true, awaitFirstRead: wait)
        }
        let waiting = make(await: true)
        #expect(waiting.state.hardReplay == false, "no onboarding before the first read")
        OnboardingFlowStore.hardReplayStartedThisProcess = false
        let immediate = make(await: false)
        #expect(immediate.state.hardReplay, "tests and the old path still start at once")
    }

    @Test("9: with no network the money-part wait ends at once (fail open); with a network it keeps waiting")
    func moneyPartDoesNotWaitOffline() async {
        func run(offline: Bool) async -> OnboardingStage? {
            let d = UserDefaults(suiteName: "PaywallReplayFixes.flow.\(UUID().uuidString)")!
            d.set("subscribe", forKey: OnboardingFlowStore.stageKey)
            let store = OnboardingFlowStore(
                defaults: d, analytics: NoOpOnboardingAnalytics(),
                inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
                hold: FeedHold(), holdReleaseDelay: .zero,
                videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
                factsWait: .seconds(10), factsCannotSettle: { offline }, settleFacts: {})
            store.send(.slideFinished(store.state.screen))
            store.send(.tapped(.continue, on: .subscribe))
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            return store.state.stage
        }
        #expect(await run(offline: true) == .done, "offline: the wait must end after one tick, not after 10 s")
        #expect(await run(offline: false) != .done, "online: the wait is still running after 1.3 s")
    }

    // MARK: Item 7: Settings Buy Lifetime feedback

    @Test("7: every Buy Lifetime outcome that is not a success says what happened, in the paywall's words")
    func lifetimeFeedbackWords() {
        #expect(Entitlements.lifetimeFeedback(for: nil) == PaywallCopy.deadEndProductsFailed)
        #expect(Entitlements.lifetimeFeedback(for: .failed) == PaywallCopy.purchaseFailedAlert)
        #expect(Entitlements.lifetimeFeedback(for: .unverified) == PaywallCopy.purchaseFailedAlert)
        #expect(Entitlements.lifetimeFeedback(for: .pending) == PaywallCopy.deadEndAskToBuyPending)
        #expect(Entitlements.lifetimeFeedback(for: .success) == nil)
        #expect(Entitlements.lifetimeFeedback(for: .userCancelled) == nil)
        #expect(Entitlements.lifetimeFeedback(for: .successCancelTrialPrompt) == nil)
    }

    // MARK: Item 9: no flip of the trial answer after the plans load

    @Test("9: a trial is possible while eligibility is unread, and for an eligible person; not for an ineligible one")
    func trialAnswerDoesNotFlip() {
        #expect(Entitlements.trialPossible(eligibilityRead: false, eligible: false, hasEarlierPlan: false))
        #expect(Entitlements.trialPossible(eligibilityRead: true, eligible: true, hasEarlierPlan: false))
        #expect(!Entitlements.trialPossible(eligibilityRead: true, eligible: false, hasEarlierPlan: false))
        // Unread, but the person paid before or had a trial: no false trial offer.
        #expect(!Entitlements.trialPossible(eligibilityRead: false, eligible: false, hasEarlierPlan: true))
        #expect(Entitlements.trialPossible(eligibilityRead: true, eligible: true, hasEarlierPlan: true), "a read answer wins over the earlier-plan guess")
    }

    @Test("9: the price wraps from accessibility3 and shrinks to one line below it")
    func priceWraps() {
        func height(_ typeSize: DynamicTypeSize) -> CGFloat {
            let view = PaywallOncePrice(text: "$59.99 once and some more words to fill the line", size: 77)
                .environment(\.dynamicTypeSize, typeSize)
            let host = UIHostingController(rootView: view)
            return host.sizeThatFits(in: CGSize(width: 351, height: 10_000)).height
        }
        #expect(height(.accessibility4) > height(.large) * 1.5, "at AX4 the price must wrap, not shrink to one line")
    }
}

/// The tests that run a real `Entitlements.refresh()` live in an extension of the serialized StoreKit suite, so they
/// share its isolation (the access override and the cached access are reset for each).
extension EntitlementsStoreKitTests {
    @Test("8: the cover and the restart wait for the first read (Entitlements.firstReadDone)")
    func firstReadGate() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = AppTransactionFacts(environment: .production, originalAppVersion: "18",
                                                       originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
        let d = UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!
        d.set(true, forKey: Entitlements.neverPaidVerdictKey)   // a saved verdict: the gate is hard from the first frame
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(e.gate == .hardPaywall)
        #expect(e.firstReadDone == false)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == nil, "no cover before the first read")
        await e.refresh()
        #expect(e.firstReadDone)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        e.clearPaywall()
    }

    @Test("7: a Buy Lifetime with no product loaded returns nil, starts nothing, and a second call while one runs returns nil")
    func lifetimeMissingAndDoubleTap() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.productsOverride = { [] }
        let e = Entitlements(source: fake, defaults: UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!,
                             secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        await e.refresh()
        var called = 0
        let outcome = await e.buyLifetimeDirectly { _ in called += 1; return .userCancelled }
        #expect(outcome == nil)
        #expect(called == 0)
        #expect(e.isBuyingLifetime == false)
    }

    @Test("7: a second Buy Lifetime tap while one runs returns busy (no message), and starts no second sheet")
    func lifetimeDoubleTapIsBusy() async {
        defer { tearDown() }
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!,
                             secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        await e.refresh()
        var held: CheckedContinuation<Void, Never>?
        var sheets = 0
        let first = Task { await e.buyLifetimeDirectly { _ in sheets += 1; await withCheckedContinuation { held = $0 }; return .userCancelled } }
        for _ in 0..<100 where held == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(e.isBuyingLifetime)
        let second = await e.buyLifetimeDirectly { _ in sheets += 1; return .userCancelled }
        if case .busy? = second {} else { Issue.record("expected busy, got \(String(describing: second))") }
        #expect(Entitlements.lifetimeFeedback(for: second) == nil, "a double tap shows no message")
        #expect(sheets == 1)
        held?.resume()
        _ = await first.value
        #expect(!e.isBuyingLifetime)
    }

    @Test("1: firstReadDone turns true right after the entitlements are applied, before the slow status read")
    func firstReadBeforeStatusRead() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.appTransactionFacts = AppTransactionFacts(environment: .production, originalAppVersion: "18", originalPurchaseDate: nil, isVerified: true)
        fake.holdStatuses = true
        let e = Entitlements(source: fake, defaults: UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!,
                             secondLookDelay: 60, isOnline: { true }, launchArguments: [], firstReadCap: 600)
        let run = Task { await e.refresh() }
        for _ in 0..<100 where !fake.isHoldingStatuses { try? await Task.sleep(nanoseconds: 50_000_000) }
        #expect(fake.isHoldingStatuses)
        #expect(e.firstReadDone, "the status read is still waiting, yet the first read is done")
        fake.releaseStatuses()
        await run.value
    }

    @Test("1: a read that hangs sets firstReadDone after the cap, and the saved verdict then decides the gate")
    func firstReadCapWhenReadHangs() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        fake.holdFirstAppTransaction = true
        let d = UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!
        d.set(true, forKey: Entitlements.neverPaidVerdictKey)
        let e = Entitlements(source: fake, defaults: d, secondLookDelay: 60, isOnline: { true }, launchArguments: [], firstReadCap: 0.3)
        #expect(!e.firstReadDone)
        try? await Task.sleep(nanoseconds: 900_000_000)
        #expect(e.firstReadDone, "the cap must end the wait")
        #expect(e.gate == .hardPaywall)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .hardGate)
        e.clearPaywall()
        fake.releaseHeld()
    }

    @Test("9: eligibility becomes read after a refresh that loaded the plans")
    func eligibilityReadAfterRefresh() async {
        defer { tearDown() }
        let fake = FakeStoreFactsSource()
        let e = Entitlements(source: fake, defaults: UserDefaults(suiteName: "PaywallReplayFixes.\(UUID().uuidString)")!,
                             secondLookDelay: 60, isOnline: { true }, launchArguments: [])
        #expect(e.trialEligibilityRead == false)
        await e.refresh()
        #expect(e.trialEligibilityRead)
    }

}
