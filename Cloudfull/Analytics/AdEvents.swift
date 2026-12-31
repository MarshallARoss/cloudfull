//
//  AdEvents.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit
import UIKit
import Photos
import os
// The three ad SDKs are imported here and nowhere else in the app.
import FacebookCore
import FirebaseCore
import FirebaseAnalytics
import TikTokBusinessSDK

// This file answers one question: who paid for the app after an ad brought
// them. Each network gets one event per fact (counts, not people): paywall shown,
// purchase started, and each purchase once per transaction, with price and currency.
// TikTok also gets install, launch and retention, which the app sends itself.
//
// Rules this file keeps:
// - A sink starts only when the gate allows it AND its own keys are present.
// - Every vendor's automatic purchase logging is off. The app logs purchases.
// - No IDFA, no AdSupport import, no App Tracking Transparency call.
// - No transaction id goes to a network. One exception is forced by Google's
//   API: `Analytics.logTransaction` takes the StoreKit `Transaction`.

// MARK: - Keys

/// What the build carries. A value that is empty or still starts with "$("
/// counts as absent (an unset xcconfig variable stays a literal `$(NAME)`).
struct AdKeys: Equatable, Sendable {
    var metaAppID: String?          // Info.plist "FacebookAppID"
    var metaClientToken: String?    // Info.plist "FacebookClientToken"
    var tiktokAppID: String?        // Info.plist "CloudfullTikTokAppID"
    var tiktokAccessToken: String?  // Info.plist "CloudfullTikTokAccessToken"
    /// `GoogleService-Info.plist` is in the bundle AND its BUNDLE_ID is "com.cloudfull.app".
    var hasFirebaseConfig: Bool
    /// Info.plist "CloudfullTikTokAppleAppID": the App Store id. `TikTokConfig` needs it as
    /// `appId` next to `tiktokAppId` (the TikTok SDK takes both ids).
    var tiktokAppleAppID: String? = nil

    var hasMeta: Bool { metaAppID != nil && metaClientToken != nil }
    var hasTikTok: Bool { tiktokAppID != nil && tiktokAccessToken != nil && tiktokAppleAppID != nil }
    var hasAny: Bool { hasMeta || hasTikTok || hasFirebaseConfig }

    static func from(_ bundle: Bundle) -> AdKeys {
        func value(_ key: String) -> String? {
            guard let raw = bundle.object(forInfoDictionaryKey: key) as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("$(") { return nil }
            return trimmed
        }
        return AdKeys(
            metaAppID: value("FacebookAppID"),
            metaClientToken: value("FacebookClientToken"),
            tiktokAppID: value("CloudfullTikTokAppID"),
            tiktokAccessToken: value("CloudfullTikTokAccessToken"),
            hasFirebaseConfig: firebaseConfigIsValid(in: bundle),
            tiktokAppleAppID: value("CloudfullTikTokAppleAppID")
        )
    }

    /// `FirebaseApp.configure()` raises an exception (a crash) with no plist, and Swift cannot
    /// catch it. So the file must exist, parse, and carry this app's bundle id.
    static func firebaseConfigIsValid(in bundle: Bundle) -> Bool {
        guard let path = bundle.path(forResource: "GoogleService-Info", ofType: "plist"),
              let plist = NSDictionary(contentsOfFile: path)
        else { return false }
        return firebaseConfigIsValid(plist)
    }

    /// `FIRApp.m` also raises "Configuration fails" when the Google app id is malformed, so the
    /// four values `configureCore` reads must be present too (a malformed id is a crash).
    static func firebaseConfigIsValid(_ plist: NSDictionary) -> Bool {
        guard (plist["BUNDLE_ID"] as? String) == "com.cloudfull.app" else { return false }
        for key in ["GOOGLE_APP_ID", "API_KEY", "GCM_SENDER_ID", "PROJECT_ID"] {
            guard let value = plist[key] as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        }
        return true
    }
}

// MARK: - Gate

struct AdGateInput: Equatable, Sendable {
    var isReleaseBuild: Bool        // #if DEBUG false #else true
    var isOfficialBuild: Bool       // StoreProducts.isOfficialBuild
    var isSimulator: Bool           // #if targetEnvironment(simulator)
    var isRunningTests: Bool        // ProcessInfo env "XCTestConfigurationFilePath" != nil
    var debugOverride: Bool         // AdEvents.debugOverrideRequested (always false in Release)
    var hasAnyKeys: Bool            // AdKeys.hasAny
    var appTransaction: AppTransactionFacts?   // from LiveStoreFactsSource().appTransaction()
    /// `AdRegion.decide(...) == .allowed`: the storefront and the device region are both outside the
    /// off-list. False when the storefront is unknown.
    var regionAllowsSDKs: Bool
}

struct AdGateResult: Equatable, Sendable {
    /// The three ad SDKs may start (each sink still needs its own keys).
    var sdksMayStart: Bool
    /// Apple Ads attribution may run. Needs production conditions only.
    var appleAdsMayRun: Bool
}

enum AdGate {
    /// The part of `production` that needs no StoreKit and no storefront. The launch task stops
    /// here in the test host, the simulator, a fork, and Debug without the argument, so those
    /// never call `AppTransaction` or the storefront.
    static func passesStaticChecks(_ input: AdGateInput) -> Bool {
        (input.isReleaseBuild || input.debugOverride)
            && input.isOfficialBuild
            && !input.isSimulator
            && !input.isRunningTests
    }

    /// Pure.
    /// production = (isReleaseBuild || debugOverride) && isOfficialBuild && !isSimulator
    ///   && !isRunningTests && (debugOverride || (appTransaction verified && environment == .production))
    /// sdksMayStart = production && hasAnyKeys && regionAllowsSDKs
    /// appleAdsMayRun = production
    static func evaluate(_ input: AdGateInput) -> AdGateResult {
        let production = passesStaticChecks(input)
            && (input.debugOverride
                || (input.appTransaction?.isVerified == true && input.appTransaction?.environment == .production))
        return AdGateResult(
            sdksMayStart: production && input.hasAnyKeys && input.regionAllowsSDKs,
            appleAdsMayRun: production
        )
    }
}

// MARK: - Sink protocol and events

/// One ad network. Main actor: every SDK here wants the main thread for setup.
@MainActor
protocol AdSink: AnyObject {
    /// Called once per launch, and only when the gate allows it.
    func start(keys: AdKeys)
    func send(_ event: AdEvent)
    /// Which network this sink is, for the usage record (`ads.sinks`). nil for a stand-in.
    var network: AdNetwork? { get }
    /// True when `start` really started the SDK (a missing key or a failed set-up leaves it false).
    var hasStarted: Bool { get }
}

extension AdSink {
    var network: AdNetwork? { nil }
    var hasStarted: Bool { true }
}

// MARK: - Usage record

/// The three ad networks, in the fixed order `ads.sinks` lists them. The raw value is the name in
/// the usage keys.
enum AdNetwork: String, CaseIterable, Sendable {
    case meta, google, tiktok
}

/// The value of the `ads.state` fact: what the gate did in this session.
enum AdState: String, CaseIterable, Sendable {
    /// The SDKs started (each still needs its own keys).
    case on
    /// The storefront is not known yet. The SDKs start late if it turns out to be outside the off-list.
    case waiting
    /// A production condition failed: not a Release build, a fork, the simulator, a test host, or the
    /// App Store receipt is not a verified production one (TestFlight, Xcode), or the App Store receipt
    /// could not be read yet. The gate can still open later in the same launch.
    case offGate
    /// Production conditions hold but the build has no ad key.
    case offKeys
    /// The storefront or the device region is on the off-list (Europe, the UK, Switzerland).
    case offRegion
}

/// What the facade did with one verified purchase fact: the `<outcome>` of `ads.purchase.<outcome>`.
/// A purchase held while the storefront is unknown counts `held` now and its final outcome later.
enum AdPurchaseOutcome: String, CaseIterable, Sendable {
    /// Passed `AdEvents.shouldSend` and went to the sinks.
    case sent
    /// Held in memory because the storefront is not known yet.
    case held
    /// Held in memory because the launch decision is not made yet.
    case heldEarly
    /// Could not be held: the memory list is full (`AdEvents.pendingCap`).
    case droppedFull
    /// Held, and the storefront turned out to be off-list or the gate stayed closed: forgotten.
    case droppedAfterWait
    /// The SDKs are off in this launch (the gate is closed): nothing left the device.
    case off
    // One outcome for each reason `shouldSend` says no (first failing rule, in this order):
    /// The transaction reason is not `.purchase` (a lifetime renewal or a restore).
    case notPurchase
    /// A monthly renewal that is not the first payment after a free trial this install started.
    case notFirstPaid
    /// The transaction is revoked (a refund).
    case revoked
    /// Family Sharing: the buyer is another person.
    case familyShared
    /// An upgrade replaced it.
    case upgraded
    /// The purchase was made on another device or install of the same buyer.
    case otherInstall
    /// Older than `AdEvents.freshness`: a restore or a replay, not a sale.
    case stale
    /// The transaction id was already sent.
    case duplicate
}

/// Where the ad code writes its own usage keys. Tests pass a recorder (like `AppleAdsAttribution`'s
/// `record`); the app uses `Usage`. Pure side effect: nothing here changes what any sink sends.
struct AdUsage {
    var count: @MainActor (String) -> Void
    var fact: @MainActor (String, String) -> Void

    @MainActor static let live = AdUsage(
        count: { Usage.shared.adsCount($0) },
        fact: { Usage.shared.adsFact($0, $1) }
    )

    /// `ads.sent.<network>.<event>`: a sink handed one event to its SDK.
    @MainActor func sent(_ network: AdNetwork, _ event: AdEvent) {
        count("ads.sent.\(network.rawValue).\(event.usageName)")
    }

    /// `ads.purchase.<outcome>`.
    @MainActor func purchase(_ outcome: AdPurchaseOutcome) {
        count("ads.purchase.\(outcome.rawValue)")
    }
}

