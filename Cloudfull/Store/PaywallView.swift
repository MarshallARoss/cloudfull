//
//  PaywallView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKit
import SwiftUI

/// Sizes shared by `PaywallView` and `PaywallLayoutTests`.
enum PaywallMetrics {
    static let sideInset: CGFloat = 12
    static let cardRadius: CGFloat = 20
    static let cardPadding: CGFloat = 16
    static let cardGap: CGFloat = 15
    /// The same height as the onboarding's primary button (`OnboardingStyle.buttonHeight`), so the trial
    /// button covers the same area as the "The money part" button that leads to it.
    static let planButtonHeight: CGFloat = OnboardingStyle.buttonHeight
    /// The gap under the pinned primary button: the onboarding's own (`OnboardingScaffold`, 16 pt).
    static let primaryBottomInset: CGFloat = 16
    /// The link row sits under the button, inside the home-indicator zone, only when the bottom safe
    /// area is at least this tall. On a phone with no such zone it sits above the lifetime line.
    static let linksBelowMinSafeInset: CGFloat = 24
    /// Today's paywall draws this sentence in the rounded design; it is the one
    /// text that fits one line at 15 pt without tighter letter spacing.
    static let messageFont = Font.system(.subheadline, design: .rounded)
    static let linkFont = Font.footnote.weight(.semibold)
    static let linkSpacing: CGFloat = 18
    static let bodyBreaks = String(localized: "Subscribe or buy to delete, keep, share, organize,\nshrink videos, and more.")
    /// Three lines for a narrow screen (375 pt): none holds 1 or 2 words.
    static let bodyNarrowBreaks = String(localized: "Subscribe or buy to delete,\nkeep, share, organize,\nshrink videos, and more.")
    /// The monthly card's caption in two even lines (402 pt), and in three for a narrow screen (375 pt).
    static let captionBreaks = String(localized: "Cancel or purchase anytime. Your subscription funds updates\nand new features. Thanks for supporting a small business.")
    static let captionNarrowBreaks = String(localized: "Cancel or purchase anytime. Your subscription\nfunds updates and new features. Thanks for\nsupporting a small business.")
    /// THE SWITCH for the monthly card's trial wording (1.3.3). Default `true` (the owner approved
    /// the trial-primary layout, 2026-12-18). `true`: the trial is the big primary
    /// line ("7 days free", then "then $1.00 per month" under it). `false`: the Apple-safe layout,
    /// where the billed price is the biggest text and the trial is a bold line under it. App Review
    /// may reject the first under guideline 3.1.2 (the billed amount must be the most conspicuous
    /// price). If it does, change this one constant to `false`.
    static let trialIsPrimary = true
}

/// Shown as a `.fullScreenCover(item:)` from `PermissionGateView` for a person who has no current plan
/// (HARD). There is no swipe: a purchase, a restore or an entitlement that arrives (the gate turns FULL) takes it
/// away. Path B of the A/B test also has a close button until the first Empty Bin. Above whichever screen is up,
/// on any Duo pose.
///
/// With "Give a month, get a month" on (`ReferralStore.isOn`) the note card becomes two small cards
/// (`PaywallCodeCards`), and two states change the monthly plan: a friend's code is added (19), and a person whose
/// plan ended has a friend who paid (15). The screen never waits for the server: it changes with a short fade when
/// the answer comes, and not while a purchase runs.
///
/// The look is the onboarding's own: the blue sky with cloud silhouettes,
/// the mascot, white cards with navy capsule buttons.
/// The two unlock products are sold through Apple's `ProductView`, in a
/// custom `ProductViewStyle` (`PaywallCardStyle`) that draws the card and
/// calls `configuration.purchase()`; StoreKit still draws the purchase
/// sheet and still reports through `.onInAppPurchaseStart/Completion`.
/// Every word on the screen comes from `PaywallCopy`.
struct PaywallView: View {
    /// Which rail action, or Settings, raised this paywall. Recorded in
    /// analytics by `Entitlements.require`; the screen itself reads the
    /// same for every source (owner, 2026-11-03).
    let source: Entitlements.PaywallSource

    @ObservedObject private var entitlements: Entitlements
    /// The friend feature. With it off the screen is as before, except the words of the note card.
    @ObservedObject private var referral: ReferralStore
    /// The hard paywall (1.3.3) and the "Try & Buy" title. The close button of path B is read live from
    /// `Entitlements.paywallCanClose`, so it goes as soon as the test no longer holds the price back.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.purchase) private var purchase

    /// What the screen draws of the friend feature. It follows the store, see `applyReferral`.
    @State private var shownReferral: PaywallReferral
    /// True for a moment after a late change, so a tap aimed at the old button does nothing.
    @State private var settling = false
    @State private var settleTask: Task<Void, Never>?
    /// Apple's sheet of a plan button is up, or its result is not handled yet.
    @State private var planPurchaseRunning = false
    /// "Start my free month" was tapped and the store has not answered.
    @State private var freeMonthTapped = false
    @State private var codeBox: CodeBoxRequest?
    @State private var referralAlert: String?

    @State private var showCancelTrialAlert = false
    @State private var showManageSubscriptions = false
    @State private var showPurchaseFailedAlert = false
    /// Set by `.onInAppPurchaseCompletion` on a `.pending` outcome (Ask
    /// to Buy). Sticky for the rest of this screen's life: a pending
    /// purchase needs a parent's approval, so retrying here would only
    /// start a second request.
    @State private var showAskToBuyPendingDeadEnd = false
    @State private var showRestoreAlert = false
    /// The "Message me" sheet (1.3.12): once per install, after a cancelled monthly trial sheet.
    @State private var showMessageSheet = false
    /// A button of the sheet was tapped, so a later swipe-down is not "closed without action".
    @State private var messageSheetActed = false
    @State private var alertAfterSheet: AlertAfterSheet?
    #if DEBUG
    @State private var debugMessageSheetHandled = false
    #endif
    @State private var restoreAlertMessage = ""
    /// Drives the staggered reveal on first appearance.
    @State private var revealed = false
    /// Analytics, once per visit: the plans that were unavailable, and whether the scroll was counted.
    @State private var reportedUnavailable: Set<String> = []
    @State private var scrolledReported = false
    /// Analytics, once per visit: the saving band was on screen, or was dropped for a short screen.
    @State private var savingBandShownReported = false
    @State private var savingBandDroppedReported = false
    /// The bottom safe-area height, to place the link row.
    @State private var safeBottom: CGFloat = 0
    /// The screen width and the width of the four links in ONE row at the current text size. Measured, so the
    /// link row goes under the button only when one row fits (1.3.5): a two-row link row is taller than that zone.
    @State private var screenWidth: CGFloat = 0
    @State private var oneRowLinksWidth: CGFloat = 0
    /// One size for the title and the card prices, scaled with Dynamic
    /// Type so the price stays as big as the title at every text size.
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 32
    /// A fixed state of the friend feature, for the DEBUG screens and pictures: the screen then asks the store
    /// nothing and counts nothing of it.
    private let preview: PaywallReferral?
    /// The saving band of a DEBUG screen ("$24"): there the numbers screen never ran.
    private let previewBand: String?

    /// `entitlements`, `referral`, `askToBuyPending`, `messageSheet` and `preview` are seams for the pictures and tests;
    /// production keeps the defaults.
    @MainActor
    init(source: Entitlements.PaywallSource, entitlements: Entitlements? = nil, askToBuyPending: Bool = false,
         referral: ReferralStore? = nil, preview: PaywallReferral? = nil, previewBand: String? = nil,
         messageSheet: Bool = false) {
        self.preview = preview
        self.previewBand = previewBand
        self.source = source
        let referral = referral ?? .shared
        _entitlements = ObservedObject(wrappedValue: entitlements ?? .shared)
        _referral = ObservedObject(wrappedValue: referral)
        _shownReferral = State(initialValue: preview ?? PaywallReferral(referral))
        _showAskToBuyPendingDeadEnd = State(initialValue: askToBuyPending)
        _showMessageSheet = State(initialValue: messageSheet)
    }

