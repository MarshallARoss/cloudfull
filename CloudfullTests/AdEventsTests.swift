//
//  AdEventsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import StoreKit
@testable import Cloudfull

/// A sink that records. No ad SDK is imported or started by these tests; the app is the test
/// host, so the real singletons must stay inert (the launch gate stops at the static checks).
@MainActor
final class FakeAdSink: AdSink {
    var started: [AdKeys] = []
    var events: [AdEvent] = []
    func start(keys: AdKeys) { started.append(keys) }
    func send(_ event: AdEvent) { events.append(event) }
}

/// Plain recorder for the Firebase sink's hooks.
@MainActor
final class FirebaseHookLog {
    var calls: [String] = []
    var configured = false

    var hooks: FirebaseHooks {
        FirebaseHooks(
            isConfigured: { [self] in configured },
            configure: { [self] in calls.append("configure"); configured = true }
        )
    }
}

@Suite("AdEventsTests", .serialized)
@MainActor
struct AdEventsTests {

    // MARK: - Fixtures

    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    private let allKeys = AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: "2", tiktokAccessToken: "a",
                                 hasFirebaseConfig: true, tiktokAppleAppID: "3")

    /// A fresh defaults suite per test. Never `UserDefaults.standard`.
    private func makeSuite() -> (UserDefaults, String) {
        let name = "AdEventsTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func makeEvents(_ defaults: UserDefaults, sink: FakeAdSink) -> AdEvents {
        AdEvents(defaults: defaults, now: { fixedNow }, makeSinks: { _ in [sink] })
    }

    /// An events object that is already sending to `sink`.
    private func sendingEvents(_ defaults: UserDefaults, sink: FakeAdSink) -> AdEvents {
        let events = makeEvents(defaults, sink: sink)
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        return events
    }

    private func fact(_ kind: Usage.PurchaseProduct = .lifetime, id: UInt64 = 1, age: TimeInterval = 60,
                      price: Decimal? = Decimal(string: "9.99"), currency: String? = "USD",
                      purchase: Bool = true, revoked: Bool = false, family: Bool = false,
                      upgraded: Bool = false) -> AdPurchaseFact {
        AdPurchaseFact(kind: kind, transactionID: id, purchaseDate: fixedNow.addingTimeInterval(-age),
                       price: price, currencyCode: currency, isPurchaseReason: purchase,
                       isRevoked: revoked, isFamilyShared: family, isUpgraded: upgraded)
    }

    /// A gate input that passes every production check. Each gate test breaks one thing.
    private func goodInput() -> AdGateInput {
        AdGateInput(
            isReleaseBuild: true, isOfficialBuild: true, isSimulator: false, isRunningTests: false,
            debugOverride: false, hasAnyKeys: true,
            appTransaction: AppTransactionFacts(environment: .production, originalAppVersion: "1.1",
                                                originalPurchaseDate: nil, isVerified: true),
            regionAllowsSDKs: true
        )
    }

    // MARK: - Gate table

    @Test("A production build with keys in an allowed region starts the SDKs")
    func gateOpens() {
        let result = AdGate.evaluate(goodInput())
        #expect(result == AdGateResult(sdksMayStart: true, appleAdsMayRun: true))
    }

    @Test("Debug build: closed")
    func gateDebug() {
        var input = goodInput()
        input.isReleaseBuild = false
        #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
    }

    @Test("Simulator: closed")
    func gateSimulator() {
        var input = goodInput()
        input.isSimulator = true
        #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
    }

    @Test("Fork bundle id: closed")
    func gateFork() {
        var input = goodInput()
        input.isOfficialBuild = false
        #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
    }

    @Test("XCTest host: closed")
    func gateXCTest() {
        var input = goodInput()
        input.isRunningTests = true
        #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
    }

    @Test("Sandbox, Xcode, other and unverified AppTransaction: closed; missing AppTransaction: closed")
    func gateNotProduction() {
        for environment in [StoreEnvironment.sandbox, .xcode, .other] {
            var input = goodInput()
            input.appTransaction = AppTransactionFacts(environment: environment, originalAppVersion: "1.1",
                                                       originalPurchaseDate: nil, isVerified: true)
            #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
        }
        var unverified = goodInput()
        unverified.appTransaction = AppTransactionFacts(environment: .production, originalAppVersion: "1.1",
                                                        originalPurchaseDate: nil, isVerified: false)
        #expect(AdGate.evaluate(unverified) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
        var missing = goodInput()
        missing.appTransaction = nil
        #expect(AdGate.evaluate(missing) == AdGateResult(sdksMayStart: false, appleAdsMayRun: false))
    }

    @Test("No keys: SDKs closed, Apple Ads still allowed (nothing leaves to another company)")
    func gateNoKeys() {
        var input = goodInput()
        input.hasAnyKeys = false
        #expect(AdGate.evaluate(input) == AdGateResult(sdksMayStart: false, appleAdsMayRun: true))
    }

    @Test("Region: the SDKs start only where the region allows them; Apple Ads runs in every region")
    func gateRegionTable() {
        for allowed in [true, false] {
            var input = goodInput()
            input.regionAllowsSDKs = allowed
            let result = AdGate.evaluate(input)
            #expect(result.sdksMayStart == allowed)
            #expect(result.appleAdsMayRun)
        }
    }

    @Test("Debug override waives Release and AppTransaction, never the bundle id, simulator, tests or keys")
    func gateDebugOverride() {
        var input = goodInput()
        input.isReleaseBuild = false
        input.appTransaction = AppTransactionFacts(environment: .sandbox, originalAppVersion: "1.1",
                                                   originalPurchaseDate: nil, isVerified: true)
        input.debugOverride = true
        #expect(AdGate.evaluate(input).sdksMayStart)

        var fork = input; fork.isOfficialBuild = false
        var sim = input; sim.isSimulator = true
        var tests = input; tests.isRunningTests = true
        var noKeys = input; noKeys.hasAnyKeys = false
        var offRegion = input; offRegion.regionAllowsSDKs = false
        #expect(AdGate.evaluate(fork).sdksMayStart == false)
        #expect(AdGate.evaluate(sim).sdksMayStart == false)
        #expect(AdGate.evaluate(tests).sdksMayStart == false)
        #expect(AdGate.evaluate(noKeys).sdksMayStart == false)
        #expect(AdGate.evaluate(offRegion).sdksMayStart == false)
    }

    @Test("The test host itself passes no static check, so the real launch task stops early")
    func testHostIsClosed() {
        // The same four values `runLaunch` reads, from the real `#if` switches and the real process.
        let input = AdGateInput(
            isReleaseBuild: AdEvents.isReleaseBuild, isOfficialBuild: StoreProducts.isOfficialBuild,
            isSimulator: AdEvents.isSimulator,
            isRunningTests: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
            debugOverride: AdEvents.debugOverrideRequested, hasAnyKeys: false,
            appTransaction: nil, regionAllowsSDKs: false
        )
        #expect(input.isRunningTests, "the unit tests run inside the app host with XCTest configured")
        #expect(AdGate.passesStaticChecks(input) == false)
        // And the real, never-launched singleton has started nothing.
        #expect(AdEvents.shared.isSending == false)
    }

    // MARK: - Keys

    @Test("Empty and unset-variable values count as absent keys")
    func keysAbsent() {
        let keys = AdKeys(metaAppID: nil, metaClientToken: nil, tiktokAppID: nil, tiktokAccessToken: nil,
                          hasFirebaseConfig: false)
        #expect(keys.hasAny == false)
        // The test bundle is not the app bundle; this only proves `from` returns no keys for a
        // bundle that carries none (no Info.plist values, no GoogleService-Info.plist).
        let empty = AdKeys.from(Bundle(for: FakeAdSinkAnchor.self))
        #expect(empty.hasMeta == false)
        #expect(empty.hasTikTok == false)
        #expect(empty.hasFirebaseConfig == false)
    }

    @Test("Meta needs both ids; TikTok needs all three; any one network is enough for the gate")
    func keysPerNetwork() {
        var keys = AdKeys(metaAppID: "1", metaClientToken: nil, tiktokAppID: "2", tiktokAccessToken: "a",
                          hasFirebaseConfig: false)
        #expect(keys.hasMeta == false)
        #expect(keys.hasTikTok == false)
        #expect(keys.hasAny == false)
        keys.metaClientToken = "t"
        #expect(keys.hasMeta)
        #expect(keys.hasAny)
        keys.tiktokAppleAppID = "3"
        #expect(keys.hasTikTok)
        #expect(AdKeys(metaAppID: nil, metaClientToken: nil, tiktokAppID: nil, tiktokAccessToken: nil,
                       hasFirebaseConfig: true).hasAny)
    }

    // MARK: - Send rule

    @Test("Monthly gives Subscribe; lifetime gives Purchase; price and currency pass through unchanged")
    func eventKinds() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)

        events.purchased(fact(.monthly, id: 10, price: Decimal(string: "3.49"), currency: "EUR"))
        events.purchased(fact(.lifetime, id: 11, price: Decimal(string: "12.99"), currency: "GBP"))

        #expect(sink.events == [
            .subscribed(AdPurchase(kind: .monthly, price: Decimal(string: "3.49"), currencyCode: "EUR", storeKitTransaction: nil)),
            .lifetimePurchased(AdPurchase(kind: .lifetime, price: Decimal(string: "12.99"), currencyCode: "GBP", storeKitTransaction: nil)),
        ])
    }

    @Test("Paywall shown and checkout started reach the sink; checkout keeps price and currency")
    func paywallAndCheckout() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)

        events.paywallShown()
        events.checkoutStarted(.monthly, price: Decimal(string: "2.99")!, currencyCode: "USD")
        #expect(sink.events == [
            .paywallShown,
            .checkoutStarted(AdPurchase(kind: .monthly, price: Decimal(string: "2.99"), currencyCode: "USD", storeKitTransaction: nil)),
        ])
        // A started checkout is not a purchase: no transaction id is kept.
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == nil)
    }

    @Test("One event per transaction id, also across a new AdEvents on the same defaults (relaunch)")
    func oneEventPerID() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = FakeAdSink()
        let events = sendingEvents(defaults, sink: first)
        events.purchased(fact(id: 42))
        events.purchased(fact(id: 42))
        #expect(first.events.count == 1)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == ["42"])

        let second = FakeAdSink()
        let relaunched = sendingEvents(defaults, sink: second)
        relaunched.purchased(fact(id: 42))
        #expect(second.events.isEmpty)
        relaunched.purchased(fact(id: 43))
        #expect(second.events.count == 1)
    }

    @Test("The sent-id list keeps the newest 64")
    func idCap() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)
        for id in 1...70 { events.purchased(fact(id: UInt64(id))) }
        let stored = defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) ?? []
        #expect(stored.count == AdEvents.sentTransactionIDsCap)
        #expect(stored.first == "7")
        #expect(stored.last == "70")
        #expect(sink.events.count == 70)
    }

    @Test("Stale, renewal or restore, revoked, family shared and upgraded transactions send nothing")
    func nothingForNonSales() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)

        events.purchased(fact(id: 1, age: AdEvents.freshness + 1))          // a restore or a replay
        events.purchased(fact(id: 2, purchase: false))                      // a renewal
        events.purchased(fact(id: 3, revoked: true))                        // a refund
        events.purchased(fact(id: 4, family: true))                         // a Family Sharing grant
        events.purchased(fact(id: 5, upgraded: true))                       // an upgrade
        #expect(sink.events.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == nil)

        // The edge of the freshness window still counts.
        events.purchased(fact(id: 6, age: AdEvents.freshness))
        #expect(sink.events.count == 1)
    }

    @Test("Tips have no kind, so no ad call exists for them; a restore is a non-purchase reason")
    func tipsAndRestores() {
        #expect(Usage.purchaseProduct(for: "com.cloudfull.app.tip.10") == nil)
        #expect(AdEvents.shouldSend(fact(purchase: false), now: fixedNow, alreadySent: []) == false)
        #expect(AdEvents.shouldSend(fact(age: 30 * 24 * 60 * 60), now: fixedNow, alreadySent: []) == false)
        #expect(AdEvents.shouldSend(fact(), now: fixedNow, alreadySent: []))
        #expect(AdEvents.shouldSend(fact(id: 9), now: fixedNow, alreadySent: [9]) == false)
    }

    /// The tip and restore paths live in code the unit target cannot drive (the gate is closed in
    /// the test host), so this reads the sources: ad calls sit only at the nine planned places (the second monthly-renewal call and the refresh check were added for the free trial; the eighth is the paywall
    /// from screen 6 of the first-run onboarding, `presentOnboardingPaywall()`; the ninth is the refresh, which hands a fresh AppTransaction
    /// to the ad gate and sends nothing).
    @Test("Source check: no ad call in the tip jar, in restore, or anywhere outside the planned call sites")
    func adCallsOnlyAtPlannedSites() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let app = root.appendingPathComponent("Cloudfull")
        let entitlements = try String(contentsOf: app.appendingPathComponent("Store/Entitlements.swift"), encoding: .utf8)
        let tips = try String(contentsOf: app.appendingPathComponent("Settings/TipJar.swift"), encoding: .utf8)
        #expect(!tips.contains("AdEvents"))
        #expect(entitlements.components(separatedBy: "AdEvents.shared.").count - 1 == 7)   // 1.3.3: the rail and Settings paywall raises are gone (-2). 1.3.5: the paywallShown call is one place, `sendAdPaywallShownOnce`, once per person (the cover and the onboarding paywall share it); not a money event
        let start = try #require(entitlements.range(of: "func restore() async -> RestoreOutcome"))
        let tail = entitlements[start.upperBound...]
        let end = tail.range(of: "\n    }\n")?.upperBound ?? tail.endIndex
        #expect(!tail[..<end].contains("AdEvents"))
    }

    // MARK: - Transaction mapping

    private struct FakeTransaction: AdTransactionFacts {
        var id: UInt64 = 7
        var originalID: UInt64 = 7
        var offerIsFreeTrial = false
        var expirationDate: Date? = nil
        var purchaseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var price: Decimal? = Decimal(string: "9.99")
        var currencyIdentifier: String? = "USD"
        var reason: Transaction.Reason = .purchase
        var revocationDate: Date? = nil
        var ownershipType: Transaction.OwnershipType = .purchased
        var isUpgraded = false
        var appAccountToken: UUID? = nil
        var storeKitTransaction: Transaction? { nil }
    }

    @Test("AdPurchaseFact reads each StoreKit field into the right flag")
    func factMapping() {
        let plain = AdPurchaseFact(FakeTransaction(), kind: .lifetime, localPurchase: true)
        #expect(plain.transactionID == 7)
        #expect(plain.price == Decimal(string: "9.99"))
        #expect(plain.currencyCode == "USD")
        #expect(plain.isPurchaseReason && !plain.isRevoked && !plain.isFamilyShared && !plain.isUpgraded)

        #expect(AdPurchaseFact(FakeTransaction(reason: .renewal), kind: .monthly, localPurchase: true).isPurchaseReason == false)
        #expect(AdPurchaseFact(FakeTransaction(revocationDate: fixedNow), kind: .monthly, localPurchase: true).isRevoked)
        #expect(AdPurchaseFact(FakeTransaction(ownershipType: .familyShared), kind: .monthly, localPurchase: true).isFamilyShared)
        #expect(AdPurchaseFact(FakeTransaction(isUpgraded: true), kind: .monthly, localPurchase: true).isUpgraded)
    }

    @Test("A purchase from another device (another appAccountToken) is not sent; this install's token is")
    func otherDeviceIsNotSent() {
        let mine = UUID()
        let other = UUID()
        func send(_ t: FakeTransaction, local: Bool = false) -> Bool {
            let f = AdPurchaseFact(t, kind: .lifetime, localPurchase: local, installToken: mine)
            return AdEvents.shouldSend(f, now: fixedNow, alreadySent: [])
        }
        #expect(send(FakeTransaction(appAccountToken: mine)))
        #expect(send(FakeTransaction(appAccountToken: other)) == false)   // the buyer's second device
        #expect(send(FakeTransaction(appAccountToken: nil)) == false)     // offer code, or a build without the token
        #expect(send(FakeTransaction(appAccountToken: other), local: true))   // made in this process
    }

    @Test("The install token is made once and kept")
    func installTokenIsStable() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = AdEvents.installAccountToken(defaults: defaults)
        #expect(AdEvents.installAccountToken(defaults: defaults) == first)
        #expect(defaults.string(forKey: AdEvents.installTokenKey) == first.uuidString)
    }

    // MARK: - Purchases that arrive before the launch decision

    @Test("A purchase that arrives before the launch decision is sent after a start, once")
    func earlyPurchaseIsHeld() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = makeEvents(defaults, sink: sink)
        events.purchased(fact(.monthly, id: 21))
        events.purchased(fact(.monthly, id: 21))         // a replay while held
        #expect(sink.events.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == nil)   // memory only

        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(sink.events.count == 1)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == ["21"])
    }

    @Test("A held purchase is forgotten when the gate is closed; a later start does not send it")
    func earlyPurchaseDroppedOnClosedGate() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = makeEvents(defaults, sink: sink)
        events.purchased(fact(id: 31))
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys)
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(sink.events.isEmpty)
    }

    @Test("A held purchase that is older than 24 hours at the start is not sent")
    func earlyPurchaseKeepsFreshnessRule() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        var clock = fixedNow
        let events = AdEvents(defaults: defaults, now: { clock }, makeSinks: { _ in [sink] })
        events.purchased(fact(id: 41, age: 60))
        clock = fixedNow.addingTimeInterval(AdEvents.freshness + 120)
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(sink.events.isEmpty)
    }

    @Test("At most pendingCap purchases are held")
    func pendingIsCapped() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = makeEvents(defaults, sink: sink)
        for id in 1...(AdEvents.pendingCap + 5) { events.purchased(fact(id: UInt64(id))) }
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(sink.events.count == AdEvents.pendingCap)
    }

    // MARK: - What each network receives

    @Test("Event names per network")
    func eventMap() {
        let monthly = AdPurchase(kind: .monthly, price: 2.99, currencyCode: "USD", storeKitTransaction: nil)
        let lifetime = AdPurchase(kind: .lifetime, price: 9.99, currencyCode: "USD", storeKitTransaction: nil)
        #expect(AdEventMap.meta(.paywallShown) == .viewedContent)
        #expect(AdEventMap.meta(.checkoutStarted(monthly)) == .subscribeInitiatedCheckout)
        #expect(AdEventMap.meta(.checkoutStarted(lifetime)) == .initiatedCheckout)
        #expect(AdEventMap.meta(.subscribed(monthly)) == .subscribe)
        #expect(AdEventMap.meta(.lifetimePurchased(lifetime)) == .purchase)

        #expect(AdEventMap.firebase(.paywallShown) == .viewItem)
        #expect(AdEventMap.firebase(.checkoutStarted(monthly)) == .beginCheckout)
        #expect(AdEventMap.firebase(.subscribed(monthly)) == .transaction)
        #expect(AdEventMap.firebase(.lifetimePurchased(lifetime)) == .transaction)

        #expect(AdEventMap.tiktok(.paywallShown) == "ViewContent")
        #expect(AdEventMap.tiktok(.checkoutStarted(monthly)) == "Checkout")
        #expect(AdEventMap.tiktok(.subscribed(monthly)) == "Subscribe")
        #expect(AdEventMap.tiktok(.lifetimePurchased(lifetime)) == "Purchase")

        #expect(AdEventMap.meta(.firstItemInBin) == .firstItemInBin)
        #expect(AdEventMap.meta(.firstEmptyBin) == .firstEmptyBin)
        #expect(AdEventMap.firebase(.firstItemInBin) == .firstItemInBin)
        #expect(AdEventMap.firebase(.firstEmptyBin) == .firstEmptyBin)
        #expect(AdEventMap.tiktok(.firstItemInBin) == "FirstItemInBin")
        #expect(AdEventMap.tiktok(.firstEmptyBin) == "FirstEmptyBin")

        #expect(AdEventMap.meta(.notificationsAllowed) == .notificationsAllowed)
        #expect(AdEventMap.firebase(.notificationsAllowed) == .notificationsAllowed)
        #expect(AdEventMap.tiktok(.notificationsAllowed) == "NotificationsAllowed")
    }

    // MARK: - Notifications allowed

    @Test("Notifications allowed: one name for each network, once per install, no value, no conversion step")
    func notificationsAllowedOnce() throws {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)
        events.notificationsAllowed()
        events.notificationsAllowed()
        #expect(sink.events == [.notificationsAllowed])
        #expect(sink.events.map(\.usageName) == ["notificationsAllowed"])
        #expect(AdConversionSchema.fact(for: .notificationsAllowed).isEmpty)
        #expect(AdEvents.notificationsAllowedSentKey == "ads.notificationsAllowedSent")
        // The next launch, on the same defaults, does not send it again.
        let again = FakeAdSink()
        sendingEvents(defaults, sink: again).notificationsAllowed()
        #expect(again.events.isEmpty)

        let hooks = TikTokHookLog()
        let tiktok = TikTokAdSink(hooks: hooks.hooks)
        tiktok.start(keys: allKeys)
        tiktok.send(.notificationsAllowed)
        #expect(hooks.tracked.map(\.0) == ["NotificationsAllowed"])
        #expect(hooks.tracked.allSatisfy { $0.1.isEmpty })

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        let ads = try source("Cloudfull/Analytics/AdEvents.swift")
        #expect(ads.contains("AppEvents.shared.logEvent(AppEvents.Name(\"NotificationsAllowed\"))"))
        #expect(ads.contains("Analytics.logEvent(\"notifications_allowed\", parameters: nil)"))
        // Both reminders send it, and only when iOS says yes.
        #expect(try source("Cloudfull/App/DailyReminder.swift")
            .contains("if granted {\n            AdEvents.shared.notificationsAllowed()"))
        #expect(try source("Cloudfull/Streak/StreakReminder.swift")
            .contains("if granted { AdEvents.shared.notificationsAllowed() }"))
    }

    @Test("Notifications allowed: a closed gate sends nothing, an unknown region holds it until it is known")
    func notificationsAllowedGateAndRegion() {
        let (closed, closedName) = makeSuite()
        defer { closed.removePersistentDomain(forName: closedName) }
        let dropped = FakeAdSink()
        let off = makeEvents(closed, sink: dropped)
        off.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys)
        off.notificationsAllowed()
        #expect(dropped.events.isEmpty)

        let (waiting, waitingName) = makeSuite()
        defer { waiting.removePersistentDomain(forName: waitingName) }
        let held = FakeAdSink()
        let events = makeEvents(waiting, sink: held)
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys, waitingForRegion: true)
        events.notificationsAllowed()
        #expect(held.events.isEmpty)
        events.startAfterRegionKnown(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(held.events == [.notificationsAllowed])
    }

    // MARK: - New B: the first item in the bin, the first Empty Bin

    @Test("The two bin events: names for three networks, once per install, no number, no conversion step")
    func newAdEvents() throws {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)
        events.firstItemInBin()
        events.firstItemInBin()
        events.firstEmptyBin()
        events.firstEmptyBin()
        // The cases carry nothing: no count, no size, no item type. The first Empty Bin is also the end of the tutorial.
        #expect(sink.events == [.firstItemInBin, .firstEmptyBin, .tutorialCompleted])
        #expect(sink.events.map(\.usageName) == ["firstItemInBin", "firstEmptyBin", "tutorialCompleted"])
        #expect(sink.events.allSatisfy { AdConversionSchema.fact(for: $0).isEmpty })
        #expect(AdEvents.firstItemInBinSentKey == "ads.firstItemInBinSent")
        #expect(AdEvents.firstEmptyBinSentKey == "ads.firstEmptyBinSent")
        #expect(defaults.bool(forKey: AdEvents.firstItemInBinSentKey))
        #expect(defaults.bool(forKey: AdEvents.firstEmptyBinSentKey))
        // The next launch, on the same defaults, sends neither again.
        let again = FakeAdSink()
        let next = sendingEvents(defaults, sink: again)
        next.firstItemInBin()
        next.firstEmptyBin()
        #expect(again.events.isEmpty)

        // A person who finished the walk-through before (an older start) sends Complete Tutorial only that one time.
        let (older, olderName) = makeSuite()
        defer { older.removePersistentDomain(forName: olderName) }
        let olderSink = FakeAdSink()
        let olderEvents = sendingEvents(older, sink: olderSink)
        olderEvents.tutorialCompleted()
        olderEvents.firstEmptyBin()
        #expect(olderSink.events == [.tutorialCompleted, .firstEmptyBin])

        // TikTok gets the two names with no properties.
        let hooks = TikTokHookLog()
        let tiktok = TikTokAdSink(hooks: hooks.hooks)
        tiktok.start(keys: allKeys)
        tiktok.send(.firstItemInBin)
        tiktok.send(.firstEmptyBin)
        #expect(hooks.tracked.map(\.0) == ["FirstItemInBin", "FirstEmptyBin"])
        #expect(hooks.tracked.allSatisfy { $0.1.isEmpty })

        // The Meta and Firebase sinks name their events in place (the SDKs cannot run here).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Cloudfull/Analytics/AdEvents.swift"), encoding: .utf8)
        for call in ["AppEvents.shared.logEvent(AppEvents.Name(\"FirstItemInBin\"))",
                     "AppEvents.shared.logEvent(AppEvents.Name(\"FirstEmptyBin\"))",
                     "Analytics.logEvent(\"first_item_in_bin\", parameters: nil)",
                     "Analytics.logEvent(\"first_empty_bin\", parameters: nil)"] {
            #expect(source.contains(call), "missing \(call)")
        }
    }

    @Test("The two bin events: a closed gate sends nothing, an unknown region holds them until it is known")
    func newAdEventsGateAndRegion() {
        let (closed, closedName) = makeSuite()
        defer { closed.removePersistentDomain(forName: closedName) }
        let dropped = FakeAdSink()
        let off = makeEvents(closed, sink: dropped)
        off.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys)
        off.firstItemInBin()
        off.firstEmptyBin()
        off.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(dropped.events.isEmpty)

        let (waiting, waitingName) = makeSuite()
        defer { waiting.removePersistentDomain(forName: waitingName) }
        let held = FakeAdSink()
        let events = makeEvents(waiting, sink: held)
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys, waitingForRegion: true)
        events.firstItemInBin()
        events.firstEmptyBin()
        #expect(held.events.isEmpty)
        events.startAfterRegionKnown(AdGateResult(sdksMayStart: true, appleAdsMayRun: true), keys: allKeys)
        #expect(held.events == [.firstItemInBin, .firstEmptyBin, .tutorialCompleted])
    }

    // MARK: - TikTok sink

    @MainActor
    final class TikTokHookLog {
        var calls: [String] = []
        var tracked: [(String, [String: Any])] = []
        var hooks: TikTokHooks {
            TikTokHooks(
                initialize: { [self] _, _ in calls.append("initialize"); return true },
                track: { [self] name, props in tracked.append((name, props)) },
                blockScreenshots: { true }
            )
        }
    }

    @Test("TikTok: value goes as a string with the currency")
    func tiktokSinkSends() {
        let log = TikTokHookLog()
        let sink = TikTokAdSink(hooks: log.hooks)
        sink.start(keys: allKeys)
        #expect(log.calls == ["initialize"])
        sink.send(.lifetimePurchased(AdPurchase(kind: .lifetime, price: Decimal(string: "9.99"), currencyCode: "USD", storeKitTransaction: nil)))
        sink.send(.paywallShown)
        #expect(log.tracked.map(\.0) == ["Purchase", "ViewContent"])
        #expect(log.tracked[0].1["value"] as? String == "9.99")
        #expect(log.tracked[0].1["currency"] as? String == "USD")
        #expect(log.tracked[1].1.isEmpty)
    }

    @Test("TikTok: no keys, nothing happens")
    func tiktokNeedsKeys() {
        let log = TikTokHookLog()
        let sink = TikTokAdSink(hooks: log.hooks)
        var keys = allKeys
        keys.tiktokAppleAppID = nil
        sink.start(keys: keys)
        sink.send(.paywallShown)
        #expect(log.calls.isEmpty)
        #expect(log.tracked.isEmpty)
    }

    // MARK: - Firebase plist

    @Test("A GoogleService-Info.plist needs the bundle id and the four ids FirebaseApp.configure() reads")
    func firebasePlistChecks() {
        let good: [String: Any] = ["BUNDLE_ID": "com.cloudfull.app", "GOOGLE_APP_ID": "1:1:ios:a", "API_KEY": "k",
                                   "GCM_SENDER_ID": "1", "PROJECT_ID": "p"]
        #expect(AdKeys.firebaseConfigIsValid(good as NSDictionary))
        for missing in ["BUNDLE_ID", "GOOGLE_APP_ID", "API_KEY", "GCM_SENDER_ID", "PROJECT_ID"] {
            var broken = good
            broken[missing] = nil
            #expect(AdKeys.firebaseConfigIsValid(broken as NSDictionary) == false, "missing \(missing)")
            broken[missing] = "  "
            #expect(AdKeys.firebaseConfigIsValid(broken as NSDictionary) == false, "blank \(missing)")
        }
        var otherApp = good
        otherApp["BUNDLE_ID"] = "com.example.other"
        #expect(AdKeys.firebaseConfigIsValid(otherApp as NSDictionary) == false)
    }

    // MARK: - Lifecycle

    @Test("Nothing is sent and nothing is written before apply")
    func nothingBeforeApply() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = makeEvents(defaults, sink: sink)
        #expect(events.isSending == false)
        events.paywallShown()
        events.checkoutStarted(.lifetime, price: 9, currencyCode: "USD")
        events.purchased(fact())
        #expect(sink.events.isEmpty)
        #expect(sink.started.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == nil)
    }

    @Test("A closed gate starts nothing")
    func closedGate() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = makeEvents(defaults, sink: sink)
        events.apply(AdGateResult(sdksMayStart: false, appleAdsMayRun: true), keys: allKeys)
        #expect(sink.started.isEmpty)
        #expect(events.isSending == false)
        events.paywallShown()
        events.purchased(fact(id: 2))
        #expect(sink.events.isEmpty)
        #expect(defaults.stringArray(forKey: AdEvents.sentTransactionIDsKey) == nil)
    }

    @Test("An open gate starts every sink once and sends events")
    func openGateStarts() {
        let (defaults, name) = makeSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let sink = FakeAdSink()
        let events = sendingEvents(defaults, sink: sink)
        #expect(sink.started == [allKeys])
        #expect(events.isSending)
        events.paywallShown()
        #expect(sink.events == [.paywallShown])
    }

    @Test("Google: the Firebase sink configures only when the app is not yet configured")
    func firebaseStartsOnce() {
        let log = FirebaseHookLog()
        let firebase = FirebaseAdSink(hooks: log.hooks)
        firebase.start(keys: allKeys)
        #expect(log.calls == ["configure"])
        // An app that is already configured is not configured again (a second configure() would crash).
        let again = FirebaseAdSink(hooks: log.hooks)
        again.start(keys: allKeys)
        #expect(log.calls == ["configure"])
    }

    // MARK: - Launch wiring (steps 2 to 6)

    /// Runs `launch` with fake providers and reports what happened.
    private func runLaunch(region: Bool?, input: AdGateInput? = nil, defaults: UserDefaults,
                           sink: FakeAdSink) async -> (events: AdEvents, appleAdsStarted: Bool, regionAsked: Bool) {
        let events = makeEvents(defaults, sink: sink)
        var appleAds = false
        var asked = false
        var base = input ?? goodInput()
        let transaction = base.appTransaction
        base.appTransaction = nil
        base.regionAllowsSDKs = false
        await events.launch(input: base, keys: allKeys,
                            appTransaction: { transaction },
                            region: { asked = true; return region == true ? .allowed : .off },
                            regionChanges: { AsyncStream { $0.finish() } },
                            startAppleAds: { appleAds = true })
        return (events, appleAds, asked)
    }

    @Test("Launch: an allowed region starts the sinks")
    func launchAllowedRegion() async {
        let (defaults, _) = makeSuite()
        let sink = FakeAdSink()
        let run = await runLaunch(region: true, defaults: defaults, sink: sink)
        #expect(sink.started == [allKeys])
        #expect(run.events.isSending)
        #expect(run.appleAdsStarted)
    }

    @Test("Launch: an off region starts no sink, Apple Ads still runs")
    func launchOffRegion() async {
        let (defaults, _) = makeSuite()
        let sink = FakeAdSink()
        let run = await runLaunch(region: false, defaults: defaults, sink: sink)
        #expect(sink.started.isEmpty)
        #expect(!run.events.isSending)
        #expect(run.appleAdsStarted)
    }

    @Test("Launch: a failed static check asks for no AppTransaction, no region, starts nothing")
    func launchStaticFailure() async {
        let (defaults, _) = makeSuite()
        let sink = FakeAdSink()
        var input = goodInput()
        input.isSimulator = true
        let run = await runLaunch(region: true, input: input, defaults: defaults, sink: sink)
        #expect(sink.started.isEmpty)
        #expect(!run.appleAdsStarted)
        #expect(!run.regionAsked)
    }

    @Test("Launch: an off region clears the TikTok referrer keys, an allowed region keeps them")
    func launchTikTokReferrerKeys() async {
        let (off, _) = makeSuite()
        off.set("https://example.com", forKey: "source_url")
        off.set("quick action", forKey: "refer")
        _ = await runLaunch(region: false, defaults: off, sink: FakeAdSink())
        #expect(off.object(forKey: "source_url") == nil)
        #expect(off.object(forKey: "refer") == nil)

        let (on, _) = makeSuite()
        on.set("https://example.com", forKey: "source_url")
        _ = await runLaunch(region: true, defaults: on, sink: FakeAdSink())
        #expect(on.string(forKey: "source_url") == "https://example.com")
    }

    @Test("The Firebase sink does nothing without a valid GoogleService-Info.plist")
    func firebaseNeedsConfig() {
        let log = FirebaseHookLog()
        let firebase = FirebaseAdSink(hooks: log.hooks)
        var keys = allKeys
        keys.hasFirebaseConfig = false
        firebase.start(keys: keys)
        #expect(log.calls.isEmpty)
    }
}

