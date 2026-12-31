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
/// `walkthrough` sits between `photos` and `notifications`; no older raw
/// value changed, so a stage saved by an earlier build still resumes on a
/// valid screen. `feed` (1.3.15, new B only): the first part is done, the
/// screens after the first Empty Bin (the "tail") did not start yet. In new B, `walkthrough` means "Keep the best" is
/// up (the first part), and `subscribe` means the paywall step started: it has no screen of its own.
enum OnboardingStage: String {
    case photos, walkthrough, feed, notifications, subscribe, done
}

/// The once-per-install walk-through analytics already sent on a first run:
/// K1 steps (the first `end` wins), F2 and F7.
struct WalkthroughCounted: Equatable {
    var steps: Set<WalkthroughStep> = []
    var startWritten = false
    var endWritten = false
    /// K30 and K31 (the walk-through's real share): at most once per install.
    var shareOpenedWritten = false
    var shareWritten = false
}

/// Photos authorization, reduced to what the flow needs.
/// Restricted and unknown values count as `denied`.
enum PhotosAccess: Equatable {
    case notDetermined, full, limited, denied

    /// True when the app can read photos: full access, or limited access (1.3.8).
    /// Limited access passes through the flow exactly like full access.
    var canReadPhotos: Bool { self == .full || self == .limited }
}

/// The iOS notification status, reduced to what the flow needs (1.3.6). Authorized, provisional and ephemeral are
/// `allowed`; `denied` means iOS's one popup is already used (or the person turned it off in Settings), so the
/// only way to turn it on is the app's notification settings.
enum NotificationAnswer: Equatable {
    case undecided, allowed, denied
}

/// What the access resolver knows. `.unknown` is "no facts yet" (no network on
/// a new install, or the first refresh after a launch has not finished).
enum UnlockKnowledge: Equatable {
    case unlocked, locked, unknown
}

/// Where the paywall is raised from.
/// `onboardingEnd` is the Continue on "Keep the best" (path A and old B), and in new B the paywall step after
/// Notifications; `settings` is the same button in a Settings replay.
enum OnboardingPaywallEntry: Equatable {
    case onboardingEnd
    /// The paywall at the end of the onboarding that a never-paid person sees again at a cold launch.
    case hardReplay
}

/// What the flow waits for. Taps are ignored while this is set.
enum OnboardingBusy: Equatable {
    case photos, notifications, paywall
    /// "The money part" waits for the settled facts (a spinner on the button) before it knows whether a paywall shows.
    case facts
    /// New B, the paywall step: the gate is hard and the library estimate is not decided yet.
    case estimate
}

struct OnboardingFlowState: Equatable {
    /// Nil: this build never started a flow here.
    var stage: OnboardingStage?
    var photos: PhotosAccess
    /// Nil: the iOS answer has not been read yet.
    var notifications: NotificationAnswer?
    /// The person tapped Enable on the Notifications screen with the status `denied`, and the app opened its iOS
    /// notification settings. The next status read that says `allowed` continues the flow. Not persisted.
    var notificationSettingsOpened = false
    /// True from the Enable tap on a denied status until the app has opened the settings page. A second tap in that
    /// moment is ignored. Not persisted.
    var notificationSettingsOpening = false
    /// What the access resolver says. Screen 6 is skipped only for a settled
    /// unlock; `.locked` and `.unknown` both show it (see `routeSubscribe`).
    var unlock: UnlockKnowledge
    var isUnlocked: Bool { unlock == .unlocked }
    /// DEBUG only: the `-cloudfull-reset-deck-state` path for UI tests.
    var testShortcut: Bool
    /// What `OnboardingFlowView` shows. Not persisted.
    var screen: OnboardingScreen?
    var isReplay = false
    /// True when the replay was started by the hard paywall rule (a never-paid person at a cold
    /// launch), not from Settings. Skips the Allow access screen when Photos is already full and ends
    /// on the onboarding-end paywall, which is the hard one.
    var hardReplay = false
    /// True while the gate says HARD (a settled never-paid person). Sent by the view from `Entitlements.gate`.
    var gateHard = false
    /// The paywall that "The money part" raises once the facts settle HARD.
    var pendingPaywall: OnboardingPaywallEntry?
    var busy: OnboardingBusy?
    /// True from a screen change until the view reports the slide is done.
    var isTransitioning = false
    /// How many videos the library holds. Nil: not counted yet. Stage
    /// `walkthrough` shows the sky alone until the count arrives.
    var videosFound: Int?
    /// New B: Continue came before the video count. The feed is on screen, but its gate waits for the count and the
    /// filter. Not persisted: a relaunch at `.feed` starts the feed at once.
    var feedWaitsForCount = false
    /// New B, the paywall step: the sky alone, while it waits.
    var waitsOnSky: Bool { screen == nil && (busy == .facts || busy == .estimate) }
    /// The letter of the A/B test of the first minutes. On `.b` the first run has no walk-through. Replays ignore it.
    var startPath: StartPath = .a
    /// New B (`StartPathStore.isNewB`): three screens, then the feed; the other screens come after the first Empty Bin.
    var isNewB = false
    /// New B: the bin was emptied and the screens after it did not start yet. Not persisted here
    /// (`StartPathStore.tailIsOwed` is the saved truth).
    var tailIsOwed = false
    /// New B: the screens after the first Empty Bin are the ones up.
    var inTail: Bool { isNewB && (stage == .notifications || stage == .subscribe) }
    /// The walk-through step the view reached last. Not persisted.
    var walkthroughStep: WalkthroughStep?
    /// True once the walk-through ended and shows its Continue.
    var walkthroughEnded = false
    /// True when the walk-through shows its Continue before the end
    /// (VoiceOver). Continue works; nothing counts as an end.
    var walkthroughContinueEarly = false
    /// True when the walk-through's Continue may be tapped.
    var walkthroughCanContinue: Bool { walkthroughEnded || walkthroughContinueEarly }
    /// True once video 1 showed a real first frame in this run (`.started`).
    /// F7 is measured from that frame, so it is written only then.
    var walkthroughStartedThisRun = false
    /// What the walk-through already counted on this install (persisted by
    /// the store), so a restart or a relaunch never counts it again.
    var walkthroughCounted = WalkthroughCounted()
    /// The savings path decision: nil until the store has one. Not persisted, and never written to disk.
    var savingsDecision: SavingsDecision?
    /// The variant of the savings path: the saved one, else drawn in memory by the store. It goes to disk only when
    /// the path is about to show (`savingsPathStarted`).
    var savingsVariant: SavingsVariant = .chat
    /// True once the estimate was started (or skipped for Limited access) in this process. Not persisted.
    var savingsEstimateStarted = false
    /// The offer the savings path shows, when the decision is `show`.
    var savingsOffer: SavingsOffer? {
        if case .show(let offer)? = savingsDecision { return offer }
        return nil
    }