    /// Duo book pose: the column stops short of spanning the hinge.
    private static let maxColumnWidth: CGFloat = 440

    private static let termsURL = URL(string: "https://cloudfull.app/terms/")!
    private static let privacyURL = URL(string: "https://cloudfull.app/privacy/")!
    static let supportURL = URL(string: "mailto:fluffy@cloudfull.app")!
    private static let supportPageURL = URL(string: "https://cloudfull.app/support/")!

    var body: some View {
        referralHandlers(screenWithSheets)
    }

    private var screenWithSheets: some View {
        screen.modifier(ManageSubscriptionsSheetModifier(
            isPresented: $showManageSubscriptions,
            subscriptionGroupID: entitlements.subscriptionGroupID
        ))
        .sheet(isPresented: $showMessageSheet, onDismiss: messageSheetDismissed) {
            MessageMeSheet(entitlements: entitlements, trialTitle: monthlyButton, onMessage: { messageSheetActed = true })
                .modifier(PaywallPurchaseHandlers(
                    entitlements: entitlements,
                    fromMessageSheet: true,
                    onStart: { _ in
                        planPurchaseRunning = true
                        messageSheetActed = true
                        Usage.shared.messageSheetTrial()
                    },
                    onOutcome: { product, outcome in
                        planPurchaseRunning = false
                        handleOutcome(product, outcome, fromMessageSheet: true)
                    }
                ))
        }
    }

    // MARK: - "Give a month, get a month"

    /// The store's answer for this screen now.
    private var liveReferral: PaywallReferral { preview ?? PaywallReferral(referral) }

    private var purchaseRunning: Bool {
        planPurchaseRunning || freeMonthTapped || entitlements.isBuyingLifetime || entitlements.isRestoring
            || referral.isRedeeming || referral.isConfirming
    }

