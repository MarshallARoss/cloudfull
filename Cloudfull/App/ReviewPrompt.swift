//
//  ReviewPrompt.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import StoreKit
import UIKit

/// A moment the app knows an action succeeded, where a rating request is
/// allowed to follow.
enum ReviewPromptTrigger: Equatable {
    /// Empty Bin finished. `bytesFreed` is the net freed figure the bin
    /// sheet shows (`max(bytes - replacementBytes, 0)` per item).
    case binEmptied(bytesFreed: Int64)
    /// A shrink saved the smaller copy and queued the original.
    case shrinkFinished
    /// The person reached the "That's history" page at the end of a feed.
    case reachedHistoryEnd

    /// The analytics name, the last part of `review.requested.<name>`.
    var analyticsKind: Usage.ReviewTrigger {
        switch self {
        case .binEmptied: return .binEmptied
        case .shrinkFinished: return .shrinkFinished
        case .reachedHistoryEnd: return .historyEnd
        }
    }
}

/// Everything the policy reads. Plain values, so a test can build any case.
struct ReviewPromptState: Equatable {
    /// Trial or paid (see `ReviewPromptPolicy.isEntitled`).
    var entitled: Bool
    /// `nil` when the install date is unknown. The policy then says no.
    var installDate: Date?
    var now: Date
    var lastRequestDate: Date?
    var lastRequestVersion: String?
    var currentVersion: String
    var isOnboarding: Bool
    var isPaywallShown: Bool
    var isSheetPresented: Bool
    /// The app is in the foreground (`UIApplication.applicationState == .active`). The system shows no rating prompt otherwise.
    var isAppActive: Bool
    /// A sky screen of ours is up (`SkyCover.isUp`): the streak screen or a referral screen. The rating question
    /// waits for it.
    var isStreakScreenUp: Bool = false
    /// A referral screen is up, or one is due (`ReferralStore.holdsRating`).
    var isReferralDueOrUp: Bool = false
}

/// Decides whether to ask for an App Store rating now. Pure logic: no UIKit,
/// no StoreKit, no clock, no stored state. Apple's own rule still applies on
/// top: the system shows the prompt at most three times in 365 days, and may
/// show nothing at all.
///
/// There is no pre-prompt, no sentiment question and no link to Contact next
/// to the request (App Store Review Guideline 5.6.1).
enum ReviewPromptPolicy {
    /// 100 MB, decimal, the same unit as `FeedFilters.bigThresholdBytes` and
    /// `Fmt.bytes` (`ByteCountFormatter`, `.file` count style).
    static let minimumBinBytesFreed: Int64 = 100_000_000
    /// The install must be at least this old (24 hours).
    static let minimumInstallAge: TimeInterval = 24 * 60 * 60
    /// At least this long since the last request (30 days).
    static let minimumSpacing: TimeInterval = 30 * 24 * 60 * 60

    static func shouldAsk(_ trigger: ReviewPromptTrigger, state: ReviewPromptState) -> Bool {
        guard state.entitled else { return false }
        guard state.isAppActive else { return false }
        guard !state.isOnboarding, !state.isPaywallShown, !state.isSheetPresented, !state.isStreakScreenUp,
              !state.isReferralDueOrUp else { return false }
        guard let installDate = state.installDate,
              state.now.timeIntervalSince(installDate) >= minimumInstallAge else { return false }
        if case .binEmptied(let bytesFreed) = trigger, bytesFreed < minimumBinBytesFreed { return false }
        // Once per app version.
        if state.lastRequestVersion == state.currentVersion { return false }
        if let last = state.lastRequestDate, state.now.timeIntervalSince(last) < minimumSpacing { return false }
        return true
    }

    /// True for a person who is on a free trial or has paid: the monthly plan
    /// (trial or paid), the lifetime unlock, and a paid-era (legacy) customer.
    /// False for a locked person, an unknown state, a fork and a debug
    /// override.
    static func isEntitled(_ access: Access) -> Bool {
        switch access {
        case .lifetime, .legacy, .monthly: return true
        default: return false
        }
    }
}

/// Keeps the last request's date and app version. Takes its defaults as an
/// argument, so a test uses its own suite and never touches
/// `UserDefaults.standard`.
struct ReviewPromptStore {
    static let lastRequestDateKey = "review.lastRequestDate"
    static let lastRequestVersionKey = "review.lastRequestVersion"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastRequestDate: Date? { defaults.object(forKey: Self.lastRequestDateKey) as? Date }
    var lastRequestVersion: String? { defaults.string(forKey: Self.lastRequestVersionKey) }

    func recordRequest(date: Date, version: String) {
        defaults.set(date, forKey: Self.lastRequestDateKey)
        defaults.set(version, forKey: Self.lastRequestVersionKey)
    }
}

/// Runs the policy at the three success moments. When the policy says yes, it
/// waits 1.5 seconds, reads the screen again, checks that the moment still
/// holds, and only then publishes `pendingTrigger`. `ReviewPromptHost` (a view
/// on screen) answers with SwiftUI's `requestReview` and then calls
/// `markRequested`, which uses up the once-per-version slot. With no host
/// mounted, nothing is recorded.
@MainActor
final class ReviewPrompt: ObservableObject {
    static let shared = ReviewPrompt()

