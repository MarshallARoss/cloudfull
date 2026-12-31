//
//  SavingsPriceShotsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
@testable import Cloudfull

/// Pictures of the price screen as the savings path raises it. Part of `EntitlementsStoreKitTests`, so they share its
/// one simulated store. The words are in the simulator's language: set `AppleLanguages` there for another one.
extension EntitlementsStoreKitTests {

    private func priceShot(_ name: String, library: Double, storefront: String, phone: SavingsShots.Phone,
                           textSize: DynamicTypeSize = .large, band: Bool = true,
                           pages: Bool = false) async throws {
        let offer = try #require(SavingsShots.offer(library, storefront: storefront))
        let defaults = UserDefaults(suiteName: "SavingsPriceShots.\(UUID().uuidString)")!
        defaults.set(offer.fits.analyticsName, forKey: SavingsPlanPrice.planKey)
        let source = FakeStoreFactsSource()
        source.appTransactionFacts = AppTransactionFacts(
            environment: .production, originalAppVersion: "18",
            originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
        let entitlements = Entitlements(source: source, defaults: defaults, secondLookDelay: 0, isOnline: { true },
                                        startPathHolds: { true }, hardPriceAppeared: {}, priceAppeared: {}, priceAsked: {})
        await entitlements.refresh()
        await entitlements.settleNow()   // a settled never-paid person, so the price has its close button
        entitlements.presentOnboardingPaywall()
        #expect(entitlements.paywallCanClose)
        // The simulated store sells in US dollars, also when the picture shows another country's money.
        if band { entitlements.savingBand = SavingsPathBand(amount: offer.savingText, currency: "USD") }
        PaywallOncePrice.picturePrice = (offer.product.price, offer.product.priceFormatStyle)
        defer { PaywallOncePrice.picturePrice = nil }
        await SavingsShots.draw(name, phone: phone, textSize: textSize, settle: .milliseconds(1_800), pages: pages) {
            PaywallView(source: .onboardingEnd, entitlements: entitlements)
        }
    }

    @Test("Shot: the price screen after the path, every plan, phone and two text sizes, in the run's language")
    func shotSavingsPrice() async throws {
        defer { tearDown() }
        guard SavingsShots.directory != nil else { return }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let storefront = SavingsShots.storefronts[language] ?? "USA"
        for library in SavingsShots.libraries {
            for phone in [SavingsShots.mini, SavingsShots.designed, SavingsShots.largest] {
                for (label, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                    try await priceShot("\(language)-\(storefront)-5-price-\(library.name)-\(phone.label)-\(label).png",
                                        library: library.gigabytes, storefront: storefront, phone: phone, textSize: size)
                }
            }
        }
        try await priceShot("\(language)-\(storefront)-5-price-noband-402x874-default.png", library: 1_000,
                            storefront: storefront, phone: SavingsShots.designed, band: false)
        try await priceShot("\(language)-\(storefront)-5-price-2tb-375x667-default.png", library: 1_000,
                            storefront: storefront, phone: SavingsShots.se)
    }

    @Test("Shot: the whole price screen at the largest text size, page by page, in the run's language")
    func shotWholePrice() async throws {
        defer { tearDown() }
        guard SavingsShots.directory != nil else { return }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let storefront = SavingsShots.storefronts[language] ?? "USA"
        try await priceShot("\(language)-\(storefront)-5-price-full-12tb-375x812-largest.png", library: 9_000,
                            storefront: storefront, phone: SavingsShots.mini, textSize: .accessibility5, pages: true)
    }

    @Test("Shot: the price screen with local prices")
    func shotLocalPrice() async throws {
        defer { tearDown() }
        guard SavingsShots.directory != nil else { return }
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let countries = ["en": ["GBR"], "de": ["DEU", "CHE"], "ja": ["JPN"], "es-419": ["MEX"]][language] ?? []
        for storefront in countries {
            for library in SavingsShots.libraries where storefront == "GBR" || library.name == "2tb" {
                try await priceShot("\(language)-\(storefront)-5-price-\(library.name)-local-402x874.png",
                                    library: library.gigabytes, storefront: storefront, phone: SavingsShots.designed)
            }
        }
    }
}
