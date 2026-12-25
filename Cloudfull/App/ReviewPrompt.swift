//
//  ReviewPrompt.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import StoreKit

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
        guard !state.isOnboarding, !state.isPaywallShown, !state.isSheetPresented else { return false }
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
/// waits 1.5 seconds, reads the screen again, and only then raises
/// `requestTick`. `ReviewPromptHost` (a view on screen) answers the tick with
/// SwiftUI's `requestReview` action.
@MainActor
final class ReviewPrompt: ObservableObject {
    static let shared = ReviewPrompt()

    /// Goes up by one for each request. The host view calls `requestReview`.
    @Published private(set) var requestTick = 0

    static let defaultDelay: Duration = .milliseconds(1500)

    private let store: ReviewPromptStore
    private let stateProvider: @MainActor (Date) -> ReviewPromptState
    private let delay: Duration
    private var waiting = false

    init(store: ReviewPromptStore = ReviewPromptStore(),
         delay: Duration = ReviewPrompt.defaultDelay,
         stateProvider: (@MainActor (Date) -> ReviewPromptState)? = nil) {
        self.store = store
        self.delay = delay
        self.stateProvider = stateProvider ?? { [store] now in Self.liveState(now: now, store: store) }
    }

    /// Call at the point where the action is known to have succeeded.
    func consider(_ trigger: ReviewPromptTrigger) {
        guard !waiting, ReviewPromptPolicy.shouldAsk(trigger, state: stateProvider(Date())) else { return }
        waiting = true
        Task { @MainActor in
            defer { waiting = false }
            try? await Task.sleep(for: delay)
            // The screen can change in 1.5 seconds (a sheet, the paywall). Read it again.
            let now = Date()
            let state = stateProvider(now)
            guard ReviewPromptPolicy.shouldAsk(trigger, state: state) else { return }
            store.recordRequest(date: now, version: state.currentVersion)
            Usage.shared.reviewRequested(trigger.analyticsKind)
            requestTick += 1
        }
    }

    private static func liveState(now: Date, store: ReviewPromptStore) -> ReviewPromptState {
        let entitlements = Entitlements.shared
        return ReviewPromptState(
            entitled: ReviewPromptPolicy.isEntitled(entitlements.access),
            installDate: UserDefaults.standard.object(forKey: Usage.installedAtKey) as? Date,
            now: now,
            lastRequestDate: store.lastRequestDate,
            lastRequestVersion: store.lastRequestVersion,
            currentVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            isOnboarding: OnboardingFlowStore.shared.state.isPresented(photos: PhotosAccess(PhotoLibraryService.shared.authStatus)),
            isPaywallShown: entitlements.paywallRequest != nil || entitlements.paywallOnScreen,
            isSheetPresented: HardCoverGuard.sheetIsOpen()
        )
    }
}

/// Calls SwiftUI's `requestReview` from a view that is on screen, each time
/// `ReviewPrompt` raises a request.
private struct ReviewPromptHost: ViewModifier {
    @Environment(\.requestReview) private var requestReview
    @ObservedObject private var prompt = ReviewPrompt.shared

    func body(content: Content) -> some View {
        content.onChange(of: prompt.requestTick) { _, _ in requestReview() }
    }
}

extension View {
    /// Mount once, high in the tree, on a view that stays on screen.
    func reviewPromptHost() -> some View { modifier(ReviewPromptHost()) }
}
