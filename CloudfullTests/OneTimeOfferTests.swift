//
//  OneTimeOfferTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import Foundation
import SwiftUI
import UIKit
@testable import Cloudfull

/// The one-time price of the price screen: which product a saved plan word gives, and the saving band.
@Suite("OneTimeOfferTests", .serialized)
@MainActor
struct OneTimeOfferTests {

    @Test("The plan word picks the product: 6 TB and 12 TB have their own, everything else is lifetime.999")
    func idByWord() {
        #expect(StoreProducts.oneTimeID(forPlan: "2TB") == "com.cloudfull.app.unlock.lifetime.999")
        #expect(StoreProducts.oneTimeID(forPlan: "6TB") == "com.cloudfull.app.unlock.lifetime.2999")
        #expect(StoreProducts.oneTimeID(forPlan: "12TB") == "com.cloudfull.app.unlock.lifetime.5999")
        for word in [nil, "", "200GB", "zigzag"] {
            #expect(StoreProducts.oneTimeID(forPlan: word) == "com.cloudfull.app.unlock.lifetime.999", "\(word ?? "nil")")
        }
        for id in [StoreProducts.lifetime2999, StoreProducts.lifetime5999] {
            #expect(StoreProducts.unlockIDs.contains(id) && StoreProducts.isLifetime(id))
            #expect(Usage.purchaseProduct(for: id) == .lifetime)
        }
        #expect(StoreProducts.tier(of: StoreProducts.lifetime2999) == "2999")
        #expect(StoreProducts.tier(of: StoreProducts.lifetime5999) == "5999")
    }

    @Test("The band: the path's saving for the two onboarding sources, else the later one; none on a dead end")
    func bandRule() {
        let path = SavingsPathBand(amount: "$84", currency: "USD")
        func band(_ path: SavingsPathBand?, _ later: String?, _ source: Entitlements.PaywallSource,
                  priceIn currency: String? = "USD", deadEnd: Bool = false) -> PaywallBand? {
            PaywallView.savingBand(path: path, priceCurrency: currency, later: later, source: source, hasDeadEnd: deadEnd)
        }
        for source in [Entitlements.PaywallSource.onboardingEnd, .hardReplay] {
            #expect(band(path, "$60", source) == .path("$84"))
            #expect(band(nil, "$60", source) == .later("$60"))
            // A new App Store country: the price is in another currency than the path's saving.
            #expect(band(path, "60 €", source, priceIn: "EUR") == .later("60 €"))
            #expect(band(path, nil, source, priceIn: "EUR") == nil)
            #expect(band(path, nil, source, priceIn: nil) == nil)
        }
        for source in [Entitlements.PaywallSource.hardGate, .eachOpen, .settings, .keep] {
            #expect(band(path, nil, source) == nil)
            #expect(band(nil, "$60", source) == .later("$60"))
        }
        #expect(band(path, "$60", .onboardingEnd, deadEnd: true) == nil)
        #expect(band(SavingsPathBand(amount: "", currency: "USD"), "", .onboardingEnd) == nil)
    }
}

/// The same choice with a real `Entitlements` and the simulated StoreKit store. Part of
/// `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and the one store.
extension EntitlementsStoreKitTests {