/// Gives the test target a class to anchor `Bundle(for:)` on.
private final class FakeAdSinkAnchor {}


/// Test-only: builds a fact without a StoreKit `Transaction` (production uses the generic init
/// with a real one). Goes through that same generic init, with a plain stand-in transaction.
private struct StandInTransaction: AdTransactionFacts {
    var id: UInt64
    var originalID: UInt64
    var offerIsFreeTrial: Bool
    var expirationDate: Date?
    var purchaseDate: Date
    var price: Decimal?
    var currencyIdentifier: String?
    var reason: Transaction.Reason
    var revocationDate: Date?
    var ownershipType: Transaction.OwnershipType
    var isUpgraded: Bool
    var appAccountToken: UUID? { nil }
    var storeKitTransaction: Transaction? { nil }
}

extension AdPurchaseFact {
    init(kind: Usage.PurchaseProduct, transactionID: UInt64, purchaseDate: Date, price: Decimal?, currencyCode: String?,
         isPurchaseReason: Bool = true, isRevoked: Bool = false, isFamilyShared: Bool = false, isUpgraded: Bool = false,
         isFromThisInstall: Bool = true, isFreeTrial: Bool = false, originalID: UInt64? = nil, expirationDate: Date? = nil) {
        let stand = StandInTransaction(
            id: transactionID, originalID: originalID ?? transactionID, offerIsFreeTrial: isFreeTrial, expirationDate: expirationDate, purchaseDate: purchaseDate, price: price, currencyIdentifier: currencyCode,
            reason: isPurchaseReason ? .purchase : .renewal,
            revocationDate: isRevoked ? purchaseDate : nil,
            ownershipType: isFamilyShared ? .familyShared : .purchased,
            isUpgraded: isUpgraded)
        self.init(stand, kind: kind, localPurchase: isFromThisInstall)
    }
}
