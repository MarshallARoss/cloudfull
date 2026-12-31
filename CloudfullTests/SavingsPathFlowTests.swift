//
//  SavingsPathFlowTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The two variants of the savings path: the order of the screens, the cases around them and what goes to disk.
@Suite("SavingsPathFlowTests", .serialized)
@MainActor
struct SavingsPathFlowTests {

    private static let offer = SavingsTest.offer

    private static func path(_ variant: SavingsVariant) -> [OnboardingScreen] {
        variant == .chat ? [.savingsPay, .savingsGoal, .savingsChat] : [.savingsPay, .savingsGoal, .savingsAmount, .savingsPile]
    }

    private struct Sim {
        var s: OnboardingFlowState
        var all: [OnboardingEffect] = []
        var last: [OnboardingEffect] = []

        init(variant: SavingsVariant, gateHard: Bool = true) {
            s = OnboardingFlowState(stage: .subscribe, photos: .full, notifications: .undecided, unlock: .locked,
                                    testShortcut: false, videosFound: 0, savingsVariant: variant)
            s.gateHard = gateHard
            send(.launched)
            send(.savingsDecided(.show(SavingsTest.offer)))
            send(.slideFinished(.subscribe))
        }

        mutating func send(_ e: OnboardingEvent) {
            last = OnboardingFlow.reduce(&s, e)
            all += last
        }

        mutating func tap() {
            guard let screen = s.screen else { Issue.record("tap with no screen"); return }
            send(.tapped(.continue, on: screen))
        }

        mutating func tapAndSettle() {
            tap()
            send(.slideFinished(s.screen))
        }

        /// Keep the best, then the screens of the path up to `screen`.
        mutating func walk(to screen: OnboardingScreen) {
            tapAndSettle()
            var steps = 0
            while s.screen != screen, steps < 6 { tapAndSettle(); steps += 1 }
        }

        var shown: [OnboardingScreen] {
            all.compactMap { if case .track(.screenShown(let x)) = $0, x.isSavingsPath { return x } else { return nil } }
        }
        var paywalls: Int {
            all.filter {
                switch $0 {
                case .presentPaywall, .presentSavingsPaywall: true
                default: false
                }
            }.count
        }
        var dues: Int { all.filter { if case .track(.savingsDue) = $0 { true } else { false } }.count }
    }

    @Test("Each variant shows its own screens in order, then the price with the band", arguments: SavingsVariant.allCases)
    func order(variant: SavingsVariant) {
        var sim = Sim(variant: variant)
        for screen in Self.path(variant) {
            sim.tapAndSettle()
            #expect(sim.s.screen == screen)
        }
        sim.tap()
        #expect(sim.last.contains(.presentSavingsPaywall(entry: .onboardingEnd, band: SavingsPathBand(amount: "$84", currency: "USD"))))
        #expect(sim.shown == Self.path(variant))
        #expect(sim.all.contains(.savingsPathStarted(variant, .tb2)))
        #expect(sim.dues == 1 && sim.paywalls == 1)
        #expect(!sim.all.contains(.persist(.done)), "the stage changes when the price closes")
    }

    @Test("A double tap, or a tap during a slide, is ignored", arguments: SavingsVariant.allCases)
    func doubleTap(variant: SavingsVariant) {
        var sim = Sim(variant: variant)
        sim.walk(to: .savingsGoal)
        sim.tap()
        let after = sim.s.screen
        sim.tap()   // the slide is not done
        #expect(sim.s.screen == after)
        #expect(sim.last.isEmpty)
    }

