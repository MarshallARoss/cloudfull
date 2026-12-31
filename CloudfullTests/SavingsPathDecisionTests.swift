//
//  SavingsPathDecisionTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Who gets the savings path: by the plan the library needs, never by a money compare. The skip order, the wait for a
/// product that loads late, and the amounts in other countries.
@Suite("SavingsPathDecisionTests", .serialized)
@MainActor
struct SavingsPathDecisionTests {

    private static let usa = SavingsStorefrontRead(countryCode: "USA", productCurrency: "USD")

    private func decide(_ gigabytes: Double, storefront: SavingsStorefrontRead? = Self.usa,
                        table: ICloudPriceTable = SavingsTest.table,
                        product: ((ICloudTier) -> SavingsProduct?)? = nil) -> SavingsDecision {
        SavingsDecision.make(run: SavingsTest.run(gigabytes), storefront: storefront, table: table,
                             product: product ?? { SavingsTest.product($0) })
    }

    @Test("The sizes at each edge",
          arguments: [(50.0, "underFifty"), (50.1, "underTwoTB"), (200.0, "underTwoTB"), (200.1, "2TB"), (2_048.0, "2TB"),
                      (6_144.0, "6TB"), (12_288.0, "12TB"), (12_289.0, "overMax")])
    func sizes(gigabytes: Double, expected: String) {
        switch decide(gigabytes) {
        case .show(let offer):
            #expect(offer.fits.analyticsName == expected)
            #expect(offer.product.id == StoreProducts.oneTimeID(forPlan: expected))
        case .skip(let reason):
            #expect(reason.rawValue == expected)
        }
    }

