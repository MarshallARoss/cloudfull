//
//  PermissionGateView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import Photos
import SwiftData
import UIKit

struct PermissionGateView: View {
    @ObservedObject private var streakCover = StreakCover.shared

    @ObservedObject private var library = PhotoLibraryService.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    /// True after the first `.active` state of the process. The first
    /// open is the cold start.
    @MainActor private static var hasOpenedThisProcess = false
    /// True from `.background` until the next `.active`. This marks a real
    /// return, not a temporary switch to `.inactive` and back (Control
    /// Center, a banner). SwiftUI resumes through `.background` →
    /// `.inactive` → `.active`, so `oldPhase` alone cannot tell the two
    /// cases apart. A round trip through `.inactive` only does not start
    /// a new session.
    @MainActor private static var wasBackgrounded = false
    /// A gate's "Open Settings" button was tapped. The next `.active` state
    /// records the access level the user returns with.
    @MainActor static var sentToSettings = false
    @StateObject private var sessionHolder = SessionHolder()
    /// The first-run onboarding: six screens over the feed while photo access
    /// is not answered yet, and the screens after the answer that a quit
    /// interrupted. It also owns the Settings replay.
    @ObservedObject private var onboarding = OnboardingFlowStore.shared
    /// One value for the whole flow, from the full container height (see
    /// `OnboardingLayout.isCompact`). It is never measured per screen.
    @State private var isCompact = false
    /// Drives the paywall's `.fullScreenCover`, in `authorizedView`
    /// below — the same view every rail tap and Settings row routes
    /// through, so one cover shows above both feeds, every Duo pose,
    /// and Settings.
    @ObservedObject private var entitlements = Entitlements.shared
    /// The A/B test. Observed so the gate is read again when path B ends.
    @ObservedObject private var startPath = StartPathStore.shared
    /// The size read for the plan-size ad events (1.3.15). Ticked once a second.
    @State private var planSize = EarlyPlanSize(nextPlan: .shared)

    /// True while the onboarding overlay is on screen.
    private var overlayUp: Bool {
        onboarding.state.isPresented(photos: PhotosAccess(library.authStatus))
    }

    /// The sky look (light, dark status bar) shows on the onboarding and on
    /// the two photo gates. The rest of the app stays dark.
    private var usesSkyLook: Bool {
        if overlayUp || streakCover.isUp { return true }   // the streak full screen is sky: dark status bar text
        switch library.authStatus {
        case .denied, .restricted: return true
        default: return false
        }
    }