    init(stage: OnboardingStage?, photos: PhotosAccess, notifications: NotificationAnswer? = nil,
         unlock: UnlockKnowledge = .locked, testShortcut: Bool, videosFound: Int? = nil,
         walkthroughCounted: WalkthroughCounted = WalkthroughCounted(), savingsVariant: SavingsVariant = .chat) {
        self.savingsVariant = savingsVariant
        self.walkthroughCounted = walkthroughCounted
        self.stage = stage
        self.photos = photos
        self.notifications = notifications
        self.unlock = unlock
        self.testShortcut = testShortcut
        self.videosFound = videosFound
    }

    /// True while the onboarding overlay must be on screen, given the live
    /// Photos answer. Denied shows the photo gate instead (limited passes through like full, 1.3.8).
    func isPresented(photos live: PhotosAccess) -> Bool {
        if isReplay { return true }
        switch live {
        case .notDetermined: return true
        case .full, .limited:
            switch stage {
            case .photos?, .walkthrough?, .notifications?, .subscribe?: return true
            case .feed?, .done?, nil: return false
            }
        case .denied: return false
        }
    }

    /// True when the feed under the onboarding may start loading (the deck's
    /// index and warm window, the bin). A first run keeps the feed idle
    /// through the Photos answer and the walk-through, so they have the
    /// phone to themselves. It starts at stage `notifications`, which the
    /// flow reaches at once when the walk-through is skipped, and at
    /// `subscribe` when the notifications screen is skipped. New B starts it
    /// behind "Keep the best", once the videos are counted, so it is ready at
    /// Continue; a Continue that comes first keeps it closed until the count
    /// (`feedWaitsForCount`). A finished
    /// person (`done`), a person this build never started a flow for
    /// (`nil`), a replay and the UI-test shortcut start the feed at once.
    /// Photos access is not part of the rule: no feed mounts under denied
    /// access, and a switch back to full resumes the same stage.
    var feedMayStart: Bool {
        if isReplay || testShortcut { return true }
        switch stage {
        case .photos?: return false
        case .walkthrough?: return isNewB && videosFound != nil   // "Keep the best" is up: the feed loads behind it
        case .feed?: return !feedWaitsForCount
        case .notifications?, .subscribe?, .done?, nil: return true
        }
    }

    /// True when the album list may be fetched in the background: not
    /// during a first run (the feed reveal at the end of the flow does it).
    var albumsMayPrewarm: Bool {
        if testShortcut { return true }
        switch stage {
        case .feed?, .done?, nil: return true
        case .photos?, .walkthrough?, .notifications?, .subscribe?: return false
        }
    }

    /// True while the feed must stay paused behind the onboarding.
    var holdsFeed: Bool {
        if isReplay { return true }
        switch stage {
        case .photos?, .walkthrough?, .notifications?, .subscribe?: return true
        case .feed?, .done?, nil: return false
        }
    }
}

enum OnboardingEvent: Equatable {
    case launched
    case photosChanged(PhotosAccess)
    case notificationsKnown(NotificationAnswer)
    /// The resolver answer, with `.unknown` kept apart from `.locked`.
    case accessKnown(UnlockKnowledge)
    /// `on` is the screen whose view sent the tap.
    case tapped(OnboardingButton, on: OnboardingScreen)
    /// The slide to this screen (nil: the sky alone) is done. A slide that was
    /// replaced by a newer one is stale and is ignored.
    case slideFinished(OnboardingScreen?)
    case photoRequestFinished
    case notificationRequestFinished
    /// The app finished opening its notification settings page (the second Enable tap works again).
    case notificationSettingsOpenFinished
    case paywallClosed
    case replayRequested
    /// A never-paid person at a cold launch (the gate is hard): the onboarding again, from the first page.
    case hardGateRestart
    /// The gate changed (`true` = HARD).
    case gateChanged(isHard: Bool)
    /// "The money part" waited long enough for the facts: the person stays FULL (fail open).
    case factsWaitTimedOut
    /// A clean look settled the facts as FULL (a current plan, or nothing that keeps the person out): the money-part
    /// wait ends at once and the person goes in (1.3.5). The hard path is unchanged (`gateChanged(isHard: true)`).
    case factsSettledFull
    /// A payment was found (a paid record, a cleared verdict) while the restart is up: it ends at once.
    case hardReplayVoided
    /// The store knows the letter of this install. It comes before the video count of a first run.
    case startPathKnown(StartPath)
    /// The store counted the videos in the library.
    case videosCounted(Int)
    /// A report from the walk-through view.
    case walkthrough(WalkthroughReport)
    /// The store has the savings path decision: show an offer, or skip with a reason. The first answer wins.
    case savingsDecided(SavingsDecision)
    /// The App Store country or the products changed while the path was up: the same path with the new prices.
    case savingsOfferChanged(SavingsOffer)
    /// The same change, and the path can no longer show its amounts: the price screen, with nothing from the path.
    case savingsOfferLost
    /// The same change before the path started: the offer is dropped, and the store decides again.
    case savingsDecisionDropped
    /// New B: the first Empty Bin deleted something ("You cleared" comes now).
    case firstBinEmptied
    /// New B: "You cleared" was closed (or its sheet went away): the screens after it start.
    case tailDue
}