extension AdEvent {
    /// The `<event>` of `ads.sent.<network>.<event>`: one fixed name for each facade case.
    var usageName: String {
        switch self {
        case .paywallShown: return "paywallShown"
        case .checkoutStarted: return "checkoutStarted"
        case .trialStarted: return "trialStarted"
        case .subscribed: return "subscribed"
        case .lifetimePurchased: return "lifetimePurchased"
        case .paid: return "paid"
        case .tutorialCompleted: return "tutorialCompleted"
        case .libraryTier(let tier): return "library\(tier.rawValue)"
        case .planTier(let tier): return tier.usageName
        case .photosAllowed: return "photosAllowed"
        case .firstItemInBin: return "firstItemInBin"
        case .firstEmptyBin: return "firstEmptyBin"
        case .notificationsAllowed: return "notificationsAllowed"
        }
    }
}

/// How big a person's photo library is, as a yes/no tier. Meta can aim ads at people who fired a tier.
/// Never the exact count. A tier is met when `count >= threshold` ("5,000 items or more"): the owner said
/// "over" / "more than", and a library of exactly 5,000 items counts as big. One table: rename an event
/// or change a threshold here only. A library meets every tier up to its size (60,000 items: the first three).
enum AdLibraryTier: String, CaseIterable, Equatable, Sendable {
    case over5k = "Over5k"
    case over10k = "Over10k"
    case over25k = "Over25k"
    case over50k = "Over50k"
    case over100k = "Over100k"

    /// The ONE table: threshold and the event name for each network.
    private var row: (threshold: Int, meta: String, firebase: String, tiktok: String) {
        switch self {
        case .over5k: return (5_000, "LibraryOver5k", "library_over_5k", "LibraryOver5k")
        case .over10k: return (10_000, "LibraryOver10k", "library_over_10k", "LibraryOver10k")
        case .over25k: return (25_000, "LibraryOver25k", "library_over_25k", "LibraryOver25k")
        case .over50k: return (50_000, "LibraryOver50k", "library_over_50k", "LibraryOver50k")
        case .over100k: return (100_000, "LibraryOver100k", "library_over_100k", "LibraryOver100k")
        }
    }
    var threshold: Int { row.threshold }
    var metaName: String { row.meta }
    var firebaseName: String { row.firebase }
    var tiktokName: String { row.tiktok }

    /// Every tier a library of `count` items meets (count >= threshold), smallest first.
    static func met(by count: Int) -> [AdLibraryTier] { allCases.filter { count >= $0.threshold } }
}

/// The Apple iCloud plan a person's library needs, as a yes/no tier (1.3.15). Meta can aim ads at one event only, so
/// the tiers are cumulative: a library that needs 6 TB meets `2TB` and `6TB`. Never the size. One table: rename an
/// event here only. A library of 200 GB or less meets none.
enum AdPlanTier: String, CaseIterable, Equatable, Sendable {
    case tb2 = "2TB"
    case tb6 = "6TB"
    case tb12 = "12TB"

    /// The ONE table: the plan the library is over, and the event names.
    private var row: (over: ICloudTier, meta: String, firebase: String, usage: String) {
        switch self {
        case .tb2: return (.gb200, "Needs2TBPlan", "needs_2tb_plan", "needs2TBPlan")
        case .tb6: return (.tb2, "Needs6TBPlan", "needs_6tb_plan", "needs6TBPlan")
        case .tb12: return (.tb6, "Needs12TBPlan", "needs_12tb_plan", "needs12TBPlan")
        }
    }
    var metaName: String { row.meta }
    var firebaseName: String { row.firebase }
    var tiktokName: String { row.meta }
    var usageName: String { row.usage }

    /// Every tier a library of `bytes` meets, smallest first. Exact bytes against the plan sizes (over, not equal), so
    /// it agrees with `SavingsMath.offer`. A library over 12 TB meets all three.
    static func met(byBytes bytes: Int64) -> [AdPlanTier] { allCases.filter { bytes > $0.row.over.capacityBytes } }
}

/// What a sink receives. Never a transaction id, except inside the StoreKit
/// `Transaction` that the Firebase sink hands to `Analytics.logTransaction`.
enum AdEvent: Equatable, Sendable {
    case paywallShown
    case checkoutStarted(AdPurchase)
    /// A free trial of the monthly plan started. Never a sale: no `subscribed` fact.
    case trialStarted(AdPurchase)
    /// A monthly plan was paid for: a first purchase with no free trial, or the first payment after a
    /// free trial this install started.
    case subscribed(AdPurchase)          // monthly
    case lifetimePurchased(AdPurchase)   // lifetime
    /// The first real payment of this install (Monthly or Lifetime), sent right after the paired
    /// `subscribed` or `lifetimePurchased`. Never for a trial start, never for a person who paid
    /// before this event existed (`FirstPayment`).
    case paid(AdPurchase)
    /// The first-run walk-through ended, or on new B the first Empty Bin. Once per install (`AdEvents.tutorialCompleted()`).
    case tutorialCompleted
    /// The photo library is at least this big (`AdLibraryTier`). Once per tier per install
    /// (`AdEvents.checkLibraryTiers`). No value, no price, no count: the tier is the whole message.
    case libraryTier(AdLibraryTier)
    /// The library needs this iCloud plan (`AdPlanTier`). Once per tier per install (`AdEvents.checkPlanTiers`).
    /// No value, no price, no size.
    case planTier(AdPlanTier)
    /// The person granted FULL photo library access. Once per install (`AdEvents.checkLibraryTiers`).
    /// Never for Limited or Denied. No value, no count.
    case photosAllowed
    /// New B: the first item was put in the bin. Once per install (`AdEvents.firstItemInBin()`). No value, no
    /// count, no item type.
    case firstItemInBin
    /// New B: the first Empty Bin that deleted something. Once per install (`AdEvents.firstEmptyBin()`). No value,
    /// no count, no size.
    case firstEmptyBin
    /// The person allowed notifications in the question of iOS. Once per install (`AdEvents.notificationsAllowed()`).
    /// Never for a "no". No value, no reminder time.
    case notificationsAllowed
}

struct AdPurchase: Equatable, Sendable {
    var kind: Usage.PurchaseProduct
    var price: Decimal?
    var currencyCode: String?            // ISO 4217, e.g. "EUR"
    /// Only for `Analytics.logTransaction`. nil in tests and for `checkoutStarted`.
    var storeKitTransaction: Transaction?

    static func == (a: AdPurchase, b: AdPurchase) -> Bool {
        a.kind == b.kind && a.price == b.price && a.currencyCode == b.currencyCode
    }
}

/// Plain facts about one verified unlock transaction, so the send rule is testable.
struct AdPurchaseFact: Equatable, Sendable {
    var kind: Usage.PurchaseProduct
    var transactionID: UInt64
    var purchaseDate: Date
    var price: Decimal?
    var currencyCode: String?
    var isPurchaseReason: Bool           // transaction.reason == .purchase
    var isRenewalReason: Bool = false    // transaction.reason == .renewal
    var isFreeTrial: Bool = false        // transaction.offer?.paymentMode == .freeTrial
    var originalID: UInt64 = 0           // transaction.originalID: the same for a trial and its payments
    var expirationDate: Date? = nil      // transaction.expirationDate: for a trial, when it ends
    var isRevoked: Bool                  // transaction.revocationDate != nil
    var isFamilyShared: Bool             // transaction.ownershipType == .familyShared
    var isUpgraded: Bool                 // transaction.isUpgraded
    /// True when this install made the purchase: it came through `handlePurchase`, or its
    /// `appAccountToken` is this install's token. Another device of the same buyer has another
    /// token, so one sale never counts twice.
    var isFromThisInstall: Bool
    var storeKitTransaction: Transaction?

    /// `localPurchase`: the call comes from `handlePurchase`, where this process ran the purchase.
    init<T: AdTransactionFacts>(_ transaction: T, kind: Usage.PurchaseProduct, localPurchase: Bool = false,
                                installToken: UUID? = nil) {
        self.kind = kind
        self.transactionID = transaction.id
        self.purchaseDate = transaction.purchaseDate
        self.price = transaction.price
        self.currencyCode = transaction.currencyIdentifier
        self.isPurchaseReason = transaction.reason == .purchase
        self.isRenewalReason = transaction.reason == .renewal
        self.isFreeTrial = transaction.offerIsFreeTrial
        self.originalID = transaction.originalID
        self.expirationDate = transaction.expirationDate
        self.isRevoked = transaction.revocationDate != nil
        self.isFamilyShared = transaction.ownershipType == .familyShared
        self.isUpgraded = transaction.isUpgraded
        self.isFromThisInstall = localPurchase
            || (installToken != nil && transaction.appAccountToken == installToken)
        self.storeKitTransaction = transaction.storeKitTransaction
    }

    static func == (a: AdPurchaseFact, b: AdPurchaseFact) -> Bool {
        a.kind == b.kind && a.transactionID == b.transactionID && a.purchaseDate == b.purchaseDate
            && a.price == b.price && a.currencyCode == b.currencyCode
            && a.isPurchaseReason == b.isPurchaseReason && a.isRenewalReason == b.isRenewalReason
            && a.isFreeTrial == b.isFreeTrial && a.originalID == b.originalID && a.expirationDate == b.expirationDate && a.isRevoked == b.isRevoked
            && a.isFamilyShared == b.isFamilyShared && a.isUpgraded == b.isUpgraded
            && a.isFromThisInstall == b.isFromThisInstall
    }
}

/// The StoreKit `Transaction` fields the send rule reads. A test supplies a plain stand-in,
/// because a `Transaction` cannot be built outside StoreKit.
protocol AdTransactionFacts {
    var id: UInt64 { get }
    var originalID: UInt64 { get }
    var offerIsFreeTrial: Bool { get }
    /// The end of the period this transaction covers (for a free trial: the end of the trial).
    var expirationDate: Date? { get }
    var purchaseDate: Date { get }
    var price: Decimal? { get }
    var currencyIdentifier: String? { get }
    var reason: Transaction.Reason { get }
    var revocationDate: Date? { get }
    var ownershipType: Transaction.OwnershipType { get }
    var isUpgraded: Bool { get }
    var appAccountToken: UUID? { get }
    var storeKitTransaction: Transaction? { get }
}

extension Transaction: AdTransactionFacts {
    var currencyIdentifier: String? { currency?.identifier }
    var storeKitTransaction: Transaction? { self }
    /// True for any free trial, whatever the offer type (an introductory offer or an offer code).
    /// A paid introductory offer is not one.
    var offerIsFreeTrial: Bool { offer?.paymentMode == .freeTrial }
}