    var body: some View {
        ZStack {
            Group {
                switch library.authStatus {
                case .notDetermined:
                    // Under the onboarding overlay. It also shows for the
                    // frame before the overlay builds.
                    SkyBackground(step: 0, drifts: false)
                case .authorized, .limited:
                    // Limited access passes through like full access (1.3.8); the feed shows a small bar.
                    // The app under the sky layer is always dark, as on main; only
                    // the sky layer and the two photo gates are light.
                    authorizedView.environment(\.colorScheme, .dark)
                case .denied, .restricted:
                    deniedView
                @unknown default:
                    deniedView
                }
            }
            // The onboarding is an overlay in this tree, not a cover, so the
            // paywall cover from `authorizedView` can present above it. One
            // `OnboardingFlowView` identity lives across the Photos answer,
            // so screen 4 to 5 slides like every other step.
            ZStack {
                if overlayUp {
                    OnboardingFlowView(
                        screen: onboarding.state.screen,
                        isBusy: onboarding.state.busy != nil,
                        isTransitioning: onboarding.state.isTransitioning,
                        isCompact: isCompact,
                        // New B has no price on this button: it opens the feed (part one), or ends a replay.
                        saysContinue: entitlements.access.isUnlockedForOnboarding || onboarding.state.isNewB,
                        showsSpinner: onboarding.isCountSpinnerVisible,
                        onButton: { button, screen in onboarding.send(.tapped(button, on: screen)) },
                        onSlideFinished: { onboarding.send(.slideFinished($0)) },
                        onWalkthrough: { onboarding.send(.walkthrough($0)) },
                        savingsOffer: onboarding.state.savingsOffer
                    )
                    .zIndex(1)
                    .transition(.opacity)
                }
            }
            // New B, the screens after the first Empty Bin: the overlay stands at once under the closing bin. At their end
            // `inTail` is false, so it still fades out.
            .animation(onboarding.state.inTail ? nil : .easeInOut(duration: 0.25), value: overlayUp)
            #if DEBUG
            // `GateProbes` mounts here, not in `FeedView`. This keeps the
            // probes readable in every authorization state, including
            // `.denied`, where `authorizedView` never builds an
            // `AuthorizedSession` or a `TrashService`. (Limited access builds
            // them like full access since 1.3.8.) The
            // probes it shows are `space_probe_`, `trash_rows_`,
            // `trash_entry_`, `rowcount_`, and `rowcountnil_`.
            //
            // `GateProbes` reads no session, so it cannot create an
            // `AuthorizedSession` during a body pass. See
            // `SessionHolder`'s comment below for why that guarantee
            // matters.
            GateProbes()
            // The feed-hold probe sits here, outside `RootView`, because
            // `RootView` is accessibility-hidden while the overlay is up.
            FeedHoldProbe()
            #endif
        }
        // The compact rule: one value from the full-bleed container height,
        // SwiftUI geometry only. The safe area is added back because this
        // stack sits inside it.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
        } action: { height in
            isCompact = OnboardingLayout.isCompact(containerHeight: height)
        }
        .environment(\.onboardingCompact, isCompact)
        // Only the onboarding and the photo gates are light. This used to be
        // one `.preferredColorScheme(.dark)` on the window in `CloudfullApp`.
        .preferredColorScheme(usesSkyLook ? .light : .dark)
        // PhotoKit sends no notification when the user changes access in
        // Settings. Without this check, `authStatus` stays stale, for
        // example after a downgrade to limited access, until a full
        // relaunch.
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // Path B: each time the app opens, the price is due again (see `enforceHardGate`).
            if newPhase == .background { startPath.appWentToBackground() }
            if newPhase == .active, startPath.isB {
                if entitlements.paywallRequest != nil { startPath.priceCameUp() }   // it is up already: this open has its price
                enforceHardGate()
                // The price of this open waits for a fresh look at the store, 5 seconds at most. New B: this read also
                // decides whether the 48 hours ended.
                let departure = startPath.departures
                Task {
                    await Entitlements.shared.refresh()
                    startPath.storeWasRead(after: departure)
                    enforceHardGate()
                    // New B with no saved verdict: look again at once, so the price is on time.
                    if startPath.isNewB { onboarding.settleFactsQuietly() }
                }
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    startPath.storeWasRead(after: departure)
                }
            }
            if newPhase == .active {
                onboarding.refreshNotificationStatus()
                library.refreshAuthStatus()
                // The paywall cover hangs off `authorizedView`. If photo
                // access just left `.authorized`, that view and its cover
                // are gone, but a stale request would re-raise the old
                // paywall, uncounted, when access returns.
                if !PhotosAccess(library.authStatus).canReadPhotos { Entitlements.shared.clearPaywall() }
                // The streak message of this return waits for this read (the price comes first), 5 seconds at most.
                ForegroundAccessRead.shared.track { await Entitlements.shared.refresh() }
            }
            // One session per real foreground. A change from `.inactive`
            // to `.active` — Control Center, a notification banner, a
            // glance at the app switcher — is not a new session.
            if newPhase == .active, Self.wasBackgrounded || !Self.hasOpenedThisProcess {
                Self.wasBackgrounded = false
                // One "open" event per foreground, with the current
                // default settings. `cold` is true only for the first
                // open of the process.
                Usage.shared.appOpened(
                    cold: !Self.hasOpenedThisProcess,
                    defaultTab: UserDefaults.standard.string(forKey: AppModeStore.openModeKey) ?? AppMode.videos.rawValue,
                    openMuted: UserDefaults.standard.bool(forKey: "settings.openMuted"),
                    liveDefaultOn: UserDefaults.standard.object(forKey: "settings.liveDefaultOn") as? Bool ?? true,
                    reminderOn: DailyReminder.shared.isEnabled,
                    reminderHour: DailyReminder.shared.isEnabled ? DailyReminder.shared.clockMinutes / 60 : nil
                )
                Usage.shared.accessState(
                    Entitlements.shared.access.analyticsKind,
                    trialDaysLeft: Entitlements.shared.trialDaysLeft,
                    subscriptionAgeDays: Entitlements.shared.subscriptionAgeDays,
                    autoRenew: Entitlements.shared.autoRenew,
                    tier: Entitlements.shared.entitlementTier,
                    inGracePeriod: Entitlements.shared.inGracePeriod
                )
                Self.hasOpenedThisProcess = true
                Usage.shared.uploadPending()   // retries an upload that the last background period stopped
                let v = FeedOptionsStore.shared.options
                Usage.shared.filtersInForce(
                    mode: .videos, sort: String(describing: v.sort),
                    filters: [v.filters.shrinkable ? "shrinkable" : nil, v.filters.big ? "big" : nil, v.filters.long ? "long" : nil, v.filters.onThisDate ? "onThisDate" : nil].compactMap { $0 },
                    types: FeedTypeOptions.ordered.filter { v.filters.types.contains($0.option) }.map { $0.id.replacingOccurrences(of: "feed_type_", with: "") }
                )
                let po = PhotoOptionsStore.shared.options
                Usage.shared.filtersInForce(
                    mode: .photos, sort: String(describing: po.sort),
                    filters: [po.filters.favoritesOnly ? "favorites" : nil, po.filters.onThisDate ? "onThisDate" : nil].compactMap { $0 },
                    types: PhotoTypeOptions.ordered.filter { po.filters.types.contains($0.option) }.map { $0.id.replacingOccurrences(of: "photo_type_", with: "") }
                )
            } else if newPhase == .background {
                Self.wasBackgrounded = true
                if let trash = sessionHolder.current?.trash {   // reads in-memory data only, does not query PhotoKit
                    Usage.shared.binState(items: trash.entries.count, bytes: trash.pendingBytes)
                }
                Usage.shared.flush()
            }
            // New B: a price of the last screens that came due in the background is raised now. After `appOpened`: a raise
            // on the session that the background sealed is not counted. With no Photos access it goes on waiting.
            if newPhase == .active, startPath.isNewB, PhotosAccess(library.authStatus).canReadPhotos {
                onboarding.appCameToFront()
            }
            // The daily streak counts this open (a foreground, never a background launch).
            if newPhase == .active { StreakOpen.noted() }
            // Records the access level the user has after they return
            // from the Settings app after a gate's "Open Settings" button.
            if newPhase == .active, Self.sentToSettings {
                Self.sentToSettings = false
                Usage.shared.accessAfterSettingsReturn(library.authStatus)
            }
        }
        .onChange(of: library.authStatus, initial: true) { old, status in
            // Limited to Full or Full to Limited while the app runs (1.3.8): both decks deal again.
            if old != status, old == .limited || status == .limited,
               PhotosAccess(old).canReadPhotos, PhotosAccess(status).canReadPhotos {
                sessionHolder.current?.deck.accessChanged()
                PhotoDeck.shared.accessChanged()
            }
            switch status {
            case .notDetermined: Usage.shared.gateShown(.welcome)
            case .denied, .restricted: Usage.shared.gateShown(.denied)
            default: break
            }
            onboarding.send(.photosChanged(PhotosAccess(status)))
            if PhotosAccess(status).canReadPhotos { onboarding.refreshNotificationStatus() }
        }
        .onAppear {
            // What the first-run flow reads when it ends: was the feed under
            // the screens already dealt? Reads in-memory state only, and never
            // creates a session.
            onboarding.feedReadiness = { [sessionHolder] in
                switch AppModeStore.shared.mode {
                case .videos:
                    guard let deck = sessionHolder.current?.deck else { return nil }
                    return (.videos, deck.hasDealtFirstDeck)
                case .photos:
                    return (.photos, PhotoDeck.shared.hasDealtFirstDeck)
                case .settings:
                    return nil
                }
            }
        }
        // The hard paywall (1.3.3): re-checked whenever a fact it depends on changes.
        // The flow follows the store facts alone: path B still ends its first run on the price screen.
        .onChange(of: entitlements.plainGate, initial: true) { _, _ in
            sendGate()
            enforceHardGate()
        }
        .onChange(of: entitlements.gate) { _, _ in if startPath.isB { enforceHardGate() } }
        // New B: the screens after the first Empty Bin need the notification answer of now, not of the launch.
        .onChange(of: startPath.binEmptied) { _, _ in onboarding.refreshNotificationStatus() }
        .onChange(of: library.authStatus) { _, _ in enforceHardGate() }
        .onChange(of: entitlements.firstReadDone) { _, _ in
            sendGate()
            enforceHardGate()
        }
        .onChange(of: entitlements.fullSettledTick) { _, _ in onboarding.send(.factsSettledFull) }
        // While the gate is HARD, look every second for a sheet that opened (or closed) under the cover. Also while
        // a price is asked for that can get lost.
        .onReceive(HardCoverGuard.ticker) { _ in
            tickPlanSize()
            repairLostTailPrice()
            let pathBNeedsPrice = startPath.isB && (startPath.priceIsDue || entitlements.paywallRequest == .eachOpen)
            if entitlements.gate == .hardPaywall || pathBNeedsPrice || entitlements.paywallRequest == .settings { enforceHardGate() }
        }
        // A payment found while a restarted onboarding is up: it ends at once.
        .onChange(of: entitlements.paymentFoundTick) { _, _ in
            if onboarding.state.hardReplay { onboarding.send(.hardReplayVoided) }
        }
        .onChange(of: overlayUp) { _, _ in enforceHardGate() }
        .onChange(of: entitlements.access, initial: true) { _, access in
            onboarding.send(.accessKnown(access.unlockKnowledge))
            // The paywall request can clear in the same turn it was raised
            // (a refresh settled an unlock): `.onChange` of the request then
            // sees nil to nil and never fires, and the flow would wait.
            if onboarding.state.busy == .paywall, entitlements.paywallRequest == nil {
                onboarding.send(.paywallClosed)
            }
        }
        // The paywall cover cleared (bought, or closed with its button).
        // The flow ignores this unless it waits for the paywall.
        .onChange(of: entitlements.paywallRequest) { old, new in
            if new != nil { startPath.priceCameUp() }
            if old != nil, new == nil { enforceHardGate() }
            if old != nil, new == nil {
                // Send the live Photos answer first, so the order of the two
                // onChange handlers cannot decide whether the flow finishes.
                onboarding.send(.photosChanged(PhotosAccess(library.authStatus)))
                onboarding.send(.paywallClosed)
            }
        }
        // This modifier sits here, deliberately outside `authorizedView`.
        // That computed property re-evaluates on every body pass, for
        // example on every `scenePhase` change. The launcher owns its own
        // 2-second delay and authorization guard, so this runs safely
        // even while the gate still shows a state before authorization.
        //
        // Use `.task(id: library.authStatus)`, not a bare `.task`. The
        // outer `Group` keeps one identity for all cases of the switch
        // above, so a bare `.task` runs only once. A launch that starts
        // `.notDetermined` then gets no backfill after the user grants
        // access.
        .task(id: library.authStatus) {
            #if DEBUG
            SizeProbe.startIfAsked(library.authStatus)   // only with `-cloudfull-measure-size`
            #endif
            await CloudKeyBackfillLauncher.shared.runIfNeeded(container: modelContext.container)
        }
    }

    /// Tells the flow whether the gate is HARD. New B: only after the first store read. No screen stands before its
    /// price any more, so a saved never-paid verdict could show a price to a payer at a cold launch.
    private func sendGate() {
        let known = entitlements.firstReadDone || !startPath.isNewB
        onboarding.send(.gateChanged(isHard: entitlements.plainGate == .hardPaywall && known))
    }

    /// New B, the price at the end of the tail: no screen stands under it, so a raise that was lost would leave the sky
    /// with no way on. The flow then ends, and the price comes at the next open.
    private func repairLostTailPrice() {
        guard onboarding.state.inTail, onboarding.state.busy == .paywall, entitlements.paywallRequest == .onboardingEnd,
              !entitlements.paywallOnScreen, UIApplication.shared.applicationState == .active,
              let ago = entitlements.paywallRaisedAgo, ago >= (HardCoverGuard.sheetIsOpen() ? 12 : 3) else { return }
        entitlements.clearPaywall()
    }

    /// Raises the hard paywall when the person is proven never-paid. Needs authorized photo
    /// access (the feed is what it covers) and no onboarding screen up (the flow raises its own
    /// paywall at its end).
    /// The early size read starts only when nothing it could slow is going on. The cheap checks come first: the
    /// window walk for an open sheet runs only while a read is still wanted.
    private func tickPlanSize() {
        guard !planSize.ended else { return }
        // Not with a made-up size, nor under the UI-test shortcut.
        guard !OnboardingFlowLaunch.usesDebugSavings, !OnboardingFlowLaunch.isTestShortcut else { return }
        let wants = AdEvents.shared.wantsPlanSize
            || (entitlements.access == .locked && SavingsPlanPrice.savedPlan(.standard) == nil)
        guard wants || planSize.started else { return }
        let allowed = wants
            && scenePhase == .active
            && library.authStatus == .authorized
            && !overlayUp && !streakCover.isUp
            && entitlements.paywallRequest == nil && !entitlements.paywallOnScreen
            && !FeedHold.shared.isHeld
            && !onboarding.isReadingLibrary
            && (sessionHolder.current?.shrink.activeCount ?? 0) == 0
            && onboarding.feedReadiness?()?.ready == true
            && !HardCoverGuard.sheetIsOpen()
        planSize.tick(EarlyPlanSize.Conditions(wantsPlanSize: wants, allowed: allowed,
                                               isScrolling: ScrollPhaseGate.shared.isScrolling))
    }

    private func enforceHardGate() {
        let canPresent = PhotosAccess(library.authStatus).canReadPhotos && !overlayUp
        // The price from Settings, lost. The change of the request calls this function again.
        if UIApplication.shared.applicationState == .active,
           entitlements.dropLostSettingsPrice(sheetOpen: HardCoverGuard.sheetIsOpen()) { return }
        // A sheet or cover from a screen below blocks the paywall cover, or a raise was lost: fix it first.
        switch HardCoverGuard.action(gateHard: entitlements.gate == .hardPaywall && canPresent,
                                     requested: entitlements.paywallRequest != nil,
                                     onScreen: entitlements.paywallOnScreen,
                                     raisedAgo: entitlements.paywallRaisedAgo,
                                     sheetOpen: HardCoverGuard.sheetIsOpen()) {
        case .closeSheetsAndRaise:
            entitlements.clearPaywall()
            HardCoverGuard.closeSheets { [self] in
                entitlements.enforceHardGate(canPresent: PhotosAccess(library.authStatus).canReadPhotos && !overlayUp)
            }
            return
        case .raiseAgain:
            entitlements.clearPaywall()
        case .none:
            break
        }
        // A cold launch of a never-paid person shows the onboarding again; its last screen raises the hard paywall.
        // Not before the first entitlement read: a saved verdict can be void (a payment on another device).
        // A path B person never gets the onboarding again: the plain hard cover comes instead.
        if canPresent, entitlements.firstReadDone, entitlements.gate == .hardPaywall, entitlements.paywallRequest == nil,
           !startPath.isB, onboarding.restartForHardGate() { return }
        // The price that can close (`StartPathStore.priceIsDue`). Old B before the first Empty Bin (owner, 2026-12-27): a
        // person who has not paid sees it each time they open the app. New B: only after the screens behind the bin. Once
        // per open, never over a sheet or an onboarding screen. It also comes when
        // "The money part" found no store facts (offline) and the flow ended with no price.
        // Only while the app is in front: the ticker still runs for a moment after the person left.
        if startPath.isB, UIApplication.shared.applicationState == .active {
            // Asked for, but nothing shows it (a raise lost in a dismiss transition or in the background): make it due
            // again. The change of the request calls this function again, and that call raises it.
            if entitlements.paywallRequest == .eachOpen, !entitlements.paywallOnScreen, let ago = entitlements.paywallRaisedAgo,
               ago >= (HardCoverGuard.sheetIsOpen() ? 12 : 3) {
                startPath.priceIsDueAgain()
                entitlements.clearPaywall()
                return
            }
            if startPath.priceIsDue, !startPath.waitsForStoreRead, !HardCoverGuard.sheetIsOpen() { entitlements.raiseEachOpenPrice(canPresent: canPresent) }
        }
        entitlements.enforceHardGate(canPresent: canPresent)
    }

    // MARK: - States

    /// Builds the deck, trash, and shrink services together. It wires the
    /// cross-service edges the UI layer owns:
    ///   - Queuing a video for deletion also removes it from the deck's
    ///     future, so it never reappears while it sits in the trash.
    ///   - Liking a video also clears any pending trash entry for it. A
    ///     like always overrides a queued delete, and `TrashService` owns
    ///     that row, not `DeckViewModel`.
    ///   - Restoring a video from the trash makes it eligible again.
    ///     `DeckViewModel`'s cached pool count and exhaustion latch have
    ///     no other way to learn this.
    ///   - A shrink job that reaches a confirmed save queues the original
    ///     video for deletion through the same trash path. This gives it
    ///     the bin badge, the space chip, and deck exclusion.
    /// Unliking a video needs no matching deck edit beyond what it already
    /// does internally, so no callback is wired for it.
    ///
    /// `authorizedView` re-evaluates on every body pass. Do not construct
    /// the services there unconditionally, or each pass builds a new,
    /// unused set.
    ///
    /// `sessionHolder` owns the one session and builds it lazily on first
    /// access. Construction happens synchronously inside the first
    /// `authorizedView` evaluation, and `FeedView` mounts in that same
    /// pass. A UI test (`testResumesSavedPositionAfterRelaunch`) depends
    /// on this timing. Do not move this construction into a `.task`.
    ///
    /// The holder stores the session in a plain property, not in
    /// `@State`, because SwiftUI does not allow a `@State` change during
    /// body evaluation. The holder publishes nothing, so reading it
    /// mid-body invalidates nothing.
    private var authorizedView: some View {
        let activeSession = sessionHolder.session(library: .shared, modelContext: modelContext)
        return RootView(deck: activeSession.deck, trash: activeSession.trash, shrink: activeSession.shrink)
            // VoiceOver must not read the feed under the onboarding. This
            // sits before the paywall cover below, so the cover is unaffected.
            .accessibilityHidden(overlayUp)
            // Answers a rating request from `ReviewPrompt` with SwiftUI's `requestReview`.
            .reviewPromptHost()
            // The paywall. It covers both feeds, every Duo pose, and
            // Settings, for a person the gate keeps out (HARD) only.
            // It also presents above the onboarding overlay (screen 6).
            // A full-screen cover has no swipe and the paywall has no close
            // button, so nothing dismisses it. A move from locked to unlocked
            // clears `paywallRequest` (`Entitlements.apply`), which drops
            // this cover the same way, unless a hold keeps it up for the
            // cancel-your-trial prompt or the restore alert. A refresh
            // that finds access already unlocked leaves it alone.
            .fullScreenCover(item: paywallBinding) { source in
                PaywallView(source: source)
            }
    }

    /// `Entitlements.paywallRequest` as a `Binding`, for the
    /// `.fullScreenCover(item:)` above.
    private var paywallBinding: Binding<Entitlements.PaywallSource?> {
        Binding(
            get: { entitlements.paywallRequest },
            // The system never closes it: an unlock, lost photo access or the path B close button clears the request.
            set: { _ in }
        )
    }

    // MARK: - Permission gate states

    private var deniedView: some View {
        gate(
            title: GateCopy.deniedTitle,
            message: GateCopy.deniedMessage,
            buttonIdentifier: "permission_denied_settings",
            footnote: GateCopy.deniedFootnote
        ) {
            LimitedGateSteps(identifier: "permission_denied_steps")
        }
    }

    private func gate<Extra: View>(
        title: String,
        message: String,
        buttonIdentifier: String,
        footnote: String,
        @ViewBuilder extra: () -> Extra
    ) -> some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            SkyGateScreen(title: title, message: message, buttonTitle: String(localized: "Open Settings"),
                          buttonIdentifier: buttonIdentifier, footnote: footnote,
                          action: openSettings, extra: extra)
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        Usage.shared.gateLeft(.denied, via: "openSettings")
        Self.sentToSettings = true
        UIApplication.shared.open(url)
    }
}