/// The steps of the tail: the screens new B shows after the first Empty Bin, in their order. The raw values are
/// the values of the install fact `start.later.stage`, which only moves forward. `subscribe` is the start of the paywall
/// step: it has no screen.
enum LaterStage: String, CaseIterable, Comparable {
    case notifications, subscribe, savings, price, done

    static func < (a: LaterStage, b: LaterStage) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

enum OnboardingAnalyticsEvent: Equatable {
    case screenShown(OnboardingScreen)
    case screenLeft(OnboardingScreen, via: OnboardingButton)
    case autoSkipped(OnboardingScreen)
    /// A screen that was shown ended with no tap: a settled unlock arrived
    /// while it showed.
    case closedByUnlock(OnboardingScreen)
    /// The flow reached the part after the Photos question.
    case postPhotosStarted
    /// A launch continued an unfinished after-Photos part.
    case resumed
    case completed
    case replayFinished
    /// A cold launch showed the onboarding again because the hard paywall rule held. `onboarding.replay`.
    case hardGateReplay
    /// "The money part" waited for the facts and they never settled: the person was let in (fail open).
    case moneyPartFailOpen
    /// F1: the walk-through route decided (shown or skipped).
    case walkthroughVideosFound(VideosFound)
    /// K1: a walk-through step's window started (`end` = Continue shows).
    case walkthroughStep(WalkthroughStep)
    /// K2: a tap during that step, before Continue shows.
    case walkthroughTap(WalkthroughStep)
    /// K5: a chosen video did not load in time.
    case walkthroughMediaFailed
    /// K30: the walk-through's real share sheet appeared.
    case walkthroughShareOpened
    /// K31: where the walk-through's share went (`cancelled` included).
    case walkthroughShare(Usage.ShareTarget)
    /// F2: ms from the screen showing to the first frame playing.
    case walkthroughStartMs(Int)
    /// F7: whole seconds from the first frame to `end`.
    case walkthroughSecondsToEnd(Int)
    /// K11: the stage a launch resumed at.
    case resumedAt(OnboardingStage)
    /// The person tapped Skip on the walk-through (the step shown at the tap;
    /// nil: no step had started yet, the videos were still loading).
    case walkthroughSkip(WalkthroughStep?)
    /// Whole seconds from the first frame to the Skip tap.
    case walkthroughSkipSeconds(Int)
    /// The end was reached with the "Share with a friend" link visible.
    case walkthroughShareLinkShown
    /// The person tapped the "Share with a friend" link.
    case walkthroughShareLinkTap
    /// The video count did not answer in time (the walk-through is skipped).
    case walkthroughCountTimedOut
    /// Milliseconds the video count took to answer.
    case walkthroughCountMs(Int)
    /// The first count was 0, so the library was counted again; the second answer, in the analytics buckets (1.3.5).
    case walkthroughRecount(VideosFound)
    /// Enable was tapped with the status denied: the app's notification settings opened (1.3.6).
    case notificationSettingsOpened
    /// The person came back from iOS Settings with notifications on (1.3.6).
    case notificationAllowedFromSettings
    /// The paywall is due from "Keep the best", or in new B from the paywall step (hard gate): the savings path shows,
    /// or it is skipped.
    case savingsDue(SavingsDueOutcome, replay: Bool)
    /// The estimator finished: its time in milliseconds.
    case savingsEstimateMs(Int)
    /// The estimate was still running when the paywall was due, or at its safety limit.
    case savingsEstimateTimedOut
    /// Too few file sizes could be read for an estimate.
    case savingsEstimateFewSamples
    /// New B: the tail began (Notifications is due after You cleared). `start.later.started`.
    case laterStarted
    /// New B: the tail reached this step.
    case laterStage(LaterStage)
    /// New B: a launch continued an unfinished tail, at this stage.
    case laterResumed(OnboardingStage)
    /// New B: the tail ended in the app (the price at its end was closed or bought, the person already has a plan, or
    /// the store never answered).
    case laterDone
}

enum OnboardingEffect: Equatable {
    case persist(OnboardingStage)
    case requestPhotoAccess
    case requestNotifications
    /// Open the app's notification settings in iOS Settings.
    case openNotificationSettings
    /// Saved on the phone, so a cold launch after iOS ended the app while the person was in Settings still knows.
    case persistNotificationSettingsOpened(Bool)
    /// Notifications were turned on in iOS Settings: schedule the daily reminder (no popup, the status is allowed).
    case enableReminderAfterSettings
    case presentPaywall(OnboardingPaywallEntry)
    /// Start the wait (about 10 s) for the settled facts; `factsWaitTimedOut` follows if they never settle.
    case waitForFacts
    /// New B, the paywall step: start the short wait for the library estimate; `savingsDecided` ends it.
    case waitForEstimate
    case finished(replay: Bool)
    case track(OnboardingAnalyticsEvent)
    /// The walk-through ended on a first run: the ad "tutorial complete".
    case tutorialCompleted
    /// Start the library size estimate and the storefront read for the savings path (once per process).
    case startSavingsEstimate
    /// The savings path is about to show: save its variant (when none is saved) and the plan it needs.
    case savingsPathStarted(SavingsVariant, ICloudTier)
    /// The paywall after the savings path: the same paywall as `presentPaywall`, with the yearly saving as the band text.
    case presentSavingsPaywall(entry: OnboardingPaywallEntry, band: SavingsPathBand)
    /// New B: ask the store for the facts now, with no wait and no spinner.
    case settleFactsQuietly
    /// New B: a price that is still up must not cover the screens of the tail.
    case clearPrice
    /// New B: the first part is done and the feed opens.
    case firstPartDone
    /// New B: the screens after the first Empty Bin are done.
    case tailFinished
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
    /// The screen after this one, for the Continue chain. It never leads into the savings path or through it
    /// (`afterSavings` does that).
    var next: OnboardingScreen? {
        OnboardingScreen.allCases.first { $0.order == order + 1 && !$0.isSavingsPath }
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
        if changed, countsFirstRun { track(.screenShown(x)) }
    }

