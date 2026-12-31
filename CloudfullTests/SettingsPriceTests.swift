//
//  SettingsPriceTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The price asked for with the Settings row, for a person with no plan. Fresh defaults, a fake clock, no network.
@Suite("SettingsPriceTests", .serialized)
@MainActor
struct SettingsPriceTests {

    private func freshDefaults() -> UserDefaults {
        let name = "SettingsPriceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func saveStage(_ stage: OnboardingStage, _ defaults: UserDefaults) {
        defaults.set(stage.rawValue, forKey: OnboardingFlowStore.stageKey)
    }

    /// A new B person at the feed, before the first Empty Bin.
    private func atFeed(_ defaults: UserDefaults) -> StartPathStore {
        let paths = StartPathStore(defaults: defaults, takesPart: true, adFirstItem: {}, adFirstEmpty: {}, usage: nil)
        paths.begin(isNewInstall: true, savedStage: nil)
        saveStage(.feed, defaults)
        paths.firstFeedOpened()
        return paths
    }

    private func entitlements(_ defaults: UserDefaults, _ paths: StartPathStore, access: String = "none") async -> Entitlements {
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: defaults, isOnline: { true },
                             launchArguments: ["-cloudfull-access=\(access)"],
                             startPathHolds: { paths.holdsHardPrice }, hardPriceAppeared: { paths.hardPriceAppeared() },
                             priceAppeared: { paths.priceAppeared() }, priceAsked: { paths.priceCameUp() })
        await e.refresh()
        return e
    }

    private var shown: Int { Usage.shared.current.counts["paywall.shown.settings"] ?? 0 }

    @Test("Before the first Empty Bin: the price has the close button, starts no clock and marks nothing")
    func beforeTheBin() async {
        let defaults = freshDefaults()
        let paths = atFeed(defaults)
        let e = await entitlements(defaults, paths)
        e.raiseSettingsPrice()
        e.paywallAppeared()
        #expect(e.paywallRequest == .settings)
        #expect(e.paywallCanClose)
        #expect(defaults.object(forKey: StartPathStore.binPriceKey) == nil)
        e.closePaywallByPerson()
        e.paywallDisappeared()
        #expect(e.paywallRequest == nil)
        #expect(defaults.object(forKey: StartPathStore.binPriceKey) == nil)
        #expect(defaults.string(forKey: OnboardingFlowStore.stageKey) == OnboardingStage.feed.rawValue)
        #expect(paths.holdsHardPrice && !paths.priceIsDue && !paths.binEmptied)
    }

    @Test("After the bin it starts no clock either, and no price on its own comes in the same visit")
    func noEachOpenPriceAfterTheClose() async {
        let defaults = freshDefaults()
        atFeed(defaults).binWasEmptied(bytes: 1, isEstimated: false)
        saveStage(.done, defaults)
        // A later start of the app: the price of this open is due.
        let paths = StartPathStore(defaults: defaults, takesPart: true, adFirstItem: {}, adFirstEmpty: {}, usage: nil)
        let e = await entitlements(defaults, paths)
        #expect(paths.priceIsDue)
        e.raiseSettingsPrice()
        e.paywallAppeared()
        e.closePaywallByPerson()
        #expect(!paths.priceIsDue)
        #expect(defaults.object(forKey: StartPathStore.binPriceKey) == nil)
        // The next open has its price again.
        paths.appWentToBackground()
        #expect(paths.priceIsDue)
    }

    @Test("One opening counts paywall.shown.settings once; a raise that never came up counts nothing")
    func countedOncePerOpening() async {
        let defaults = freshDefaults()
        let e = await entitlements(defaults, atFeed(defaults))
        let before = shown
        e.raiseSettingsPrice()
        #expect(shown == before)
        e.paywallAppeared()
        e.raiseSettingsPrice()   // a second tap
        e.paywallAppeared()      // a second appear of the same cover
        #expect(shown == before + 1)
        e.closePaywallByPerson()
        e.paywallDisappeared(); e.paywallDisappeared()
        e.raiseSettingsPrice()
        e.paywallAppeared()
        #expect(shown == before + 2)
        #expect(defaults.bool(forKey: Entitlements.adPaywallShownKey))
    }

    @Test("A person with a plan or a fork build gets no price from Settings", arguments: ["trial", "monthly", "lifetime", "legacy", "fork"])
    func notWithAPlan(access: String) async {
        let defaults = freshDefaults()
        let e = await entitlements(defaults, atFeed(defaults), access: access)
        #expect(e.access != .locked)
        e.raiseSettingsPrice()
        #expect(e.paywallRequest == nil)
    }
}