// MARK: - Facade

@MainActor
final class AdEvents {
    static let shared = AdEvents(defaults: .standard, now: Date.init, makeSinks: AdEvents.liveSinks,
                                 conversionUpdater: LiveConversionUpdater(debugLog: AdEvents.debugOverrideRequested))

    /// UserDefaults [String] of decimal transaction ids already sent. Newest last.
    static let sentTransactionIDsKey = "ads.sentTransactionIDs"
    static let sentTransactionIDsCap = 64
    /// A purchase older than this is a restore or a replay, not a sale.
    static let freshness: TimeInterval = 24 * 60 * 60
    /// The first payment after a free trial may be this old (the end of the third SKAdNetwork window).
    static let firstPaidFreshness: TimeInterval = 35 * 24 * 60 * 60
    /// UserDefaults [String] of `originalID`s of free trials this install started and reported. Newest last.
    static let trialOriginalIDsKey = "ads.trialOriginalIDs"
    /// UserDefaults [String] of `originalID`s whose first payment was already reported. Newest last.
    static let trialConvertedIDsKey = "ads.trialConvertedIDs"
    static let trialIDsCap = 16
    /// UserDefaults [originalID: seconds since 1970]: when each remembered trial ends. A first payment
    /// counts only until 35 days after that. Pruned together with the id list.
    static let trialEndDatesKey = "ads.trialEndDates"
    /// A trial transaction that carries no expiration date is taken to end this long after its
    /// purchase date (an upper bound for the longest trial offered).
    static let trialLengthFallback: TimeInterval = 31 * 24 * 60 * 60
    /// UserDefaults [String] of `<marker id>.<outcome>`: which `ads.paid.*` outcome was already counted
    /// for the first payment (`accepted`, or a `missed` outcome). The launch check offers the same
    /// renewal at every foreground, so each outcome counts once per marker.
    static let paidNotedKey = "ads.paid.noted"
    /// UserDefaults Bool: the "tutorial complete" ad event was sent (or tried) for this install.
    static let tutorialSentKey = "ads.tutorialSent"
    /// UserDefaults [String] of `AdLibraryTier` raw values already sent (or handed to a sink) for this install.
    static let libraryTiersSentKey = "ads.libraryTiersSent"
    /// UserDefaults [String] of `AdPlanTier` raw values already sent (or handed to a sink) for this install.
    static let planTiersSentKey = "ads.planTiersSent"
    /// UserDefaults Bool: a finished size estimate was handed over with the gate open, so no early read is needed.
    static let planSizeReadKey = "ads.planSizeRead"
    /// UserDefaults Bool: the "photos allowed" ad event was handed to the sinks for this install.
    static let photosAllowedSentKey = "ads.photosAllowedSent"
    /// UserDefaults Bool: the "first item in bin" ad event was sent (or tried) for this install.
    static let firstItemInBinSentKey = "ads.firstItemInBinSent"
    /// UserDefaults Bool: the "first Empty Bin" ad event was sent (or tried) for this install.
    static let firstEmptyBinSentKey = "ads.firstEmptyBinSent"
    /// UserDefaults Bool: the "notifications allowed" ad event was sent (or tried) for this install.
    static let notificationsAllowedSentKey = "ads.notificationsAllowedSent"
    #if DEBUG
    /// Debug builds only. Clears the first-payment marker and its day and seed keys at launch, so a
    /// second sandbox test can send `Paid` again (`FirstPayment.debugReset`).
    static let resetFirstPaidArgument = "-cloudfull-reset-first-paid"
    /// Debug builds only. Waives "Release" and the AppTransaction check so a phone build can be
    /// tested with real keys. It never waives the official bundle id, the simulator, XCTest,
    /// keys or the region rule. Compiled out of Release.
    static let debugArgument = "-cloudfull-ads-debug"
    /// Debug builds only, and only together with `debugArgument`. TikTok marks an app Verified only
    /// when it receives SDK events outside test mode, so with this argument the TikTok sink starts
    /// without `enableDebugMode()` and its events go to TikTok's normal pipeline. Compiled out of Release.
    static let realPipelineArgument = "-cloudfull-ads-real-pipeline"
    #endif
    static var debugOverrideRequested: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(debugArgument)
        #else
        return false
        #endif
    }

    /// True when TikTok's test mode is on: the debug argument is present and the real-pipeline
    /// argument is not. Always false in Release.
    nonisolated static func tiktokTestModeRequested(arguments: [String]) -> Bool {
        #if DEBUG
        return arguments.contains(debugArgument) && !arguments.contains(realPipelineArgument)
        #else
        return false
        #endif
    }

    /// Keys TikTok's `+load` code writes in every launch (NSObject+TikTokAdditions.m).
    static let tiktokReferrerKeys = ["source_url", "refer"]

    /// UserDefaults String: this install's `appAccountToken` (a UUID). The paywall passes it to
    /// every purchase. It goes to Apple only, never to an ad network.
    static let installTokenKey = "ads.installAccountToken"
    /// At most this many purchases (and, separately, funnel events) are held in memory before the launch decision.
    static let pendingCap = 8

    /// The token for this install. Made on first use and kept.
    static func installAccountToken(defaults: UserDefaults = .standard) -> UUID {
        if let raw = defaults.string(forKey: installTokenKey), let id = UUID(uuidString: raw) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: installTokenKey)
        return id
    }

    /// The options every unlock purchase carries. Both paywall paths (the card style's
    /// `configuration.purchase()` has no options argument, so it takes these from the view
    /// environment) use it. A test buys with the same set.
    static func purchaseOptions(defaults: UserDefaults = .standard) -> Set<Product.PurchaseOption> {
        [.appAccountToken(installAccountToken(defaults: defaults))]
    }

    private let defaults: UserDefaults
    private let now: () -> Date
    private var pendingFacts: [AdPurchaseFact] = []
    /// Paywall shown and purchase started while the storefront is unknown. Sent after a late start.
    private var pendingEvents: [AdEvent] = []
    /// False while the launch waits for a late AppTransaction answer (see `launch`, step 3): purchases
    /// and funnel events are held in memory meanwhile.
    private var launchDecided = false
    /// True when the static gate checks failed at launch (Debug, the simulator, a fork, a test
    /// host): `apply` never runs, so `purchased` counts `off` for the purchases held in memory.
    private var gateClosedAtLaunch = false
    /// True from the launch decision until the storefront is known. Purchases are held meanwhile.
    private(set) var waitingForRegion = false
    private let makeSinks: @MainActor (AdKeys) -> [any AdSink]
    private var sinks: [any AdSink] = []
    private var launchTask: Task<Void, Never>?
    private let conversion: AdConversionWriter?
    private let usage: AdUsage
    /// The AppTransaction answer when the first read of the launch failed.
    private let lateAppTransaction: LateValue<AppTransactionFacts>
    private let retrySchedule: [Duration]
    /// Reads the library size; nil without full photo access. Runs off the main thread. Tests pass a stand-in.
    private let libraryCountRead: @Sendable () -> Int?

    /// Waits before each later read of a failed AppTransaction read. After the list ends, the launch
    /// waits with no time limit for a fresh answer from the store code (`offerAppTransaction`).
    nonisolated static let appTransactionRetrySchedule: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30), .seconds(60)]

    /// `conversionUpdater` nil means the app never writes Apple's conversion value (tests that do
    /// not cover it, so the test host never reaches StoreKit).
    init(defaults: UserDefaults, now: @escaping () -> Date, makeSinks: @escaping @MainActor (AdKeys) -> [any AdSink],
         conversionUpdater: (any AdConversionUpdating)? = nil, usage: AdUsage? = nil,
         retrySchedule: [Duration] = AdEvents.appTransactionRetrySchedule,
         libraryCount: @escaping @Sendable () -> Int? = { AdEvents.liveLibraryCount() },
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.usage = usage ?? .live
        self.retrySchedule = retrySchedule
        self.libraryCountRead = libraryCount
        self.lateAppTransaction = LateValue(sleep: sleep)
        self.defaults = defaults
        self.now = now
        self.makeSinks = makeSinks
        self.conversion = conversionUpdater.map {
            AdConversionWriter(defaults: defaults, updater: $0)
        }
    }

    /// True once the SDKs have started.
    private(set) var isSending = false
    /// True when the app, not Meta's SDK, writes Apple's conversion value in this launch.
    private(set) var appIsWriter = false
    /// Every send and every defaults write needs one of the two.
    private var isActive: Bool { isSending || appIsWriter }

    // MARK: Launch

    /// The ONE line in didFinishLaunching. Starts the launch task once. Returns at once.
    func scheduleLaunch() {
        guard launchTask == nil else { return }
        launchTask = Task { @MainActor [weak self] in
            await self?.runLaunch()
        }
    }

    private func runLaunch() async {
        // 1. After the first frame. Nothing here delays the launch.
        if UIApplication.shared.applicationState != .active {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                break
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { c.resume() }
        }

        await launch(
            input: AdGateInput(
                isReleaseBuild: Self.isReleaseBuild,
                isOfficialBuild: StoreProducts.isOfficialBuild,
                isSimulator: Self.isSimulator,
                isRunningTests: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
                debugOverride: Self.debugOverrideRequested,
                hasAnyKeys: false,
                appTransaction: nil,
                regionAllowsSDKs: false
            ),
            keys: AdKeys.from(.main),
            appTransaction: { await LiveStoreFactsSource().appTransaction() },
            region: { await AdRegion.decideNow() },
            regionChanges: { AdRegion.changes() },
            storefront: { await Storefront.current?.countryCode },
            startAppleAds: { Task { await AppleAdsAttribution.shared.runIfNeeded() } }
        )
        // Library size tiers: after the launch decision and off the main thread, so onboarding never
        // waits for it. Checked now and at each foreground (the person may grant full access later).
        scheduleLibraryTierCheck()
        // This loop runs for the life of the process on purpose: one cheap check at every foreground.
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
            scheduleLibraryTierCheck()
        }
    }

    /// The store code hands over a FRESH `AppTransaction.shared` result of this process. It sends
    /// nothing and starts nothing by itself. A launch that waits for a late AppTransaction answer
    /// (step 3 of `launch`) ends the wait with it, also while a timed read is running; outside a
    /// running wait it is only kept, and a later wait returns it first.
    func offerAppTransaction(_ facts: AppTransactionFacts) {
        lateAppTransaction.offer(facts)
    }

    /// Steps 2 to 7 of the launch. Internal so a test drives it with fake providers; `runLaunch`
    /// only waits for the first frame and passes the live ones.
    func launch(input staticInput: AdGateInput,
                keys: AdKeys,
                appTransaction: @escaping () async -> AppTransactionFacts?,
                region: () async -> AdRegion.Decision,
                regionChanges: () -> AsyncStream<Void>,
                storefront: @escaping () async -> String? = { nil },
                startAppleAds: () -> Void) async {
        // 2. Static checks. The test host, the simulator, forks and plain Debug stop here.
        var input = staticInput
        input.hasAnyKeys = keys.hasAny
        guard AdGate.passesStaticChecks(input) else {
            gateClosedAtLaunch = true
            // Count only: purchases held before this point get their final outcome. What the
            // facade does with them is unchanged.
            for fact in pendingFacts { usage.purchase(.off); noteMissed(fact, "off") }
            usage.fact("ads.state", AdState.offGate.rawValue)
            usage.fact("ads.sinks", "none")
            return
        }

        // 3. AppTransaction. Async. It never shows a sign-in sheet. A failed read is not a "no":
        // the decision waits for a late answer (timed reads, or a fresh result from the store code).
        input.appTransaction = await appTransaction()
        usage.fact("ads.gateRead", input.appTransaction == nil ? "failed" : "first")
        if input.appTransaction == nil, !input.debugOverride {
            // What a closed gate writes, so a session that ends in the wait looks as before.
            recordGateUsage(AdGate.evaluate(input), keys: keys, waiting: false)
            // The storefront fact does not depend on the gate: a session that ends in the wait has it too.
            noteStorefront(storefront)
            input.appTransaction = await lateAppTransaction.wait(schedule: retrySchedule, read: appTransaction)
            if input.appTransaction != nil { usage.fact("ads.gateRead", "late") }
        }

        // 4. Apple Ads. Nothing goes to another company, so the region does not matter.
        if AdGate.evaluate(input).appleAdsMayRun { startAppleAds() }

        // 5. Region. The three ad SDKs stay off in Europe, the UK and Switzerland.
        let decision = await region()
        input.regionAllowsSDKs = decision == .allowed

        // 6. SDK start. A storefront that is not known yet is not a "no": the SDKs would start
        // if it were known and allowed, so they wait for it (step 7) and purchases are held.
        var ifAllowed = input
        ifAllowed.regionAllowsSDKs = true
        let waits = decision == .unknown && AdGate.evaluate(ifAllowed).sdksMayStart
        apply(AdGate.evaluate(input), keys: keys, waitingForRegion: waits)
        // After the decision, and not awaited here: the storefront read never delays the gate, the
        // SDK start or the wait for the storefront stream.
        noteStorefront(storefront)
        guard waits else { return }

        // 7. Wait for the storefront. Each tick reads the region again. It ends after the first
        // known answer, so the SDKs start at most once in a launch.
        for await _ in regionChanges() {
            let later = await region()
            if later == .unknown { continue }
            input.regionAllowsSDKs = later == .allowed
            startAfterRegionKnown(AdGate.evaluate(input), keys: keys)
            noteStorefront(storefront)
            return
        }
    }

    /// Writes the `storefront` fact from a detached task: analytics only, no wait in the launch.
    private func noteStorefront(_ read: @escaping () async -> String?) {
        let usage = usage
        Task { @MainActor in
            if let code = await read() { usage.fact("storefront", code) }
        }
    }

    static var isReleaseBuild: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// Applies a gate result: start every sink, or do nothing. Internal so tests drive it without
    /// the launch task. The app calls it once per launch. `waitingForRegion`: the storefront is not
    /// known yet, so purchases stay held until `startAfterRegionKnown`.
    func apply(_ result: AdGateResult, keys: AdKeys, waitingForRegion: Bool = false) {
        if result.sdksMayStart {
            startSinks(keys)
        } else if !waitingForRegion {
            clearTikTokReferrer()
        }
        // One writer of Apple's conversion value per launch: Meta's SDK when it started, else the app.
        // While the storefront is unknown and a Meta key exists, Meta may start late, so the app does
        // not write yet: a write now could lower a value Meta wrote and will not write again.
        // `startAfterRegionKnown` chooses the writer.
        let metaMayStart = waitingForRegion && keys.hasMeta
        appIsWriter = conversion != nil && !metaMayStart && AdConversionWriter.appIsWriter(result, keys: keys)
        if appIsWriter { conversion?.register() }
        launchDecided = true
        self.waitingForRegion = waitingForRegion
        recordGateUsage(result, keys: keys, waiting: waitingForRegion)
        let held = pendingFacts
        let heldEvents = pendingEvents
        if waitingForRegion {
            // The app's own conversion value needs no region: it counts these now. The sinks get
            // them when the storefront is known (the events stay in `pendingEvents`).
            for event in heldEvents { recordConversionEvent(event) }
            for fact in held { recordConversionFact(fact) }
            return
        }
        // Paywall and checkout events held before the decision follow the held purchases: sent when
        // a sink or the app is active, forgotten when the gate is closed.
        pendingEvents = []
        if isActive { for event in heldEvents { send(event) } }
        // A purchase that arrived before this decision (Ask to Buy approved while the app was
        // closed, a purchase a kill cut short) goes through the normal rule now. The 24 hour
        // rule and once-per-id still apply. A closed gate forgets it; nothing left the device.
        pendingFacts = []
        if isActive {
            for fact in held { purchased(fact) }
        } else {
            for fact in held { usage.purchase(.off); noteMissed(fact, "off") }
        }
    }

    /// The storefront became known after the launch decision. Starts the sinks now if the region
    /// is allowed, and sends the held purchases; an off region drops them. Runs once: a second call
    /// finds nothing to wait for, so no sink starts twice.
    func startAfterRegionKnown(_ result: AdGateResult, keys: AdKeys) {
        guard waitingForRegion else { return }
        waitingForRegion = false
        if result.sdksMayStart {
            startSinks(keys)
        } else {
            clearTikTokReferrer()
        }
        // Choose the writer now that the region is known. Meta's SDK writes when it started and the app
        // stops. If the app writes and did not register at the launch decision (a Meta key was
        // present), it registers now with the stored set, then the held purchases count below.
        let wasWriter = appIsWriter
        appIsWriter = conversion != nil && AdConversionWriter.appIsWriter(result, keys: keys)
        if appIsWriter && !wasWriter { conversion?.register() }
        recordGateUsage(result, keys: keys, waiting: false)
        let held = pendingFacts
        pendingFacts = []
        let heldEvents = pendingEvents
        pendingEvents = []
        if isActive {
            for event in heldEvents { send(event) }
            for fact in held { purchased(fact) }
        } else {
            for fact in held { usage.purchase(.droppedAfterWait); noteMissed(fact, "droppedAfterWait") }
        }
    }

    // MARK: Usage record

    /// What the gate did, for `ads.state`. Pure.
    static func state(_ result: AdGateResult, keys: AdKeys, waiting: Bool) -> AdState {
        if result.sdksMayStart { return .on }
        if waiting { return .waiting }
        if !result.appleAdsMayRun { return .offGate }
        if !keys.hasAny { return .offKeys }
        return .offRegion
    }

    /// Writes `ads.state`, `ads.sinks`, `ads.conversionWriter` and `ads.conversionValue`. Pure side
    /// effect: it reads state and changes nothing the gate or a sink uses.
    private func recordGateUsage(_ result: AdGateResult, keys: AdKeys, waiting: Bool) {
        usage.fact("ads.state", Self.state(result, keys: keys, waiting: waiting).rawValue)
        let started = AdNetwork.allCases.filter { network in
            sinks.contains { $0.network == network && $0.hasStarted }
        }
        usage.fact("ads.sinks", started.isEmpty ? "none" : started.map(\.rawValue).joined(separator: "+"))
        recordConversionUsage(metaStarted: started.contains(.meta))
    }

    /// `ads.conversionWriter` (`meta`, `app`, `none`) and `ads.conversionValue` (the fine value the
    /// app's stored purchase facts give: 0, 1 or 2; written once the app or Meta is sending).
    private func recordConversionUsage(metaStarted: Bool? = nil) {
        guard let conversion else { return }
        let meta = metaStarted ?? sinks.contains { $0.network == .meta && $0.hasStarted }
        usage.fact("ads.conversionWriter", appIsWriter ? "app" : (meta ? "meta" : "none"))
        if isActive { usage.fact("ads.conversionValue", String(AdConversionSchema.value(for: conversion.stored).fine)) }
    }

    private func startSinks(_ keys: AdKeys) {
        guard !isSending else { return }
        sinks = makeSinks(keys)
        for sink in sinks { sink.start(keys: keys) }
        isSending = true
    }

    /// TikTok's +load code writes the launch referrer to standard UserDefaults in every region,
    /// and a later allowed launch could send it. Cleared when the SDKs stay off.
    private func clearTikTokReferrer() {
        for key in Self.tiktokReferrerKeys { defaults.removeObject(forKey: key) }
    }

    // MARK: Events

    func paywallShown() {
        sendOrHold(.paywallShown)
    }

    /// The first-run walk-through ended (new B: the first Empty Bin, see `firstEmptyBin`). Sent once per install; a replay
    /// from Settings never calls this.
    /// The flag is set first, so a second call (or a held send that is lost) never sends twice.
    func tutorialCompleted() {
        guard !defaults.bool(forKey: Self.tutorialSentKey) else { return }
        defaults.set(true, forKey: Self.tutorialSentKey)
        sendOrHold(.tutorialCompleted)
    }

    /// The first item of this install went into the bin. The caller (new B only) may call it for every item: the
    /// flag is set first, so it is sent once.
    func firstItemInBin() {
        guard !defaults.bool(forKey: Self.firstItemInBinSentKey) else { return }
        defaults.set(true, forKey: Self.firstItemInBinSentKey)
        sendOrHold(.firstItemInBin)
    }

    /// The first Empty Bin of this install deleted something (new B only). Once per install, like `firstItemInBin`.
    /// It also sends `tutorialCompleted` (owner, 2026-12-30: "complete tutorial is first empty bin. Have both"): new B has
    /// no walk-through, and the first Empty Bin is the end of its tips. That event keeps its own once-per-install flag.
    func firstEmptyBin() {
        guard !defaults.bool(forKey: Self.firstEmptyBinSentKey) else { return }
        defaults.set(true, forKey: Self.firstEmptyBinSentKey)
        sendOrHold(.firstEmptyBin)
        tutorialCompleted()
    }

    /// The person asked for a reminder and iOS allows notifications (`DailyReminder.enable`, `StreakReminder.enable`).
    /// Once per install, like `firstItemInBin`.
    func notificationsAllowed() {
        guard !defaults.bool(forKey: Self.notificationsAllowedSentKey) else { return }
        defaults.set(true, forKey: Self.notificationsAllowedSentKey)
        sendOrHold(.notificationsAllowed)
    }

    /// Reads the library size off the main thread, then sends each new tier. Cheap (a fetch count, no
    /// enumeration), and it runs after the ad launch decision, never on the onboarding path. Safe to
    /// call at every foreground: it ends at once when every tier was sent already.
    func scheduleLibraryTierCheck() {
        guard launchDecided, !waitingForRegion, isSending else { return }
        guard Self.unsentTiers(defaults: defaults) != [] || !defaults.bool(forKey: Self.photosAllowedSentKey) else { return }
        let read = libraryCountRead
        Task { @MainActor [weak self] in
            let count = await Task.detached(priority: .utility) { read() }.value
            self?.checkLibraryTiers(count: count)
        }
    }

    /// Sends every tier that `count` meets and that this install has not sent. `count` nil means no
    /// FULL photo access: nothing is sent (with Limited access the count is only the photos the person
    /// picked, not the library). Nothing is sent while the ad gate is closed or undecided: the tier is
    /// then not marked, so a later check can still send it. A tier is marked before it is sent.
    func checkLibraryTiers(count: Int?) {
        guard let count else { return }
        guard launchDecided, !waitingForRegion, isSending else { return }
        // A count exists only with FULL access, so it also means "photos allowed". A person who had full
        // access before this build sends it once at the first launch that sees it.
        if !defaults.bool(forKey: Self.photosAllowedSentKey) {
            defaults.set(true, forKey: Self.photosAllowedSentKey)
            usage.count("ads.photosAllowed.sent")
            send(.photosAllowed)
        }
        for tier in AdLibraryTier.met(by: count) {
            var sent = defaults.stringArray(forKey: Self.libraryTiersSentKey) ?? []
            guard !sent.contains(tier.rawValue) else { continue }
            sent.append(tier.rawValue)
            defaults.set(sent, forKey: Self.libraryTiersSentKey)
            usage.count("ads.libraryTier.\(tier.rawValue).sent")
            send(.libraryTier(tier))
        }
    }

    /// True while this install still has to read its size for the plan events: the gate is open and no finished
    /// estimate was handed over yet. An off region never starts a read.
    var wantsPlanSize: Bool {
        launchDecided && !waitingForRegion && isSending && !defaults.bool(forKey: Self.planSizeReadKey)
    }

    /// Sends every plan tier that this install has not sent. Takes tiers, never bytes. As with the library tiers,
    /// nothing is marked while the gate is closed or undecided. A finished estimate also sets `planSizeReadKey`, also
    /// with no tier: nothing else goes to disk.
    func checkPlanTiers(_ tiers: [AdPlanTier]) {
        guard launchDecided, !waitingForRegion, isSending else { return }
        for tier in tiers {
            var sent = defaults.stringArray(forKey: Self.planTiersSentKey) ?? []
            guard !sent.contains(tier.rawValue) else { continue }
            sent.append(tier.rawValue)
            defaults.set(sent, forKey: Self.planTiersSentKey)
            usage.count("ads.planTier.\(tier.rawValue).sent")
            send(.planTier(tier))
        }
        defaults.set(true, forKey: Self.planSizeReadKey)
    }

    private static func unsentTiers(defaults: UserDefaults) -> [AdLibraryTier] {
        let sent = defaults.stringArray(forKey: libraryTiersSentKey) ?? []
        return AdLibraryTier.allCases.filter { !sent.contains($0.rawValue) }
    }

    /// The exact count of the whole library, only with full access. A fetch result's `count` does not
    /// enumerate the library. Called off the main thread.
    nonisolated static func liveLibraryCount() -> Int? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        return PHAsset.fetchAssets(with: PHFetchOptions()).count
    }

    func checkoutStarted(_ kind: Usage.PurchaseProduct, price: Decimal, currencyCode: String) {
        sendOrHold(.checkoutStarted(AdPurchase(kind: kind, price: price, currencyCode: currencyCode, storeKitTransaction: nil)))
    }

    /// While the storefront is unknown no sink exists yet, so these two events wait in memory for
    /// the late start (an off region drops them).
    private func sendOrHold(_ event: AdEvent) {
        if waitingForRegion {
            if pendingEvents.count < Self.pendingCap { pendingEvents.append(event) }
            recordConversionEvent(event)
            return
        }
        guard isActive else {
            // Before the launch decision: keep the event in memory only, like an early purchase
            // (`purchased`). After it, with the gate closed: drop it.
            if !launchDecided, pendingEvents.count < Self.pendingCap { pendingEvents.append(event) }
            return
        }
        send(event)
    }

    func purchased(_ fact: AdPurchaseFact) {
        if waitingForRegion {
            // The refresh check can offer the same transaction on every foreground: hold it once.
            if pendingFacts.contains(where: { $0.transactionID == fact.transactionID }) {
                recordConversionFact(fact)
                return
            }
            if pendingFacts.count < Self.pendingCap {
                pendingFacts.append(fact)
                usage.purchase(.held)
            } else {
                usage.purchase(.droppedFull)
                noteMissed(fact, "droppedFull")
            }
            recordConversionFact(fact)
            return
        }
        guard isActive else {
            // Before the launch decision: keep the fact in memory only. After it: drop it.
            if !launchDecided {
                if pendingFacts.contains(where: { $0.transactionID == fact.transactionID }) { return }
                let held = pendingFacts.count < Self.pendingCap
                if held { pendingFacts.append(fact) }
                usage.purchase(gateClosedAtLaunch ? .off : (held ? .heldEarly : .droppedFull))
                if gateClosedAtLaunch { noteMissed(fact, "off") } else if !held { noteMissed(fact, "droppedFull") }
            } else {
                usage.purchase(.off)
                noteMissed(fact, "off")
            }
            return
        }
        var sent = defaults.stringArray(forKey: Self.sentTransactionIDsKey) ?? []
        let sentIDs = sent.compactMap { UInt64($0) }
        let firstPaid = isFirstPaidAfterTrial(fact)
        if let skipped = Self.skipOutcome(fact, now: now(), alreadySent: sentIDs, isFirstPaid: firstPaid) {
            usage.purchase(skipped)
            // A replay of an id that was already sent is not a miss.
            switch skipped {
            case .duplicate: break
            case .stale: noteMissed(fact, "stale")
            default: noteMissed(fact, "otherSkip")
            }
            return
        }
        // A free trial start is remembered by its `originalID`, and its first payment is marked as
        // reported (before the send, so a replay finds it).
        if fact.isFreeTrial { noteTrialStart(fact) }
        if firstPaid { noteTrialConverted(fact) }
        // A monthly purchase (not a renewal) of a plan whose trial this install started, after the trial
        // was cancelled: it is the sale itself, so the trial can never convert again. Only an accepted
        // purchase marks it, so it is marked whenever the ad path is active, also in an off region (no sink
        // exists there, so nothing reaches a network). A closed gate marks nothing.
        else if fact.kind == .monthly, !fact.isFreeTrial, fact.isPurchaseReason,
                trialIDs(Self.trialOriginalIDsKey).contains(String(fact.originalID)),
                !trialIDs(Self.trialConvertedIDsKey).contains(String(fact.originalID)) {
            noteTrialConverted(fact)
        }
        // Written before the send: a second call for the same id (a replay) must find it.
        sent.append(String(fact.transactionID))
        if sent.count > Self.sentTransactionIDsCap {
            sent.removeFirst(sent.count - Self.sentTransactionIDsCap)
        }
        defaults.set(sent, forKey: Self.sentTransactionIDsKey)
        let event = Self.event(for: fact)
        send(event)
        usage.purchase(.sent)
        // `Paid` follows the paired event. A trial start is never a payment.
        switch event {
        case .subscribed(let purchase), .lifetimePurchased(let purchase):
            if isFirstPayment(fact) {
                // A miss already counted for this payment (the gate was closed at an earlier scan) is its
                // one outcome: `Subscribe` goes out as on the earlier builds, `Paid` does not follow late.
                if !hasPaidOutcome(fact) {
                    send(.paid(purchase))
                    usage.count("ads.paid.accepted")
                    notePaidOutcome(fact, "accepted")
                }
            } else if defaults.string(forKey: FirstPayment.markerKey) == nil,
                      (fact.isRenewalReason && FirstPayment.renewalWaitsForSeed(defaults: defaults))
                        || FirstPayment.isPending(fact.transactionID, defaults: defaults) {
                // The seed has not decided yet, so no `ads.paid.*` outcome is counted here. A renewal: if a
                // later refresh sets the marker to it, `considerFirstPaid` counts `missed.otherSkip`; if
                // the seed gives `preUpdate`, or the renewal never takes the marker, it gets no `ads.paid.*`
                // count. A purchase held by the marker (`FirstPayment.pendingKey`): the seed counts
                // `missed.otherSkip` when it becomes the marker, nothing when it is dropped.
            } else {
                usage.count("ads.paid.notFirst")
            }
        default:
            break
        }
    }

    /// True when `fact` is the transaction that set the first-payment marker (`FirstPayment`).
    /// A marker of `preUpdate`, or another id, is false.
    private func isFirstPayment(_ fact: AdPurchaseFact) -> Bool {
        defaults.string(forKey: FirstPayment.markerKey) == String(fact.transactionID)
    }

    /// K29: the first payment's own fact was skipped or dropped, so `Paid` can never be sent for this
    /// install. Counts only when the marker equals the fact id, and each outcome once per marker (the
    /// launch check offers the same fact at every foreground).
    private func noteMissed(_ fact: AdPurchaseFact, _ outcome: String) {
        guard isFirstPayment(fact), notePaidOutcome(fact, outcome) else { return }
        usage.count("ads.paid.missed.\(outcome)")
    }

    /// Stores `<id>.<outcome>` for the marker's fact. False when it was stored before.
    @discardableResult
    private func notePaidOutcome(_ fact: AdPurchaseFact, _ outcome: String) -> Bool {
        var noted = defaults.stringArray(forKey: Self.paidNotedKey) ?? []
        let entry = "\(fact.transactionID).\(outcome)"
        guard !noted.contains(entry) else { return false }
        noted.append(entry)
        defaults.set(noted, forKey: Self.paidNotedKey)
        return true
    }

    /// True when some `ads.paid.*` outcome (sent, or a miss) was already counted for this fact.
    private func hasPaidOutcome(_ fact: AdPurchaseFact) -> Bool {
        let prefix = "\(fact.transactionID)."
        return (defaults.stringArray(forKey: Self.paidNotedKey) ?? []).contains { $0.hasPrefix(prefix) }
    }

    /// The first payment after a free trial reaches the sinks as `subscribed` with that transaction's
    /// price. A trial start is `trialStarted` with value 0 (never a price, never `subscribed`).
    private static func event(for fact: AdPurchaseFact) -> AdEvent {
        if fact.isFreeTrial, fact.kind == .monthly {
            return .trialStarted(AdPurchase(kind: .monthly, price: 0, currencyCode: fact.currencyCode,
                                            storeKitTransaction: fact.storeKitTransaction))
        }
        let purchase = AdPurchase(kind: fact.kind, price: fact.price, currencyCode: fact.currencyCode,
                                  storeKitTransaction: fact.storeKitTransaction)
        switch fact.kind {
        case .monthly: return .subscribed(purchase)
        case .lifetime: return .lifetimePurchased(purchase)
        }
    }

    /// A held paywall or checkout event counts for the app's own conversion value at once, like a held
    /// purchase (`recordConversionFact`): the app's value needs no region. The sinks get the event
    /// later; a second record of the same fact makes no Apple call.
    /// When the app is not the writer (a Meta key exists, so Meta may start late), the fact is stored
    /// and no call reaches Apple: there is still one writer. If the region then turns out to be off,
    /// `startAfterRegionKnown` registers the stored set one time.
    private func recordConversionEvent(_ event: AdEvent) {
        conversion?.record(event, writeToApple: appIsWriter)
        recordConversionUsage()
    }

    /// A held purchase that passes the send rules counts for the app's own conversion value at
    /// once. Nothing is marked as sent: the sinks still get it later.
    /// Same rule as `recordConversionEvent` when the app is not the writer: store, no Apple call.
    private func recordConversionFact(_ fact: AdPurchaseFact) {
        let sentIDs = (defaults.stringArray(forKey: Self.sentTransactionIDsKey) ?? []).compactMap { UInt64($0) }
        guard Self.skipOutcome(fact, now: now(), alreadySent: sentIDs, isFirstPaid: isFirstPaidAfterTrial(fact)) == nil else { return }
        // The trial start is remembered also while the storefront is unknown or the region is off:
        // the app's own value needs the later first payment in every region.
        if fact.isFreeTrial { noteTrialStart(fact) }
        conversion?.record(Self.event(for: fact), writeToApple: appIsWriter)
        recordConversionUsage()
    }

    // MARK: Free trial

    private func trialIDs(_ key: String) -> [String] { defaults.stringArray(forKey: key) ?? [] }

    private func appendTrialID(_ id: UInt64, key: String) {
        var ids = trialIDs(key)
        ids.append(String(id))
        if ids.count > Self.trialIDsCap { ids.removeFirst(ids.count - Self.trialIDsCap) }
        defaults.set(ids, forKey: key)
        if key == Self.trialOriginalIDsKey, var ends = defaults.dictionary(forKey: Self.trialEndDatesKey) as? [String: Double] {
            ends = ends.filter { ids.contains($0.key) }
            defaults.set(ends, forKey: Self.trialEndDatesKey)
        }
    }

    /// When the remembered trial ends, or nil when this install does not know the trial.
    private func trialEnd(of originalID: UInt64) -> Date? {
        let ends = defaults.dictionary(forKey: Self.trialEndDatesKey) as? [String: Double]
        return ends?[String(originalID)].map { Date(timeIntervalSince1970: $0) }
    }

    /// True for a monthly renewal (not a free trial itself) whose `originalID` is a trial this install
    /// started and whose first payment was not reported yet. Reads two bounded `UserDefaults` lists.
    func isFirstPaidAfterTrial(_ fact: AdPurchaseFact) -> Bool {
        guard fact.isRenewalReason, !fact.isFreeTrial, fact.kind == .monthly else { return false }
        let id = String(fact.originalID)
        guard trialIDs(Self.trialOriginalIDsKey).contains(id), !trialIDs(Self.trialConvertedIDsKey).contains(id),
              let end = trialEnd(of: fact.originalID) else { return false }
        // The first payment follows the end of the trial. Later than 35 days after it, this renewal is
        // some later payment, so the trial can never convert.
        return now() <= end.addingTimeInterval(Self.firstPaidFreshness)
    }

    /// Remembers the trial once (and counts `trial.started` once) for each `originalID`.
    private func noteTrialStart(_ fact: AdPurchaseFact) {
        guard !trialIDs(Self.trialOriginalIDsKey).contains(String(fact.originalID)) else { return }
        let end = fact.expirationDate ?? fact.purchaseDate.addingTimeInterval(Self.trialLengthFallback)
        var ends = (defaults.dictionary(forKey: Self.trialEndDatesKey) as? [String: Double]) ?? [:]
        ends[String(fact.originalID)] = end.timeIntervalSince1970
        defaults.set(ends, forKey: Self.trialEndDatesKey)
        appendTrialID(fact.originalID, key: Self.trialOriginalIDsKey)
        usage.count("trial.started")
    }

    private func noteTrialConverted(_ fact: AdPurchaseFact) {
        appendTrialID(fact.originalID, key: Self.trialConvertedIDsKey)
        usage.count("trial.converted")
    }

    /// A monthly entitlement read at a refresh (`currentEntitlements`): when it is the first payment
    /// after a trial this install started, it goes the normal way; anything else is ignored without a
    /// count. A buyer who opens the app after the payment arrived is still counted once, within the
    /// 35 days.
    /// Not a candidate: no pending list and none of the purchase outcomes are touched. `countOthers`
    /// (the renewal listener) counts `ads.purchase.notFirstPaid`, and only where the ad path is active.
    func considerFirstPaid(_ fact: AdPurchaseFact, countOthers: Bool = false) {
        guard isFirstPaidAfterTrial(fact) else {
            if countOthers, isActive, !waitingForRegion { usage.purchase(.notFirstPaid) }
            // The marker holds this renewal, but the facade no longer takes it as the first payment
            // after a trial (the trial left the size-limited list, or the app opened more than 35 days
            // after the trial ended): `Paid` can never be sent. Counted once, and only when no other
            // outcome (the send itself, or an earlier miss) was counted for it.
            // Also a renewal whose marker was set after its `Subscribe` (the seed was not checked yet), or
            // whose trial the facade never saw (closed gate): `off` while the gate is closed, `otherSkip`
            // where the ad path runs; before the launch decision and during the region wait, a later call
            // decides.
            if isFirstPayment(fact), !hasPaidOutcome(fact) {
                if gateClosedAtLaunch || (launchDecided && !isActive) {
                    noteMissed(fact, "off")
                } else if isActive, !waitingForRegion {
                    noteMissed(fact, "otherSkip")
                }
            }
            return
        }
        purchased(fact)
    }

    /// Pure send rule for `purchased`.
    static func shouldSend(_ fact: AdPurchaseFact, now: Date, alreadySent: [UInt64]) -> Bool {
        skipOutcome(fact, now: now, alreadySent: alreadySent) == nil
    }

    /// Pure. Why `shouldSend` says no: the first failing rule, or nil when the purchase passes.
    /// `isFirstPaid`: the fact is the first payment after a free trial this install started. It passes
    /// the "is a purchase" rule and may be 35 days old instead of 24 hours.
    static func skipOutcome(_ fact: AdPurchaseFact, now: Date, alreadySent: [UInt64],
                            isFirstPaid: Bool = false) -> AdPurchaseOutcome? {
        if !fact.isPurchaseReason && !isFirstPaid {
            return fact.isRenewalReason && fact.kind == .monthly ? .notFirstPaid : .notPurchase
        }
        if fact.isRevoked { return .revoked }
        if fact.isFamilyShared { return .familyShared }
        if fact.isUpgraded { return .upgraded }
        if !fact.isFromThisInstall { return .otherInstall }
        if fact.purchaseDate < now.addingTimeInterval(-(isFirstPaid ? firstPaidFreshness : freshness)) { return .stale }
        if alreadySent.contains(fact.transactionID) { return .duplicate }
        return nil
    }

    private func send(_ event: AdEvent) {
        for sink in sinks { sink.send(event) }
        // The app writes Apple's value, or (Meta writes) only stores the fact. Never lowers a value.
        if isActive {
            conversion?.record(event, writeToApple: appIsWriter)
            recordConversionUsage()
        }
    }

    // MARK: Live sinks

    /// One sink per network whose keys are present.
    static func liveSinks(_ keys: AdKeys) -> [any AdSink] {
        var result: [any AdSink] = []
        if keys.hasMeta { result.append(MetaAdSink()) }
        if keys.hasFirebaseConfig { result.append(FirebaseAdSink()) }
        if keys.hasTikTok { result.append(TikTokAdSink()) }
        return result
    }
}

