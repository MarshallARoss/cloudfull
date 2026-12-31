//
//  OnboardingFlowStore.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import Photos
import StoreKit
import SwiftUI
import UIKit
import UserNotifications

/// Receives the analytics events of the flow. `Usage` is the live sink (see
/// the extension at the end of `Usage.swift`).
@MainActor
protocol OnboardingAnalyticsSink {
    func track(_ event: OnboardingAnalyticsEvent)
    /// What is on screen now, pushed on every change (K4, K6-K10).
    func contextChanged(_ context: OnboardingUsageContext)
    /// F3: the flow version of this install, decided once.
    func flowVersionDecided(_ version: String)
}

/// Drops every event.
struct NoOpOnboardingAnalytics: OnboardingAnalyticsSink {
    func track(_ event: OnboardingAnalyticsEvent) {}
    func contextChanged(_ context: OnboardingUsageContext) {}
    func flowVersionDecided(_ version: String) {}
}

/// The part of the flow state that the leave/return analytics need.
struct OnboardingUsageContext: Equatable {
    var screen: OnboardingScreen?
    var isReplay: Bool
    /// True only while a Settings replay runs (`isReplay` is also true for a
    /// finished person). The trail ignores a replay.
    var isReplayRun = false
    var busy: OnboardingBusy?
    /// When the slide to `screen` ended (or the screen showed with no
    /// slide). Nil while it slides.
    var slideEndedAt: Date?
    var walkthroughStep: WalkthroughStep?
}

/// The part of `DailyReminder` the flow uses. The store takes it as a
/// protocol so a test can see the order of the two calls.
@MainActor
protocol OnboardingReminder {
    func markAskAnsweredByOnboarding()
    func enable() async -> Bool
}

extension DailyReminder: OnboardingReminder {}

/// The reminder a test store gets by default: it never asks iOS for anything.
struct SilentReminder: OnboardingReminder {
    func markAskAnsweredByOnboarding() {}
    func enable() async -> Bool { false }
}

extension Access {
    /// A SETTLED unlock. `.unknown` is "no facts yet" (`Entitlements` treats it
    /// that way too, lines 372, 394, 403). Counting it as unlocked would skip
    /// screen 6 for a locked person who relaunches at that screen, because
    /// access is `.unknown` until the first refresh. The UI test B showed it.
    var isUnlockedForOnboarding: Bool { isUnlocked && self != .unknown }

    /// The tri-state the flow routes screen 6 from. `.unknown` is kept apart
    /// from `.locked`: only a settled unlock skips screen 6.
    var unlockKnowledge: UnlockKnowledge {
        if self == .unknown { return .unknown }
        return isUnlocked ? .unlocked : .locked
    }
}

extension PhotosAccess {
    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .authorized: self = .full
        case .limited: self = .limited
        default: self = .denied
        }
    }
}

/// DEBUG launch arguments that change the flow. Always inert in Release.
enum OnboardingFlowLaunch {
    #if DEBUG
    /// `-cloudfull-onboarding-stage=<photos|walkthrough|feed|notifications|subscribe|done>`
    /// overwrites the persisted stage before the flow starts.
    static let stageArgument = "-cloudfull-onboarding-stage="
    #endif

    /// The `-cloudfull-reset-deck-state` path every UI test takes: the flow
    /// starts at screen 4 and skips 5 and 6.
    static var isTestShortcut: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(CloudfullApp.resetStateArgument)
        #else
        return false
        #endif
    }

    static var stageOverride: OnboardingStage? {
        #if DEBUG
        for argument in ProcessInfo.processInfo.arguments where argument.hasPrefix(stageArgument) {
            return OnboardingStage(rawValue: String(argument.dropFirst(stageArgument.count)))
        }
        #endif
        return nil
    }

    // The savings path switches. DEBUG only; each one sits next to `-cloudfull-access=` and never replaces it. Each
    // returns nil in Release.

    #if DEBUG
    /// `-cloudfull-savings=<GB>`: no PhotoKit. The estimate is 44,801 photos, 3,412 videos and `GB` iCloud GB
    /// (binary), so `GB` is what the screen shows before its rounding.
    static let savingsArgument = "-cloudfull-savings="
    /// `-cloudfull-savings-skip=<a SavingsSkipReason>`: forces that skip.
    static let savingsSkipArgument = "-cloudfull-savings-skip="
    /// `-cloudfull-savings-storefront=<USA|JPN|DEU|BRA|IND|ZZZ>`: replaces the storefront read (ZZZ = not in the table).
    static let savingsStorefrontArgument = "-cloudfull-savings-storefront="
    /// `-cloudfull-savings-slow=<seconds>`: delays the estimator (to test a slow estimate and `notReady`).
    static let savingsSlowArgument = "-cloudfull-savings-slow="
    /// `-cloudfull-savings-variant=<chat|pile>`: that path, in memory only (the saved word stays as it is).
    static let savingsVariantArgument = "-cloudfull-savings-variant="
    /// `-cloudfull-savings-tier=<2TB|6TB|12TB>`: a made-up library that needs that plan (`-cloudfull-savings=` wins).
    static let savingsTierArgument = "-cloudfull-savings-tier="
    /// `-cloudfull-savings-reset`: forgets the saved variant and plan before the first read.
    static let savingsResetArgument = "-cloudfull-savings-reset"

    /// The made-up library size of `-cloudfull-savings-tier=`, in iCloud GB. Nil for any other word.
    static func savingsGigabytes(forTier word: String) -> Double? {
        ["2TB": 1_000, "6TB": 4_000, "12TB": 9_000][word]
    }

    private static func value(of prefix: String) -> String? {
        for argument in ProcessInfo.processInfo.arguments where argument.hasPrefix(prefix) {
            return String(argument.dropFirst(prefix.count))
        }
        return nil
    }
    #endif

    /// True with any `-cloudfull-savings*` argument: the numbers are not this library's.
    static var usesDebugSavings: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-cloudfull-savings") }
        #else
        return false
        #endif
    }

    /// The library size in GB that replaces the estimate, or nil.
    static var savingsGigabytes: Double? {
        #if DEBUG
        return value(of: savingsArgument).flatMap { Double($0) }
            ?? value(of: savingsTierArgument).flatMap(savingsGigabytes(forTier:))
        #else
        return nil
        #endif
    }

    /// The variant that replaces the saved or drawn one, or nil.
    static var savingsVariant: SavingsVariant? {
        #if DEBUG
        return value(of: savingsVariantArgument).flatMap(SavingsVariant.init(rawValue:))
        #else
        return nil
        #endif
    }

    /// True with `-cloudfull-savings-reset`.
    static var resetsSavings: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(savingsResetArgument)
        #else
        return false
        #endif
    }

    /// The skip reason that replaces the decision, or nil.
    static var savingsForcedSkip: SavingsSkipReason? {
        #if DEBUG
        return value(of: savingsSkipArgument).flatMap { SavingsSkipReason(rawValue: $0) }
        #else
        return nil
        #endif
    }

    /// The storefront code that replaces the storefront read, or nil.
    static var savingsStorefront: String? {
        #if DEBUG
        return value(of: savingsStorefrontArgument).flatMap { $0.isEmpty ? nil : $0 }
        #else
        return nil
        #endif
    }

    /// The seconds the estimator waits before it starts, or nil.
    static var savingsSlowSeconds: Double? {
        #if DEBUG
        return value(of: savingsSlowArgument).flatMap { Double($0) }
        #else
        return nil
        #endif
    }
}

/// Owns the flow state, saves its stage, and runs the effects the reducer
/// asks for. Views send events and read `state`.
@MainActor
final class OnboardingFlowStore: ObservableObject {
    static let shared = OnboardingFlowStore()
    /// The UserDefaults key of the persisted `OnboardingStage`.
    nonisolated static let stageKey = "onboarding.flow.stage"
    /// The variant of the savings path (`chat` or `pile`), saved the first time the path shows and never changed.
    nonisolated static let savingsVariantKey = "savings.path.variant.v1"
    /// The plan word of the last savings path that showed (`2TB`, `6TB`, `12TB`): it picks the one-time price.
    nonisolated static let savingsPlanKey = "savings.path.plan.v1"

    /// The starting facts. Tests pass their own.
    struct Inputs {
        var photos: PhotosAccess
        var unlock: UnlockKnowledge
        var testShortcut: Bool
        var stageOverride: OnboardingStage?
        /// The video count the flow starts with. Nil: counted later.
        var videosFound: Int? = nil
    }

