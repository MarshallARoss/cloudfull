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

extension Access {
    /// A SETTLED unlock. `.unknown` is unlocked for the rest of the app, but
    /// the first-run screen 6 treats it as not unlocked yet (see the build
    /// log: spec conflict).
    var isUnlockedForOnboarding: Bool { isUnlocked && self != .unknown }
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
    /// `-cloudfull-onboarding-stage=<photos|notifications|subscribe|done>`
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
        var isUnlocked: Bool
        var testShortcut: Bool
        var stageOverride: OnboardingStage?
    }

    @Published private(set) var state: OnboardingFlowState

    private let defaults: UserDefaults
    private let analytics: OnboardingAnalyticsSink
    private var slideToken = 0
    /// Set by `PermissionGateView`: was the feed under the onboarding already
    /// dealt? Read once, when the first-run flow ends. nil = no feed to read.
    var feedReadiness: (() -> (mode: Usage.Mode, ready: Bool)?)?

    init(defaults: UserDefaults = .standard,
         analytics: OnboardingAnalyticsSink? = nil,
         inputs: Inputs? = nil) {
        let facts = inputs ?? Inputs(
            photos: PhotosAccess(PhotoLibraryService.shared.authStatus),
            isUnlocked: Entitlements.shared.access.isUnlockedForOnboarding,
            testShortcut: OnboardingFlowLaunch.isTestShortcut,
            stageOverride: OnboardingFlowLaunch.stageOverride)
        if let override = facts.stageOverride, !facts.testShortcut {
            defaults.set(override.rawValue, forKey: Self.stageKey)
        }
        self.defaults = defaults
        self.analytics = analytics ?? Usage.shared
        var initial = OnboardingFlowState(
            stage: defaults.string(forKey: Self.stageKey).flatMap(OnboardingStage.init(rawValue:)),
            photos: facts.photos,
            isUnlocked: facts.isUnlocked,
            testShortcut: facts.testShortcut)
        let effects = OnboardingFlow.reduce(&initial, .launched)
        self.state = initial
        run(effects)
        FeedHold.shared.set(initial.holdsFeed)
        if inputs == nil { refreshNotificationStatus() }
    }

    // MARK: Events

    func send(_ event: OnboardingEvent) {
        let oldScreen = state.screen
        var next = state
        let effects = OnboardingFlow.reduce(&next, event)
        if next != state { state = next }
        FeedHold.shared.set(next.holdsFeed)
        run(effects)
        if next.isTransitioning, next.screen != oldScreen { armSlideFallback() }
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

    /// A slide that never reports its end (Reduce Motion, nothing to
    /// animate) must not block taps for good.
    private func armSlideFallback() {
        slideToken += 1
        let token = slideToken
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, token == self.slideToken, self.state.isTransitioning else { return }
            self.send(.slideFinished)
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
                    send(.photoRequestFinished)
                }
            case .requestNotifications:
                Task {
                    // Mark the in-app ask answered BEFORE the iOS box: a quit
                    // during the box must still silence the card for good.
                    DailyReminder.shared.markAskAnsweredByOnboarding()
                    await DailyReminder.shared.enable()
                    send(.notificationRequestFinished)
                }
            case .presentPaywall(let entry):
                switch entry {
                case .onboarding: Entitlements.shared.presentOnboardingPaywall()
                case .settings: Entitlements.shared.presentPaywall(from: .settings)
                }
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
