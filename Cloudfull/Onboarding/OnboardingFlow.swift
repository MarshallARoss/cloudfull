//
//  OnboardingFlow.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

// The first-run onboarding as a pure state machine. It imports Foundation
// only: no view, no PhotoKit, no UserDefaults. `OnboardingFlowStore` feeds it
// events and runs the effects it returns, so every rule in the spec can be
// tested without a simulator.

/// How far a flow that started on this build got. Persisted as the raw
/// value. A missing value means no flow ever started on this build, and a
/// person with a missing value never sees a screen once Photos is answered.
enum OnboardingStage: String {
    case photos, notifications, subscribe, done
}

/// Photos authorization, reduced to what the flow needs.
/// Restricted and unknown values count as `denied`.
enum PhotosAccess: Equatable {
    case notDetermined, full, limited, denied
}

/// The iOS notification answer. Provisional and ephemeral count as answered.
enum NotificationAnswer: Equatable {
    case undecided, answered
}

/// What the access resolver knows. `.unknown` is "no facts yet" (no network on
/// a new install, or the first refresh after a launch has not finished).
enum UnlockKnowledge: Equatable {
    case unlocked, locked, unknown
}

/// Where the paywall is raised from.
enum OnboardingPaywallEntry: Equatable {
    case onboarding, settings
}

/// What the flow waits for. Taps are ignored while this is set.
enum OnboardingBusy: Equatable {
    case photos, notifications, paywall
}

struct OnboardingFlowState: Equatable {
    /// Nil: this build never started a flow here.
    var stage: OnboardingStage?
    var photos: PhotosAccess
    /// Nil: the iOS answer has not been read yet.
    var notifications: NotificationAnswer?
    /// What the access resolver says. Screen 6 is decided only from a settled
    /// answer; `.unknown` waits (see `routeSubscribe`).
    var unlock: UnlockKnowledge
    var isUnlocked: Bool { unlock == .unlocked }
    /// DEBUG only: the `-cloudfull-reset-deck-state` path for UI tests.
    var testShortcut: Bool
    /// What `OnboardingFlowView` shows. Not persisted.
    var screen: OnboardingScreen?
    var isReplay = false
    var busy: OnboardingBusy?
    /// True from a screen change until the view reports the slide is done.
    var isTransitioning = false

    init(stage: OnboardingStage?, photos: PhotosAccess, notifications: NotificationAnswer? = nil,
         isUnlocked: Bool = false, unlock: UnlockKnowledge? = nil, testShortcut: Bool) {
        self.stage = stage
        self.photos = photos
        self.notifications = notifications
        self.unlock = unlock ?? (isUnlocked ? .unlocked : .locked)
        self.testShortcut = testShortcut
    }

    /// True while the onboarding overlay must be on screen, given the live
    /// Photos answer. Limited and denied show the photo gates instead.
    func isPresented(photos live: PhotosAccess) -> Bool {
        if isReplay { return true }
        switch live {
        case .notDetermined: return true
        case .full:
            switch stage {
            case .photos?, .notifications?, .subscribe?: return true
            case .done?, nil: return false
            }
        case .limited, .denied: return false
        }
    }

    /// True while the feed must stay paused behind the onboarding.
    var holdsFeed: Bool {
        if isReplay { return true }
        switch stage {
        case .photos?, .notifications?, .subscribe?: return true
        case .done?, nil: return false
        }
    }
}

enum OnboardingEvent: Equatable {
    case launched
    case photosChanged(PhotosAccess)
    case notificationsKnown(NotificationAnswer)
    case accessChanged(isUnlocked: Bool)
    /// The resolver answer, with `.unknown` kept apart from `.locked`.
    case accessKnown(UnlockKnowledge)
    /// The wait for a settled access answer ran out: show screen 6.
    case accessWaitExpired
    /// `on` is the screen whose view sent the tap.
    case tapped(OnboardingButton, on: OnboardingScreen)
    /// The slide to this screen (nil: the sky alone) is done. A slide that was
    /// replaced by a newer one is stale and is ignored.
    case slideFinished(OnboardingScreen?)
    case photoRequestFinished
    case notificationRequestFinished
    case paywallClosed
    case replayRequested
}

enum OnboardingAnalyticsEvent: Equatable {
    case screenShown(OnboardingScreen)
    case screenLeft(OnboardingScreen, via: OnboardingButton)
    case autoSkipped(OnboardingScreen)
    /// The flow reached the part after the Photos question.
    case postPhotosStarted
    /// A launch continued an unfinished after-Photos part.
    case resumed
    case completed
    case replayFinished
}