    /// How long the video count may run before the flow skips the walk-through.
    nonisolated static let defaultVideoCountTimeout: Duration = .seconds(5)
    /// How long the count may run before the spinner shows.
    nonisolated static let defaultSpinnerDelay: Duration = .milliseconds(500)
    /// A first count of 0 is counted again after this wait (1.3.5): PhotoKit can answer 0 right after the access grant,
    /// before the library has loaded. The total time-out still holds.
    nonisolated static let defaultRecountDelay: Duration = .milliseconds(1500)

    @Published private(set) var state: OnboardingFlowState {
        didSet { feedGate.set(state.feedMayStart) }
    }
    /// Tells the feeds when they may start loading.
    let feedGate: FeedStartGate
    /// True while the video count has run longer than `spinnerDelay`: the
    /// overlay then shows a spinner on the sky. False again when it answers.
    /// New B shows it for the waits of the paywall step instead (`noteSkyWait`).
    @Published private(set) var isCountSpinnerVisible = false

    private let defaults: UserDefaults
    private let analytics: OnboardingAnalyticsSink
    private let reminder: OnboardingReminder
    private let hold: FeedHold
    /// How long the feed stays held after the flow ends: the overlay fades
    /// out over 0.25 s and nothing may play or sound before it is gone.
    private let holdReleaseDelay: Duration
    /// How long a slide may run before the flow treats it as finished.
    private let slideFallbackDelay: Duration
    private var holdToken = 0
    private var slideToken = 0
    private var countToken = 0
    /// True while a video count runs (one at a time).
    private var countInFlight = false
    /// New B: the count that waits for the filter of the first open. The time limit delivers it and not 0.
    private var keptCount: (token: Int, videos: Int, ms: Int, recounted: Bool)?
    /// How long a video count may take before the flow goes on with 0.
    private let videoCountTimeout: Duration
    /// How long a count may run before the spinner shows (no flash when fast).
    private let spinnerDelay: Duration
    /// nil: no second count (test stores that do not ask for it).
    private let recountDelay: Duration?
    /// Opens the app's notification settings (a test store does nothing).
    private let openSettings: (@escaping () -> Void) -> Void
    /// The saved "the app opened its notification settings" flag (a cold launch may follow the visit).
    nonisolated static let notificationSettingsKey = "onboarding.notificationSettingsOpened"
    /// Starts the candidate read again (the recount found videos after an empty first read).
    private let candidatesRestart: () -> Void
    /// Once shown, the spinner stays at least this long (no flicker).
    private let spinnerMinimumVisible: Duration = .milliseconds(300)
    private var spinnerShownAt: ContinuousClock.Instant?
    private var spinnerHideToken = 0
    /// When the current screen became still (K10). Reset on a screen change.
    private var slideEnded: (screen: OnboardingScreen, at: Date)?
    private var lastContext: OnboardingUsageContext?
    /// Counts the videos in the library (off the main thread when live).
    private let videoCounter: () async -> Int
    /// The letter of the A/B test, asked right before the video count of a first run is sent. A test store says A.
    private let startPath: () -> StartPath
    /// Sets the filter of the first open. A first run of path A or old B runs it next to the video count; new B waits for
    /// it before the feed opens. A test store does nothing.
    private let firstOpenFilter: () async -> Void
    /// New B: the first feed opens (`StartPathStore.firstFeedOpened`).
    private let firstFeedOpened: () -> Void
    /// New B: the tail ended (`StartPathStore.priceCameUp`).
    private let tailEnded: () -> Void
    /// New B: asks the store for the facts with no wait on screen.
    private let quietSettle: () async -> Void
    private var quietSettleRuns = false
    /// New B: drops a price that is up, before the screens of the tail.
    private let clearPrice: () -> Void
    private let isInBackground: () -> Bool
    /// The price of the tail that is not raised yet: it waits for the front, or for the closing bin.
    private var priceWaitsForFront: (() -> Void)?
    /// True while a sheet or cover is over the app (the bin that still closes).
    private let sheetIsUp: () -> Bool
    /// New B, the paywall step: how long the price waits for the library estimate.
    private let estimateWait: Duration
    /// Counts the waits for the estimate. A timer of an earlier wait does nothing.
    private var estimateWaitToken = 0
    /// True from the first look that finds the app in the background in that wait, until `appCameToFront`.
    private var estimateWaitIsHeld = false
    /// The decision that came in that time.
    private var heldDecision: SavingsDecision?
    /// True while the paywall step waits on the sky.
    private var skyWaits = false
    private var skyToken = 0
    /// Raises the paywall for an entry. Tests record it.
    private let presentPaywall: (OnboardingPaywallEntry) -> Void
    /// How long "The money part" waits for the settled facts before the person stays FULL.
    private let factsWait: Duration
    /// Asked when the wait starts: look at the facts again at once (the live store asks `Entitlements.settleNow()`).
    private let settleFacts: () async -> Void
    /// True when the facts cannot settle now (offline), so "The money part" need not wait the full time.
    private let factsCannotSettle: () -> Bool
    /// Sends the ad "tutorial complete". Tests record it.
    private let adTutorial: () -> Void
    /// Fetches the album list in the background, once the flow is done.
    /// Tests record it.
    private let albumPrewarm: () -> Void
    /// Starts the walk-through's candidate read, at the same moment as the
    /// video count (only with full access). Tests record it.
    private let candidatesPrefetch: () -> Void
    /// Set by `PermissionGateView`: was the feed under the onboarding already
    /// dealt? Read once, when the first-run flow ends. nil = no feed to read.
    var feedReadiness: (() -> (mode: Usage.Mode, ready: Bool)?)?
    /// True when the saved stage at launch was `done` (a restart for the hard paywall needs that).
    private var launchStageWasDone = false

    // MARK: Savings path

    /// Reads the library estimate (off the main actor). Nil: this store never estimates (a test store that passes none).
    private let savingsEstimator: ((LibraryEstimateProgress) async -> LibraryEstimateRun)?
    /// The estimate that the bin shares (`NextPlanStore`). Nil: this store only reads its own.
    private let sharedEstimate: NextPlanStore?
    /// What the store's own run has read so far.
    private var savingsProgress: LibraryEstimateProgress?
    /// Reads the storefront and the product currency for the price row.
    private let savingsStorefront: () async -> SavingsStorefrontRead
    /// The bundled iCloud+ prices.
    /// A test table. Nil: the bundled table, read on first use (warmed off the main actor when the estimate starts).
    private let savingsPricesOverride: ICloudPriceTable?
    /// How long, from the start, a ready estimate waits for the storefront before the default row is used.
    private let savingsStorefrontWait: Duration
    /// The safety limit of the estimate: at this time the reads stop. The paywall can be due before it.
    private let savingsEstimateLimit: Duration
    /// DEBUG: a skip reason from `-cloudfull-savings-skip=` that replaces the estimate. Nil in Release.
    private let savingsForcedSkip: SavingsSkipReason?
    /// The loaded one-time product of a plan, or nil. Read at the decision: the products may load late.
    private let savingsProduct: (ICloudTier) -> SavingsProduct?
    /// `-cloudfull-savings-variant=`: never saved.
    private let forcedVariant: SavingsVariant?
    private var productsWatch: AnyCancellable?
    /// Raises the paywall with the band. Tests record it.
    private let presentSavingsPaywall: (OnboardingPaywallEntry, SavingsPathBand) -> Void
    private var savingsToken = 0
    /// The estimate task, so the paywall or the safety limit can cancel it.
    private var savingsEstimateTask: Task<Void, Never>?
    /// True while the savings path's estimate is being read: the early size read must not start next to it.
    private(set) var isReadingLibrary = false
    /// Counts the waits for the facts. A timer of an earlier wait does nothing.
    private var factsToken = 0
    /// The currency of the app's products, read again when the offer is decided (the products may load late).
    private let savingsProductCurrency: () -> String?
    /// The estimator answer and the storefront read of the current estimate. The decision needs both.
    private var savingsRun: LibraryEstimateRun?
    /// The run the newest offer came from, kept so that new prices can make the offer again. Memory only.
    private var offeredRun: LibraryEstimateRun?
    /// `savingsRun` is what an unfinished run had read so far.
    private var savingsRunIsEarly = false
    private var savingsFront: SavingsStorefrontRead?
    /// True once `savingsStorefrontWait` passed for the current estimate.
    private var savingsStorefrontIsLate = false
    /// Estimate analytics that wait for the facts: a person who turns out to have access adds nothing.
    private var savingsHeldFacts: [OnboardingAnalyticsEvent] = []