    /// Takes the store's answer with a short fade, never while a purchase runs.
    private func applyReferral() {
        guard let next = PaywallReferral.change(shown: shownReferral, live: liveReferral,
                                                purchaseRunning: purchaseRunning) else { return }
        settling = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { shownReferral = next }
        settleTask?.cancel()
        settleTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { settling = false }
        }
    }

    /// A link asked for the code box while the price screen is up: it opens over it. Other routes are not ours.
    private func takeRoute() {
        guard preview == nil, case let .codeBox(code, hadPlan, filledBy)? = referral.route, codeBox != nil || !otherModalUp
        else { return }
        codeBox = CodeBoxRequest(code: code, hadPlan: hadPlan, filledBy: filledBy)
        referral.routeHandled()
    }

    private func enterCode() {
        guard preview == nil else { return }
        referral.codeBoxOpened(from: .paywall)
        codeBox = CodeBoxRequest()
    }

    /// "Start my free month": Apple's page for a friend's code, Apple's sheet for a friend who paid.
    private func startFreeMonth() {
        guard preview == nil, !freeMonthTapped else { return }
        freeMonthTapped = true
        let state = shownReferral.state
        Task { @MainActor in
            defer { freeMonthTapped = false }
            switch state {
            case .normal:
                return
            case .codeAdded:
                switch await referral.startFreeMonth(source: entitlements.paywallRequest ?? source) {
                case .opened: break
                case .waitsForWeek: referralAlert = ReferralCopy.CodeBox.readyAfterFreeWeek
                case .offline: referralAlert = ReferralCopy.CodeBox.offline
                case .busy: referralAlert = ReferralCopy.CodeBox.serverProblem
                case .refused(let why): referralAlert = ReferralCopy.CodeBox.message(for: why)
                }
            case .friendPaid:
                switch await referral.confirm(purchase: { try await purchase($0, options: $1) }) {
                case .confirmed, .cancelled, .notReady: break
                case .pending: presentAlert(.askToBuyPending)
                case .failed: presentAlert(.purchaseFailed)
                case .offline: referralAlert = ReferralCopy.CodeBox.offline
                case .busy: referralAlert = ReferralCopy.CodeBox.serverProblem
                }
            }
        }
    }

    /// The plan whose price the card names.
    var cardProductID: String {
        // A person on screen 15 has no plan now, so the server signs the offer for the $1 plan
        // (`renewsNext` in the server), also when their old plan had another price.
        if case .friendPaid = shownReferral.state { return StoreProducts.monthly }
        return entitlements.offeredMonthlyID
    }

    /// The card's trial words: the offered trial, or the free month of a friend.
    private var cardTrial: PaywallTrialLine? {
        let months: Int
        switch shownReferral.state {
        case .normal: return trialLine
        case .codeAdded: months = 1
        case let .friendPaid(_, waiting): months = waiting
        }
        let price = entitlements.products.first { $0.id == cardProductID }?.priceText ?? "—"
        return Self.trialLine(value: months, unit: .month, price: price)
    }

    /// The saving band of the card. A person whose plan ended gets none (picture 15).
    private var cardBand: String? {
        if case .friendPaid = shownReferral.state { return nil }
        return savingBandText
    }

    /// Everything of the friend feature that hangs on the screen: the code box, the alert and the changes.
    private func referralHandlers(_ content: some View) -> some View {
        content
            // It never holds the screen back: the screen is up with what the phone knows.
            .task { if preview == nil { await referral.priceScreenAppeared() } }
            .onChange(of: liveReferral) { _, _ in applyReferral() }
            .onChange(of: purchaseRunning) { _, running in
                if !running { applyReferral() }
            }
            .onChange(of: shownReferral.state, initial: true) { _, state in
                if case .friendPaid = state, preview == nil { referral.priceFriendPaidShown() }
                // The "Message me" sheet offers the 7 free days: never over a friend's free month. The app closes it,
                // so it is no swipe and counts no `closed`.
                if state != .normal, showMessageSheet {
                    messageSheetActed = true
                    showMessageSheet = false
                }
            }
            .onChange(of: referral.route, initial: true) { _, _ in takeRoute() }
            .onChange(of: otherModalUp) { _, up in
                if !up { takeRoute() }
            }
            // Back from Apple's page: the check ends, and the button works again.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, referral.isRedeeming { Task { await referral.pollRedeem() } }
                // The app left the screen, so this visit ended: a free month that failed is offered again.
                if phase == .background, preview == nil { referral.priceVisitEnded() }
            }
            // With the switch off the code box goes too.
            .onChange(of: shownReferral.on) { _, on in
                if !on { codeBox = nil }
            }
            .sheet(item: $codeBox) { request in
                CodeSheet(store: referral, request: request, paywallSource: entitlements.paywallRequest ?? source)
            }
            .alert("", isPresented: Binding(get: { referralAlert != nil }, set: { if !$0 { referralAlert = nil } })) {
                Button(PaywallCopy.alertOK, role: .cancel) {}
            } message: {
                Text(referralAlert ?? "")
            }
    }

    private var screen: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)

            // The paywall is a fixed, non-scrolling layout. Only when it cannot fit (the largest
            // text sizes) does it fall back to the scrolling one.
            // The saving band (1.3.12) comes first. When the fixed layout cannot hold it (a short phone, 375 x 667),
            // the same fixed layout without the band is next, so the trial button never moves. Only the scrolling
            // layout of the largest text sizes keeps the band and scrolls.
            ViewThatFits(in: .vertical) {
                fixedLayout(band: cardBand)
                if cardBand != nil { fixedLayout(band: nil) }
                scrollLayout(band: cardBand)
            }
            if linksBelow {
                // The link row sits under the primary button, in the bottom safe-area zone, so the
                // button itself stays exactly where the onboarding's primary button is.
                VStack(spacing: 0) {
                    Spacer()
                    linkRow
                        .padding(.horizontal, PaywallMetrics.sideInset)
                        .padding(.bottom, max(2, (PaywallMetrics.primaryBottomInset + safeBottom - 20) / 2))
                        .reveal(revealed, order: 3, reduceMotion: reduceMotion)
                }
                .frame(maxWidth: Self.maxColumnWidth)
                .frame(maxWidth: .infinity)
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
        .background(alignment: .top) { oneRowLinksProbe }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingStyle.sky)
        // Path B only. An overlay, so no other element moves. Not part of the reveal: it is there at once.
        .overlay(alignment: .topTrailing) { closeButton }
        .preferredColorScheme(.light)
        .onAppear {
            entitlements.paywallAppeared()
            revealed = true
            // K22: the plans are not loaded yet, so the cards use the slower fallback (not when a dead end shows instead).
            if entitlements.products.isEmpty, deadEnd == nil, preview == nil { Usage.shared.paywallCardsNotReady() }
        }
        .onDisappear { entitlements.paywallDisappeared() }
        #if DEBUG
        // How many times the hard cover was raised in this process: a UI test checks it stays 1. It sits in the
        // paywall itself, because the app under a cover is hidden from accessibility.
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("hard_raises_\(entitlements.hardRaiseCount)")
        }
        #endif
        // K20: the Ask to Buy note, once per visit.
        .onChange(of: pendingNote, initial: true) { _, shown in
            if shown { entitlements.paywallDeadEndShown(.askToBuyPending) }
        }
        // K20: a plain message in place of the plan cards, once per visit and reason.
        .onChange(of: deadEnd, initial: true) { _, reason in
            guard let reason else { return }
            switch reason {
            case .productsFailed: entitlements.paywallDeadEndShown(.productsFailed)
            case .paymentsOff: entitlements.paywallDeadEndShown(.paymentsOff)
            }
        }
        // `paywall_root` goes on the ScrollView above, not on the ZStack:
        // an identifier on a bare stack is pushed down onto every child,
        // and would overwrite the children's own identifiers.
        // `Usage.purchase(_:.started)` fires from `purchaseStarted`, not
        // from `Entitlements.handlePurchase`, so a start is counted once.
        // The start, the sale marker and the outcome are one shared modifier, also used by the "Message me" sheet.
        .modifier(PaywallPurchaseHandlers(
            entitlements: entitlements,
            fromMessageSheet: false,
            onStart: { _ in planPurchaseRunning = true },
            onOutcome: { product, outcome in
                planPurchaseRunning = false
                handleOutcome(product, outcome, fromMessageSheet: false)
            }
        ))
        .alert("", isPresented: $showCancelTrialAlert) {
            Button(PaywallCopy.cancelTrialButton) {
                showManageSubscriptions = true
                entitlements.manageSubscriptionsOpened()
                Usage.shared.upgradePromptCancelTapped()
            }
            .accessibilityIdentifier("paywall_cancel_trial_alert")
            Button(PaywallCopy.alertOK, role: .cancel) {
                entitlements.clearPaywall()
            }
        } message: {
            Text(PaywallCopy.cancelTrialPrompt)
        }
        // The lifetime purchase already unlocked access; the cover stayed
        // up only for the prompt above. Once Apple's manage sheet closes,
        // the cover goes too.
        .onChange(of: showManageSubscriptions) { _, isShown in
            if !isShown, entitlements.plainGate == .full { entitlements.clearPaywall() }
        }
        .alert("", isPresented: $showPurchaseFailedAlert) {
            Button(PaywallCopy.alertOK, role: .cancel) {}
        } message: {
            Text(PaywallCopy.purchaseFailedAlert)
        }
        .alert("", isPresented: $showRestoreAlert) {
            // A restore holds the cover up for this alert; once it is
            // answered, an unlocked user's cover goes.
            Button(PaywallCopy.alertOK, role: .cancel) {
                if entitlements.plainGate == .full { entitlements.clearPaywall() }
            }
                .accessibilityIdentifier("paywall_restore_alert")
        } message: {
            Text(restoreAlertMessage)
        }
        // Catches every outbound `Link` on this screen in one place, the
        // same pattern `SettingsView` uses for its own links.
        .environment(\.openURL, Self.paywallOpenURL())
        #if DEBUG
        // `-cloudfull-message-sheet`: clears the once-per-install flag and shows the sheet once the plans and the trial
        // answer are in, with no cancel needed. The rules for the trial and for a person with no plan still apply.
        .onChange(of: debugMessageSheetReady, initial: true) { _, ready in
            guard ready, !debugMessageSheetHandled else { return }
            debugMessageSheetHandled = true
            UserDefaults.standard.removeObject(forKey: Self.messageSheetShownKey)
            showMessageSheetIfDue(isMonthly: true)
        }
        #endif
    }

    @ViewBuilder private var closeButton: some View {
        if entitlements.paywallCanClose, !entitlements.isBuyingLifetime, !entitlements.isRestoring {
            Button {
                entitlements.closePaywallByPerson()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(OnboardingStyle.navy)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 8)
            .accessibilityLabel(String(localized: "Close"))
            .accessibilityIdentifier("paywall_close")
        }
    }

    // MARK: - The "Message me" sheet (1.3.12)

    static let messageSheetShownKey = "paywall.messageSheet.shown"

    /// Catches every outbound `Link` of the price screen and of the sheet in one place, the same pattern
    /// `SettingsView` uses. `inMessageSheet`: a tap on "Message Marshall" in the sheet also counts `paywall.messageSheet.message`.
    static func paywallOpenURL(inMessageSheet: Bool = false, onMessage: @escaping () -> Void = {}) -> OpenURLAction {
        OpenURLAction { url in
            countLinkTap(url, inMessageSheet: inMessageSheet, usage: .shared, onMessage: onMessage)
            return .systemAction
        }
    }

    /// What one link tap counts. Pure on `usage`, so a test reads the counts.
    /// `onMessage` runs on a tap of "Message Marshall" in the sheet, so the sheet knows the person acted.
    static func countLinkTap(_ url: URL, inMessageSheet: Bool, usage: Usage, onMessage: () -> Void = {}) {
        switch url {
        case termsURL: usage.paywallLink(.terms); usage.paywallLeavingViaLink(.terms)
        case privacyURL: usage.paywallLink(.privacy); usage.paywallLeavingViaLink(.privacy)
        case supportURL:
            usage.paywallLink(.support); usage.paywallLeavingViaLink(.support)
            if inMessageSheet { usage.messageSheetMessage(); onMessage() }
        case supportPageURL: usage.paywallLink(.supportPage); usage.paywallLeavingViaLink(.supportPage)
        default: break
        }
    }

    /// The rule for the sheet, pure for the tests. ALL must be true: the cancelled product is the offered monthly; the
    /// button offered the free trial (an intro offer with a free trial); eligibility was read and the person is
    /// eligible; no earlier plan; no plan now (the gate is not FULL); not shown on this install before; no other modal up.
    static func messageSheetDue(isMonthly: Bool, trialOffered: Bool, eligibilityRead: Bool, eligible: Bool,
                                hasEarlierPlan: Bool, gateFull: Bool, alreadyShown: Bool, otherModalUp: Bool) -> Bool {
        isMonthly && trialOffered && eligibilityRead && eligible && !hasEarlierPlan
            && !gateFull && !alreadyShown && !otherModalUp
    }

    /// Writes the once-per-install flag. Called BEFORE the sheet shows, so no path can show it twice.
    static func markMessageSheetShown(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: messageSheetShownKey)
    }

    static func messageSheetAlreadyShown(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: messageSheetShownKey)
    }

    private var otherModalUp: Bool {
        showCancelTrialAlert || showPurchaseFailedAlert || showAskToBuyPendingDeadEnd || showManageSubscriptions
            || showRestoreAlert || showMessageSheet || codeBox != nil || referralAlert != nil
    }

    /// Never over a friend's free month: the screen offers no trial then.
    /// The live state counts too: the screen takes it one update later, after a purchase that was running.
    static func messageSheetMayShow(shown: PaywallReferral, live: PaywallReferral) -> Bool {
        shown.state == .normal && live.state == .normal
    }

    /// Shows the sheet when the rule says so. The flag is written first, then the keys count, then the sheet shows.
    private func showMessageSheetIfDue(isMonthly: Bool) {
        guard Self.messageSheetMayShow(shown: shownReferral, live: liveReferral) else { return }
        let monthly = entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID })
        let trialOffered = monthly?.subscription?.introductoryOffer?.paymentMode == .freeTrial
        guard Self.messageSheetDue(
            isMonthly: isMonthly, trialOffered: trialOffered,
            eligibilityRead: entitlements.trialEligibilityRead, eligible: entitlements.isEligibleForTrial,
            hasEarlierPlan: entitlements.hasEarlierPlan, gateFull: entitlements.plainGate == .full,
            alreadyShown: Self.messageSheetAlreadyShown(), otherModalUp: otherModalUp) else { return }
        Self.markMessageSheetShown()
        Usage.shared.messageSheetShown(source: entitlements.paywallRequest ?? source)
        messageSheetActed = false
        showMessageSheet = true
    }

    /// The sheet went away. With no tap on either button, that was a swipe: `paywall.messageSheet.closed`.
    private func messageSheetDismissed() {
        Self.countSheetDismissal(acted: messageSheetActed, usage: .shared)
        messageSheetActed = true
        // An alert that waited for the sheet to close (S3) shows now, so SwiftUI cannot drop it.
        let next = alertAfterSheet
        alertAfterSheet = nil
        switch next {
        case .purchaseFailed?: showPurchaseFailedAlert = true
        case .askToBuyPending?: showAskToBuyPendingDeadEnd = true
        case .cancelTrial?: showCancelTrialAlert = true
        case nil: break
        }
    }

    /// The sheet went away: with no tap on either button, that was a swipe and counts `paywall.messageSheet.closed`.
    static func countSheetDismissal(acted: Bool, usage: Usage) {
        if !acted { usage.messageSheetClosed() }
    }

    /// An alert that must wait until the message sheet has closed.
    private enum AlertAfterSheet { case purchaseFailed, askToBuyPending, cancelTrial }

    /// Shows the alert now, or after the sheet's dismissal when the sheet is up.
    private func presentAlert(_ alert: AlertAfterSheet) {
        if showMessageSheet {
            alertAfterSheet = alert
            showMessageSheet = false
            return
        }
        switch alert {
        case .purchaseFailed: showPurchaseFailedAlert = true
        case .askToBuyPending: showAskToBuyPendingDeadEnd = true
        case .cancelTrial: showCancelTrialAlert = true
        }
    }

    #if DEBUG
    private var debugMessageSheetReady: Bool {
        ProcessInfo.processInfo.arguments.contains("-cloudfull-message-sheet")
            && entitlements.trialEligibilityRead && !entitlements.products.isEmpty
    }
    #endif

    /// What the price screen and the sheet do with a purchase outcome. A cancel on the price screen may raise the
    /// sheet. A cancel of Apple's sheet that the sheet's own button started never raises it again, and the sheet stays.
    private func handleOutcome(_ product: Product, _ outcome: Entitlements.PurchaseOutcome, fromMessageSheet: Bool) {
        switch outcome {
        case .success:
            break   // `handlePurchase` already unlocked and cleared `paywallRequest` (it set `.lifetime`/`.monthly` itself)
        case .successCancelTrialPrompt:
            presentAlert(.cancelTrial)
        case .unverified, .failed:
            presentAlert(.purchaseFailed)
        case .busy:
            break
        case .userCancelled:
            if !fromMessageSheet { showMessageSheetIfDue(isMonthly: product.id == entitlements.offeredMonthlyID) }
        case .pending:
            presentAlert(.askToBuyPending)
        }
    }

    /// The hard paywall without a scroll view: hero, monthly card, Message Marshall box, flexible
    /// space, then the lifetime line, the trial button and the links pinned at the bottom.
    /// `band` is the saving band's amount, or nil for the layout without the band.
    private func fixedLayout(band: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            if showsPaymentIssueBanner {
                paymentIssueBanner.padding(.top, 16)
                productSection(band: band).padding(.top, 12)
            } else {
                productSection(band: band).padding(.top, 16)
            }
            messageCard.padding(.top, 12)
            Spacer(minLength: 6)
            // `bottomBlock` adds its own side inset: take back the column's, so the two do not add up.
            bottomBlock.padding(.horizontal, pinsBottom ? -PaywallMetrics.sideInset : 0).padding(.bottom, PaywallMetrics.primaryBottomInset)
        }
        .padding(.horizontal, PaywallMetrics.sideInset)
        .padding(.top, 14)
        .frame(maxWidth: Self.maxColumnWidth, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .reveal(revealed, order: 1, reduceMotion: reduceMotion)
        .onAppear { reportSavingBand(shown: band != nil) }
        // A one-point marker carries `paywall_root`: an identifier on the stack would overwrite its children's.
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("paywall_root")
        }
    }

    /// The column fills the screen. The purchase controls and the link row are pinned at the
    /// bottom, where the onboarding's primary button is, so a habit tap lands on the trial
    /// button. At the largest text sizes they scroll with the column instead.
    private func scrollLayout(band: String?) -> some View {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero
                        if showsPaymentIssueBanner {
                            paymentIssueBanner
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 26)
                            productSection(band: band)
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 16)
                        } else {
                            productSection(band: band)
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 30)
                        }
                        messageCard
                            .reveal(revealed, order: 2, reduceMotion: reduceMotion)
                            .padding(.top, 14)
                        Spacer(minLength: 20)
                        if !pinsBottom {
                            bottomBlock
                                .reveal(revealed, order: 3, reduceMotion: reduceMotion)
                        }
                        // 1.2: "Have a code?" row (.offerCodeRedemption) goes here
                    }
                    .padding(.horizontal, PaywallMetrics.sideInset)
                    .padding(.top, 14)
                    .frame(maxWidth: Self.maxColumnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                // K16: the first real scroll of the visit, so the plans below the fold are measured.
                .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y + $0.contentInsets.top > 8 }) { _, scrolled in
                    guard scrolled, !scrolledReported else { return }
                    scrolledReported = true
                    Usage.shared.paywallScrolled(entitlements.paywallRequest ?? source)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if pinsBottom {
                        bottomBlock
                            .frame(maxWidth: Self.maxColumnWidth)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, PaywallMetrics.primaryBottomInset)
                            // Two stacked cards can be too high for a short phone (Japanese at 375 x 667). They
                            // then scroll under the pinned controls, which need a solid area of their own.
                            .background {
                                if shownReferral.on { OnboardingStyle.sky.ignoresSafeArea(edges: .bottom) }
                            }
                            .reveal(revealed, order: 3, reduceMotion: reduceMotion)
                    }
                }
                .accessibilityIdentifier("paywall_root")
                .onAppear { reportSavingBand(shown: band != nil) }
            }
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                CloudMascot(width: 84)
                    .frame(height: 54)
                    .padding(.bottom, 14)
                // App Review 3.1.2 compares the billed price with any "free"
                // or trial wording: the price must be at least as prominent.
                // The card price and this title share one scaled size
                // (`@ScaledMetric`, so both follow Dynamic Type together).
                // The title is black weight and the price bold. The trial
                // wording stays at footnote size, and the owner's title must
                // not say "free".
                Text(PaywallCopy.hardTitle)
                    .font(.system(size: headlineSize, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(OnboardingStyle.navy)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)                // one line at every width and text size
                    .minimumScaleFactor(0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywall_title")
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)
                SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks,
                            narrowBreaks: PaywallMetrics.bodyNarrowBreaks)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PaywallCopy.body)
            }
            .frame(maxWidth: .infinity)
            .reveal(revealed, order: 0, reduceMotion: reduceMotion)

        }
    }

    // MARK: - Products / dead ends

    /// Why the product cards are hidden in favor of a plain message and a
    /// Try Again button. Checked in this order: a pending Ask to Buy, once
    /// set, is sticky and outranks everything else; then a failed product
    /// load, then payments being off. A billing-retry subscription is NOT
    /// a dead end: the products stay visible (lifetime is still a way
    /// out), with the payment banner and a Manage Subscription button
    /// above them.
    private enum DeadEnd {
        case productsFailed, paymentsOff
    }

    private var deadEnd: DeadEnd? {
        if entitlements.productsLoadFailed { return .productsFailed }
        if !entitlements.canMakePayments { return .paymentsOff }
        return nil
    }

    /// An Ask to Buy request is waiting for a parent. A note only: the plan buttons and Restore stay (a
    /// declined request sends no event, so the person must be able to try again).
    private var pendingNote: Bool { showAskToBuyPendingDeadEnd || entitlements.askToBuyPending }

    @ViewBuilder
    private func productSection(band: String?) -> some View {
        VStack(spacing: 10) {
            if pendingNote {
                HStack(spacing: 10) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
                    Text(PaywallCopy.deadEndAskToBuyPending)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(OnboardingStyle.navy)
                        .accessibilityIdentifier("paywall_dead_end_ask_to_buy")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PaywallMetrics.cardPadding)
                .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(Color.white.opacity(0.6)))
            }
            productSectionBody(band: band)
        }
    }

    @ViewBuilder
    private func productSectionBody(band: String?) -> some View {
        if let deadEnd {
            VStack(spacing: 14) {
                Image(systemName: "icloud.slash")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
                Text(deadEndText(deadEnd))
                    .font(.body.weight(.medium))
                    .foregroundStyle(OnboardingStyle.navy)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier(deadEndIdentifier(deadEnd))
                Button(PaywallCopy.tryAgain) {
                    Usage.shared.paywallLink(.tryAgain)
                    Task { await entitlements.refresh() }
                }
                .buttonStyle(PaywallPlanButtonStyle())
                .accessibilityIdentifier("paywall_try_again")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .padding(.horizontal, 20)
            .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
        } else {
            // The monthly card shows only the wording (no button inside). The trial button and the
            // lifetime line are `ProductView`s of their own in `bottomBlock`.
            productCard(id: cardProductID, style: PaywallMonthlyCardStyle(
                eyebrow: PaywallCopy.monthlyEyebrow,
                priceSize: headlineSize,
                trial: cardTrial,
                savingBand: band,
                onUnavailable: reportUnavailable,
                retry: { Task { await entitlements.refresh() } }
            ))
            .accessibilityIdentifier("paywall_monthly")
        }
    }

    // MARK: - The saving band (1.3.12)

    /// The yearly saving ("$24") for the band under the Monthly card, or nil. It shows only for the paywall that the
    /// numbers screen's "Start saving" raises (`Entitlements.savingBand`) and only for the two onboarding sources.
    private var savingBandText: String? {
        if preview != nil, let previewBand { return deadEnd == nil ? previewBand : nil }
        return Self.savingBandText(band: entitlements.savingBand, source: entitlements.paywallRequest ?? source,
                            hasDeadEnd: deadEnd != nil)
    }

    /// The rule for the band, pure for the tests. A dead end shows no card, so it shows no band.
    static func savingBandText(band: String?, source: Entitlements.PaywallSource, hasDeadEnd: Bool) -> String? {
        guard let band, !band.isEmpty, !hasDeadEnd, source == .onboardingEnd || source == .hardReplay else { return nil }
        return band
    }

    /// The layout that was drawn tells the truth: with the band it counts `paywall.savingsBand.shown` once per visit,
    /// without it (the band was due but the fixed layout could not hold it) `paywall.savingsBand.droppedCompact`.
    private func reportSavingBand(shown: Bool) {
        guard preview == nil, cardBand != nil else { return }
        if shown {
            guard !savingBandShownReported else { return }
            savingBandShownReported = true
            Usage.shared.savingsBandShown(source: entitlements.paywallRequest ?? source)
        } else {
            guard !savingBandDroppedReported else { return }
            savingBandDroppedReported = true
            Usage.shared.savingsBandDroppedCompact()
        }
    }

    /// The text sizes from which the pinned bottom block would eat the screen. Then it scrolls.
    private var pinsBottom: Bool { typeSize < .accessibility1 }

    /// The link row goes under the button, in the home-indicator zone, when the phone has one, the bottom block is
    /// pinned, and the four links fit ONE row at this text size and width. Otherwise it is part of `bottomBlock`.
    private var linksBelow: Bool {
        Self.linksBelow(pinsBottom: pinsBottom, hasDeadEnd: deadEnd != nil, safeBottom: safeBottom,
                        oneRowWidth: oneRowLinksWidth, columnWidth: min(Self.maxColumnWidth, screenWidth) - 2 * PaywallMetrics.sideInset)
    }

    /// The rule for `linksBelow`, pure for the layout test. An unmeasured width (0) is "does not fit", so the row stays
    /// in the bottom block until the probe has answered.
    static func linksBelow(pinsBottom: Bool, hasDeadEnd: Bool, safeBottom: CGFloat, oneRowWidth: CGFloat, columnWidth: CGFloat) -> Bool {
        pinsBottom && !hasDeadEnd && safeBottom >= PaywallMetrics.linksBelowMinSafeInset
            && oneRowWidth > 0 && oneRowWidth <= columnWidth
    }

    private var oneRowLinksProbe: some View {
        PaywallLinksProbe()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { oneRowLinksWidth = $0 }
    }

    /// The lifetime line and the trial button (and the link row, when it is not under them). Pinned at
    /// the bottom, with the button at the onboarding primary button's position.
    private var bottomBlock: some View {
        VStack(spacing: 0) {
            if !linksBelow, pinsBottom {
                linkRow.padding(.bottom, deadEnd == nil ? 4 : 0)   // no home-indicator zone: above the lifetime line
            }
            if deadEnd == nil {
                productCard(id: entitlements.offeredLifetimeID, style: PaywallLifetimeLineStyle(onUnavailable: reportUnavailable))
                    .padding(.bottom, 2)
                mainButton
                    .allowsHitTesting(!settling)
                    .padding(.horizontal, OnboardingStyle.columnInset - PaywallMetrics.sideInset)
                    .padding(.bottom, pinsBottom ? 0 : 14)
            }
            if !pinsBottom { linkRow }
        }
        .padding(.horizontal, pinsBottom ? PaywallMetrics.sideInset : 0)
    }

    /// The primary button: the monthly plan, or the friend's free month.
    @ViewBuilder private var mainButton: some View {
        if shownReferral.state == .normal {
            productCard(id: entitlements.offeredMonthlyID, style: PaywallMonthlyButtonStyle(title: monthlyButton))
        } else {
            let busy = freeMonthTapped || referral.isRedeeming || referral.isConfirming
            Button(action: startFreeMonth) {
                ZStack {
                    Text(ReferralCopy.Price.startFreeMonth).opacity(busy ? 0 : 1)
                    if busy { ProgressView().tint(.white) }
                }
            }
            .buttonStyle(PaywallPlanButtonStyle())
            .disabled(busy)
            .accessibilityLabel(ReferralCopy.Price.startFreeMonth)
            .accessibilityIdentifier("paywall_free_month_button")
        }
    }

    /// K21: one plan card is unavailable. Counted once per plan and visit.
    private func reportUnavailable(_ plan: Usage.PurchaseProduct) {
        if reportedUnavailable.insert(plan.rawValue).inserted { Usage.shared.paywallCardUnavailable(plan) }
    }

    @ViewBuilder
    private func productCard<S: ProductViewStyle>(id: String, style: S) -> some View {
        if let product = entitlements.products.first(where: { $0.id == id }) {
            ProductView(product).productViewStyle(style)
        } else {
            ProductView(id: id).productViewStyle(style)
        }
    }

    /// The trial the monthly card can offer this person: a free introductory offer on the loaded
    /// product, and the person is eligible for it. `nil` means no trial wording at all: the card
    /// falls back to "Subscribe" and the plain caption. The length is never hard-coded.
    private var trialLine: PaywallTrialLine? {
        #if DEBUG
        // `-cloudfull-preview-trial`: shows the trial wording (7 days, real price) before the
        // introductory offer exists in App Store Connect. Display only: purchase, analytics and ad
        // events never read this. Compiled out of a Release build.
        if ProcessInfo.processInfo.arguments.contains("-cloudfull-preview-trial"),
           let monthly = entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID }) {
            return Self.trialLine(value: 1, unit: .week, price: monthly.priceText)
        }
        #endif
        guard Self.trialMayShow(eligibilityRead: entitlements.trialEligibilityRead, eligible: entitlements.isEligibleForTrial, hasEarlierPlan: entitlements.hasEarlierPlan),
              let monthly = entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID }),
              let offer = monthly.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        return Self.trialLine(value: offer.period.value, unit: offer.period.unit, price: monthly.priceText)
    }

    /// Trial wording shows for an eligible person, and while eligibility has not been read yet (so the card and the
    /// button do not flip from "$1 / month" to "7 days free" a moment after the plans load).
    static func trialMayShow(eligibilityRead: Bool, eligible: Bool, hasEarlierPlan: Bool = false) -> Bool {
        Entitlements.trialPossible(eligibilityRead: eligibilityRead, eligible: eligible, hasEarlierPlan: hasEarlierPlan)
    }

    private var monthlyButton: String { Self.monthlyButtonTitle(trialLine) }

    /// "Start 7-day free trial" with a trial, today's "Subscribe" without one.
    static func monthlyButtonTitle(_ trial: PaywallTrialLine?) -> String {
        guard let trial else { return PaywallCopy.subscribeButton }
        return trial.button
    }

    /// The trial wording for one offer period and the localized price. Internal for the copy tests.
    static func trialLine(value: Int, unit: Product.SubscriptionPeriod.Unit, price: String) -> PaywallTrialLine {
        return PaywallTrialLine(
            primary: PaywallCopy.trialPrimary(value: value, unit: unit),
            safeLine: PaywallCopy.trialSafeLine(value: value, unit: unit, price: price),
            adjective: trialAdjective(value: value, unit: unit),
            button: PaywallCopy.trialButton(value: value, unit: unit))
    }

    /// "7-day". Not shown: the button is one localized sentence (`PaywallCopy.trialButton`).
    static func trialAdjective(value: Int, unit: Product.SubscriptionPeriod.Unit) -> String {
        let period = (value: value, unit: unit)
        switch period.unit {
        case .day: return "\(period.value)-day"
        case .week: return "\(period.value * 7)-day"
        case .month: return "\(period.value)-month"
        case .year: return "\(period.value)-year"
        @unknown default: return "\(period.value)"
        }
    }

    private func deadEndText(_ deadEnd: DeadEnd) -> String {
        switch deadEnd {
        case .productsFailed: return PaywallCopy.deadEndProductsFailed
        case .paymentsOff: return PaywallCopy.deadEndPaymentsOff
        }
    }

    private func deadEndIdentifier(_ deadEnd: DeadEnd) -> String {
        switch deadEnd {
        case .productsFailed: return "paywall_dead_end_products"
        case .paymentsOff: return "paywall_dead_end_payments"
        }
    }

    // MARK: - Payment issue banner

    /// Shown whenever the monthly subscription's own status is mid
    /// billing retry. The products stay on screen under it.
    private var showsPaymentIssueBanner: Bool {
        entitlements.subscriptionStatus?.state == .inBillingRetryPeriod
    }

    private var paymentIssueBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "creditcard.trianglebadge.exclamationmark")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(red: 0.80, green: 0.40, blue: 0.0))   // 3:1 or better on white
            VStack(alignment: .leading, spacing: 6) {
                Text(PaywallCopy.paymentIssue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(OnboardingStyle.navy)
                    .accessibilityIdentifier("paywall_payment_issue")
                Button(PaywallCopy.settingsRowManageSubscription) {
                    showManageSubscriptions = true
                    entitlements.manageSubscriptionsOpened()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
                .contentShape(Rectangle().inset(by: -13))   // a 44 pt tap target, no layout change
                .accessibilityIdentifier("paywall_manage_subscription")
            }
        }
        .padding(PaywallMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
    }

    // MARK: - Message card and link row

    /// The owner's own note, as a quiet card: one person, one address,
    /// no sales voice. With the friend feature on, two small cards.
    private var messageCard: some View {
        Group {
            if shownReferral.on {
                PaywallCodeCards(state: shownReferral.state, onEnterCode: enterCode)
            } else {
                oneMessageCard
            }
        }
        .allowsHitTesting(!settling)
    }

    private var oneMessageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            PaywallSupportText()
            Link(destination: Self.supportURL) {
                HStack(spacing: 6) {
                    Image(systemName: "envelope.fill")
                    Text(ReferralCopy.Price.messageMe)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
            }
            .accessibilityIdentifier("paywall_support")
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 17, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous)
            .fill(Color.white.opacity(0.6)))
    }

    /// Restore, Terms, Privacy, Support: one row when it fits; two rows of
    /// two at larger text sizes or on a narrow screen, so nothing truncates.
    private var linkRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PaywallMetrics.linkSpacing) {
                restoreButton
                termsLink
                privacyLink
                supportPageLink
            }
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 12) {
                HStack(spacing: PaywallMetrics.linkSpacing) { restoreButton; termsLink }
                HStack(spacing: PaywallMetrics.linkSpacing) { privacyLink; supportPageLink }
            }
        }
        .font(PaywallMetrics.linkFont)
        .foregroundStyle(OnboardingStyle.navy)
        .frame(maxWidth: .infinity)
    }

    private var restoreButton: some View {
            Button(PaywallCopy.settingsRowRestore) {
                Usage.shared.paywallLink(.restore)
                Task {
                    let outcome = await entitlements.restore()
                    switch outcome {
                    case .restored: restoreAlertMessage = PaywallCopy.restoreRestored
                    case .nothingFound: restoreAlertMessage = PaywallCopy.restoreNothingFound
                    case .failed: restoreAlertMessage = PaywallCopy.restoreFailed
                    case .cancelled: return   // the user backed out; nothing to say
                    }
                    showRestoreAlert = true
                }
            }
            .disabled(entitlements.isRestoring)
            .accessibilityIdentifier("paywall_restore")
    }

    private var termsLink: some View {
        Link(PaywallCopy.termsLinkLabel, destination: Self.termsURL)
            .accessibilityIdentifier("paywall_terms")
    }

    private var privacyLink: some View {
        Link(PaywallCopy.privacyLinkLabel, destination: Self.privacyURL)
            .accessibilityIdentifier("paywall_privacy")
    }

    private var supportPageLink: some View {
        Link(PaywallCopy.supportPageLinkLabel, destination: Self.supportPageURL)
            .accessibilityIdentifier("paywall_support_page")
    }
}