    /// A request waiting for the host view. The host clears it through `markRequested`.
    @Published private(set) var pendingTrigger: ReviewPromptTrigger?

    static let defaultDelay: Duration = .milliseconds(1500)

    private let store: ReviewPromptStore
    private let stateProvider: @MainActor (Date) -> ReviewPromptState
    private let analytics: @MainActor (Usage.ReviewTrigger) -> Void
    private let delay: Duration
    private let clock: @MainActor () -> Date
    private var task: Task<Void, Never>?
    /// When `pendingTrigger` was set. A request that no host handles within 5 seconds is dropped.
    private var pendingSince: Date?

    init(store: ReviewPromptStore = ReviewPromptStore(),
         delay: Duration = ReviewPrompt.defaultDelay,
         stateProvider: (@MainActor (Date) -> ReviewPromptState)? = nil,
         analytics: @escaping @MainActor (Usage.ReviewTrigger) -> Void = { Usage.shared.reviewRequested($0) },
         clock: @escaping @MainActor () -> Date = { Date() }) {
        self.clock = clock
        self.store = store
        self.delay = delay
        self.analytics = analytics
        self.stateProvider = stateProvider ?? { [store] now in Self.liveState(now: now, store: store) }
    }

    /// Call at the point where the action is known to have succeeded.
    /// `stillValid` runs again after the delay (for example "still on the end page").
    func consider(_ trigger: ReviewPromptTrigger, stillValid: @escaping @MainActor () -> Bool = { true }) {
        if let since = pendingSince, clock().timeIntervalSince(since) > 5 { pendingTrigger = nil; pendingSince = nil }
        guard task == nil, pendingTrigger == nil else { return }
        // First check only: a sheet that is closing may still be in the presented chain.
        var first = stateProvider(Date())
        first.isSheetPresented = false
        guard ReviewPromptPolicy.shouldAsk(trigger, state: first) else { return }
        task = Task { @MainActor in
            defer { task = nil }
            try? await Task.sleep(for: delay)
            // The screen can change in 1.5 seconds (a sheet, the paywall, a swipe away). Check all again.
            guard stillValid(), ReviewPromptPolicy.shouldAsk(trigger, state: stateProvider(Date())) else { return }
            pendingTrigger = trigger
            pendingSince = clock()
        }
    }

    /// The host calls this right after `requestReview()`. Records the request and counts it.
    func markRequested(_ trigger: ReviewPromptTrigger) {
        guard pendingTrigger == trigger else { return }
        let now = Date()
        store.recordRequest(date: now, version: stateProvider(now).currentVersion)
        analytics(trigger.analyticsKind)
        pendingTrigger = nil
        pendingSince = nil
    }

    /// A rating question is due: a check runs, or a request waits for the host. A streak message waits for it.
    /// Never for ever: a waiting request counts only while the app is in front and it is younger than 10 s.
    static let busyLimit: TimeInterval = 10
    var isBusy: Bool {
        if task != nil { return true }
        guard pendingTrigger != nil, let since = pendingSince else { return false }
        return clock().timeIntervalSince(since) < Self.busyLimit && stateProvider(clock()).isAppActive
    }

    /// Waits for a running check to end. For tests.
    func waitForPending() async { await task?.value }

    private static func liveState(now: Date, store: ReviewPromptStore) -> ReviewPromptState {
        let entitlements = Entitlements.shared
        var state = ReviewPromptState(
            entitled: ReviewPromptPolicy.isEntitled(entitlements.access),
            installDate: Usage.shared.installDate,
            now: now,
            lastRequestDate: store.lastRequestDate,
            lastRequestVersion: store.lastRequestVersion,
            currentVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            isOnboarding: OnboardingFlowStore.shared.state.isPresented(photos: PhotosAccess(PhotoLibraryService.shared.authStatus)),
            isPaywallShown: entitlements.paywallRequest != nil || entitlements.paywallOnScreen,
            isSheetPresented: HardCoverGuard.sheetIsOpen(),
            isAppActive: UIApplication.shared.applicationState == .active,
            isStreakScreenUp: SkyCover.shared.isUp,
            isReferralDueOrUp: ReferralCover.shared.isUp || ReferralStore.shared.holdsRating
        )
        #if DEBUG
        // `-cloudfull-review-force`: entitled, old enough, and no earlier request, so a Debug build can show the prompt.
        if ProcessInfo.processInfo.arguments.contains(CloudfullApp.reviewForceArgument) {
            state.entitled = true
            state.installDate = now.addingTimeInterval(-2 * 24 * 60 * 60)
            state.lastRequestDate = nil
            state.lastRequestVersion = nil
        }
        #endif
        return state
    }
}

/// Calls SwiftUI's `requestReview` from a view that is on screen, each time
/// `ReviewPrompt` publishes a pending request.
private struct ReviewPromptHost: ViewModifier {
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var prompt = ReviewPrompt.shared

    func body(content: Content) -> some View {
        content.onChange(of: prompt.pendingTrigger) { _, trigger in
            guard let trigger, scenePhase == .active, prompt.pendingTrigger == trigger else { return }
            requestReview()
            prompt.markRequested(trigger)
        }
    }
}

extension View {
    /// Mount once, high in the tree, on a view that stays on screen.
    func reviewPromptHost() -> some View { modifier(ReviewPromptHost()) }
}
