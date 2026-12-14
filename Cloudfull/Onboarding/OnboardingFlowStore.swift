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
import UserNotifications

/// Receives the analytics events of the flow. `Usage` is the live sink (see
/// the extension at the end of `Usage.swift`).
@MainActor
protocol OnboardingAnalyticsSink {
    func track(_ event: OnboardingAnalyticsEvent)
}

/// Drops every event.
struct NoOpOnboardingAnalytics: OnboardingAnalyticsSink {
    func track(_ event: OnboardingAnalyticsEvent) {}
}

/// The part of `DailyReminder` the flow uses. The store takes it as a
/// protocol so a test can see the order of the two calls.
@MainActor
protocol OnboardingReminder {
    func markAskAnsweredByOnboarding()
    func enable() async -> Bool
}

extension DailyReminder: OnboardingReminder {}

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
    /// `-cloudfull-onboarding-stage=<photos|walkthrough|notifications|subscribe|done>`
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
}

/// Owns the flow state, saves its stage, and runs the effects the reducer
/// asks for. Views send events and read `state`.
@MainActor
final class OnboardingFlowStore: ObservableObject {
    static let shared = OnboardingFlowStore()
    /// The UserDefaults key of the persisted `OnboardingStage`.
    nonisolated static let stageKey = "onboarding.flow.stage"

    /// The starting facts. Tests pass their own.
    struct Inputs {
        var photos: PhotosAccess
        var unlock: UnlockKnowledge
        var testShortcut: Bool
        var stageOverride: OnboardingStage?
        /// The video count the flow starts with. Nil: counted later.
        var videosFound: Int? = nil
    }

    @Published private(set) var state: OnboardingFlowState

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
    /// Counts the videos in the library (off the main thread when live).
    private let videoCounter: () async -> Int
    /// Raises the paywall for an entry. Tests record it.
    private let presentPaywall: (OnboardingPaywallEntry) -> Void
    /// Sends the ad "tutorial complete". Tests record it.
    private let adTutorial: () -> Void
    /// Set by `PermissionGateView`: was the feed under the onboarding already
    /// dealt? Read once, when the first-run flow ends. nil = no feed to read.
    var feedReadiness: (() -> (mode: Usage.Mode, ready: Bool)?)?

    init(defaults: UserDefaults = .standard,
         analytics: OnboardingAnalyticsSink? = nil,
         inputs: Inputs? = nil,
         reminder: OnboardingReminder? = nil,
         hold: FeedHold? = nil,
         holdReleaseDelay: Duration = .milliseconds(300),
         slideFallbackDelay: Duration = .milliseconds(800),
         videoCounter: (() async -> Int)? = nil,
         presentPaywall: ((OnboardingPaywallEntry) -> Void)? = nil,
         adTutorial: (() -> Void)? = nil) {
        let facts = inputs ?? Inputs(
            photos: PhotosAccess(PhotoLibraryService.shared.authStatus),
            unlock: Entitlements.shared.access.unlockKnowledge,
            testShortcut: OnboardingFlowLaunch.isTestShortcut,
            stageOverride: OnboardingFlowLaunch.stageOverride)
        if let override = facts.stageOverride, !facts.testShortcut {
            defaults.set(override.rawValue, forKey: Self.stageKey)
        }
        self.defaults = defaults
        self.analytics = analytics ?? Usage.shared
        self.reminder = reminder ?? DailyReminder.shared
        self.hold = hold ?? FeedHold.shared
        self.holdReleaseDelay = holdReleaseDelay
        self.slideFallbackDelay = slideFallbackDelay
        // A test store never reads the real library; it counts 0 unless the
        // test passes a counter.
        self.videoCounter = videoCounter
            ?? (inputs != nil ? { 0 } : { await WalkthroughLibrary.videoCount() })
        self.presentPaywall = presentPaywall ?? { entry in
            switch entry {
            case .onboardingEnd: Entitlements.shared.presentOnboardingPaywall()
            case .settings: Entitlements.shared.presentPaywall(from: .settings)
            }
        }
        self.adTutorial = adTutorial ?? { AdEvents.shared.tutorialCompleted() }
        var initial = OnboardingFlowState(
            stage: defaults.string(forKey: Self.stageKey).flatMap(OnboardingStage.init(rawValue:)),
            photos: facts.photos,
            unlock: facts.unlock,
            testShortcut: facts.testShortcut,
            videosFound: facts.videosFound)
        let effects = OnboardingFlow.reduce(&initial, .launched)
        self.state = initial
        run(effects)
        self.hold.set(initial.holdsFeed)
        if inputs == nil { refreshNotificationStatus() }
        if facts.photos == .full, !facts.testShortcut { requestVideoCount() }
    }

    // MARK: Events

    func send(_ event: OnboardingEvent) {
        let oldScreen = state.screen
        let wasTransitioning = state.isTransitioning
        var next = state
        let effects = OnboardingFlow.reduce(&next, event)
        if next != state { state = next }
        applyHold(next.holdsFeed)
        run(effects)
        // One step can leave the same screen with a new slide (welcome -> nil -> welcome):
        // the view sees no change then, so the fallback must arm.
        if next.isTransitioning, next.screen != oldScreen || !wasTransitioning { armSlideFallback() }
        switch event {
        case .photosChanged(.full) where !next.testShortcut, .replayRequested:
            requestVideoCount()
        default:
            break
        }
    }

    /// Counts the library's videos off the main thread, then tells the flow.
    /// Only the newest count is sent.
    private func requestVideoCount() {
        countToken += 1
        let token = countToken
        let counter = videoCounter
        Task { [weak self] in
            let n = await counter()
            guard let self, token == self.countToken else { return }
            self.send(.videosCounted(n))
        }
    }

    /// Settings: replay the whole onboarding, then come back to Settings.
    func startReplay() { send(.replayRequested) }

    /// Reads the iOS notification answer and sends it when it changed.
    func refreshNotificationStatus() {
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let answer: NotificationAnswer = status == .notDetermined ? .undecided : .answered
            if state.notifications != answer { send(.notificationsKnown(answer)) }
        }
    }

    // MARK: Effects

    /// Holding starts at once. Releasing waits for the overlay to fade out,
    /// so no video starts, and no sound plays, while the sky is still visible.
    private func applyHold(_ held: Bool) {
        holdToken += 1
        if held || holdReleaseDelay == .zero || !hold.isHeld {
            hold.set(held)
            return
        }
        let token = holdToken
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: holdReleaseDelay)
            guard token == holdToken else { return }
            hold.set(false)
        }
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
                    _ = await reminder.enable()
                    send(.notificationRequestFinished)
                }
            case .presentPaywall(let entry):
                presentPaywall(entry)
            case .tutorialCompleted:
                adTutorial()
            case .finished(let replay):
                // The overlay leaves and the feed hold lifts through `state`.
                // A first run also records whether the feed was ready.
                if !replay, let reading = feedReadiness?() {
                    Usage.shared.onboardingFeedRevealed(mode: reading.mode, ready: reading.ready)
                }
            case .track(let event):
                analytics.track(event)
            }
        }
    }
}