    /// First-run screen analytics count. Not in a replay, and not for a
    /// person who finished onboarding (stage `done`: a privacy reset shows
    /// Allow access only). The same for new B at the feed or in the tail.
    var countsFirstRun: Bool {
        !s.isReplay && s.stage != .done && s.stage != .feed && !(s.inTail && s.photos == .notDetermined)
    }

    mutating func clearScreen() {
        s.screen = nil
        s.isTransitioning = false
    }

    mutating func leave(_ x: OnboardingScreen, _ b: OnboardingButton) {
        if countsFirstRun { track(.screenLeft(x, via: b)) }
    }

    mutating func setStage(_ x: OnboardingStage) {
        if s.stage != x {
            s.stage = x
            fx.append(.persist(x))
            if x == .subscribe, s.isNewB { track(.laterStage(.subscribe)) }
        }
        // The stage `notifications` is reached on every route (Continue, Skip, auto-skip), so this is one of the
        // moments that starts the library estimate for the numbers screen.
        if x == .notifications { startSavingsEstimate() }
    }

    /// Starts the estimate for the numbers screen, once per process, on a first run or a hard replay. A first run
    /// calls this as soon as Photos access is known (`photosChanged`, `launched`), a hard replay at its restart
    /// (`hardGateRestart`); later calls are fallbacks. Not
    /// under the UI-test shortcut, not in a Settings replay, and not for a settled unlock. Full access starts the estimate.
    /// Limited access decides `noFullAccess` at once and reads nothing.
    ///
    /// New B never starts it in the first part: the library is measured after the first Empty Bin, when it is smaller.
    mutating func startSavingsEstimate() {
        guard !s.savingsEstimateStarted, !s.testShortcut, !s.isUnlocked else { return }
        guard !s.isReplay || s.hardReplay else { return }
        guard !s.isNewB || s.tailIsOwed || s.inTail else { return }
        switch s.photos {
        case .full:
            s.savingsEstimateStarted = true
            fx.append(.startSavingsEstimate)
        case .limited:
            s.savingsEstimateStarted = true
            s.savingsDecision = .skip(.noFullAccess)
        case .notDetermined, .denied:
            return
        }
    }

    /// Forgets the "Limited access" decision. True when there was one.
    mutating func dropNoFullAccess() -> Bool {
        guard case .skip(.noFullAccess)? = s.savingsDecision else { return false }
        s.savingsDecision = nil
        s.savingsEstimateStarted = false
        return true
    }

    /// The paywall is due (hard gate only). A ready offer shows the savings path first. Never waits.
    mutating func paywallDue(_ entry: OnboardingPaywallEntry) {
        s.pendingPaywall = entry
        // The gate turned hard while the path's last button waited for the facts: the band paywall, not the plain
        // one. The visit was already counted when the path showed, so this branch does not count it again.
        if s.screen?.isSavingsPath == true, case .show(let offer)? = s.savingsDecision {
            s.busy = .paywall
            fx.append(.presentSavingsPaywall(entry: entry, band: offer.band))
            return
        }
        // From "Keep the best", or in new B from the paywall step, which has no screen.
        guard s.screen == .subscribe || s.inTail else {
            s.busy = .paywall
            fx.append(.presentPaywall(entry))
            return
        }
        // New B: the estimate still runs. The price waits for it for a short time.
        if s.inTail, s.savingsDecision == nil, s.savingsEstimateStarted {
            s.busy = .estimate
            fx.append(.waitForEstimate)
            return
        }
        if case .show(let offer)? = s.savingsDecision {
            s.busy = nil
            fx.append(.savingsPathStarted(s.savingsVariant, offer.fits))
            track(.savingsDue(.shown(offer, s.savingsVariant), replay: s.isReplay))
            if s.inTail { track(.laterStage(.savings)) }
            show(.savingsPay)
        } else {
            let reason: SavingsSkipReason
            if case .skip(let skip)? = s.savingsDecision { reason = skip } else { reason = .notReady }
            // Final: an estimate that ends later must not raise the savings path or change the outcome.
            if s.savingsDecision == nil { s.savingsDecision = .skip(reason) }
            track(.savingsDue(.skipped(reason), replay: s.isReplay))
            s.busy = .paywall
            fx.append(.presentPaywall(entry))
        }
    }

    /// A button of a savings path screen: the next screen of the variant; after the last one the paywall with the
    /// band. The path screen stays under the cover. A person the gate no longer keeps out (it changed while the path
    /// was up) waits for the facts like "The money part" does.
    mutating func savingsTap(_ on: OnboardingScreen) {
        guard case .show(let offer)? = s.savingsDecision else { return }
        leave(on, .continue)
        if let next = OnboardingScreen.afterSavings(on, variant: s.savingsVariant) {
            show(next)
            return
        }
        let entry = s.pendingPaywall ?? .onboardingEnd
        if s.gateHard {
            s.busy = .paywall
            fx.append(.presentSavingsPaywall(entry: entry, band: offer.band))
        } else {
            s.busy = .facts
            fx.append(.waitForFacts)
        }
    }

    /// True on "Keep the best", on the savings path and at new B's paywall step: the places a paywall comes from.
    var onPaywallStep: Bool {
        s.screen == .subscribe || s.screen?.isSavingsPath == true || (s.inTail && s.stage == .subscribe)
    }

    /// Enable with the status `denied`: open the app's notification settings and wait for the person to come back.
    mutating func openNotificationSettings() {
        guard !s.notificationSettingsOpening else { return }   // a double tap while the open is in flight
        s.notificationSettingsOpening = true
        s.notificationSettingsOpened = true
        fx.append(.persistNotificationSettingsOpened(true))
        if countsFirstRun { track(.notificationSettingsOpened) }
        fx.append(.openNotificationSettings)
    }

