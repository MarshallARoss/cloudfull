//
//  AppReviewTestRowsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The Settings test rows exist and count only in a sandbox install. Part of `EntitlementsStoreKitTests`, so the tests
/// share its `.serialized` trait and the one simulated store.
extension EntitlementsStoreKitTests {

    private func testRowStore(_ environment: StoreEnvironment?, verified: Bool = true,
                              defaults: UserDefaults) async -> Entitlements {
        let source = FakeStoreFactsSource()
        source.appTransactionFacts = environment.map {
            AppTransactionFacts(environment: $0, originalAppVersion: "18",
                                originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"),
                                isVerified: verified)
        }
        let entitlements = Entitlements(source: source, defaults: defaults, secondLookDelay: 0, isOnline: { true })
        await entitlements.refresh()
        return entitlements
    }

    private func testRowDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "AppReviewTestRows.\(UUID().uuidString)")!
        defaults.set("6TB", forKey: Entitlements.testPlanKey)
        defaults.set("pile", forKey: Entitlements.testVariantKey)
        return defaults
    }

    @Test("Test rows: a sandbox install offers the chosen plan's product and plays its screens")
    func testRowsInSandbox() async throws {
        defer { tearDown() }
        let defaults = testRowDefaults()
        let e = await testRowStore(.sandbox, defaults: defaults)
        #expect(e.isSandbox)
        #expect(e.testPlan == .tb6)
        #expect(e.testVariant == .pile)
        #expect(e.offeredOneTimeID == StoreProducts.lifetime2999)
        await e.storefrontChanged("USA")
        let offer = try #require(e.testOffer())
        #expect(offer.fits == .tb6)
        #expect(offer.product.id == StoreProducts.lifetime2999)
        #expect(e.laterSavingBand == nil, "no band before the screens were played")
        e.testScreensPlayed(offer.fits)
        #expect(e.laterSavingBand == offer.savingText)
        // A test price is not this person's own.
        e.noteShownPrice(StoreProducts.lifetime2999)
        #expect(defaults.string(forKey: SavingsPlanPrice.planKey) == nil)
        #expect(!defaults.bool(forKey: SavingsPlanPrice.shownKey))
        e.setTestPlan(.tb12)
        #expect(e.offeredOneTimeID == StoreProducts.lifetime5999)
        e.setTestPlan(nil)
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
    }

    @Test("Test rows: an App Store, Xcode or unknown install never has them and ignores what was saved",
          arguments: [(StoreEnvironment.production, true), (.xcode, true), (.other, true), (.sandbox, false)])
    func testRowsElsewhere(environment: StoreEnvironment, verified: Bool) async {
        defer { tearDown() }
        let e = await testRowStore(environment, verified: verified, defaults: testRowDefaults())
        #expect(!e.isSandbox)
        #expect(e.testPlan == nil)
        #expect(e.testVariantChoice == nil)
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
        #expect(e.testOffer() == nil)
        e.setTestPlan(.tb12)
        e.testScreensPlayed(.tb12)
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
    }

    @Test("Test rows: with no app transaction the environment is not known")
    func testRowsUnknown() async {
        defer { tearDown() }
        let e = await testRowStore(nil, defaults: testRowDefaults())
        #expect(!e.isSandbox)
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
    }
}