// MARK: - Event names

/// Which event each network receives for each app event. Pure, so a test pins it. The sinks only
/// translate these cases to the vendor's own constants.
enum AdEventMap {
    enum Meta: Equatable { case libraryTier(AdLibraryTier), planTier(AdPlanTier), photosAllowed, firstItemInBin, firstEmptyBin, notificationsAllowed, viewedContent, initiatedCheckout, subscribeInitiatedCheckout, startTrial, subscribe, purchase, paid, completedTutorial }
    enum Firebase: Equatable { case libraryTier(AdLibraryTier), planTier(AdPlanTier), photosAllowed, firstItemInBin, firstEmptyBin, notificationsAllowed, viewItem, beginCheckout, trialStarted, transaction, paid, tutorialComplete }

    static func meta(_ event: AdEvent) -> Meta {
        switch event {
        case .paywallShown: return .viewedContent
        case .checkoutStarted(let p): return p.kind == .monthly ? .subscribeInitiatedCheckout : .initiatedCheckout
        case .trialStarted: return .startTrial
        case .subscribed: return .subscribe
        case .lifetimePurchased: return .purchase
        case .paid: return .paid
        case .tutorialCompleted: return .completedTutorial
        case .libraryTier(let tier): return .libraryTier(tier)
        case .planTier(let tier): return .planTier(tier)
        case .photosAllowed: return .photosAllowed
        case .firstItemInBin: return .firstItemInBin
        case .firstEmptyBin: return .firstEmptyBin
        case .notificationsAllowed: return .notificationsAllowed
        }
    }