/// The sentence of the one note card. One line when it fits; at the default type sizes on a narrow column the
/// two forced lines of the small card. Above `.large` type it wraps naturally. Internal for the layout tests.
struct PaywallSupportText: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    static var sentence: String { PaywallCardText.joined(ReferralCopy.Price.questionsCard) }

    var body: some View {
        if typeSize <= .large {
            ViewThatFits(in: .horizontal) {
                line(Self.sentence)
                line(ReferralCopy.Price.questionsCard)
                line(Self.sentence)
            }
        } else {
            line(Self.sentence)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .accessibilityLabel(Self.sentence)
            .font(PaywallMetrics.messageFont)
            .foregroundStyle(OnboardingStyle.body)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the price screen takes from the friend feature, so a late answer is applied at a good moment.
struct PaywallReferral: Equatable {
    /// The feature is on: two small cards.
    var on = false
    var state: ReferralPriceState = .normal

    /// The screen's next value, or nil to leave it: nothing is new, or a purchase runs.
    static func change(shown: PaywallReferral, live: PaywallReferral, purchaseRunning: Bool) -> PaywallReferral? {
        live == shown || purchaseRunning ? nil : live
    }
}

extension PaywallReferral {
    @MainActor
    init(_ store: ReferralStore) {
        on = store.isOn
        state = on ? store.priceState : .normal
    }
}

// MARK: - The saving band (1.3.12)

/// The navy band at the bottom of the Monthly card: "Cloudfull can save you $24 a year", with the amount and the
/// period in a heavier weight. Internal for the layout tests.
struct PaywallSavingBand: View {
    /// The formatted yearly saving, for example "$24".
    let amount: String

    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 22

    /// The localized sentence with the markdown bold part (`**%@ a year**`) set in heavy (800).
    static func sentence(_ amount: String, font: Font = .headline, bundle: Bundle = .main,
                         locale: Locale = .current) -> AttributedString {
        // The marks are read here, not by Markdown: it makes no bold run when a price that starts with a sign
        // ("$24") follows a Japanese letter, and the person then sees the marks.
        let parts = String(localized: "Cloudfull can save you **\(amount) a year**", bundle: bundle, locale: locale)
            .components(separatedBy: "**")
        var text = AttributedString()
        for (index, part) in parts.enumerated() {
            var run = AttributedString(part)
            if index % 2 == 1 {
                run.inlinePresentationIntent = .stronglyEmphasized
                run.font = font.weight(.heavy)
            }
            text += run
        }
        return text
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wallet.bifold")
                .font(.system(size: iconSize))
                .accessibilityHidden(true)
            // ONE line on a normal phone: the headline size when it fits, a smaller size when a wide amount
            // (for example the yen sign) would wrap, two lines of the headline size only on a narrow phone.
            ViewThatFits(in: .horizontal) {
                Text(Self.sentence(amount)).font(.headline)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: true)
                Text(Self.sentence(amount, font: .subheadline)).font(.subheadline)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: true)
                Text(Self.sentence(amount)).font(.headline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, PaywallMetrics.cardPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OnboardingStyle.navy,
                    in: UnevenRoundedRectangle(bottomLeadingRadius: PaywallMetrics.cardRadius,
                                               bottomTrailingRadius: PaywallMetrics.cardRadius,
                                               style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall_saving_band")
    }
}

// MARK: - Product card style

/// The monthly card's trial wording for one offer (1.3.3). Built from the product, never hard-coded.
struct PaywallTrialLine: Equatable {
    /// "7 days free": the primary line of the trial-primary layout.
    let primary: String
    /// "7 days free, then $1 a month.": the bold line of the Apple-safe layout.
    let safeLine: String
    /// "7-day". Not shown on screen.
    let adjective: String
    /// "Start 7-day free trial".
    let button: String
}

/// The monthly card (1.3.3): the eyebrow, one price line, and the owner's caption. No button: the
/// trial button is its own `ProductView` at the bottom of the screen.
///
/// With a trial, the line reads "7 days free then $1 / month" (trial and price bold and large,
/// "then" and " / month" small and gray). Without one, "$1 / month". With
/// `PaywallMetrics.trialIsPrimary == false` (the Apple-safe variant) the price line comes first
/// and the trial is a bold footnote under it, so the billed price stays the biggest text.
private struct PaywallMonthlyCardStyle: ProductViewStyle {
    let eyebrow: String
    let priceSize: CGFloat
    var trial: PaywallTrialLine?
    /// The yearly saving ("$24") for the navy band at the bottom of the card (1.3.12). nil = no band.
    var savingBand: String? = nil
    var onUnavailable: (Usage.PurchaseProduct) -> Void = { _ in }
    /// Try again, for a monthly product that did not load.
    var retry: () -> Void = {}

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(OnboardingStyle.body)

            priceLine(configuration)

            if case .failure = configuration.state {
                unavailableRow
            } else if case .unavailable = configuration.state {
                unavailableRow
            }

            if let trial, !PaywallMetrics.trialIsPrimary {
                Text(trial.safeLine)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(OnboardingStyle.navy)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywall_trial_safe_line")
            }

            PaywallCaptionText()
                .accessibilityIdentifier("paywall_terms_text")

            if let savingBand {
                // Flush with the card's sides and bottom: negative padding takes back the card's padding.
                PaywallSavingBand(amount: savingBand)
                    .padding(.horizontal, -PaywallMetrics.cardPadding)
                    .padding(.bottom, -PaywallMetrics.cardPadding)
                    .padding(.top, 6)
            }
        }
        .padding(PaywallMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
    }

    /// The localized price line with its parts styled: the trial and the price large and bold, the other
    /// words small and gray (semibold before the price, medium after it).
    private func styledPriceLine(_ sentence: String, trial: String?, price: String) -> Text {
        var line = AttributedString(sentence)
        line.font = .subheadline.weight(.medium)
        line.foregroundColor = OnboardingStyle.body
        let big = Font.system(size: priceSize, weight: .bold).monospacedDigit()
        let trialRange = trial.flatMap { line.range(of: $0) }
        // The price is searched outside the trial words, which also hold a number.
        var priceRange = line.range(of: price, options: .backwards)
        if let t = trialRange, let p = priceRange, p.overlaps(t) { priceRange = line.range(of: price) }
        if trialRange != nil, let p = priceRange {
            line[line.startIndex..<p.lowerBound].font = .subheadline.weight(.semibold)
        }
        for range in [trialRange, priceRange].compactMap({ $0 }) {
            line[range].font = big
            line[range].foregroundColor = OnboardingStyle.navy
        }
        return Text(line)
    }

    /// "7 days free then $1 / month", or "$1 / month". One line that scales down to fit (a 375 pt phone); at the
    /// accessibility text sizes it wraps instead of shrinking to nothing (`PaywallPriceLine`).
    @ViewBuilder
    private func priceLine(_ configuration: Configuration) -> some View {
        let price = priceString(configuration)
        let line: Text = {
            if let trial, PaywallMetrics.trialIsPrimary {
                return styledPriceLine(PaywallCopy.trialPriceLine(trial: trial.primary, price: price),
                                       trial: trial.primary, price: price)
            }
            return styledPriceLine(PaywallCopy.monthlyPriceLine(price: price), trial: nil, price: price)
        }()
        PaywallPriceLine(text: line)
            .accessibilityIdentifier("paywall_price_line")
    }

    private func priceString(_ configuration: Configuration) -> String {
        if case .success(let product) = configuration.state { return product.priceText }
        return "—"
    }

    /// This one product did not load: say so in the card and offer Try again.
    private var unavailableRow: some View {
        HStack(spacing: 10) {
            Text(PaywallCopy.deadEndProductsFailed)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
            Button(PaywallCopy.tryAgain, action: retry)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
                .accessibilityIdentifier("paywall_monthly_try_again")
        }
        .onAppear { onUnavailable(.monthly) }
    }
}

/// The four link labels in one row, never shown: only its width is read, at the same font and text size as the
/// paywall's link row. Internal so the layout test can measure it at each text size.
struct PaywallLinksProbe: View {
    var body: some View {
        HStack(spacing: PaywallMetrics.linkSpacing) {
            Text(PaywallCopy.settingsRowRestore)
            Text(PaywallCopy.termsLinkLabel)
            Text(PaywallCopy.privacyLinkLabel)
            Text(PaywallCopy.supportPageLinkLabel)
        }
        .font(PaywallMetrics.linkFont)
        .lineLimit(1)
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
    }
}

/// The monthly price line. Up to the large accessibility sizes it is one line that shrinks to fit; from
/// `.accessibility3` it wraps, so the price never truncates or shrinks past reading at 375 pt.
struct PaywallPriceLine: View {
    let text: Text
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize >= .accessibility3 {
            text.fixedSize(horizontal: false, vertical: true)
        } else {
            text.lineLimit(1).minimumScaleFactor(0.5)
        }
    }
}

/// "Lifetime: $10 one payment. Buy now": one centered text line whose last words are underlined (same weight as the rest) and
/// underlined. The whole line is the button (a bigger tap target). "payment." and "Buy now" are
/// glued with no-break spaces, so "Buy now" never sits alone on a line at a large text size.
private struct PaywallLifetimeLineStyle: ProductViewStyle {
    var onUnavailable: (Usage.PurchaseProduct) -> Void = { _ in }

    func makeBody(configuration: Configuration) -> some View {
        let price: String = {
            if case .success(let product) = configuration.state { return product.priceText }
            return PaywallCopy.lifetimePricePlaceholder
        }()
        let unavailable: Bool = {
            switch configuration.state {
            case .failure, .unavailable: return true
            default: return false
            }
        }()
        let buyNow = PaywallCopy.lifetimeBuyNow.replacingOccurrences(of: " ", with: "\u{00A0}")
        let sentence = PaywallCopy.lifetimeSentence(price: price, buyNow: buyNow)
            .replacingOccurrences(of: " " + buyNow, with: "\u{00A0}" + buyNow)
        var line = AttributedString(sentence)
        line.font = .subheadline
        line.foregroundColor = OnboardingStyle.body
        if let range = line.range(of: buyNow) {
            line[range].underlineStyle = .single
            line[range].foregroundColor = OnboardingStyle.navy
        }
        return Button {
            configuration.purchase()
        } label: {
            Text(line)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(configuration.product == nil)
        .accessibilityLabel(PaywallCopy.lifetimeSentence(price: price, buyNow: PaywallCopy.lifetimeBuyNow))
        .accessibilityIdentifier("paywall_lifetime")
        .onAppear { if unavailable { onUnavailable(.lifetime) } }
    }
}

/// The primary button: the monthly purchase, "Start 7-day free trial" or "Subscribe".
struct PaywallMonthlyButtonStyle: ProductViewStyle {
    let title: String
    /// The price screen's own identifier by default; the "Message me" sheet passes its own.
    var identifier = "paywall_monthly_button"

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.purchase()
        } label: {
            Text(title)
        }
        .buttonStyle(PaywallPlanButtonStyle())
        .disabled(configuration.product == nil)
        .accessibilityIdentifier(identifier)
    }
}

