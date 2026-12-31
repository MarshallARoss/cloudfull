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

    private func entitlements(_ defaults: UserDefaults, _ paths: StartPathStore, access: String = "none",
                              source: FakeStoreFactsSource = FakeStoreFactsSource(),
                              now: @escaping () -> Date = Date.init) async -> Entitlements {
        let e = Entitlements(source: source, now: now, defaults: defaults, isOnline: { true },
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

    @Test("While a restore runs the row raises no price")
    func notDuringARestore() async throws {
        let defaults = freshDefaults()
        let source = FakeStoreFactsSource()
        let e = await entitlements(defaults, atFeed(defaults), source: source)
        source.holdSync = true
        source.syncError = URLError(.notConnectedToInternet)
        let restore = Task { await e.restore() }
        while !source.isHoldingSync { try await Task.sleep(for: .milliseconds(10)) }
        #expect(e.isRestoring)
        e.raiseSettingsPrice()
        #expect(e.paywallRequest == nil)
        source.releaseSync()
        _ = await restore.value
        e.raiseSettingsPrice()
        #expect(e.paywallRequest == .settings)
    }

    @Test("A price from Settings that nothing shows is dropped after 3 seconds, 12 with a sheet open")
    func lostPriceIsDropped() async {
        let defaults = freshDefaults()
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        let e = await entitlements(defaults, atFeed(defaults), now: { time })
        e.raiseSettingsPrice()
        time += 2
        #expect(!e.dropLostSettingsPrice(sheetOpen: false))
        time += 1
        #expect(!e.dropLostSettingsPrice(sheetOpen: true), "the cover may still be coming up")
        e.paywallAppeared()
        time += 60
        #expect(!e.dropLostSettingsPrice(sheetOpen: false), "it is on the screen")
        e.paywallDisappeared()   // taken away, the request stays
        #expect(e.dropLostSettingsPrice(sheetOpen: true))
        #expect(e.paywallRequest == nil)
        e.raiseSettingsPrice()   // the row works again
        #expect(e.paywallRequest == .settings)
        time += 3
        #expect(e.dropLostSettingsPrice(sheetOpen: false))
    }

    @Test("The restore alert and the manage sheet close the price only for a person who has access now")
    func alertKeepsThePriceForNoPlan() async {
        #expect(!PaywallView.alertClosesPrice(.locked))
        #expect(!PaywallView.alertClosesPrice(.unknown))
        let bought: [Access] = [.lifetime, .legacy, .fork,
                                .monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)]
        for access in bought { #expect(PaywallView.alertClosesPrice(access), "\(access)") }

        // Before the facts settle the gate is full for a person with no plan: the gate must not decide.
        let defaults = freshDefaults()
        let e = await entitlements(defaults, atFeed(defaults))
        e.raiseSettingsPrice()
        #expect(e.paywallRequest == .settings)
        #expect(!PaywallView.alertClosesPrice(e.access))
    }

    @Test("The row is off during a restore, and the gate looks for a lost price each second")
    func wiring() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull")
        let settings = try String(contentsOf: app.appendingPathComponent("Settings/SettingsView.swift"), encoding: .utf8)
        let row = settings.components(separatedBy: "entitlements.raiseSettingsPrice()").last?
            .components(separatedBy: "settings_unlock").first
        #expect(row?.contains(".disabled(entitlements.isRestoring)") == true)
        let gate = try String(contentsOf: app.appendingPathComponent("App/PermissionGateView.swift"), encoding: .utf8)
        #expect(gate.contains("|| entitlements.paywallRequest == .settings { enforceHardGate() }"))
        #expect(gate.contains("entitlements.dropLostSettingsPrice(sheetOpen: HardCoverGuard.sheetIsOpen())"))
    }

    @Test("The price's alerts, the bin and \"You cleared\" call the tested rules")
    func callSites() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull")
        let paywall = try String(contentsOf: app.appendingPathComponent("Store/PaywallView.swift"), encoding: .utf8)
        #expect(paywall.contains("if !isShown, Self.alertClosesPrice(entitlements.access) { entitlements.clearPaywall() }"))
        let restore = paywall.components(separatedBy: "isPresented: $showRestoreAlert").last?
            .components(separatedBy: "paywall_restore_alert").first
        #expect(restore?.contains("if Self.alertClosesPrice(entitlements.access) { entitlements.clearPaywall() }") == true)
        let bin = try String(contentsOf: app.appendingPathComponent("Trash/TrashView.swift"), encoding: .utf8)
        let empty = "Self.showsEmptyState(hasEntries: !trashService.entries.isEmpty, isEmptying: isEmptying)"
        #expect(bin.contains("if \(empty) {"), "the empty state")
        #expect(bin.contains("if !\(empty) {"), "the chin")
        let cleared = try String(contentsOf: app.appendingPathComponent("Start/YouClearedView.swift"), encoding: .utf8)
        #expect(cleared.contains("ClearedCopy.aboutToGo(SavingsCopy.gb(SavingsMath.deleteGB(excess: toGo)))"))
    }

    @Test("The price from Settings keeps the streak reminder, a price with no close button removes it")
    func reminderStaysWithAPriceThatCanClose() async {
        let defaults = freshDefaults()
        let e = await entitlements(defaults, atFeed(defaults))
        e.raiseSettingsPrice()
        var soft = MessageGate()
        soft.readPrice(e)
        #expect(soft.paywallUp && soft.personCanUseApp)
        #expect(!soft.isClear, "still no message over the price")
        e.closePaywallByPerson()

        // A hard price: the gate keeps this person out.
        let hardDefaults = freshDefaults()
        let out = Entitlements(source: FakeStoreFactsSource(), defaults: hardDefaults, isOnline: { true },
                               launchArguments: ["-cloudfull-access=none"], startPathHolds: { false })
        await out.refresh()
        out.enforceHardGate(canPresent: true)
        var hard = MessageGate()
        hard.readPrice(out)
        #expect(out.paywallRequest == .hardGate)
        #expect(hard.paywallUp && !hard.personCanUseApp)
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