    @Test("Photos going limited, or back to full, keeps each path screen and counts nothing twice",
          arguments: SavingsVariant.allCases)
    func photosChange(variant: SavingsVariant) {
        for screen in Self.path(variant) {
            var sim = Sim(variant: variant)
            sim.walk(to: screen)
            let tracked = sim.all.count
            sim.send(.photosChanged(.limited))
            sim.send(.photosChanged(.full))
            #expect(sim.s.screen == screen, "\(screen)")
            #expect(sim.all.dropFirst(tracked).allSatisfy { if case .track = $0 { false } else { $0 != .startSavingsEstimate } },
                    "\(screen)")
            #expect(sim.dues == 1)
        }
    }

    @Test("An unlock on each path screen leaves it and finishes; no price", arguments: SavingsVariant.allCases)
    func unlockOnPath(variant: SavingsVariant) {
        for screen in Self.path(variant) {
            var sim = Sim(variant: variant)
            sim.walk(to: screen)
            sim.send(.accessKnown(.unlocked))
            #expect(sim.all.contains(.track(.closedByUnlock(screen))), "\(screen)")
            #expect(sim.s.screen == nil && sim.s.stage == .done)
            #expect(sim.paywalls == 0)
        }
    }

    @Test("The gate not hard at the last tap waits for the facts; hard again gives the band price",
          arguments: SavingsVariant.allCases)
    func gateAtTheLastTap(variant: SavingsVariant) {
        var sim = Sim(variant: variant)
        sim.walk(to: Self.path(variant).last!)
        sim.send(.gateChanged(isHard: false))
        sim.tap()
        #expect(sim.s.busy == .facts && sim.paywalls == 0)
        sim.send(.gateChanged(isHard: true))
        #expect(sim.last.contains(.presentSavingsPaywall(entry: .onboardingEnd, band: SavingsPathBand(amount: "$84", currency: "USD"))))
        #expect(sim.dues == 1)
    }

    // MARK: What goes to disk (the store)

    private func defaults() -> UserDefaults {
        let name = "SavingsPathFlowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func store(_ defaults: UserDefaults, run: LibraryEstimateRun = SavingsTest.run(1_000),
                       variant: SavingsVariant = .pile) -> OnboardingFlowStore {
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        return OnboardingFlowStore(
            defaults: defaults, analytics: NoSink(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
            savingsEstimator: { _ in run },
            savingsStorefront: { SavingsStorefrontRead(countryCode: "USA") },
            savingsPrices: SavingsTest.table,
            presentSavingsPaywall: { _, _ in },
            savingsProduct: { SavingsTest.product($0) },
            randomVariant: { variant })
    }

    private final class NoSink: OnboardingAnalyticsSink {
        func track(_ event: OnboardingAnalyticsEvent) {}
        func contextChanged(_ context: OnboardingUsageContext) {}
        func flowVersionDecided(_ version: String) {}
    }

    private func decided(_ flow: OnboardingFlowStore) async {
        for _ in 0..<600 where flow.state.savingsDecision == nil { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func due(_ flow: OnboardingFlowStore) {
        flow.send(.gateChanged(isHard: true))
        flow.send(.slideFinished(.subscribe))
        flow.send(.tapped(.continue, on: .subscribe))
    }

    @Test("The variant and the plan are saved when step 1 shows, not before; a relaunch keeps the variant")
    func savedAtStepOne() async {
        let d = defaults()
        let first = store(d, variant: .pile)
        await decided(first)
        #expect(d.string(forKey: OnboardingFlowStore.savingsVariantKey) == nil)
        // The finished estimate alone names the plan, so the price is right also with no path.
        #expect(d.string(forKey: OnboardingFlowStore.savingsPlanKey) == "2TB")
        #expect(!d.bool(forKey: SavingsPlanPrice.shownKey))
        due(first)
        #expect(first.state.screen == .savingsPay)
        #expect(d.string(forKey: OnboardingFlowStore.savingsVariantKey) == "pile")
        #expect(d.string(forKey: OnboardingFlowStore.savingsPlanKey) == "2TB")

        let again = store(d, run: SavingsTest.run(4_000), variant: .chat)
        #expect(again.state.savingsVariant == .pile)
        await decided(again)
        due(again)
        #expect(d.string(forKey: OnboardingFlowStore.savingsVariantKey) == "pile")
        #expect(d.string(forKey: OnboardingFlowStore.savingsPlanKey) == "2TB", "a shown price never goes up")
        #expect(d.string(forKey: SavingsPlanPrice.seenPlanKey) == "6TB", "the band tells what the path showed")
        #expect(again.state.savingsDecision.map { decision in
            guard case .show(let offer) = decision else { return false }
            return offer.fits == .tb6 && offer.product.id == StoreProducts.legacyLifetime
        } == true, "the words are about the 6 TB plan, the price is the one already shown")
    }

    @Test("A skipped person saves nothing; a path seen before and then skipped keeps the saved plan")
    func skippedSavesNothing() async {
        let d = defaults()
        let small = store(d, run: SavingsTest.run(100))
        await decided(small)
        due(small)
        #expect(small.state.savingsDecision == .skip(.underTwoTB))
        #expect(d.string(forKey: OnboardingFlowStore.savingsVariantKey) == nil)
        #expect(d.string(forKey: OnboardingFlowStore.savingsPlanKey) == "2TB", "9.99 up to 2 TB")

        d.set("6TB", forKey: OnboardingFlowStore.savingsPlanKey)
        let later = store(d, run: LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 1))
        await decided(later)
        due(later)
        #expect(later.state.savingsDecision == .skip(.notReady))
        #expect(d.string(forKey: OnboardingFlowStore.savingsPlanKey) == "6TB")
        #expect(Entitlements.savingText(plan: .tb6, storefront: "USA", table: SavingsTest.table,
                                        style: SavingsTest.product().priceFormatStyle) == "$240", "the later band")
    }

    @Test("An unknown saved word counts as none")
    func unknownWord() {
        let d = defaults()
        d.set("zigzag", forKey: OnboardingFlowStore.savingsVariantKey)
        #expect(store(d, variant: .chat).state.savingsVariant == .chat)
    }

    @Test("The live random source gives each variant about half of 1,000 draws")
    func randomSplit() {
        let chat = (0..<1_000).filter { _ in OnboardingFlowStore.randomSavingsVariant() == .chat }.count
        #expect((400...600).contains(chat), "\(chat)")
    }

    @Test("The debug tier words give their library sizes; any other word gives none")
    func debugTiers() {
        #if DEBUG
        #expect(OnboardingFlowLaunch.savingsGigabytes(forTier: "2TB") == 1_000)
        #expect(OnboardingFlowLaunch.savingsGigabytes(forTier: "6TB") == 4_000)
        #expect(OnboardingFlowLaunch.savingsGigabytes(forTier: "12TB") == 9_000)
        #expect(OnboardingFlowLaunch.savingsGigabytes(forTier: "1TB") == nil)
        #expect(OnboardingFlowLaunch.savingsVariant == nil && !OnboardingFlowLaunch.resetsSavings)
        #endif
    }
}