enum OnboardingEffect: Equatable {
    case persist(OnboardingStage)
    case requestPhotoAccess
    case requestNotifications
    case presentPaywall(OnboardingPaywallEntry)
    case finished(replay: Bool)
    case track(OnboardingAnalyticsEvent)
}

enum OnboardingFlow {
    static func reduce(_ s: inout OnboardingFlowState, _ e: OnboardingEvent) -> [OnboardingEffect] {
        var m = Machine(s: s)
        m.handle(e)
        s = m.s
        return m.fx
    }
}

private extension OnboardingScreen {
    /// The screen after this one, for the Continue chain.
    var next: OnboardingScreen? {
        OnboardingScreen.allCases.first { $0.order == order + 1 }
    }
}

private struct Machine {
    var s: OnboardingFlowState
    var fx: [OnboardingEffect] = []

    // MARK: Helpers

    mutating func track(_ e: OnboardingAnalyticsEvent) { fx.append(.track(e)) }

    /// Shows a screen. A change of screen blocks taps until the slide is done.
    mutating func show(_ x: OnboardingScreen) {
        let changed = s.screen != x
        if changed { s.isTransitioning = true }
        s.screen = x
        if changed, !s.isReplay { track(.screenShown(x)) }
    }

    mutating func clearScreen() {
        s.screen = nil
        s.isTransitioning = false
    }

    mutating func leave(_ x: OnboardingScreen, _ b: OnboardingButton) {
        if !s.isReplay { track(.screenLeft(x, via: b)) }
    }

    mutating func setStage(_ x: OnboardingStage) {
        if s.stage != x {
            s.stage = x
            fx.append(.persist(x))
        }
    }

    mutating func routePostPhotos() {
        switch s.stage {
        case .notifications?:
            switch s.notifications {
            case .none:
                clearScreen()   // sky only, until the iOS answer is read
            case .undecided?:
                show(.notifications)
            case .answered?:
                track(.autoSkipped(.notifications))
                setStage(.subscribe)
                routeSubscribe()
            }
        case .subscribe?:
            routeSubscribe()
        case .photos?, .done?, nil:
            break
        }
    }

    mutating func routeSubscribe() {
        switch s.unlock {
        case .unlocked:
            track(.autoSkipped(.subscribe))
            finish()
        case .locked:
            show(.subscribe)
        case .unknown:
            // No facts yet: the sky alone, until the first settled answer
            // (`accessKnown`) or the store's short wait (`accessWaitExpired`).
            clearScreen()
        }
    }

    mutating func finish() {
        setStage(.done)
        clearScreen()
        s.busy = nil
        track(.completed)
        fx.append(.finished(replay: false))
    }

    /// Ends a replay. `completed` is true only when a replay button ends it
    /// (counted as `onboardingReplay.finished`); a Photos drop is not a finish.
    mutating func endReplay(completed: Bool = true) {
        s.isReplay = false
        clearScreen()
        s.busy = nil
        if completed { track(.replayFinished) }
        fx.append(.finished(replay: true))
    }

    // MARK: Events

    mutating func handle(_ e: OnboardingEvent) {
        switch e {
        case .launched:
            launched()
        case .photosChanged(let p):
            photosChanged(p)
        case .notificationsKnown(let n):
            s.notifications = n
            if s.stage == .notifications, s.screen == nil, !s.isReplay, s.isPresented(photos: s.photos) {
                routePostPhotos()
            }
        case .accessChanged(let u):
            accessKnown(u ? .unlocked : .locked)
        case .accessKnown(let k):
            accessKnown(k)
        case .accessWaitExpired:
            if s.stage == .subscribe, s.screen == nil, s.unlock == .unknown, !s.isReplay,
               s.isPresented(photos: s.photos) {
                show(.subscribe)
            }
        case .slideFinished(let target):
            if target == s.screen { s.isTransitioning = false }
        case .tapped(let b, let on):
            guard on == s.screen, s.busy == nil, s.screen != nil, !s.isTransitioning else { return }
            if s.isReplay { replayTap(b, on) } else { firstRunTap(b, on) }
        case .photoRequestFinished:
            if s.busy == .photos {
                s.busy = nil
                // A replay never waits for a Photos change event.
                if s.isReplay, s.screen == .allowAccess { show(.notifications) }
            }
        case .notificationRequestFinished:
            guard s.busy == .notifications else { return }
            s.busy = nil
            s.notifications = .answered
            if s.isReplay {
                show(.subscribe)
            } else {
                setStage(.subscribe)
                routeSubscribe()
            }
        case .paywallClosed:
            guard s.busy == .paywall else { return }
            if s.isReplay { endReplay() } else if s.photos == .full {
                finish()
            } else {
                // Photos dropped while the paywall was up: the flow is not done.
                s.busy = nil
            }
        case .replayRequested:
            guard !s.isPresented(photos: s.photos) else { return }
            s.isReplay = true
            s.screen = .welcome
            s.isTransitioning = false   // the overlay is built with this screen: no slide runs
        }
    }