    /// Every purchase goes to `Analytics.logTransaction`: production facts always carry the StoreKit
    /// transaction. A fact without one (a test) logs nothing at Firebase.
    static func firebase(_ event: AdEvent) -> Firebase {
        switch event {
        case .paywallShown: return .viewItem
        case .checkoutStarted: return .beginCheckout
        case .trialStarted: return .trialStarted
        case .subscribed, .lifetimePurchased: return .transaction
        case .paid: return .paid
        case .tutorialCompleted: return .tutorialComplete
        case .libraryTier(let tier): return .libraryTier(tier)
        case .planTier(let tier): return .planTier(tier)
        case .photosAllowed: return .photosAllowed
        case .firstItemInBin: return .firstItemInBin
        case .firstEmptyBin: return .firstEmptyBin
        case .notificationsAllowed: return .notificationsAllowed
        }
    }

    static func tiktok(_ event: AdEvent) -> String {
        switch event {
        case .paywallShown: return "ViewContent"
        case .checkoutStarted: return "Checkout"
        case .trialStarted: return TTEventName.startTrial.rawValue
        case .subscribed: return TTEventName.subscribe.rawValue
        case .lifetimePurchased: return "Purchase"
        case .paid: return "Paid"
        case .tutorialCompleted: return TTEventName.completeTutorial.rawValue
        case .libraryTier(let tier): return tier.tiktokName
        case .planTier(let tier): return tier.tiktokName
        case .photosAllowed: return "PhotosAllowed"
        case .firstItemInBin: return "FirstItemInBin"
        case .firstEmptyBin: return "FirstEmptyBin"
        case .notificationsAllowed: return "NotificationsAllowed"
        }
    }
}

