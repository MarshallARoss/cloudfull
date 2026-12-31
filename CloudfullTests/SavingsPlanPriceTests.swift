//
//  SavingsPlanPriceTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// One person, one price: the plan word follows the library until the person has seen an amount.
@Suite("SavingsPlanPriceTests")
@MainActor
struct SavingsPlanPriceTests {

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "SavingsPlanPrice.\(UUID().uuidString)")! }

    private func bytes(_ gigabytes: Double) -> Int64 { Int64(gigabytes * Double(ICloudTier.bytesPerGB)) }

    private func word(_ defaults: UserDefaults) -> String? { defaults.string(forKey: SavingsPlanPrice.planKey) }

    @Test("A library takes the price of the plan it needs; 2 TB and under, or over every plan, take the 2 TB price",
          arguments: [(10.0, "2TB"), (2_048, "2TB"), (2_049, "6TB"), (6_144, "6TB"), (6_145, "12TB"),
                      (12_288, "12TB"), (13_000, "2TB")])
    func planForSize(gigabytes: Double, plan: String) {
        #expect(SavingsPlanPrice.plan(forBytes: bytes(gigabytes)).analyticsName == plan)
    }

    @Test("Before an amount shows, each finished estimate writes the plan")
    func estimatesWriteBeforeShown() {
        let d = defaults()
        SavingsPlanPrice.note(bytes: bytes(4_000), defaults: d)
        #expect(word(d) == "6TB", "the price in Settings before the bin")
        SavingsPlanPrice.note(bytes: bytes(900), defaults: d)
        #expect(word(d) == "2TB")
        SavingsPlanPrice.note(bytes: bytes(9_000), defaults: d)
        #expect(word(d) == "12TB")
    }

    @Test("A price shown before any estimate stays at 9.99, also when 48 hours pass and the estimate comes late")
    func lateEstimate() {
        let d = defaults()
        SavingsPlanPrice.noteShown(productID: StoreProducts.legacyLifetime, defaults: d)
        SavingsPlanPrice.note(bytes: bytes(9_000), defaults: d)
        #expect(word(d) == "2TB")
        #expect(SavingsPlanPrice.priceTier(for: .tb12, defaults: d) == .tb2)
    }

    @Test("A shown price can only go down: a fallback product lowers it, a dearer one does not raise it")
    func shownOnlyGoesDown() {
        let d = defaults()
        SavingsPlanPrice.note(bytes: bytes(4_000), defaults: d)
        SavingsPlanPrice.noteShown(productID: StoreProducts.lifetime2999, defaults: d)
        #expect(word(d) == "6TB")
        SavingsPlanPrice.noteShown(productID: StoreProducts.lifetime5999, defaults: d)
        #expect(word(d) == "6TB")
        SavingsPlanPrice.noteShown(productID: StoreProducts.legacyLifetime, defaults: d)
        #expect(word(d) == "2TB")
        #expect(SavingsPlanPrice.priceTier(for: .tb6, defaults: d) == .tb2)
    }

    @Test("The path after an early estimate shows the plan's own product")
    func pathAfterEarlyEstimate() {
        let d = defaults()
        SavingsPlanPrice.note(bytes: bytes(4_000), defaults: d)
        #expect(SavingsPlanPrice.priceTier(for: .tb6, defaults: d) == .tb6)
        SavingsPlanPrice.notePathStarted(fits: .tb6, defaults: d)
        #expect(word(d) == "6TB")
        SavingsPlanPrice.note(bytes: bytes(9_000), defaults: d)
        #expect(word(d) == "6TB")
    }

    @Test("The debug reset forgets the price")
    func reset() {
        let d = defaults()
        SavingsPlanPrice.notePathStarted(fits: .tb12, defaults: d)
        SavingsPlanPrice.reset(d)
        #expect(word(d) == nil)
        #expect(!d.bool(forKey: SavingsPlanPrice.shownKey))
        #expect(d.string(forKey: SavingsPlanPrice.seenPlanKey) == nil)
    }
}