/// The monthly card's caption: two even lines at 402 pt, three at 375 pt, never an orphan word.
/// Above `.large` type it wraps naturally. Internal for the layout tests.
struct PaywallCaptionText: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize <= .large {
            ViewThatFits(in: .horizontal) {
                line(PaywallMetrics.captionBreaks)
                line(PaywallMetrics.captionNarrowBreaks)
                line(PaywallCopy.monthlyCaption)
            }
        } else {
            line(PaywallCopy.monthlyCaption)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .accessibilityLabel(PaywallCopy.monthlyCaption)
            .font(.caption2)
            .foregroundStyle(OnboardingStyle.body)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Navy capsule button of the paywall cards and the Try again button.
struct PaywallPlanButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: PaywallMetrics.planButtonHeight)
            .background(Capsule().fill(OnboardingStyle.navy))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
    }
}

// MARK: - Reveal

private extension View {
    /// The staggered appearance on first show: each block fades and rises
    /// in order. With Reduce Motion on, everything is simply there.
    func reveal(_ shown: Bool, order: Int, reduceMotion: Bool) -> some View {
        let on = shown || reduceMotion
        return self
            .opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 18)
            .animation(
                reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.86).delay(0.06 * Double(order)),
                value: shown
            )
    }
}

#Preview {
    PaywallView(source: .keep)
}