// MARK: - Meta

/// Meta writes the conversion value when its SDK starts; otherwise the app does
/// (`AdConversionWriter`). Meta's SKAdNetwork reporter reads the events logged here. Automatic logging is off in Info.plist, so `activateApp()` is ours to call:
/// it sends the install ping and must run on each foreground.
@MainActor
private final class MetaAdSink: AdSink {
    private var isActive = false
    private let usage: AdUsage = .live
    var network: AdNetwork? { .meta }
    var hasStarted: Bool { isActive }

    func start(keys: AdKeys) {
        guard keys.hasMeta else { return }
        // The `application(_:didFinishLaunchingWithOptions:)` form with nil.
        ApplicationDelegate.shared.application(UIApplication.shared, didFinishLaunchingWithOptions: nil)
        #if DEBUG
        // A real-key test (`-cloudfull-ads-debug`) reads each event and flush in the Xcode console.
        if AdEvents.debugOverrideRequested { Settings.shared.enableLoggingBehavior(.appEvents) }
        #endif
        AppEvents.shared.activateApp()
        isActive = true
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppEvents.shared.activateApp() }
        }
    }

    func send(_ event: AdEvent) {
        guard isActive else { return }
        if send(sdkEvent: event) { usage.sent(.meta, event) }
        #if DEBUG
        // Meta batches events; the debug test wants each one at once.
        if AdEvents.debugOverrideRequested { AppEvents.shared.flush() }
        #endif
    }

    /// True when a call went to Meta's SDK.
    private func send(sdkEvent event: AdEvent) -> Bool {
        switch (AdEventMap.meta(event), event) {
        case (.viewedContent, _):
            AppEvents.shared.logEvent(.viewedContent)
        case (.subscribeInitiatedCheckout, .checkoutStarted(let p)):
            // Meta's own name for the monthly checkout; not in the SDK's standard-event list, so
            // it counts for conversion value only if it is in the Events Manager schema.
            log(.subscribeInitiatedCheckout, p)
        case (.initiatedCheckout, .checkoutStarted(let p)):
            log(.initiatedCheckout, p)
        case (.startTrial, .trialStarted(let p)):
            // Value 0 with the currency; never Meta's order id parameter (that would be a transaction id).
            log(.startTrial, p)
        case (.subscribe, .subscribed(let p)):
            log(.subscribe, p)
        case (.purchase, .lifetimePurchased(let p)):
            if let price = p.price, let code = p.currencyCode {
                AppEvents.shared.logPurchase(amount: Self.double(price), currency: code)
            } else {
                AppEvents.shared.logEvent(.purchased)
            }
        case (.paid, .paid):
            // A custom event: Meta's standard `Add Payment Info` is not used. No value and no currency:
            // the paired `Subscribe` or `Purchase` already carries the money, so a value here would count
            // the sale twice.
            AppEvents.shared.logEvent(AppEvents.Name("Paid"))
        case (.completedTutorial, _):
            AppEvents.shared.logEvent(.completedTutorial)
        case (.libraryTier(let tier), _):
            // A custom event, no value, no parameters: the name is the whole message.
            AppEvents.shared.logEvent(AppEvents.Name(tier.metaName))
        case (.planTier(let tier), _):
            AppEvents.shared.logEvent(AppEvents.Name(tier.metaName))
        case (.photosAllowed, _):
            AppEvents.shared.logEvent(AppEvents.Name("PhotosAllowed"))
        case (.firstItemInBin, _):
            AppEvents.shared.logEvent(AppEvents.Name("FirstItemInBin"))
        case (.firstEmptyBin, _):
            AppEvents.shared.logEvent(AppEvents.Name("FirstEmptyBin"))
        case (.notificationsAllowed, _):
            AppEvents.shared.logEvent(AppEvents.Name("NotificationsAllowed"))
        default:
            return false
        }
        return true
    }

    private func log(_ name: AppEvents.Name, _ p: AdPurchase) {
        guard let price = p.price else {
            AppEvents.shared.logEvent(name)
            return
        }
        // Meta reads the currency only from `fb_currency`.
        var parameters: [AppEvents.ParameterName: Any] = [:]
        if let code = p.currencyCode { parameters[.currency] = code }
        AppEvents.shared.logEvent(name, valueToSum: Self.double(price), parameters: parameters)
    }

    private static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}