    private func oneTimeDefaults(word: String? = nil) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "OneTimeOffer.\(UUID().uuidString)")!
        if let word { defaults.set(word, forKey: OnboardingFlowStore.savingsPlanKey) }
        return defaults
    }

    private var neverPaid: AppTransactionFacts {
        AppTransactionFacts(environment: .production, originalAppVersion: "18",
                            originalPurchaseDate: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"), isVerified: true)
    }

    private func loading(_ source: FakeStoreFactsSource, without ids: Set<String>) {
        source.productsOverride = { try await LiveStoreFactsSource().products().filter { !ids.contains($0.id) } }
    }

    private func offerStore(word: String? = nil, source: FakeStoreFactsSource = FakeStoreFactsSource(),
                            defaults: UserDefaults? = nil) async -> Entitlements {
        source.appTransactionFacts = neverPaid
        let e = Entitlements(source: source, defaults: defaults ?? oneTimeDefaults(word: word), secondLookDelay: 0, isOnline: { true })
        await e.refresh()
        return e
    }

    @Test("One time: the saved word gives its price, the same after a relaunch, and never a monthly product")
    func offeredBySavedWord() async throws {
        defer { tearDown() }
        for (word, price) in [(nil, "9.99"), ("2TB", "9.99"), ("6TB", "29.99"), ("12TB", "59.99")] as [(String?, String)] {
            let defaults = oneTimeDefaults(word: word)
            let first = await offerStore(defaults: defaults)
            let again = await offerStore(defaults: defaults)
            #expect(first.offeredOneTimeID == again.offeredOneTimeID, "\(word ?? "nil")")
            #expect(StoreProducts.isLifetime(first.offeredOneTimeID))
            let product = try #require(first.products.first { $0.id == first.offeredOneTimeID })
            #expect(product.price == Decimal(string: price), "\(word ?? "nil"): \(product.price)")
            #expect(product.isFamilyShareable)
            #expect(first.gate == .hardPaywall || first.firstReadDone, "the facts are read")
        }
    }

    @Test("One time: a missing 29.99 product falls back to 9.99; then to the earlier lifetimes; a monthly product never")
    func offeredFallbacks() async {
        defer { tearDown() }
        let source = FakeStoreFactsSource()
        loading(source, without: [StoreProducts.lifetime2999])
        #expect(await offerStore(word: "6TB", source: source).offeredOneTimeID == StoreProducts.legacyLifetime)
        loading(source, without: [StoreProducts.lifetime2999, StoreProducts.legacyLifetime])
        #expect(await offerStore(word: "6TB", source: source).offeredOneTimeID == StoreProducts.lifetime)
        // Only monthly products: nothing to sell. The id stays the wanted one, and it is not in the list.
        source.productsOverride = { try await LiveStoreFactsSource().products().filter { StoreProducts.isMonthly($0.id) } }
        let none = await offerStore(word: "6TB", source: source)
        #expect(none.offeredOneTimeID == StoreProducts.lifetime2999)
        #expect(!none.products.contains { StoreProducts.isLifetime($0.id) })
        #expect(!none.productsLoadFailed)
    }

    @Test("One time: Settings Buy Lifetime for a monthly person stays lifetime.1000b, whatever the saved word says")
    func settingsLifetimeUnchanged() async {
        defer { tearDown() }
        let e = await offerStore(word: "12TB")
        #expect(e.offeredLifetimeID == StoreProducts.lifetime)
        #expect(e.offeredOneTimeID == StoreProducts.lifetime5999)
    }

    @Test("One time: a reload that fails keeps the loaded products and raises no dead end")
    func failedReloadKeepsProducts() async {
        defer { tearDown() }
        struct Offline: Error {}
        let source = FakeStoreFactsSource()
        loading(source, without: [StoreProducts.lifetime2999])
        let e = await offerStore(word: "6TB", source: source)
        source.productsOverride = { throw Offline() }
        await e.refresh()
        source.productsOverride = { [] }
        await e.refresh()
        #expect(!e.productsLoadFailed)
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
        #expect(e.products.contains { $0.id == e.offeredOneTimeID })
        await e.settleNow()
        #expect(e.gate == .hardPaywall, "the gate still settles")
    }

    @Test("One time: a new App Store country replaces the products; an empty answer keeps them; the later band follows")
    func storefrontChange() async {
        defer { tearDown() }
        let source = FakeStoreFactsSource()
        let seen = oneTimeDefaults(word: "2TB")
        seen.set("chat", forKey: OnboardingFlowStore.savingsVariantKey)
        let e = await offerStore(source: source, defaults: seen)
        #expect(e.laterSavingBand == nil, "no country read, no band")
        await e.storefrontChanged("USA")
        #expect(e.laterSavingBand != nil)
        let count = e.products.count
        source.productsOverride = { [] }
        await e.storefrontChanged("USA")
        #expect(e.products.count == count)
        source.productsOverride = { try await LiveStoreFactsSource().products().filter { $0.id == StoreProducts.legacyLifetime } }
        await e.storefrontChanged("USA")
        #expect(e.products.map(\.id) == [StoreProducts.legacyLifetime])
        // The band is about Apple's price, so it also shows next to the fallback price.
        #expect(e.laterSavingBand != nil)
        // A saved word alone: a person who never saw the path gets no band.
        let other = await offerStore(word: "6TB", source: FakeStoreFactsSource())
        await other.storefrontChanged("USA")
        #expect(other.laterSavingBand == nil)
    }

    @Test("One time: a failed load for a new App Store country is made again at the next refresh, and replaces the list")
    func storefrontReload() async {
        defer { tearDown() }
        let source = FakeStoreFactsSource()
        let e = await offerStore(source: source)
        let count = e.products.count
        source.productsOverride = { [] }
        await e.storefrontChanged("JPN")
        await e.refresh()
        #expect(e.products.count == count, "the old products stay")
        #expect(!e.productsLoadFailed, "they can still sell")
        source.productsOverride = { try await LiveStoreFactsSource().products().filter { $0.id == StoreProducts.legacyLifetime } }
        await e.refresh()
        #expect(e.products.map(\.id) == [StoreProducts.legacyLifetime], "no old product is merged in")
        #expect(!e.productsLoadFailed)
    }

    @Test("One time: a purchase of each price unlocks, restores on a new start and counts its tier",
          arguments: [(StoreProducts.legacyLifetime, "999"), (StoreProducts.lifetime2999, "2999"), (StoreProducts.lifetime5999, "5999")])
    func purchaseOfEachTier(id: String, tier: String) async throws {
        defer { tearDown() }
        let e = await offerStore()
        #expect(!e.access.isUnlocked)
        let product = try #require(e.products.first { $0.id == id })
        Usage.shared.beginSession(cold: false)
        let key = "purchase.lifetime.\(tier).success"
        let before = Usage.shared.current.counts[key] ?? 0
        e.presentOnboardingPaywall()
        e.purchaseStarted(product)
        _ = try await session.buyProduct(identifier: id)
        let verification = try #require(await verificationResult(for: id))
        let outcome = await e.handlePurchase(product, .success(.success(verification)))
        #expect(outcome == .success)
        #expect(e.access == .lifetime)
        #expect(e.paywallRequest == nil)
        // `>= 1`: the `Transaction.updates` listener may count the same test purchase too.
        #expect((Usage.shared.current.counts[key] ?? 0) - before >= 1, "\(key)")
        #expect(await offerStore().access == .lifetime, "a new start finds the purchase")
    }

    @Test("One time: the price behind the path counts once per visit, also when the screen appears twice")
    func priceShownOnce() async {
        defer { tearDown() }
        let e = await offerStore()
        Usage.shared.beginSession(cold: false)
        func count() -> Int { Usage.shared.current.counts["savingsPath.priceShown"] ?? 0 }
        let before = count()
        e.presentOnboardingPaywall()
        e.savingBand = SavingsPathBand(amount: "$84", currency: "USD")
        e.paywallAppeared()
        e.paywallAppeared()
        #expect(count() - before == 1)
        e.clearPaywall()
        #expect(e.savingBand == nil)
        e.presentOnboardingPaywall()
        e.paywallAppeared()
        #expect(count() - before == 1, "a price with no path band counts nothing")
    }

    @Test("One time: a person who saw 9.99 and now needs 6 or 12 TB sees 9.99 on the path, the price card and the button",
          arguments: [(4_000.0, "$29.99"), (9_000.0, "$59.99")])
    func oneShownPriceEverywhere(gigabytes: Double, appleMonth: String) async throws {
        defer { tearDown() }
        let defaults = oneTimeDefaults()
        let e = await offerStore(defaults: defaults)
        // A price screen before any estimate showed 9.99.
        e.noteShownPrice(StoreProducts.legacyLifetime)
        let run = SavingsTest.run(gigabytes)
        SavingsPlanPrice.note(bytes: try #require(run.estimate?.bytes), defaults: defaults)
        // The path asks for its product the way the flow store does.
        let decision = SavingsDecision.make(run: run, storefront: SavingsStorefrontRead(countryCode: "USA"),
                                            table: SavingsTest.table) { plan in
            let id = StoreProducts.oneTimeID(
                forPlan: SavingsPlanPrice.priceTier(for: plan, defaults: defaults).analyticsName)
            return e.products.first { $0.id == id }.map {
                SavingsProduct(id: $0.id, price: $0.price, displayPrice: $0.displayPrice, priceFormatStyle: $0.priceFormatStyle)
            }
        }
        guard case .show(let offer) = decision else {
            Issue.record("expected an offer, got \(decision)")
            return
        }
        SavingsPlanPrice.notePathStarted(fits: offer.fits, defaults: defaults)
        #expect(offer.month(offer.appleMonth) == appleMonth, "Apple's numbers are the library's own plan")
        // The chat and the pile draw `ourPrice`; the price card and the pay button draw the offered product.
        #expect(offer.ourPrice == "$9.99")
        #expect(e.offeredOneTimeID == StoreProducts.legacyLifetime)
        let sold = try #require(e.products.first { $0.id == e.offeredOneTimeID })
        #expect(PriceText.offer(sold.price, style: sold.priceFormatStyle) == offer.ourPrice)
    }

    @Test("One time: a price screen with payments off shows no amount, so no price is kept")
    func noAmountKeepsNoPrice() async {
        defer { tearDown() }
        for payments in [false, true] {
            let source = FakeStoreFactsSource()
            source.canMakePaymentsOverride = payments
            let defaults = oneTimeDefaults()
            let e = await offerStore(source: source, defaults: defaults)
            let host = UIHostingController(rootView: PaywallView(source: .keep, entitlements: e))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(600))
            #expect(defaults.bool(forKey: SavingsPlanPrice.shownKey) == payments, "payments \(payments)")
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    @Test("One time: a family member's 29.99 purchase unlocks a phone with no saved word")
    func familySharedUnlocks() {
        let fact = EntitlementFact(productID: StoreProducts.lifetime2999, expirationDate: nil, revocationDate: nil, isIntroOffer: false,
                                   renewalState: nil, gracePeriodExpiresAt: nil, willAutoRenew: nil)
        #expect(AccessResolver.resolve(isOfficial: true, appTx: neverPaid, entitlements: [fact], cached: nil, now: Date()) == .lifetime)
    }
}