    mutating func accessKnown(_ k: UnlockKnowledge) {
        s.unlock = k
        guard !s.isReplay, s.busy == nil else { return }
        if k == .unlocked, s.screen == .subscribe {
            // A settled unlock arrived while screen 6 shows: leave it.
            track(.autoSkipped(.subscribe))
            finish()
        } else if k != .unknown, s.stage == .subscribe, s.screen == nil,
                  s.isPresented(photos: s.photos) {
            // Screen 6 waited for the answer: route now.
            routeSubscribe()
        }
    }

    mutating func launched() {
        if s.testShortcut {
            setStage(.done)
            if s.photos == .notDetermined {
                s.screen = .allowAccess
                track(.screenShown(.allowAccess))
            } else {
                s.screen = nil
            }
            s.isTransitioning = false
            return
        }
        switch (s.photos, s.stage) {
        case (.notDetermined, _):
            setStage(.photos)
            s.screen = .welcome
            track(.screenShown(.welcome))
        case (.full, .photos?):
            // Access was granted outside the app.
            setStage(.notifications)
            track(.postPhotosStarted)
            routePostPhotos()
        case (.full, .notifications?), (.full, .subscribe?):
            track(.resumed)
            routePostPhotos()
        default:
            s.screen = nil
        }
        // No slide runs on the first frame: no view exists yet.
        s.isTransitioning = false
    }

    mutating func photosChanged(_ p: PhotosAccess) {
        guard p != s.photos else { return }
        s.photos = p
        if s.isReplay {
            // The overlay of a replay sits on top of the feed. Without full
            // access there is no feed and no paywall cover, so a stuck replay
            // would hide the photo gate: end it (not counted as finished),
            // then let the first-run rules below place the person.
            if p == .full { return }
            endReplay(completed: false)
        }
        if s.testShortcut {
            s.busy = nil
            if p == .notDetermined { show(.allowAccess) } else { clearScreen() }
            return
        }
        switch p {
        case .notDetermined:
            // A privacy reset while the app runs.
            setStage(.photos)
            show(.welcome)
        case .full:
            switch s.stage {
            case .photos?:
                s.busy = nil
                setStage(.notifications)
                track(.postPhotosStarted)
                routePostPhotos()
            case .notifications?, .subscribe?:
                routePostPhotos()
            case .done?, nil:
                clearScreen()
            }
        case .limited, .denied:
            s.busy = nil
            clearScreen()   // the photo gate shows; the stage stays as it is
        }
    }

    // MARK: Taps

    mutating func firstRunTap(_ b: OnboardingButton, _ on: OnboardingScreen) {
        switch (b, on) {
        case (.continue, .welcome), (.continue, .whatItDoes), (.continue, .howItWorks):
            guard let next = on.next else { return }
            leave(on, b)
            show(next)
        case (.continue, .allowAccess):
            leave(on, b)
            s.busy = .photos
            fx.append(.requestPhotoAccess)
        case (.enableNotifications, .notifications):
            leave(on, b)
            s.busy = .notifications
            fx.append(.requestNotifications)
        case (.skip, .notifications):
            leave(on, b)
            setStage(.subscribe)
            routeSubscribe()
        case (.subscribeNow, .subscribe):
            leave(on, b)
            s.busy = .paywall
            fx.append(.presentPaywall(.onboarding))
        case (.tryItFirst, .subscribe):
            leave(on, b)
            finish()
        default:
            break
        }
    }

    mutating func replayTap(_ b: OnboardingButton, _ on: OnboardingScreen) {
        switch (b, on) {
        case (.continue, .welcome), (.continue, .whatItDoes), (.continue, .howItWorks):
            if let next = on.next { show(next) }
        case (.continue, .allowAccess):
            if s.photos == .notDetermined {
                s.busy = .photos
                fx.append(.requestPhotoAccess)
            } else {
                show(.notifications)
            }
        case (.enableNotifications, .notifications):
            if s.notifications == .undecided {
                s.busy = .notifications
                fx.append(.requestNotifications)
            } else {
                show(.subscribe)
            }
        case (.skip, .notifications):
            show(.subscribe)
        case (.subscribeNow, .subscribe):
            if s.isUnlocked {
                endReplay()
            } else {
                s.busy = .paywall
                fx.append(.presentPaywall(.settings))
            }
        case (.tryItFirst, .subscribe):
            endReplay()
        default:
            break
        }
    }
}