// MARK: - Firebase (Google)

/// The calls the Firebase sink makes, so a test can see the order without the SDK.
struct FirebaseHooks {
    var isConfigured: () -> Bool
    var configure: () -> Void

    @MainActor static let live = FirebaseHooks(
        isConfigured: { FirebaseApp.app() != nil },
        configure: { FirebaseApp.configure() }
    )
}

/// Google. `FirebaseApp.configure()` raises (a crash) with no plist or a second call, so it is
/// guarded twice. In the regions where Google applies its EU User Consent Policy, Google denies
/// ad user data and ad personalization by itself (Info.plist `eu_consent_policy`).
@MainActor
final class FirebaseAdSink: AdSink {
    private let hooks: FirebaseHooks
    private let usage: AdUsage
    private var isActive = false
    var network: AdNetwork? { .google }
    var hasStarted: Bool { isActive }

    init(hooks: FirebaseHooks = .live, usage: AdUsage? = nil) {
        self.hooks = hooks
        self.usage = usage ?? .live
    }

    func start(keys: AdKeys) {
        guard keys.hasFirebaseConfig else { return }
        if !hooks.isConfigured() { hooks.configure() }
        isActive = true
    }

    func send(_ event: AdEvent) {
        guard isActive else { return }
        switch (AdEventMap.firebase(event), event) {
        case (.viewItem, _):
            Analytics.logEvent(AnalyticsEventViewItem, parameters: nil)
            usage.sent(.google, event)
        case (.beginCheckout, .checkoutStarted(let p)):
            Analytics.logEvent(AnalyticsEventBeginCheckout, parameters: Self.valueParameters(p))
            usage.sent(.google, event)
        case (.trialStarted, _):
            // A custom event with no value, and no transaction call: Google could count a value-0
            // transaction as a purchase. The first payment sends its transaction in the case below.
            Analytics.logEvent("trial_started", parameters: nil)
            usage.sent(.google, event)
        case (.transaction, .subscribed(let p)), (.transaction, .lifetimePurchased(let p)):
            // Google reads price and currency from the verified transaction.
            if let transaction = p.storeKitTransaction {
                Analytics.logTransaction(transaction)
                usage.sent(.google, event)
            }
        case (.paid, _):
            // A custom event with no value (the sale itself goes through `logTransaction` above, one time).
            Analytics.logEvent("paid", parameters: nil)
            usage.sent(.google, event)
        case (.tutorialComplete, _):
            Analytics.logEvent(AnalyticsEventTutorialComplete, parameters: nil)
            usage.sent(.google, event)
        case (.libraryTier(let tier), _):
            Analytics.logEvent(tier.firebaseName, parameters: nil)
            usage.sent(.google, event)
        case (.planTier(let tier), _):
            Analytics.logEvent(tier.firebaseName, parameters: nil)
            usage.sent(.google, event)
        case (.photosAllowed, _):
            Analytics.logEvent("photos_allowed", parameters: nil)
            usage.sent(.google, event)
        case (.firstItemInBin, _):
            Analytics.logEvent("first_item_in_bin", parameters: nil)
            usage.sent(.google, event)
        case (.firstEmptyBin, _):
            Analytics.logEvent("first_empty_bin", parameters: nil)
            usage.sent(.google, event)
        case (.notificationsAllowed, _):
            Analytics.logEvent("notifications_allowed", parameters: nil)
            usage.sent(.google, event)
        default:
            break
        }
    }