/// Wraps `.manageSubscriptionsSheet`, falling back to the whole-app
/// overload when `subscriptionGroupID` is not yet known — only `Product`
/// knows its own group id, and the monthly product may not have loaded
/// yet. Shared by `PaywallView` and `SettingsView`, the two screens that
/// show this sheet.
struct ManageSubscriptionsSheetModifier: ViewModifier {
    @Binding var isPresented: Bool
    let subscriptionGroupID: String?

    func body(content: Content) -> some View {
        if let subscriptionGroupID {
            content.manageSubscriptionsSheet(isPresented: $isPresented, subscriptionGroupID: subscriptionGroupID)
        } else {
            content.manageSubscriptionsSheet(isPresented: $isPresented)
        }
    }
}

/// The purchase chain of a screen that holds `ProductView`s: the start, the sale marker and the outcome. Shared by the
/// price screen and the "Message me" sheet (1.3.12), so a tap on either counts exactly one start and one outcome. A
/// sheet is a separate presentation: its content carries its own copy, which replaces the screen's in the environment.
struct PaywallPurchaseHandlers: ViewModifier {
    let entitlements: Entitlements
    /// The trial button of the "Message me" sheet: the start and the result carry the `fromMessageSheet` keys.
    var fromMessageSheet = false
    var onStart: (Product) -> Void = { _ in }
    let onOutcome: (Product, Entitlements.PurchaseOutcome) -> Void

    func body(content: Content) -> some View {
        content
            // `Usage.purchase(_:.started)` fires from `purchaseStarted`, not from `Entitlements.handlePurchase`,
            // so a start is counted once.
            .onInAppPurchaseStart { product in
                onStart(product)
                entitlements.purchaseStarted(product, fromMessageSheet: fromMessageSheet)
            }
            // Marks each sale with this install's token. A purchase that StoreKit later delivers to
            // another device of the same buyer carries it, so that device does not count it again.
            .inAppPurchaseOptions { _ in AdEvents.purchaseOptions() }
            .onInAppPurchaseCompletion { product, result in
                Task { @MainActor in
                    let outcome = await entitlements.handlePurchase(product, result)
                    onOutcome(product, outcome)
                }
            }
    }
}