    @Test("The skip reasons come in a fixed order")
    func order() {
        let none: (ICloudTier) -> SavingsProduct? = { _ in nil }
        #expect(SavingsDecision.make(run: LibraryEstimateRun(estimate: nil, failure: .fewSamples, milliseconds: 1),
                                     storefront: Self.usa, table: SavingsTest.table, product: none) == .skip(.notReady))
        #expect(decide(40, product: none) == .skip(.underFifty))
        #expect(decide(20_000, product: none) == .skip(.overMax))
        #expect(decide(150, product: none) == .skip(.underTwoTB))
        #expect(decide(1_000, product: none) == .skip(.noProduct))
        #expect(decide(1_000, product: { SavingsTest.product($0, currency: "GBP") }) == .skip(.otherCurrency))
    }

    @Test("A damaged price file shows in the US only")
    func damaged() {
        let table = ICloudPriceTable(source: "", readOn: "", fallback: SavingsTest.us, storefronts: [:])
        #expect(decide(1_000, storefront: SavingsStorefrontRead(countryCode: "JPN"), table: table) == .skip(.notReady))
        if case .skip = decide(1_000, table: table) { Issue.record("the US shows") }
    }

    @Test("A row with no month price of the smaller plan is not ready")
    func noSmallerPrice() {
        let row = ICloudPriceEntry(currency: "USD", monthly: [.tb2: 10, .tb6: 30])
        let table = ICloudPriceTable(source: "t", readOn: "t", fallback: row, storefronts: ["USA": row])
        #expect(decide(1_000, table: table) == .skip(.notReady))
    }

    @Test("The amounts of the offer in the bundled table, per country, in the product's currency",
          arguments: [("USA", "USD", "en_US", "$84"), ("GBR", "GBP", "en_GB", "£72"), ("DEU", "EUR", "de_DE", "84 €"),
                      ("BGR", "EUR", "bg_BG", ""), ("JPN", "JPY", "ja_JP", ""), ("KOR", "KRW", "ko_KR", ""),
                      ("IND", "INR", "en_IN", ""), ("CHE", "CHF", "de_CH", "")])
    func countries(code: String, currency: String, locale: String, saving: String) throws {
        let product = SavingsTest.product(.tb2, currency: currency, locale: locale)
        let decision = SavingsDecision.make(
            run: SavingsTest.run(1_000), storefront: SavingsStorefrontRead(countryCode: code, productCurrency: currency),
            table: .shared, product: { _ in product })
        guard case .show(let offer) = decision else { Issue.record("\(code): \(decision)"); return }
        let row = ICloudPriceTable.shared.entry(forStorefront: code, productCurrency: currency).entry
        #expect(offer.currency == currency)
        #expect(offer.appleMonth == row.monthly[.tb2] && offer.nextMonth == row.monthly[.gb200])
        #expect(offer.yearlySaving == SavingsMath.yearly(.tb2, in: row, digits: offer.digits)
                - SavingsMath.yearly(.gb200, in: row, digits: offer.digits))
        #expect(offer.savingText == PriceText.offer(offer.yearlySaving, style: product.priceFormatStyle, digits: offer.digits))
        if !saving.isEmpty {
            #expect(offer.savingText.replacingOccurrences(of: "\u{00A0}", with: " ") == saving)
        }
    }

    // MARK: A product that loads late (the store)

    private final class Box { var loaded = false }

    private final class Sink: OnboardingAnalyticsSink {
        var events: [OnboardingAnalyticsEvent] = []
        func track(_ event: OnboardingAnalyticsEvent) { events.append(event) }
        func contextChanged(_ context: OnboardingUsageContext) {}
        func flowVersionDecided(_ version: String) {}
        var dues: [OnboardingAnalyticsEvent] { events.filter { if case .savingsDue = $0 { true } else { false } } }
        var timedOut: Int { events.filter { $0 == .savingsEstimateTimedOut }.count }
    }

    private func store(_ box: Box, _ sink: Sink, limit: Duration = .seconds(30),
                       unlock: UnlockKnowledge = .locked) -> OnboardingFlowStore {
        let name = "SavingsPathDecisionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        defaults.set("subscribe", forKey: OnboardingFlowStore.stageKey)
        return OnboardingFlowStore(
            defaults: defaults, analytics: sink,
            inputs: .init(photos: .full, unlock: unlock, testShortcut: false, stageOverride: nil),
            hold: FeedHold(), holdReleaseDelay: .zero,
            videoCounter: { 0 }, presentPaywall: { _ in }, adTutorial: {}, candidatesPrefetch: {},
            savingsEstimator: { _ in SavingsTest.run(1_000) },
            savingsStorefront: { SavingsStorefrontRead(countryCode: "USA") },
            savingsPrices: SavingsTest.table,
            savingsEstimateLimit: limit,
            presentSavingsPaywall: { _, _ in },
            savingsProduct: { box.loaded ? SavingsTest.product($0) : nil })
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    private func due(_ flow: OnboardingFlowStore) {
        flow.send(.gateChanged(isHard: true))
        flow.send(.slideFinished(.subscribe))
        flow.send(.tapped(.continue, on: .subscribe))
    }

    @Test("A product that loads before the price is due: the path shows")
    func loadsBeforeDue() async {
        let box = Box(), sink = Sink()
        let flow = store(box, sink)
        await settle()
        #expect(flow.state.savingsDecision == nil, "held")
        box.loaded = true
        flow.savingsProductsDidChange()
        due(flow)
        #expect(flow.state.screen == .savingsPay)
        #expect(sink.timedOut == 0)
    }

    @Test("A product that never loads: skipped as noProduct when the price is due, and a later load changes nothing")
    func neverLoads() async {
        let box = Box(), sink = Sink()
        let flow = store(box, sink)
        await settle()
        due(flow)
        #expect(flow.state.savingsDecision == .skip(.noProduct))
        #expect(flow.state.screen == .subscribe)
        #expect(sink.dues == [.savingsDue(.skipped(.noProduct), replay: false)])
        #expect(sink.timedOut == 0)
        box.loaded = true
        flow.savingsProductsDidChange()
        #expect(flow.state.savingsDecision == .skip(.noProduct))
        #expect(sink.dues.count == 1)
    }

    @Test("A product that loads after the safety limit and before the price is due: the path shows")
    func loadsAfterLimit() async {
        let box = Box(), sink = Sink()
        let flow = store(box, sink, limit: .milliseconds(60))
        await settle()
        #expect(flow.state.savingsDecision == nil, "no notReady for a finished run")
        #expect(sink.timedOut == 0)
        box.loaded = true
        flow.savingsProductsDidChange()
        due(flow)
        #expect(flow.state.screen == .savingsPay)
    }

    @Test("A held answer is dropped at an unlock")
    func droppedAtUnlock() async {
        let box = Box(), sink = Sink()
        let flow = store(box, sink, unlock: .unknown)
        await settle()
        flow.send(.accessKnown(.unlocked))
        box.loaded = true
        flow.savingsProductsDidChange()
        #expect(flow.state.savingsDecision == nil)
    }
}