    init(defaults: UserDefaults = .standard,
         analytics: OnboardingAnalyticsSink? = nil,
         inputs: Inputs? = nil,
         reminder: OnboardingReminder? = nil,
         hold: FeedHold? = nil,
         holdReleaseDelay: Duration = .milliseconds(300),
         slideFallbackDelay: Duration = .milliseconds(800),
         videoCounter: (() async -> Int)? = nil,
         presentPaywall: ((OnboardingPaywallEntry) -> Void)? = nil,
         adTutorial: (() -> Void)? = nil,
         videoCountTimeout: Duration = OnboardingFlowStore.defaultVideoCountTimeout,
         spinnerDelay: Duration = OnboardingFlowStore.defaultSpinnerDelay,
         recountDelay: Duration? = nil,
         candidatesRestart: (() -> Void)? = nil,
         openNotificationSettings: ((@escaping () -> Void) -> Void)? = nil,
         albumPrewarm: (() -> Void)? = nil,
         candidatesPrefetch: (() -> Void)? = nil,
         feedGate: FeedStartGate? = nil,
         neverPaidVerdict: Bool? = nil,
         awaitFirstRead: Bool? = nil,
         factsWait: Duration = .seconds(10),
         factsCannotSettle: (() -> Bool)? = nil,
         settleFacts: (() async -> Void)? = nil,
         savingsEstimator: ((LibraryEstimateProgress) async -> LibraryEstimateRun)? = nil,
         sharedEstimate: NextPlanStore? = nil,
         savingsStorefront: (() async -> SavingsStorefrontRead)? = nil,
         savingsPrices: ICloudPriceTable? = nil,
         savingsStorefrontWait: Duration = .seconds(4),
         savingsEstimateLimit: Duration = .seconds(30),
         savingsProductCurrency: (() -> String?)? = nil,
         presentSavingsPaywall: ((OnboardingPaywallEntry, SavingsPathBand) -> Void)? = nil,
         savingsProduct: ((ICloudTier) -> SavingsProduct?)? = nil,
         randomVariant: (() -> SavingsVariant)? = nil,
         startPath: (() -> StartPath)? = nil,
         firstOpenFilter: (() async -> Void)? = nil,
         isNewB: Bool = false,
         tailIsOwed: Bool = false,
         firstFeedOpened: (() -> Void)? = nil,
         tailEnded: (() -> Void)? = nil,
         quietSettle: (() async -> Void)? = nil,
         clearPrice: (() -> Void)? = nil,
         isInBackground: (() -> Bool)? = nil,
         estimateWait: Duration = .seconds(4),
         sheetIsUp: (() -> Bool)? = nil) {
        let gate = feedGate ?? (inputs != nil ? FeedStartGate() : FeedStartGate.shared)
        self.startPath = startPath ?? (inputs != nil ? { .a } : { StartPathStore.shared.letterNow() })
        // New B: a filter that comes after the feed opened changes nothing, so the first video stays.
        self.firstOpenFilter = firstOpenFilter ?? (inputs != nil ? {} : {
            await FirstOpenFilter.apply(mayApply: { !(StartPathStore.shared.isNewB && gate.isOpen) })
        })
        self.firstFeedOpened = firstFeedOpened ?? (inputs != nil ? {} : { StartPathStore.shared.firstFeedOpened() })
        self.tailEnded = tailEnded ?? (inputs != nil ? {} : { StartPathStore.shared.priceCameUp() })
        self.quietSettle = quietSettle ?? (inputs != nil ? {} : {
            // A saved verdict or a settled unlock: there is nothing to ask.
            guard !Entitlements.shared.verdictSaved, !Entitlements.shared.access.isUnlockedForOnboarding else { return }
            await Entitlements.shared.settleNow()
        })
        self.clearPrice = clearPrice ?? (inputs != nil ? {} : {
            if Entitlements.shared.paywallRequest != nil { Entitlements.shared.clearPaywall() }
        })
        self.isInBackground = isInBackground ?? (inputs != nil ? { false } : { UIApplication.shared.applicationState == .background })
        self.estimateWait = estimateWait
        self.sheetIsUp = sheetIsUp ?? (inputs != nil ? { false } : { HardCoverGuard.sheetIsOpen() })
        self.savingsProductCurrency = savingsProductCurrency ?? (inputs != nil ? { nil } : { Entitlements.shared.productCurrency })
        self.savingsProduct = savingsProduct ?? (inputs != nil ? { _ in nil } : { OnboardingFlowStore.liveSavingsProduct($0) })
        self.forcedVariant = inputs != nil ? nil : OnboardingFlowLaunch.savingsVariant
        if inputs == nil, OnboardingFlowLaunch.resetsSavings {
            defaults.removeObject(forKey: Self.savingsVariantKey)
            SavingsPlanPrice.reset(defaults)
        }
        let draw = randomVariant ?? (inputs != nil ? { .chat } : { OnboardingFlowStore.randomSavingsVariant() })
        self.factsCannotSettle = factsCannotSettle ?? (inputs != nil ? { false } : {
            Self.factsCannotSettle(offline: NetworkPath.shared.hasAnswer && !NetworkPath.shared.isSatisfied,
                                   isNewB: StartPathStore.shared.isNewB, verdictSaved: Entitlements.shared.verdictSaved)
        })
        self.factsWait = factsWait
        self.settleFacts = settleFacts ?? (inputs != nil ? {} : { await Entitlements.shared.settleNow() })
        let facts = inputs ?? Inputs(
            photos: PhotosAccess(PhotoLibraryService.shared.authStatus),
            unlock: Entitlements.shared.access.unlockKnowledge,
            testShortcut: OnboardingFlowLaunch.isTestShortcut,
            stageOverride: OnboardingFlowLaunch.stageOverride)
        if let override = facts.stageOverride, !facts.testShortcut {
            defaults.set(override.rawValue, forKey: Self.stageKey)
            #if DEBUG
            // A manual re-test on a used phone must count the walk-through again.
            defaults.removeObject(forKey: Self.countedStepsKey)
            defaults.removeObject(forKey: Self.countedStartKey)
            defaults.removeObject(forKey: Self.countedEndKey)
            #endif
        }
        self.defaults = defaults
        self.analytics = analytics ?? Usage.shared
        // A test store (one built with `inputs`) never touches the real notification permission: with no reminder passed
        // it gets one that asks nothing.
        self.reminder = reminder ?? (inputs != nil ? SilentReminder() : DailyReminder.shared)
        self.hold = hold ?? FeedHold.shared
        self.holdReleaseDelay = holdReleaseDelay
        self.slideFallbackDelay = slideFallbackDelay
        self.videoCountTimeout = videoCountTimeout
        self.spinnerDelay = spinnerDelay
        self.candidatesRestart = candidatesRestart ?? (inputs != nil ? {} : { WalkthroughCandidatesPrefetch.shared.restart() })
        self.openSettings = openNotificationSettings ?? (inputs != nil ? { _ in } : { done in
            // The app's own notification settings page; the general app settings page if iOS has none.
            let notification = URL(string: UIApplication.openNotificationSettingsURLString)
            if let url = notification ?? URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url) { _ in DispatchQueue.main.async { done() } }
            } else {
                done()
            }
        })
        self.recountDelay = recountDelay ?? (inputs != nil ? nil : Self.defaultRecountDelay)
        // A test store never reads the real library; it counts 0 unless the
        // test passes a counter.
        self.videoCounter = videoCounter
            ?? (inputs != nil ? { 0 } : { await WalkthroughLibrary.videoCount() })
        let raisePaywall: (OnboardingPaywallEntry) -> Void = presentPaywall ?? { entry in
            switch entry {
            case .onboardingEnd: Entitlements.shared.presentOnboardingPaywall()
            case .hardReplay: Entitlements.shared.presentOnboardingPaywall(source: .hardReplay)
            }
        }
        self.presentPaywall = raisePaywall
        // The band text is set just before the same paywall is raised; `Entitlements` clears it when the paywall closes.
        let liveSavingsPaywall: (OnboardingPaywallEntry, SavingsPathBand) -> Void = inputs != nil
            ? { entry, _ in raisePaywall(entry) }
            : { entry, band in
                Entitlements.shared.savingBand = band
                raisePaywall(entry)
            }
        self.presentSavingsPaywall = presentSavingsPaywall ?? liveSavingsPaywall
        // A test store never reads the library or StoreKit: with no estimator passed it never estimates.
        let liveEstimator: ((LibraryEstimateProgress) async -> LibraryEstimateRun)? =
            inputs != nil ? nil : Self.liveSavingsEstimator()
        self.savingsEstimator = savingsEstimator ?? liveEstimator
        // The DEBUG savings arguments make their own numbers: nothing is shared then.
        let usesDebugEstimate = OnboardingFlowLaunch.savingsGigabytes != nil || OnboardingFlowLaunch.savingsSlowSeconds != nil
        self.sharedEstimate = sharedEstimate ?? (inputs != nil || usesDebugEstimate ? nil : NextPlanStore.shared)
        let liveStorefront: () async -> SavingsStorefrontRead = inputs != nil ? Self.emptySavingsStorefront : Self.liveSavingsStorefront()
        self.savingsStorefront = savingsStorefront ?? liveStorefront
        self.savingsPricesOverride = savingsPrices
        self.savingsStorefrontWait = savingsStorefrontWait
        self.savingsEstimateLimit = savingsEstimateLimit
        self.savingsForcedSkip = inputs != nil ? nil : OnboardingFlowLaunch.savingsForcedSkip
        self.adTutorial = adTutorial ?? { AdEvents.shared.tutorialCompleted() }
        self.feedGate = gate
        // A test store never touches the real album list.
        self.candidatesPrefetch = candidatesPrefetch
            ?? (inputs != nil ? {} : { WalkthroughCandidatesPrefetch.shared.start() })
        self.albumPrewarm = albumPrewarm
            ?? (inputs != nil ? {} : { AlbumListCache.shared.prewarm() })
        let savedStage = defaults.string(forKey: Self.stageKey).flatMap(OnboardingStage.init(rawValue:))
        // The A/B test: a new install is one with no stage and no Photos answer. Asked before the first launch step
        // saves a stage.
        if inputs == nil {
            StartPathStore.shared.begin(isNewInstall: savedStage == nil && facts.photos == .notDetermined
                                        && !facts.testShortcut, savedStage: savedStage)
        }
        // F3, once per install, BEFORE the first launch step: the first-payment
        // seed waits for this key (`FirstPayment.seedIfNeeded`).
        if !facts.testShortcut, defaults.string(forKey: FirstPayment.flowVersionKey) == nil,
           let version = Self.flowVersion(stage: savedStage, photos: facts.photos) {
            defaults.set(version, forKey: FirstPayment.flowVersionKey)
            self.analytics.flowVersionDecided(version)   // set above
        }
        var initial = OnboardingFlowState(
            stage: savedStage,
            photos: facts.photos,
            unlock: facts.unlock,
            testShortcut: facts.testShortcut,
            videosFound: facts.videosFound,
            walkthroughCounted: Self.loadWalkthroughCounted(defaults),
            // The saved word, else a draw held in memory: it is saved only when the path is about to show.
            savingsVariant: forcedVariant ?? Self.savedVariant(defaults) ?? draw())
        // A visit to iOS Settings that a cold launch followed (iOS ended the app meanwhile): the saved flag comes back
        // into the state, so the next read of `allowed` still continues as allowed. Only for an unfinished first run.
        if savedStage != nil, savedStage != .done, savedStage != .feed, defaults.bool(forKey: Self.notificationSettingsKey) {
            initial.notificationSettingsOpened = true
        } else if savedStage == .done || savedStage == .feed {
            defaults.removeObject(forKey: Self.notificationSettingsKey)
        }
        // The letter is there before the first frame (`begin` above), so new B never shows "How it works".
        if inputs == nil {
            initial.startPath = StartPathStore.shared.letter ?? .a
            initial.isNewB = StartPathStore.shared.isNewB
            initial.tailIsOwed = StartPathStore.shared.tailIsOwed
        } else {
            initial.isNewB = isNewB
            initial.tailIsOwed = tailIsOwed
        }
        let effects = OnboardingFlow.reduce(&initial, .launched)
        // A saved never-paid verdict at a cold launch of a finished person with full Photos: the onboarding
        // starts again at once, before the feed shows. This is not a lock (the paywall at its end uses the
        // live gate), and a look that finds a payment clears the verdict and ends it.
        launchStageWasDone = savedStage == .done
        let verdict = neverPaidVerdict ?? (inputs == nil ? Entitlements.neverPaidVerdictAtLaunch(defaults: defaults) : false)
        // A payer must not see the onboarding flash from a saved verdict before the first entitlement read has
        // cleared it (1.3.5). In the app (no test inputs) the restart waits for `Entitlements.firstReadDone`;
        // `PermissionGateView` calls `restartForHardGate()` once that is true and the gate is still hard.
        let waitsForFirstRead = awaitFirstRead ?? (inputs == nil)
        if verdict, launchStageWasDone, !waitsForFirstRead, !Self.hardReplayStartedThisProcess {
            let started = OnboardingFlow.reduce(&initial, .hardGateRestart)
            if initial.hardReplay {
                Self.hardReplayStartedThisProcess = true
                self.state = initial
                self.feedGate.set(initial.feedMayStart)
                if inputs == nil { connectStartPath(); watchProducts() }
                run(effects)
                run(started)
                noteStill(initial, oldScreen: nil, wasTransitioning: true)
                pushContext()
                self.hold.set(initial.holdsFeed)
                if inputs == nil { refreshNotificationStatus() }
                requestVideoCountIfNeeded()
                return
            }
        }
        self.state = initial
        self.feedGate.set(initial.feedMayStart)
        if inputs == nil { connectStartPath(); watchProducts() }
        run(effects)
        noteStill(initial, oldScreen: nil, wasTransitioning: true)
        pushContext()
        self.hold.set(initial.holdsFeed)
        if inputs == nil { refreshNotificationStatus() }
        requestVideoCountIfNeeded()
        noteSkyWait(state.waitsOnSky)
    }

    /// A plan's price that loads while the savings answer waits for it (`noProduct`) decides at once. `@Published`
    /// fires before the value is set, hence the hop.
    private func watchProducts() {
        productsWatch = Entitlements.shared.$products.dropFirst().map { _ in () }
            .merge(with: Entitlements.shared.$storefrontCode.dropFirst().map { _ in () })
            .sink { [weak self] _ in
                Task { @MainActor in self?.savingsProductsDidChange() }
            }
    }

    /// The saved variant, or nil (also for an unknown word).
    nonisolated static func savedVariant(_ defaults: UserDefaults) -> SavingsVariant? {
        defaults.string(forKey: savingsVariantKey).flatMap(SavingsVariant.init(rawValue:))
    }

    /// Half `chat`, half `pile`.
    nonisolated static func randomSavingsVariant() -> SavingsVariant { Bool.random() ? .chat : .pile }

    private static func liveSavingsProduct(_ plan: ICloudTier) -> SavingsProduct? {
        let id = StoreProducts.oneTimeID(forPlan: plan.analyticsName)
        return Entitlements.shared.products.first { $0.id == id }.map {
            SavingsProduct(id: $0.id, price: $0.price, displayPrice: $0.displayPrice, priceFormatStyle: $0.priceFormatStyle)
        }
    }

    /// New B: the first Empty Bin and the end of "You cleared" come from `StartPathStore`.
    private func connectStartPath() {
        StartPathStore.shared.onFirstEmpty = { [weak self] in self?.send(.firstBinEmptied) }
        StartPathStore.shared.onTailDue = { [weak self] in self?.send(.tailDue) }
    }

    /// New B: the store's facts, asked early and quietly, so the price of a later open is on time. One at a time.
    func settleFactsQuietly() {
        guard !quietSettleRuns else { return }
        quietSettleRuns = true
        let settle = quietSettle
        Task { [weak self] in
            await settle()
            self?.quietSettleRuns = false
        }
    }

    /// Offline the facts cannot settle. New B with a saved never-paid verdict: they still do, because its gate only waits
    /// for the first store read (5 s at most).
    nonisolated static func factsCannotSettle(offline: Bool, isNewB: Bool, verdictSaved: Bool) -> Bool {
        offline && !(isNewB && verdictSaved)
    }

    /// The app is in front again: a decision and a price of the tail that waited for it go on now.
    func appCameToFront() {
        estimateWaitIsHeld = false
        if let decision = heldDecision {
            heldDecision = nil
            send(.savingsDecided(decision))
        }
        raiseWaitingPrice()
    }

    /// New B, the wait for the estimate: nothing is decided in the background. iOS may stop the read there, and the
    /// session that ended counts nothing.
    private func estimateWaitHolds() -> Bool {
        if isInBackground() { estimateWaitIsHeld = true }
        return estimateWaitIsHeld
    }

    /// The price at the end of the tail (new B). It is never raised in the background, where the raise can be lost and
    /// nothing would repair it under the overlay. The saved stage is `done` from here ON DISK ONLY: a kill on the price
    /// gives the price at the next open, with a close button for 48 hours, and a purchase still ends the flow through
    /// `finish()`. It is also not raised while the bin still closes: with Notifications allowed the price comes due at
    /// once, and a raise under a closing sheet can be lost.
    private func raiseTailPrice(_ raise: @escaping () -> Void) {
        priceWaitsForFront = { [weak self] in
            raise()
            #if DEBUG
            DiagnosticsLog.shared.log("OnboardingTiming", "tail_price_raised")
            #endif
            self?.analytics.track(.laterStage(.price))
            self?.defaults.set(OnboardingStage.done.rawValue, forKey: Self.stageKey)
        }
        raiseWaitingPrice()
    }

    private func raiseWaitingPrice(after looks: Int = 0) {
        guard let waiting = priceWaitsForFront else { return }
        guard state.busy == .paywall else { priceWaitsForFront = nil; return }
        guard !isInBackground() else { return }        // `appCameToFront` looks again
        if sheetIsUp(), looks < 50 {                   // the bin is still closing: 5 s at most
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                self?.raiseWaitingPrice(after: looks + 1)
            }
            return
        }
        priceWaitsForFront = nil
        waiting()
    }

    // MARK: Events

    func send(_ event: OnboardingEvent) {
        if event == .paywallClosed, priceWaitsForFront != nil { return }   // no price is up yet: nothing closed
        if case .savingsDecided(let decision) = event, state.busy == .estimate, estimateWaitHolds() {
            heldDecision = decision   // `appCameToFront` sends it
            return
        }
        decideIfAboutToBeDue(event)
        let oldCounted = state.walkthroughCounted
        let oldScreen = state.screen
        let wasTransitioning = state.isTransitioning
        var next = state
        let effects = OnboardingFlow.reduce(&next, event)
        if next != state { state = next }
        if next.isUnlocked {
            // Access became known while the estimate ran: the reads stop, and nothing of it is counted.
            savingsHeldFacts = []
            savingsRun = nil
            offeredRun = nil
            if savingsEstimateTask != nil { stopSavingsEstimate() }
        } else if next.unlock == .locked {
            trackHeldSavingsFacts()
        }
        applyHold(next.holdsFeed)
        run(effects)
        noteSkyWait(state.waitsOnSky)
        // One step can leave the same screen with a new slide (welcome -> nil -> welcome):
        // the view sees no change then, so the fallback must arm.
        if next.isTransitioning, next.screen != oldScreen || !wasTransitioning { armSlideFallback() }
        // After the effects: a screenLeft above still reads the old context.
        noteStill(next, oldScreen: oldScreen, wasTransitioning: wasTransitioning)
        pushContext()
        if next.walkthroughCounted != oldCounted { Self.saveWalkthroughCounted(next.walkthroughCounted, defaults) }
        requestVideoCountIfNeeded()
    }

    // MARK: Walk-through counted once per install

    nonisolated static let countedStepsKey = "onboarding.walkthrough.countedSteps"
    nonisolated static let countedStartKey = "onboarding.walkthrough.startWritten"
    nonisolated static let countedEndKey = "onboarding.walkthrough.endWritten"
    nonisolated static let countedShareOpenedKey = "onboarding.walkthrough.shareOpenedWritten"
    nonisolated static let countedShareKey = "onboarding.walkthrough.shareWritten"

    static func loadWalkthroughCounted(_ defaults: UserDefaults) -> WalkthroughCounted {
        let raw = defaults.stringArray(forKey: countedStepsKey) ?? []
        return WalkthroughCounted(steps: Set(raw.compactMap(WalkthroughStep.init(rawValue:))),
                                  startWritten: defaults.bool(forKey: countedStartKey),
                                  endWritten: defaults.bool(forKey: countedEndKey),
                                  shareOpenedWritten: defaults.bool(forKey: countedShareOpenedKey),
                                  shareWritten: defaults.bool(forKey: countedShareKey))
    }

    static func saveWalkthroughCounted(_ c: WalkthroughCounted, _ defaults: UserDefaults) {
        defaults.set(c.steps.map(\.rawValue).sorted(), forKey: countedStepsKey)
        defaults.set(c.startWritten, forKey: countedStartKey)
        defaults.set(c.endWritten, forKey: countedEndKey)
        defaults.set(c.shareOpenedWritten, forKey: countedShareOpenedKey)
        defaults.set(c.shareWritten, forKey: countedShareKey)
    }

    /// The flow cohort of an install, from what this build finds at its
    /// first launch: `2` = the flow starts on this build; `1.5` = an
    /// earlier build stopped it after the Photos answer; `1` = it finished
    /// on an earlier build, or the install is older than the onboarding.
    nonisolated static func flowVersion(stage: OnboardingStage?, photos: PhotosAccess) -> String? {
        switch stage {
        case .notifications?, .subscribe?: return "1.5"
        case .done?: return "1"
        case .photos?, .walkthrough?, .feed?: return "2"
        case nil: return photos == .notDetermined ? "2" : "1"
        }
    }

    /// Stamps the time a screen became still: the slide to it ended, or it
    /// showed with no slide (first frame, replay start).
    private func noteStill(_ next: OnboardingFlowState, oldScreen: OnboardingScreen?, wasTransitioning: Bool) {
        guard let screen = next.screen, !next.isTransitioning else { slideEnded = nil; return }
        if screen != oldScreen || wasTransitioning || slideEnded?.screen != screen {
            slideEnded = (screen, Date())
        }
    }

    private func pushContext() {
        let context = OnboardingUsageContext(
            screen: state.screen,
            // A finished person (stage done) who resets Photos privacy sees only
            // Allow access: that is not "left the app during onboarding".
            isReplay: state.isReplay || state.stage == .done || state.stage == .feed,
            isReplayRun: state.isReplay,
            busy: state.busy,
            slideEndedAt: slideEnded.flatMap { $0.screen == state.screen ? $0.at : nil },
            walkthroughStep: state.walkthroughStep)
        guard context != lastContext else { return }
        lastContext = context
        analytics.contextChanged(context)
    }

    /// Counts the library's videos off the main thread, then tells the flow.
    /// Only the newest count is sent.
    /// The flow reads the count only at stage `walkthrough` (with full
    /// access) or in a replay, and only once: a finished person's launch,
    /// a paywall close or a known count start nothing.
    private func requestVideoCountIfNeeded() {
        guard state.videosFound == nil, !countInFlight else { return }
        guard !(state.isReplay && state.isNewB) else { return }   // the replay of new B has no walk-through
        // A replay always needs the count (also under the UI-test shortcut:
        // without it the replay would wait on the sky).
        guard state.isReplay
                || (!state.testShortcut && state.stage == .walkthrough && state.photos.canReadPhotos) else { return }
        requestVideoCount()
    }

    /// A count that does not answer within `videoCountTimeout` counts as 0
    /// (the walk-through is skipped, the flow goes on); its late answer is
    /// ignored. A spinner shows if the wait passes `spinnerDelay`.
    private func requestVideoCount() {
        // The walk-through's candidate read starts with the count, in parallel.
        // Only here: the count is requested for full access only. New B has no walk-through.
        let isNewB = state.isNewB
        if state.photos.canReadPhotos, !isNewB { candidatesPrefetch() }
        countToken += 1
        countInFlight = true
        keptCount = nil
        let token = countToken
        let counter = videoCounter
        let started = ContinuousClock.now
        // A replay that ends during the count writes no count analytics.
        let isReplay = state.isReplay
        let recount = recountDelay
        let totalTimeout = videoCountTimeout
        let filter = firstOpenFilter
        Task { [weak self] in
            var n = await counter()
            var firstMs: Int?
            var recounted = false
            // Only when the wait fits before the time-out: with less left the 0 is delivered as before, so
            // `countTimedOut` keeps its old meaning.
            if n == 0, let recount, totalTimeout - started.duration(to: .now) >= recount {
                // The first count was 0: wait, then count once more and use the second answer. The time-out below
                // still ends the whole thing at `videoCountTimeout`.
                let elapsed = started.duration(to: .now).components
                firstMs = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
                try? await Task.sleep(for: recount)
                guard let me = self, token == me.countToken, me.countInFlight else { return }
                n = await counter()
                recounted = true
                // The first candidate read ran while the library had not loaded and may have cached an empty answer.
                if n > 0, !isNewB { me.candidatesRestart() }
            }
            if isNewB, !isReplay {
                // New B: the feed opens with its filter. The filter starts only after the count (right after the grant
                // PhotoKit can answer 0, and the filter would save that for ever). The count is kept, so the time limit
                // delivers it and not 0.
                let elapsed = started.duration(to: .now).components
                let ms = firstMs ?? (Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))
                guard let me = self, token == me.countToken else { return }
                guard me.countInFlight else {
                    // The count was too late and the feed is open: the filter changes nothing now, it only records that.
                    await filter()
                    return
                }
                me.keptCount = (token, n, ms, recounted)
                await filter()
                me.deliverCount(n, token: token, timedOut: false, since: started, isReplay: isReplay, firstCountMs: ms, recounted: recounted)
                return
            }
            // A first run also sets the filter of the first open. It starts after the count and the flow never waits
            // for it, so path A keeps its times.
            if !isReplay { Task { await filter() } }
            self?.deliverCount(n, token: token, timedOut: false, since: started, isReplay: isReplay, firstCountMs: firstMs, recounted: recounted)
        }
        let timeout = videoCountTimeout
        Task { [weak self] in
            try? await Task.sleep(for: timeout)
            if let me = self, let kept = me.keptCount, kept.token == token {
                // Counted, and only the filter is late: the feed opens now.
                me.deliverCount(kept.videos, token: token, timedOut: false, since: started, isReplay: isReplay,
                                firstCountMs: kept.ms, recounted: kept.recounted)
                return
            }
            self?.deliverCount(0, token: token, timedOut: true, since: started, isReplay: isReplay)
        }
        let delay = spinnerDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            // New B: "Keep the best" is up during its count, so nothing waits on the sky and VoiceOver says nothing.
            guard !isNewB, let self, token == self.countToken, self.countInFlight else { return }
            self.showSpinner()
        }
    }

    /// New B, the paywall step: the spinner on the sky while it waits for the facts or the estimate. One spinner
    /// across both waits.
    private func noteSkyWait(_ waits: Bool) {
        guard waits != skyWaits else { return }
        skyWaits = waits
        skyToken += 1
        guard waits else { hideSpinner(); return }
        let token = skyToken
        let delay = spinnerDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, token == self.skyToken else { return }
            self.showSpinner()
        }
    }

    private func deliverCount(_ n: Int, token: Int, timedOut: Bool, since started: ContinuousClock.Instant, isReplay: Bool,
                              firstCountMs: Int? = nil, recounted: Bool = false) {
        guard token == countToken, countInFlight else { return }
        // While the count is still in flight: `send` asks for a count when there is none, and would start a second one.
        if !isReplay { send(.startPathKnown(startPath())) }
        countInFlight = false
        hideSpinner()
        #if DEBUG
        let took = started.duration(to: .now).components
        DiagnosticsLog.shared.log("OnboardingTiming", "video_count_\(n)_ms_\(Int(took.seconds) * 1000 + Int(took.attoseconds / 1_000_000_000_000_000))_timedOut_\(timedOut)")
        #endif
        // A replay counts nothing.
        if !isReplay {
            if timedOut {
                analytics.track(.walkthroughCountTimedOut)
            } else {
                let elapsed = started.duration(to: .now).components
                // `countMs` keeps its meaning: the time of the first count, not of the wait and second count.
                let ms = firstCountMs ?? (Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))
                analytics.track(.walkthroughCountMs(ms))
                if recounted { analytics.track(.walkthroughRecount(VideosFound(count: n))) }
            }
        }
        send(.videosCounted(n))
    }

    private func showSpinner() {
        spinnerHideToken += 1
        spinnerShownAt = ContinuousClock.now
        withAnimation(.easeInOut(duration: 0.25)) { isCountSpinnerVisible = true }
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Loading"))
    }

    /// Hides the spinner, but not before it has been up for the minimum time.
    private func hideSpinner() {
        guard isCountSpinnerVisible else { return }
        spinnerHideToken += 1
        let token = spinnerHideToken
        let shown = spinnerShownAt.map { $0.duration(to: .now) } ?? spinnerMinimumVisible
        let remaining = spinnerMinimumVisible - shown
        if remaining <= .zero {
            withAnimation(.easeInOut(duration: 0.25)) { isCountSpinnerVisible = false }
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: remaining)
            guard let self, token == self.spinnerHideToken else { return }
            withAnimation(.easeInOut(duration: 0.25)) { self.isCountSpinnerVisible = false }
        }
    }

    /// Settings: replay the whole onboarding, then come back to Settings.
    func startReplay() { send(.replayRequested) }

    /// Cold launches only: the hard paywall rule holds (never paid, facts settled), so the onboarding
    /// shows again from the first page and ends on the hard paywall. Once per process, never on a
    /// return from the background. `PermissionGateView` calls it when the gate turns hard. Returns
    /// true when the overlay was started.
    static var hardReplayStartedThisProcess = false
    /// The seconds after launch in which the gate turning hard may still restart the onboarding. Later it is the
    /// cover only: a person who has been using the feed (the gate failed open at launch and settled minutes later)
    /// is never thrown back to the first page mid-use. The saved verdict at the NEXT cold launch replays it.
    static let hardRestartWindow: TimeInterval = 20
    /// When this store was made, which is the app launch.
    private let createdAt = Date()
    @discardableResult
    func restartForHardGate(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(createdAt) <= Self.hardRestartWindow else { return false }
        guard launchStageWasDone, !Self.hardReplayStartedThisProcess, !state.isReplay else { return false }
        send(.hardGateRestart)
        guard state.isReplay, state.hardReplay else { return false }
        Self.hardReplayStartedThisProcess = true
        return true
    }

    /// The iOS status as the flow sees it: authorized, provisional and ephemeral are allowed.
    nonisolated static func notificationAnswer(for status: UNAuthorizationStatus) -> NotificationAnswer {
        switch status {
        case .notDetermined: return .undecided
        case .denied: return .denied
        default: return .allowed   // authorized, provisional, ephemeral
        }
    }

    /// Reads the iOS notification answer and sends it when it changed.
    func refreshNotificationStatus() {
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let answer = Self.notificationAnswer(for: status)
            // While the app's notification settings are open, every read counts (the answer may not have changed
            // in this object's view, but the flow waits for it).
            if state.notifications != answer || state.notificationSettingsOpened { send(.notificationsKnown(answer)) }
        }
    }

    // MARK: Savings path estimate

    /// The live estimator. DEBUG: `-cloudfull-savings=<GB>` replaces the PhotoKit read, `-cloudfull-savings-slow=<s>`
    /// delays it.
    private static func liveSavingsEstimator() -> (LibraryEstimateProgress) async -> LibraryEstimateRun {
        let gigabytes = OnboardingFlowLaunch.savingsGigabytes
        let slow = OnboardingFlowLaunch.savingsSlowSeconds
        return { progress in
            if let slow, slow > 0 { try? await Task.sleep(for: .seconds(slow)) }
            if let gigabytes {
                let estimate = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB)))
                return LibraryEstimateRun(estimate: estimate, failure: nil, milliseconds: 0)
            }
            return await LibrarySizeEstimator.run(progress: progress)
        }
    }

    /// A storefront read that knows nothing (a test store): the USD default row is used.
    private static func emptySavingsStorefront() async -> SavingsStorefrontRead { SavingsStorefrontRead() }

    /// The live storefront read: the code from StoreKit (DEBUG: `-cloudfull-savings-storefront=` replaces it) and the
    /// currency of the app's products when they are loaded.
    private static func liveSavingsStorefront() -> () async -> SavingsStorefrontRead {
        let override = OnboardingFlowLaunch.savingsStorefront
        return {
            let code: String?
            if let override { code = override } else { code = await Storefront.current?.countryCode }
            return SavingsStorefrontRead(countryCode: code, productCurrency: Entitlements.shared.productCurrency)
        }
    }

    /// Starts the estimate and the storefront read in parallel, with their time limits. Only the newest start counts,
    /// and a late answer is dropped. The estimate is the bin's shared one when there is one (or one on its way); only
    /// else does the store read the library itself.
    private func startSavingsEstimate() {
        if let forced = savingsForcedSkip {
            // Not a direct `send`: this effect can run inside `init`.
            Task { [weak self] in self?.send(.savingsDecided(.skip(forced))) }
            return
        }
        guard let estimator = savingsEstimator else { return }
        savingsToken += 1
        let token = savingsToken
        savingsRun = nil
        offeredRun = nil
        savingsRunIsEarly = false
        savingsFront = nil
        savingsStorefrontIsLate = false
        let reader = savingsStorefront
        // The first read of the bundled price table parses the JSON file: do it off the main actor.
        if savingsPricesOverride == nil { Task.detached(priority: .utility) { _ = ICloudPriceTable.shared } }
        savingsEstimateTask?.cancel()
        let recount = recountDelay
        let progress = LibraryEstimateProgress()
        savingsProgress = progress
        let shared = sharedEstimate
        let read: @MainActor () async -> LibraryEstimateRun = {
            if let run = await shared?.sharedRun() { return run }
            // Cancelled while it waited for the shared run: no run of its own then.
            if Task.isCancelled { return LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: 0) }
            return await estimator(progress)
        }
        isReadingLibrary = true
        savingsEstimateTask = Task { [weak self] in
            var run = await read()
            // The estimate starts right after the access grant, when PhotoKit may not have loaded the library yet:
            // no photos (the videos may answer already), or sizes that cannot be read. Read once more.
            if let recount, run.estimate?.photos == 0 || run.failure == .fewSamples {
                try? await Task.sleep(for: recount)
                // Cancelled during the wait: a cancelled run, so nothing of the first read is counted.
                run = Task.isCancelled
                    ? LibraryEstimateRun(estimate: nil, failure: .cancelled, milliseconds: run.milliseconds)
                    : await read()
            }
            self?.savingsEstimateFinished(run, token: token)
        }
        Task { [weak self] in
            let front = await reader()
            self?.savingsStorefrontRead(front, token: token)
        }
        let storefrontWait = savingsStorefrontWait
        Task { [weak self] in
            try? await Task.sleep(for: storefrontWait)
            self?.savingsStorefrontWaitPassed(token: token)
        }
        let limit = savingsEstimateLimit
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            self?.savingsLimitPassed(token: token)
        }
    }

    private func savingsEstimateFinished(_ run: LibraryEstimateRun, token: Int) {
        if token == savingsToken { isReadingLibrary = false }
        // The time is a fact of the run, so even a late run reports it. A person who is already unlocked adds nothing.
        if run.failure != .cancelled {
            // A run that began as the early one had one worker: its time says nothing about the estimate.
            if !run.beganEarly { trackSavingsFact(.savingsEstimateMs(run.milliseconds)) }
            if run.failure == .fewSamples { trackSavingsFact(.savingsEstimateFewSamples) }
        }
        #if DEBUG
        DiagnosticsLog.shared.log("OnboardingTiming", "savings_estimate_ms_\(run.milliseconds)_ok_\(run.estimate != nil)_token_\(token == savingsToken)")
        #endif
        guard token == savingsToken, state.savingsDecision == nil else { return }
        savingsRun = run
        savingsRunIsEarly = false
        // Only a finished answer is shared: an early one is coarse, and the bin makes its own full run.
        if let library = run.estimate {
            SavingsPlanPrice.note(bytes: library.bytes, defaults: defaults)
            sharedEstimate?.adopt(library)
        }
        decideSavingsIfReady()
    }

    private func savingsStorefrontRead(_ front: SavingsStorefrontRead, token: Int) {
        guard token == savingsToken, state.savingsDecision == nil else { return }
        savingsFront = front
        decideSavingsIfReady()
    }

    /// A ready estimate with a slow storefront read still shows: the USD default row is used, never a skip.
    private func savingsStorefrontWaitPassed(token: Int) {
        guard token == savingsToken, state.savingsDecision == nil else { return }
        savingsStorefrontIsLate = true
        decideSavingsIfReady()
    }

    /// The safety limit: no estimate yet is `notReady`, and the reads stop.
    private func savingsLimitPassed(token: Int) {
        // New B's wait for the estimate has its own limit, which does not run in the background.
        guard token == savingsToken, state.savingsDecision == nil, state.busy != .estimate else { return }
        savingsStorefrontIsLate = true
        decideFromWhatIsRead()
        if state.savingsDecision != nil {
            stopSavingsEstimate()
            return
        }
        // The answer waits for the plan's product: the reads stop, the run is kept.
        if savingsRun != nil {
            if savingsRunIsEarly { trackSavingsFact(.savingsEstimateTimedOut) }
            stopSavingsEstimate()
            return
        }
        trackSavingsFact(.savingsEstimateTimedOut)
        stopSavingsEstimate()
        send(.savingsDecided(.skip(.notReady)))
    }

    /// The answer is needed now: the finished run, or else what is read so far (the run's last full round). With no
    /// round done, or no storefront answer within its wait, there is no decision. `final`: the price is due now, so a
    /// product that has not loaded is the answer `noProduct`.
    private func decideFromWhatIsRead(final: Bool = false) {
        guard state.savingsDecision == nil else { return }
        if savingsRun == nil {
            // A read of its own with no photos yet may be the library still loading right after the grant: it waits
            // for the second read, as before.
            guard savingsFront != nil || savingsStorefrontIsLate,
                  let library = sharedEstimate?.sharedEstimate
                    ?? savingsProgress?.estimate.flatMap({ $0.photos > 0 ? $0 : nil }) else { return }
            savingsRun = LibraryEstimateRun(estimate: library, failure: nil, milliseconds: 0)
            savingsRunIsEarly = true
        }
        decideSavingsIfReady(final: final)
    }

    /// Before an event that makes the paywall due with no decision yet: decide from what is read. The reducer is pure,
    /// so a dry run tells whether this event is that one.
    private func decideIfAboutToBeDue(_ event: OnboardingEvent) {
        // The decision itself: a dry run of it under `.estimate` with a failed run would decide again, with no end.
        if case .savingsDecided = event { return }
        guard savingsEstimateTask != nil || savingsRun != nil, state.savingsDecision == nil else { return }
        var probe = state
        let isDue = OnboardingFlow.reduce(&probe, event).contains {
            if case .track(.savingsDue(.skipped(.notReady), _)) = $0 { return true }
            return false
        }
        if isDue { decideFromWhatIsRead(final: true) }
    }

    /// The paywall is due, so the person is a settled never-paid one and the decision is final. An estimate that
    /// still runs counts `timedOut` and stops.
    private func savingsPaywallWasDue() {
        trackHeldSavingsFacts()
        if savingsEstimateTask != nil, savingsRun == nil { analytics.track(.savingsEstimateTimedOut) }
        savingsRun = nil
        stopSavingsEstimate()
    }

    /// Cancels the reads. Every later answer and timer of this estimate is dropped.
    private func stopSavingsEstimate() {
        savingsToken += 1
        savingsEstimateTask?.cancel()
        savingsEstimateTask = nil
        isReadingLibrary = false
    }

    /// Estimate analytics. The unlock is often unknown this early: the event waits for the facts.
    private func trackSavingsFact(_ event: OnboardingAnalyticsEvent) {
        switch state.unlock {
        case .unlocked: break
        case .locked: analytics.track(event)
        case .unknown: savingsHeldFacts.append(event)
        }
    }

    private func trackHeldSavingsFacts() {
        let held = savingsHeldFacts
        savingsHeldFacts = []
        held.forEach { analytics.track($0) }
    }

    /// The products or the App Store country changed. A held answer (the products loaded late) is decided now. An
    /// offer that exists is made again, so the path never shows one country's amounts before another's price.
    func savingsProductsDidChange() {
        if state.savingsDecision == nil {
            if savingsRun != nil { decideSavingsIfReady() }
            return
        }
        guard case .show? = state.savingsDecision, offeredRun != nil else { return }
        let reader = savingsStorefront
        Task { [weak self] in
            let front = await reader()
            self?.savingsPricesRead(front)
        }
    }

    private func savingsPricesRead(_ front: SavingsStorefrontRead) {
        guard case .show(let old)? = state.savingsDecision, let run = offeredRun else { return }
        let decision = makeSavingsDecision(run: run, front: front)
        guard decision != .show(old) else { return }
        if state.screen?.isSavingsPath == true {
            if case .show(let offer) = decision { send(.savingsOfferChanged(offer)) } else { send(.savingsOfferLost) }
            return
        }
        // Before the path starts: decide again from the same numbers, as for the first answer.
        send(.savingsDecisionDropped)
        offeredRun = nil
        savingsRun = run
        savingsRunIsEarly = false
        savingsFront = front
        decideSavingsIfReady()
    }

    private func makeSavingsDecision(run: LibraryEstimateRun, front: SavingsStorefrontRead) -> SavingsDecision {
        var front = front
        // The products may have loaded after the storefront was read: the euro row needs the product currency now.
        if let currency = savingsProductCurrency() { front.productCurrency = currency }
        return SavingsDecision.make(run: run, storefront: front,
                                    table: savingsPricesOverride ?? ICloudPriceTable.shared) { plan in
            // A person who has seen a lower price keeps it.
            savingsProduct(SavingsPlanPrice.priceTier(for: plan, defaults: defaults))
        }
    }

    /// Decides once the run and the storefront are there. `noProduct` is held until the price is due (`final`): the
    /// product of the plan may still load.
    private func decideSavingsIfReady(final: Bool = false) {
        guard let run = savingsRun else { return }
        if run.estimate == nil {
            savingsToken += 1
            send(.savingsDecided(.skip(.notReady)))
            return
        }
        guard let front = savingsFront ?? (savingsStorefrontIsLate ? SavingsStorefrontRead() : nil) else { return }
        let decision = makeSavingsDecision(run: run, front: front)
        if case .skip(.noProduct) = decision, !final { return }
        savingsToken += 1
        if case .show = decision { offeredRun = run }
        send(.savingsDecided(decision))
    }

    // MARK: Effects

    /// Holding starts at once. Releasing waits for the overlay to fade out,
    /// so no video starts, and no sound plays, while the sky is still visible.
    private func applyHold(_ held: Bool) {
        holdToken += 1
        if held || holdReleaseDelay == .zero || !hold.isHeld {
            setHold(held)
            return
        }
        let token = holdToken
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: holdReleaseDelay)
            guard token == holdToken else { return }
            setHold(false)
        }
    }

    private func setHold(_ held: Bool) {
        #if DEBUG
        if !held, hold.isHeld { DiagnosticsLog.shared.log("OnboardingTiming", "feed_hold_released") }
        #endif
        hold.set(held)
    }

    /// A slide that never reports its end (Reduce Motion, nothing to
    /// animate) must not block taps for good.
    private func armSlideFallback() {
        slideToken += 1
        let token = slideToken
        Task { [weak self] in
            try? await Task.sleep(for: slideFallbackDelay)
            guard let self, token == self.slideToken, self.state.isTransitioning else { return }
            self.send(.slideFinished(self.state.screen))
        }
    }

    private func run(_ effects: [OnboardingEffect]) {
        for effect in effects {
            switch effect {
            case .persist(let stage):
                defaults.set(stage.rawValue, forKey: Self.stageKey)
            case .requestPhotoAccess:
                Task {
                    // Records the seconds spent on the welcome screens, the
                    // permission answer, and the seconds the system prompt took.
                    Usage.shared.gateLeft(.welcome, via: "continue")
                    let asked = Date()
                    let status = await PhotoLibraryService.shared.requestAccess()
                    #if DEBUG
                    DiagnosticsLog.shared.log("OnboardingTiming", "photos_granted_\(PhotosAccess(status))")
                    #endif
                    Usage.shared.permissionAnswered(status, secondsToAnswer: Int(Date().timeIntervalSince(asked)))
                    // Tell the flow the new answer first. The view reports it
                    // on a later frame, and a Continue tapped in between
                    // would ask Photos a second time.
                    send(.photosChanged(PhotosAccess(status)))
                    send(.photoRequestFinished)
                }
            case .requestNotifications:
                Task {
                    // Mark the in-app ask answered BEFORE the iOS box: a quit
                    // during the box must still silence the card for good.
                    reminder.markAskAnsweredByOnboarding()
                    let granted = await reminder.enable()
                    send(.notificationsKnown(granted ? .allowed : .denied))
                    send(.notificationRequestFinished)
                }
            case .openNotificationSettings:
                openSettings { [weak self] in self?.send(.notificationSettingsOpenFinished) }
            case .persistNotificationSettingsOpened(let on):
                if on { defaults.set(true, forKey: Self.notificationSettingsKey) } else { defaults.removeObject(forKey: Self.notificationSettingsKey) }
            case .enableReminderAfterSettings:
                Task { _ = await reminder.enable() }
            case .presentPaywall(let entry):
                let present = presentPaywall
                if state.inTail { raiseTailPrice { present(entry) } } else { present(entry) }
            case .presentSavingsPaywall(let entry, let band):
                let present = presentSavingsPaywall
                if state.inTail { raiseTailPrice { present(entry, band) } } else { present(entry, band) }
            case .startSavingsEstimate:
                startSavingsEstimate()
            case .savingsPathStarted(let variant, let plan):
                if forcedVariant == nil, Self.savedVariant(defaults) == nil {
                    defaults.set(variant.rawValue, forKey: Self.savingsVariantKey)
                }
                SavingsPlanPrice.notePathStarted(fits: plan, defaults: defaults)
            case .settleFactsQuietly:
                settleFactsQuietly()
            case .clearPrice:
                clearPrice()
            case .firstPartDone:
                // First: the 48 hours start and this open has had "its price", before anything can raise one.
                firstFeedOpened()
                albumPrewarm()
                let reading = feedReadiness?()
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming",
                                          "continue_tapped_feed_\(reading.map { $0.ready ? "ready" : "loading" } ?? "nil")")
                #endif
                if let reading {
                    Usage.shared.onboardingFeedRevealed(mode: reading.mode, ready: reading.ready)
                }
            case .tailFinished:
                // A tail that ended offline had no price: it comes at the next open, not in the middle of this one.
                tailEnded()
                savingsRun = nil
                offeredRun = nil
                stopSavingsEstimate()
                albumPrewarm()
            case .waitForFacts:
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "paywall_step_facts")
                #endif
                let settle = settleFacts
                Task { await settle() }
                let wait = factsWait
                let cannotSettle = factsCannotSettle
                factsToken += 1
                let waitToken = factsToken
                Task { [weak self] in
                    // Looks every half second: with no network the facts cannot settle, so the wait ends at once
                    // (fail open) and not after the full time. A forced look also ends it by `gateChanged`.
                    let tick = Duration.milliseconds(500)
                    var waited = Duration.zero
                    while waited < wait {
                        try? await Task.sleep(for: min(tick, wait - waited))
                        waited += tick
                        if cannotSettle() { break }
                    }
                    guard let self, waitToken == self.factsToken else { return }   // a later wait owns the state now
                    self.send(.factsWaitTimedOut)
                }
            case .waitForEstimate:
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "paywall_step_estimate")
                #endif
                estimateWaitToken += 1
                estimateWaitIsHeld = false
                let token = estimateWaitToken
                let wait = savingsEstimator == nil ? Duration.zero : estimateWait
                Task { [weak self] in          // always a Task: this effect can run inside `init`
                    // Counted in short steps, in front only: a clock goes on while iOS holds the app and its read.
                    let tick = Duration.milliseconds(100)
                    var waited = Duration.zero
                    while waited < wait {
                        try? await Task.sleep(for: min(tick, wait - waited))
                        guard let self, token == self.estimateWaitToken, self.state.busy == .estimate else { return }
                        if !self.estimateWaitHolds() { waited += tick }
                    }
                    guard let self, token == self.estimateWaitToken, self.state.busy == .estimate else { return }
                    // The limit: what is read so far decides, else the price comes with no savings path.
                    self.savingsStorefrontIsLate = true
                    self.decideFromWhatIsRead(final: true)
                    if self.state.busy == .estimate, self.heldDecision == nil { self.send(.savingsDecided(.skip(.notReady))) }
                }
            case .tutorialCompleted:
                adTutorial()
            case .finished(let replay):
                // No paywall can follow: the reads must not run next to the feed, and nothing is `timedOut`.
                savingsRun = nil
                offeredRun = nil
                stopSavingsEstimate()
                // The first-run overlay is leaving: the album list may load now.
                albumPrewarm()
                #if DEBUG
                DiagnosticsLog.shared.log("OnboardingTiming", "flow_finished_replay_\(replay)_feedReady_\(feedReadiness?().map { String($0.ready) } ?? "nil")")
                #endif
                // The overlay leaves and the feed hold lifts through `state`.
                // A first run also records whether the feed was ready.
                if !replay, let reading = feedReadiness?() {
                    Usage.shared.onboardingFeedRevealed(mode: reading.mode, ready: reading.ready)
                }
            case .track(let event):
                #if DEBUG
                if case .walkthroughStartMs(let ms) = event {
                    DiagnosticsLog.shared.log("OnboardingTiming", "walkthrough_first_frame_ms_\(ms)")
                }
                #endif
                if case .savingsDue = event { savingsPaywallWasDue() }
                analytics.track(event)
            }
        }
    }
}