    mutating func routePostPhotos() {
        switch s.stage {
        case .walkthrough?:
            if s.isNewB {
                show(.subscribe)   // "Keep the best"; the count opens the feed behind it
                return
            }
            guard let count = s.videosFound else {
                clearScreen()   // sky only, until the videos are counted
                return
            }
            track(.walkthroughVideosFound(VideosFound(count: count)))
            if count >= 3, s.startPath == .a {
                if s.screen != .walkthrough { resetWalkthrough() }
                show(.walkthrough)
            } else {
                if count < 3 { track(.autoSkipped(.walkthrough)) }   // path B leaves the tutorial out by plan: no skip
                setStage(.notifications)
                routePostPhotos()
            }
        case .notifications?:
            startSavingsEstimate()   // a launch that resumes here has not started it yet
            switch s.notifications {
            case .none:
                clearScreen()   // sky only, until the iOS answer is read
            case .undecided?, .denied?:
                // Denied: iOS's one popup is used, so Enable opens the app's notification settings (see `firstRunTap`).
                show(.notifications)
            case .allowed?:
                track(.autoSkipped(.notifications))
                setStage(.subscribe)
                routeSubscribe()
            }
        case .subscribe?:
            startSavingsEstimate()   // a launch that resumes here has not started it yet
            routeSubscribe()
        case .photos?, .feed?, .done?, nil:
            break
        }
    }

    mutating func routeSubscribe() {
        switch s.unlock {
        case .unlocked:
            track(.autoSkipped(.subscribe))
            finish()
        case .locked, .unknown:
            guard s.isNewB else {
                // No facts yet counts as locked: screen 6 shows at once. A settled
                // unlock that arrives later closes it (`accessKnown`).
                show(.subscribe)
                return
            }
            // New B saw "Keep the best" before the feed: here the paywall step starts, with the sky alone while it
            // waits. The step runs already (Limited became full in the middle of it): no second price.
            guard s.busy != .facts, s.busy != .estimate, s.busy != .paywall else { return }
            clearScreen()
            moneyPart(entry: .onboardingEnd)
        }
    }

    mutating func finish() {
        let tail = s.inTail   // read BEFORE `setStage`
        setStage(.done)
        clearScreen()
        s.busy = nil
        if tail {
            track(.laterDone)
            fx.append(.tailFinished)
        } else {
            track(.completed)
            fx.append(.finished(replay: false))
        }
    }

    /// New B: the end of the first part, at Continue on "Keep the best": the feed opens with no screen over it.
    mutating func endFirstPart() {
        s.feedWaitsForCount = s.videosFound == nil   // before `setStage`
        setStage(.feed)
        clearScreen()
        s.busy = nil
        track(.completed)          // the ONLY time for new B
        fx.append(.firstPartDone)
        startTailIfOwed()          // normally does nothing
    }

    /// New B: the screens after the first Empty Bin, when they are owed and can show.
    mutating func startTailIfOwed() {
        guard s.isNewB, s.tailIsOwed, s.stage == .feed, !s.isReplay, !s.testShortcut, s.photos.canReadPhotos else { return }
        s.busy = nil
        fx.append(.clearPrice)         // a price that is still up must not cover the Notifications screen
        track(.laterStarted)
        setStage(.notifications)       // persists; starts the estimate if it does not run yet
        s.tailIsOwed = false
        track(.laterStage(.notifications))
        routePostPhotos()              // Notifications, or the paywall step when they are on, or done for a payer
        s.isTransitioning = false      // a new overlay has no slide: the buttons work at once
    }

    /// The screen after Allow access in a replay: the walk-through when the
    /// library holds 3 or more videos, else Notifications.
    /// An unknown count waits on the sky, as the first run does; the count
    /// (`videosCounted`) then decides.
    mutating func showAfterAccessInReplay() {
        if s.isNewB {
            // New B has no walk-through, so it needs no count.
            if isNewBReplay { show(.subscribe) } else { showNotificationsInReplay() }
            return
        }
        guard let count = s.videosFound else {
            clearScreen()
            return
        }
        if count >= 3 {
            resetWalkthrough()
            show(.walkthrough)
        } else {
            showNotificationsInReplay()
        }
    }

    /// The Notifications screen in a replay follows the same rule as the first run (1.3.6): allowed skips it, not
    /// decided shows it (the popup), denied shows it (Enable opens the notification settings). Unread shows it.
    mutating func showNotificationsInReplay() {
        if s.notifications == .allowed {
            afterNotificationsInReplay()
        } else {
            show(.notifications)
        }
    }

    /// The Settings replay of new B: "Keep the best" comes before Notifications.
    var isNewBReplay: Bool { s.isNewB && s.isReplay && !s.hardReplay }

    /// What follows Notifications in a replay: "Keep the best", or the end for new B, which saw it already.
    mutating func afterNotificationsInReplay() {
        if isNewBReplay { endReplay() } else { show(.subscribe) }
    }

    /// A new run of the demo. What was counted on this install stays.
    mutating func resetWalkthrough() {
        s.walkthroughEnded = false
        s.walkthroughContinueEarly = false
        s.walkthroughStep = nil
        s.walkthroughStartedThisRun = false
    }