    /// "If you supply value you must also supply currency" (FIRParameterNames.h).
    private static func valueParameters(_ p: AdPurchase) -> [String: Any]? {
        guard let price = p.price, let code = p.currencyCode else { return nil }
        return [AnalyticsParameterValue: NSDecimalNumber(decimal: price).doubleValue,
                AnalyticsParameterCurrency: code]
    }
}

// MARK: - TikTok

/// The calls the TikTok sink makes, so a test can see them without the SDK.
struct TikTokHooks {
    /// Starts the SDK. False when `TikTokConfig` could not be made.
    var initialize: (_ keys: AdKeys, _ debug: Bool) -> Bool
    var track: (_ name: String, _ properties: [String: Any]) -> Void
    /// Makes TikTok's screenshot switch impossible to turn on. True when it is installed. The sink
    /// does not start when this is false.
    var blockScreenshots: () -> Bool

    @MainActor static let live = TikTokHooks(
        initialize: { keys, debug in
            guard let appleID = keys.tiktokAppleAppID, let tiktokAppID = keys.tiktokAppID,
                  let token = keys.tiktokAccessToken,
                  let config = TikTokConfig(accessToken: token, appId: appleID, tiktokAppId: tiktokAppID)
            else { return false }
            config.disableSKAdNetworkSupport()
            // TikTok's server can switch its payment tracking back on (TikTokBusiness.m:989-990),
            // but its StoreKit observer starts only when automatic tracking is on too (:1049), and
            // no server value sets that. So the master switch is what keeps a purchase, a renewal
            // and a tip from being logged a second time. `disablePaymentTracking()` stays as well.
            // The app sends install, launch and retention itself (`TikTokAutomaticEvents`).
            config.disableAutomaticTracking()
            config.disablePaymentTracking()
            // TikTok's "Enhanced Data Postback" is on by default (TikTokConfig.m:149). When it runs it sends
            // screen names, the view tree, the text of labels and text views, taps with button text, and the
            // launch link. This call turns it off. In TikTok SDK 1.7.2 the server cannot turn it back on: every
            // EDP path also needs this client flag (TikTokBusiness.m:942, :742, :946, :957, :1223).
            config.disableAutoEnhancedDataPostbackEvent()
            if AdEvents.tiktokTestModeRequested(arguments: ProcessInfo.processInfo.arguments) { config.enableDebugMode() }
            TikTokBusiness.initializeSdk(config) { _, _ in }
            #if DEBUG
            if debug { Self.logScreenshotBlockCheck() }
            #endif
            for name in TikTokAutomaticEvents.due(defaults: .standard, now: Date()) {
                TikTokBusiness.trackTTEvent(TikTokBaseEvent(eventName: name, properties: ["type": "auto"],
                                                            eventId: UUID().uuidString))
            }
            // The user may come back on day 1 to an app that stayed in memory: check retention on
            // each foreground too.
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                   object: nil, queue: .main) { _ in
                if TikTokAutomaticEvents.retentionDue(defaults: .standard, now: Date()) {
                    TikTokBusiness.trackTTEvent(TikTokBaseEvent(eventName: "2Dretention", properties: ["type": "auto"],
                                                                eventId: UUID().uuidString))
                }
            }
            return true
        },
        track: { name, properties in
            TikTokBusiness.trackTTEvent(TikTokBaseEvent(eventName: name, properties: properties, eventId: UUID().uuidString))
        },
        // TikTok's server can ask the SDK to attach a screenshot of the key window to each event:
        // the config fetch sets the private `screenshotEnabled` from `enable_screenshot`
        // (TikTokBusiness.m:70, :1069-1074), and when it is true each event carries the image
        // (:617-622, :1181-1193, TikTokRequestHandler.m:395-396). Cloudfull's window shows the
        // user's photos, and a screenshot is not ad measurement. The SDK has no public switch, so
        // the setter is replaced: the stored value is always NO.
        blockScreenshots: {
            BoolSetterGuard.installForcingFalse(on: TikTokBusiness.self,
                                                setter: NSSelectorFromString("setScreenshotEnabled:"),
                                                getter: NSSelectorFromString("screenshotEnabled"))
        }
    )

    #if DEBUG
    /// For the phone test: tries to turn the switch on, reads it back, logs the answer.
    @MainActor private static func logScreenshotBlockCheck() {
        let instance: TikTokBusiness? = TikTokBusiness.getInstance()
        instance?.setValue(true, forKey: "screenshotEnabled")
        let stored = instance?.value(forKey: "screenshotEnabled") as? Bool
        Logger(subsystem: "com.cloudfull.app", category: "AdTikTok").info(
            "tiktok screenshot block ok=\(stored == false)")
    }
    #endif
}

/// Replaces a Bool setter on a class so the stored value is always false, for a flag the
/// vendor's SDK exposes no switch for. Generic on purpose: a test runs it on its own class.
enum BoolSetterGuard {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed: Set<String> = []

    /// True when the guard is in place (now, or from an earlier call: it is installed one time).
    /// False, with nothing changed, when the setter or the getter is missing or is not the
    /// `void set(BOOL)` / `BOOL get()` shape.
    static func installForcingFalse(on cls: AnyClass, setter: Selector, getter: Selector) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(NSStringFromClass(cls))|\(NSStringFromSelector(setter))"
        if installed.contains(key) { return true }
        guard let setterMethod = class_getInstanceMethod(cls, setter),
              let getterMethod = class_getInstanceMethod(cls, getter),
              let setterTypes = method_getTypeEncoding(setterMethod),
              let getterTypes = method_getTypeEncoding(getterMethod),
              ["v@:B", "v@:c"].contains(stripped(setterTypes)),
              ["B@:", "c@:"].contains(stripped(getterTypes))
        else {
            Logger(subsystem: "com.cloudfull.app", category: "AdTikTok").error(
                "bool setter guard not installed: \(NSStringFromSelector(setter), privacy: .public) missing or unexpected type")
            return false
        }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        let original = unsafeBitCast(method_getImplementation(setterMethod), to: Setter.self)
        let replacement: @convention(block) (AnyObject, Bool) -> Void = { object, _ in
            original(object, setter, false)
        }
        class_replaceMethod(cls, setter, imp_implementationWithBlock(replacement), setterTypes)
        installed.insert(key)
        return true
    }

    /// A type encoding with the byte offsets removed: "v20@0:8B16" becomes "v@:B".
    private static func stripped(_ encoding: UnsafePointer<CChar>) -> String {
        String(String(cString: encoding).filter { !$0.isNumber })
    }
}

/// The events TikTok's SDK would log by itself with automatic tracking on. That switch is off
/// (it is the only one a TikTok server value cannot undo), so the app logs them, once each.
/// Same names and properties as TikTok's own (TikTokBusiness.m:1013, :1027, :572-590).
enum TikTokAutomaticEvents {
    static let installDateKey = "ads.tiktokInstallDate"
    static let retentionLoggedKey = "ads.tiktokRetentionLogged"

    /// The event names to log now. Marks each one in `defaults` before it returns, so a second call
    /// does not return it again: install once per install, launch once per call (one per launch),
    /// retention once, on the calendar day after the install day.
    static func due(defaults: UserDefaults, now: Date, calendar: Calendar = .current) -> [String] {
        var names: [String] = []
        if defaults.object(forKey: installDateKey) is Date {
            if retentionDue(defaults: defaults, now: now, calendar: calendar) { names.append("2Dretention") }
        } else {
            defaults.set(now, forKey: installDateKey)
            names.append("InstallApp")
        }
        names.append("LaunchAPP")
        return names
    }

    /// True once, on the calendar day after the install day, and marks it. TikTok's own code also
    /// checked on each foreground (TikTokBusiness.m:702-704), so the sink calls this again then.
    static func retentionDue(defaults: UserDefaults, now: Date, calendar: Calendar = .current) -> Bool {
        guard let installed = defaults.object(forKey: installDateKey) as? Date,
              let nextDay = calendar.date(byAdding: .day, value: 1, to: installed),
              calendar.isDate(now, inSameDayAs: nextDay), !defaults.bool(forKey: retentionLoggedKey)
        else { return false }
        defaults.set(true, forKey: retentionLoggedKey)
        return true
    }
}

/// TikTok. Automatic tracking is off; the app logs install, launch and retention
/// (`TikTokAutomaticEvents`) and the purchases, so each fact is logged once.
/// `disableSKAdNetworkSupport()` keeps TikTok out of the conversion value (Meta or the app writes it).
/// `disableAutoEnhancedDataPostbackEvent()` stops TikTok from sending screen names, the view tree and label text.
@MainActor
final class TikTokAdSink: AdSink {
    private let hooks: TikTokHooks
    private let usage: AdUsage
    private var isActive = false
    var network: AdNetwork? { .tiktok }
    var hasStarted: Bool { isActive }

    init(hooks: TikTokHooks = .live, usage: AdUsage? = nil) {
        self.hooks = hooks
        self.usage = usage ?? .live
    }

    func start(keys: AdKeys) {
        guard keys.hasTikTok else { return }
        // Fail closed: without the screenshot block TikTok does not start.
        guard hooks.blockScreenshots() else { return }
        guard hooks.initialize(keys, AdEvents.debugOverrideRequested) else { return }
        isActive = true
    }

    func send(_ event: AdEvent) {
        guard isActive else { return }
        let purchase: AdPurchase?
        switch event {
        // `Paid` carries no value and no currency: the paired `Subscribe` or `Purchase` carries the money.
        case .paywallShown, .tutorialCompleted, .paid, .libraryTier, .planTier, .photosAllowed, .firstItemInBin, .firstEmptyBin,
             .notificationsAllowed:
            purchase = nil
        case .checkoutStarted(let p), .trialStarted(let p), .subscribed(let p), .lifetimePurchased(let p): purchase = p
        }
        hooks.track(AdEventMap.tiktok(event), Self.properties(purchase))
        usage.sent(.tiktok, event)
    }

    /// TikTok takes the value as a string. The event id the hook adds is random, never a transaction id.
    static func properties(_ p: AdPurchase?) -> [String: Any] {
        var properties: [String: Any] = [:]
        if let price = p?.price, let code = p?.currencyCode {
            properties["value"] = NSDecimalNumber(decimal: price).stringValue
            properties["currency"] = code
        }
        return properties
    }
}