/// Owns the single `AuthorizedSession` for one mounted `PermissionGateView`.
/// Held as a `@StateObject`, so it survives every body pass. The session it
/// builds on first access is the only session the view tree will ever see.
///
/// It publishes nothing, deliberately. `session(library:modelContext:)`
/// runs inside `authorizedView`, during body evaluation. An
/// `objectWillChange` fired from there would be the illegal state mutation
/// this holder exists to prevent.
private final class SessionHolder: ObservableObject {
    private var stored: AuthorizedSession?
    /// The session, if one exists. Use this for reads that must not create one.
    var current: AuthorizedSession? { stored }

    @MainActor
    func session(library: PhotoLibraryService, modelContext: ModelContext) -> AuthorizedSession {
        if let stored { return stored }
        let created = AuthorizedSession(library: library, modelContext: modelContext)
        stored = created
        return created
    }
}

/// The one `DeckViewModel`, `TrashService`, and `ShrinkService` set for an
/// authorized session. Cross-service closures capture the services
/// weakly, so no retain cycle forms and ARC can free the session.
@MainActor
private final class AuthorizedSession {
    let deck: DeckViewModel
    let trash: TrashService
    let shrink: ShrinkService

    init(library: PhotoLibraryService, modelContext: ModelContext) {
        let deck = DeckViewModel(library: library, modelContext: modelContext)
        let trash = TrashService(library: library, modelContext: modelContext)
        let shrink = ShrinkService(library: library)
        trash.onQueued = { [weak deck] assetID in
            deck?.removeFromFuture(assetID: assetID)
        }
        trash.onRestored = { [weak deck] _ in
            deck?.refreshPoolAfterExternalChange()
            // The shared bin can restore either a video or a photo.
            // `PhotoDeck.poolCount` (`photo_pool_`) must recover exactly
            // like the video pool does, not only the next time Photos
            // mode rebuilds its deck.
            PhotoDeck.shared.refreshPoolAfterExternalChange()
        }
        // Wiring `onEmptied` directly makes the deck's pool-count
        // recovery unconditional. Without it, recovery would depend on
        // the PhotoKit deletion also firing `handleLibraryChange`.
        trash.onEmptied = { [weak deck] _ in
            deck?.refreshPoolAfterExternalChange()
            PhotoDeck.shared.refreshPoolAfterExternalChange()
        }
        deck.onLiked = { [weak trash] assetID in
            // A keep overrides a queued delete: liking an asset already
            // queued pulls it back out of the trash. This records its
            // own usage count, separate from `bin.restore`.
            if trash?.restore(assetID: assetID) == true { Usage.shared.keepPulledFromBin(mode: .videos) }
        }
        // Reuses the trash service's existing badge, space chip, and
        // deck-exclusion logic, through `onQueued`, instead of
        // duplicating it here.
        // This closure fires only after `ShrinkService` confirms the new
        // 1080p asset's save; the original is never queued before that.
        //
        // The `Bool` return matters. `queue` returns `false` when the
        // user liked the asset during the export. `ShrinkService` then
        // reports `.doneOriginalKept`, not a move to the bin.
        shrink.onOriginalReadyToTrash = { [weak trash] originalID, replacementBytes in
            trash?.queue(assetID: originalID, replacementBytes: replacementBytes) ?? false
        }
        // The person just watched that video: its shrunk copy is not a new one.
        shrink.onCopySaved = { [weak deck] assetID in deck?.markSeen(assetID) }
        // Lets `ShrinkService` refuse to start the export, or stop just
        // before the irreversible save, for an asset the user liked in
        // the meantime. Without this check, the export would finish and
        // produce an unwanted copy before the like could stop it. See
        // the guards in `runJob`.
        shrink.isAssetLiked = { [weak deck] assetID in
            deck?.isLiked(assetID) ?? false
        }
        self.deck = deck
        self.trash = trash
        self.shrink = shrink
    }
}

#if DEBUG
/// `feed_hold_<0|1>`: whether the feed is held behind the onboarding.
/// Invisible, 1 x 1, like the other probes. It observes `FeedHold` itself,
/// so `GateProbes` does not redraw on every change.
private struct FeedHoldProbe: View {
    @ObservedObject private var hold = FeedHold.shared
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityIdentifier("feed_hold_\(hold.isHeld ? 1 : 0)")
    }
}
#endif