    /// Ends a replay. `completed` is true only when a replay button ends it
    /// (counted as `onboardingReplay.finished`); a Photos drop is not a finish.
    mutating func endReplay(completed: Bool = true) {
        let wasHard = s.hardReplay
        s.isReplay = false
        s.hardReplay = false
        clearScreen()
        s.busy = nil
        // A restart for the hard paywall is not a Settings replay: it never counts `onboardingReplay.finished`.
        if completed, !wasHard { track(.replayFinished) }
        fx.append(.finished(replay: true))
        startTailIfOwed()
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
            // Back from iOS Settings with notifications now on: continue as allowed. Still off: stay, Skip works.
            // Also after a cold launch (the saved flag came back in the state) while the sky waits for the answer.
            let onScreen = s.screen == .notifications && !s.isTransitioning && s.busy == nil
            let waitingOnSky = s.screen == nil && s.stage == .notifications && !s.isReplay && s.busy == nil
            if s.notificationSettingsOpened, n == .allowed, onScreen || waitingOnSky {
                s.notificationSettingsOpened = false
                s.notificationSettingsOpening = false
                fx.append(.persistNotificationSettingsOpened(false))
                if countsFirstRun { track(.notificationAllowedFromSettings) }
                fx.append(.enableReminderAfterSettings)
                if s.isReplay {
                    afterNotificationsInReplay()
                } else {
                    if onScreen { leave(.notifications, .enableNotifications) }
                    setStage(.subscribe)
                    routeSubscribe()
                }
                return
            }
            if s.stage == .notifications, s.screen == nil, !s.isReplay, s.isPresented(photos: s.photos) {
                routePostPhotos()
            }
        case .accessKnown(let k):
            accessKnown(k)
        case .slideFinished(let target):
            if target == s.screen { s.isTransitioning = false }
        case .tapped(let b, let on):
            guard on == s.screen, s.busy == nil, s.screen != nil, !s.isTransitioning else { return }
            if s.isReplay { replayTap(b, on) } else { firstRunTap(b, on) }
        case .photoRequestFinished:
            if s.busy == .photos {
                s.busy = nil
                // A replay never waits for a Photos change event.
                if s.isReplay, s.screen == .allowAccess { showAfterAccessInReplay() }
            }
        case .notificationSettingsOpenFinished:
            s.notificationSettingsOpening = false
        case .notificationRequestFinished:
            guard s.busy == .notifications else { return }
            s.busy = nil
            if s.notifications == .undecided || s.notifications == nil { s.notifications = .allowed }   // the store sends the real answer first
            if s.isReplay {
                afterNotificationsInReplay()
            } else {
                setStage(.subscribe)
                routeSubscribe()
            }
        case .paywallClosed:
            guard s.busy == .paywall else { return }
            if s.isReplay { endReplay() } else if s.photos.canReadPhotos {
                finish()
            } else {
                // Photos dropped while the paywall was up: the flow is not done.
                s.busy = nil
            }
        case .replayRequested:
            guard !s.isPresented(photos: s.photos) else { return }
            s.isReplay = true
            // A count from earlier in this process (a 0 from the timeout, an old 2)
            // must not decide this replay: the store counts again.
            s.videosFound = nil
            s.screen = .welcome
            s.isTransitioning = false   // the overlay is built with this screen: no slide runs
        case .hardGateRestart:
            // Only a person the first run is finished for, with full access, and no overlay up.
            guard !s.isPresented(photos: s.photos), s.photos.canReadPhotos, !s.testShortcut, s.unlock != .unlocked else { return }
            s.isReplay = true
            s.hardReplay = true
            startSavingsEstimate()      // Photos is already allowed
            s.videosFound = nil
            s.screen = .welcome
            s.isTransitioning = false   // the overlay is built with this screen: no slide runs
        case .gateChanged(let hard):
            s.gateHard = hard
            if hard, s.busy == .facts, let entry = s.pendingPaywall {
                paywallDue(entry)
            }
        case .factsWaitTimedOut:
            guard s.busy == .facts else { return }
            s.busy = nil
            if s.isReplay { endReplay(completed: false) } else if s.photos.canReadPhotos {
                track(.moneyPartFailOpen)
                finish()
            }
        case .factsSettledFull:
            guard s.busy == .facts, !s.gateHard else { return }
            s.busy = nil
            if s.isReplay { endReplay(completed: false) } else if s.photos.canReadPhotos {
                if s.unlock == .unknown { track(.moneyPartFailOpen) }   // a payer (or a settled no-plan person) is never counted as fail open
                finish()
            }
        case .hardReplayVoided:
            if s.hardReplay { endReplay(completed: false) }
        case .startPathKnown(let path):
            s.startPath = path
        case .videosCounted(let n):
            s.videosFound = n
            s.feedWaitsForCount = false   // always, also in a replay: else the gate stays closed after it
            if s.isReplay {
                // A replay that waits on the sky after Allow access.
                if s.screen == nil, s.busy == nil { showAfterAccessInReplay() }
            } else if s.isNewB {
                // "Keep the best" stays up: the count only opens the feed behind it. After a fast Continue the feed is
                // here already.
                guard s.stage == .walkthrough || s.stage == .feed else { return }
                track(.walkthroughVideosFound(VideosFound(count: n)))
                if n < 3 { track(.autoSkipped(.walkthrough)) }
            } else if s.stage == .walkthrough, s.screen == nil, s.isPresented(photos: s.photos) {
                routePostPhotos()
            }
        case .walkthrough(let r):
            walkthrough(r)
        case .savingsOfferChanged(let offer):
            if case .show? = s.savingsDecision { s.savingsDecision = .show(offer) }
        case .savingsDecisionDropped:
            if case .show? = s.savingsDecision, s.screen?.isSavingsPath != true { s.savingsDecision = nil }
        case .savingsOfferLost:
            guard s.screen?.isSavingsPath == true, s.busy == nil else { return }
            let entry = s.pendingPaywall ?? .onboardingEnd
            if s.gateHard {
                s.busy = .paywall
                fx.append(.presentPaywall(entry))
            } else {
                s.busy = .facts
                fx.append(.waitForFacts)
            }
        case .savingsDecided(let decision):
            // The first answer wins (the store drops a late one as well).
            if s.savingsDecision == nil { s.savingsDecision = decision }
            // New B waits for it at the paywall step: `moneyPart` looks at the gate again.
            if s.busy == .estimate { moneyPart(entry: s.pendingPaywall ?? .onboardingEnd) }
        case .firstBinEmptied:
            guard s.isNewB, s.stage == .feed else { return }
            s.tailIsOwed = true
            startSavingsEstimate()   // it has the time on "You cleared" and on the next two screens
        case .tailDue:
            if s.stage == .feed { s.tailIsOwed = true }
            startTailIfOwed()
        }
    }

    /// Walk-through reports. A Settings replay updates the state but counts
    /// nothing and sends no ad event.
    mutating func walkthrough(_ r: WalkthroughReport) {
        guard s.screen == .walkthrough else { return }
        let counts = !s.isReplay
        switch r {
        case .started(let ms):
            s.walkthroughStartedThisRun = true
            startSavingsEstimate()   // the first frame: one of the moments that starts the estimate
            // F2: once per install.
            if counts, !s.walkthroughCounted.startWritten {
                s.walkthroughCounted.startWritten = true
                track(.walkthroughStartMs(ms))
            }
        case .stepReached(let x):
            // `end` comes only from `.ended`.
            guard !s.walkthroughEnded, x != .end else { return }
            s.walkthroughStep = x
            // K1: each step at most once per install.
            if counts, !s.walkthroughCounted.steps.contains(x) {
                s.walkthroughCounted.steps.insert(x)
                track(.walkthroughStep(x))
            }
        case .tapDuringPlay(let x):
            guard !s.walkthroughEnded else { return }
            if counts { track(.walkthroughTap(x)) }
        case .mediaFailed:
            if counts { track(.walkthroughMediaFailed) }
        case .shareOpened:
            if counts, !s.walkthroughCounted.shareOpenedWritten {
                s.walkthroughCounted.shareOpenedWritten = true
                track(.walkthroughShareOpened)
            }
        case .shareFinished(let target):
            if counts, !s.walkthroughCounted.shareWritten {
                s.walkthroughCounted.shareWritten = true
                track(.walkthroughShare(target))
            }
        case .ended(let seconds, let linkVisible):
            guard !s.walkthroughEnded else { return }
            s.walkthroughEnded = true
            s.walkthroughStep = .end
            guard counts else { return }
            // The first end wins: K1 `end` and the ad event once per install.
            if !s.walkthroughCounted.steps.contains(.end) {
                s.walkthroughCounted.steps.insert(.end)
                track(.walkthroughStep(.end))
                fx.append(.tutorialCompleted)
            }
            // The "Share with a friend" link shows with Continue.
            if linkVisible { track(.walkthroughShareLinkShown) }
            // F7: once per install, and only from a real first frame.
            if s.walkthroughStartedThisRun, !s.walkthroughCounted.endWritten {
                s.walkthroughCounted.endWritten = true
                track(.walkthroughSecondsToEnd(seconds))
            }
        case .skipped(let seconds):
            // Skip exists only before the end. It leaves like Continue does,
            // but it never ends the demo: no `end`, no F7, no ad event.
            // The same guards as a tap: nothing while busy or sliding.
            guard !s.walkthroughEnded, s.busy == nil, !s.isTransitioning else { return }
            if counts {
                track(.walkthroughSkip(s.walkthroughStep))
                if s.walkthroughStartedThisRun, let seconds { track(.walkthroughSkipSeconds(seconds)) }
                leave(.walkthrough, .skip)
            }
            resetWalkthrough()
            if s.isReplay {
                showNotificationsInReplay()
            } else {
                setStage(.notifications)
                routePostPhotos()
            }
        case .shareLinkTapped:
            guard s.walkthroughEnded else { return }
            if counts { track(.walkthroughShareLinkTap) }
        case .restarted:
            // After the end the view keeps Continue up and never restarts.
            guard !s.walkthroughEnded else { return }
            resetWalkthrough()
        case .continueAvailable:
            s.walkthroughContinueEarly = true
        case .unplayable:
            guard !s.walkthroughEnded else { return }
            if counts { track(.walkthroughMediaFailed) }
            resetWalkthrough()
            if s.isReplay {
                showNotificationsInReplay()
            } else {
                // Skipped, as with fewer than 3 videos.
                track(.autoSkipped(.walkthrough))
                setStage(.notifications)
                routePostPhotos()
            }
        }
    }

    mutating func accessKnown(_ k: UnlockKnowledge) {
        s.unlock = k
        // A payment found while the restarted onboarding is up (a late entitlement, another device):
        // the restart ends at once, on any screen.
        if k == .unlocked, s.hardReplay {
            endReplay(completed: false)
            return
        }
        // A settled unlock while the paywall from the paywall step is (or was
        // about to be) up: its close may never be reported (the request can
        // clear before the view sees it), so the unlock ends the flow here.
        if k == .unlocked, s.busy == .paywall || s.busy == .facts || s.busy == .estimate, onPaywallStep {
            if s.isReplay { endReplay() } else { finish() }
            return
        }
        guard !s.isReplay, s.busy == nil else { return }
        // A wait on the empty sky is busy and was handled above, so no other screen state
        // needs routing here. (Photos access returning routes in `photosChanged`.)
        // New B's "Keep the best" before the feed stays: no price follows it, and a finish here would skip the end of
        // the first part (the 48 hours, `completed`, the tail).
        if k == .unlocked, let screen = s.screen, screen == .subscribe || screen.isSavingsPath,
           !(s.isNewB && s.stage == .walkthrough) {
            // A settled unlock arrived while screen 6 (or a savings path screen) shows: leave it.
            track(.closedByUnlock(screen))
            finish()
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
        case (.notDetermined, .done?), (.notDetermined, .feed?):
            // A finished person after a privacy reset: Allow access only.
            s.screen = .allowAccess
        case (.notDetermined, .notifications?) where s.isNewB, (.notDetermined, .subscribe?) where s.isNewB:
            // New B after a privacy reset (or a restored backup) in the tail: Allow access only, the stage stays. The
            // first part must not start again.
            s.screen = .allowAccess
        case (.notDetermined, _):
            setStage(.photos)
            s.screen = .welcome
            track(.screenShown(.welcome))
        case (.full, .photos?), (.limited, .photos?):
            // Access was granted outside the app.
            setStage(.walkthrough)
            startSavingsEstimate()
            track(.postPhotosStarted)
            routePostPhotos()
        case (.full, .walkthrough?), (.full, .notifications?), (.full, .subscribe?),
             (.limited, .walkthrough?), (.limited, .notifications?), (.limited, .subscribe?):
            if s.inTail, let stage = s.stage {
                track(.laterResumed(stage))
            } else {
                track(.resumed)
                if let stage = s.stage { track(.resumedAt(stage)) }
            }
            startSavingsEstimate()
            routePostPhotos()
        case (.full, .feed?), (.limited, .feed?):
            startTailIfOwed()
        default:
            s.screen = nil
        }
        // New B: the facts are asked for early, so the price of a later open is on time.
        if s.isNewB, s.photos.canReadPhotos, s.stage != nil { fx.append(.settleFactsQuietly) }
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
            if p.canReadPhotos {
                if p == .full, s.hardReplay, dropNoFullAccess() { startSavingsEstimate() }
                return
            }
            endReplay(completed: false)
        }
        if s.testShortcut {
            s.busy = nil
            if p == .notDetermined { show(.allowAccess) } else { clearScreen() }
            return
        }
        switch p {
        case .notDetermined:
            // A privacy reset while the app runs. A request still pending
            // (a notification ask, a paywall) no longer applies.
            s.busy = nil
            if s.stage == .done || s.stage == .feed || s.inTail {
                // Finished before (or new B past its first part): Allow access only, the stage stays.
                show(.allowAccess)
            } else {
                setStage(.photos)
                show(.welcome)
            }
        case .full, .limited:
            // Limited access became full while the flow runs: the "no numbers" decision no longer holds, and the
            // estimate starts again at once.
            if p == .full { _ = dropNoFullAccess() }
            // The estimate of a first run starts at the grant, before the video count.
            if s.stage != .done, s.stage != nil { startSavingsEstimate() }
            switch s.stage {
            case .photos?:
                s.busy = nil
                setStage(.walkthrough)
                track(.postPhotosStarted)
                routePostPhotos()
            case .walkthrough?, .notifications?, .subscribe?:
                // Full and limited pass alike: a savings path screen stays where it is.
                if s.screen?.isSavingsPath != true { routePostPhotos() }
            case .feed?:
                startTailIfOwed()
                if s.stage == .feed { clearScreen() }
            case .done?, nil:
                clearScreen()
            }
        case .denied:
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
            if s.isNewB, on == .whatItDoes {
                show(.allowAccess)   // new B has no "How it works"
            } else {
                show(next)
            }
            if s.isNewB, on == .welcome { fx.append(.settleFactsQuietly) }
        case (.continue, .allowAccess):
            leave(on, b)
            s.busy = .photos
            fx.append(.requestPhotoAccess)
        case (.enableNotifications, .notifications):
            if s.notifications == .denied {
                // iOS shows its popup once. Now only the app's notification settings can turn it on.
                openNotificationSettings()
                return
            }
            leave(on, b)
            s.busy = .notifications
            fx.append(.requestNotifications)
        case (.skip, .notifications):
            s.notificationSettingsOpened = false
            s.notificationSettingsOpening = false
            fx.append(.persistNotificationSettingsOpened(false))
            leave(on, b)
            setStage(.subscribe)
            routeSubscribe()
        case (.continue, .walkthrough):
            // Continue exists only once the walk-through ended (or from the
            // start under VoiceOver).
            guard s.walkthroughCanContinue else { return }
            leave(on, b)
            setStage(.notifications)
            routePostPhotos()
        case (.continue, .subscribe):
            // Every new person sees the paywall. Its close or a purchase
            // ends the flow (`paywallClosed`).
            leave(on, b)
            // New B, the first part: no price here. The feed opens.
            if s.isNewB, s.stage == .walkthrough { endFirstPart(); return }
            moneyPart(entry: .onboardingEnd)
        case (.continue, _) where on.isSavingsPath:
            savingsTap(on)
        default:
            break
        }
    }

    /// "The money part": a paywall only for a person the gate keeps out (HARD). Until the facts settle the
    /// button waits (a spinner, up to about 10 s); a person who is still unknown then stays FULL.
    mutating func moneyPart(entry: OnboardingPaywallEntry) {
        s.pendingPaywall = entry
        if s.gateHard {
            paywallDue(entry)
        } else {
            s.busy = .facts
            fx.append(.waitForFacts)
        }
    }

    mutating func replayTap(_ b: OnboardingButton, _ on: OnboardingScreen) {
        switch (b, on) {
        case (.continue, .welcome), (.continue, .whatItDoes), (.continue, .howItWorks):
            if s.hardReplay, on == .howItWorks, s.photos.canReadPhotos {
                startSavingsEstimate()      // a fallback: the restart started it
                showAfterAccessInReplay()   // Photos is already allowed: no Allow access screen
            } else if s.isNewB, on == .whatItDoes {
                show(.allowAccess)
            } else if let next = on.next {
                show(next)
            }
        case (.continue, .allowAccess):
            if s.photos == .notDetermined {
                s.busy = .photos
                fx.append(.requestPhotoAccess)
            } else {
                showAfterAccessInReplay()
            }
        case (.continue, .walkthrough):
            guard s.walkthroughCanContinue else { return }
            showNotificationsInReplay()
        case (.enableNotifications, .notifications):
            if s.notifications == .undecided {
                s.busy = .notifications
                fx.append(.requestNotifications)
            } else if s.notifications == .denied {
                openNotificationSettings()
            } else {
                afterNotificationsInReplay()
            }
        case (.skip, .notifications):
            s.notificationSettingsOpened = false
            s.notificationSettingsOpening = false
            fx.append(.persistNotificationSettingsOpened(false))
            afterNotificationsInReplay()
        case (.continue, .subscribe):
            if isNewBReplay {
                showNotificationsInReplay()
                return
            }
            if s.isUnlocked || !s.hardReplay {
                endReplay()   // a Settings replay never shows a paywall
            } else {
                // `onboarding.replay` counts when the restart's paywall is due.
                track(.hardGateReplay)
                moneyPart(entry: .hardReplay)
            }
        case (.continue, _) where on.isSavingsPath:
            savingsTap(on)
        default:
            break
        }
    }
}
