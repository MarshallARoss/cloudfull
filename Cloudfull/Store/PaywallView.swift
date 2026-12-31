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
    /// The same height as the onboarding's primary button (`OnboardingStyle.buttonHeight`), so the pay
    /// button covers the same area as the button that leads to it.
    static let planButtonHeight: CGFloat = OnboardingStyle.buttonHeight
    /// The gap under the pinned primary button: the onboarding's own (`OnboardingScaffold`, 16 pt).
    static let primaryBottomInset: CGFloat = 16
    /// The link row sits under the button, inside the home-indicator zone, only when the bottom safe
    /// area is at least this tall. On a phone with no such zone it sits above the pay button.
    static let linksBelowMinSafeInset: CGFloat = 24
    /// Today's paywall draws this sentence in the rounded design; it is the one
    /// text that fits one line at 15 pt without tighter letter spacing.
    static let messageFont = Font.system(.subheadline, design: .rounded)
    static let linkFont = Font.footnote.weight(.semibold)
    static let linkSpacing: CGFloat = 18
    static let bodyBreaks = String(localized: "Buy once to delete, keep, share, organize,\nshrink videos, and more.")
    /// Three lines for a narrow screen (375 pt): none holds 1 or 2 words.
    static let bodyNarrowBreaks = String(localized: "Buy once to delete,\nkeep, share, organize,\nshrink videos, and more.")
    /// The support sentence in two lines, for a narrow screen.
    static let supportBreaks = String(localized: "Questions about Cloudfull\nor pricing? Message me.")
    /// The price card's caption in two lines.
    static let captionBreaks = String(localized: "One payment. No subscription.\nThanks for supporting a small business.")
}

/// Shown as a `.fullScreenCover(item:)` from `PermissionGateView` for a person who has no current plan
/// (HARD). There is no swipe: a purchase, a restore or an entitlement that arrives (the gate turns FULL) takes it
/// away. Path B of the start test also has a close button: old B before the first Empty Bin; new B for 48 hours
/// after the price behind the bin. Above whichever screen is up, on any Duo pose.
///
/// The look is the onboarding's own: the blue sky with cloud silhouettes,
/// the mascot, white cards with navy capsule buttons.
/// Only a person with no plan sees it, so it has one form (1.3.15): one one-time purchase, no monthly plan and
/// no free week. The product is sold through Apple's `ProductView`: a custom `ProductViewStyle` draws the card
/// (`PaywallOneTimeCardStyle`) and another the pinned button (`PaywallPayButtonStyle`), which calls
/// `configuration.purchase()`; StoreKit still draws the purchase sheet and still reports through
/// `.onInAppPurchaseStart/Completion`.
/// Every word on the screen comes from `PaywallCopy`.
struct PaywallView: View {
    /// Which rail action, or Settings, raised this paywall. Recorded in
    /// analytics by `Entitlements.require`; the screen itself reads the
    /// same for every source (owner, 2026-11-03).
    let source: Entitlements.PaywallSource

    @ObservedObject private var entitlements: Entitlements
    /// New B: the close button also goes when the 48 hours end while this screen is still up.
    @ObservedObject private var startPath = StartPathStore.shared
    /// The hard paywall (1.3.3). The close button of path B is read live from
    /// `Entitlements.paywallCanClose`, so it goes as soon as the test no longer holds the price back.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var showCancelTrialAlert = false
    @State private var showManageSubscriptions = false
    @State private var showPurchaseFailedAlert = false
    /// Set by `.onInAppPurchaseCompletion` on a `.pending` outcome (Ask
    /// to Buy). Sticky for the rest of this screen's life: a pending
    /// purchase needs a parent's approval, so retrying here would only
    /// start a second request.
    @State private var showAskToBuyPendingDeadEnd = false
    @State private var showRestoreAlert = false
    @State private var restoreAlertMessage = ""
    /// Drives the staggered reveal on first appearance.
    @State private var revealed = false
    /// Analytics, once per visit: the plans that were unavailable, and whether the scroll was counted.
    @State private var reportedUnavailable: Set<String> = []
    @State private var scrolledReported = false
    /// The one-time product of this visit and the band it came with. Set once the product is loaded and kept, so the
    /// price never changes under the finger and the layout never jumps. Only a new currency sets it again.
    @State private var frozen: PaywallOffered?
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
    /// `entitlements` and `askToBuyPending` are seams for the picture tests; production keeps the defaults.
    init(source: Entitlements.PaywallSource, entitlements: Entitlements = .shared, askToBuyPending: Bool = false) {
        self.source = source
        _entitlements = ObservedObject(wrappedValue: entitlements)
        _showAskToBuyPendingDeadEnd = State(initialValue: askToBuyPending)
    }

    /// Duo book pose: the column stops short of spanning the hinge.
    private static let maxColumnWidth: CGFloat = 440

    private static let termsURL = URL(string: "https://cloudfull.app/terms/")!
    private static let privacyURL = URL(string: "https://cloudfull.app/privacy/")!
    static let supportURL = URL(string: "mailto:fluffy@cloudfull.app")!
    private static let supportPageURL = URL(string: "https://cloudfull.app/support/")!

    var body: some View {
        screen.modifier(ManageSubscriptionsSheetModifier(
            isPresented: $showManageSubscriptions,
            subscriptionGroupID: entitlements.subscriptionGroupID
        ))
    }

    private var screen: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)

            // The paywall is a fixed, non-scrolling layout. Only when it cannot fit (the largest
            // text sizes) does it fall back to the scrolling one.
            // The saving band comes first. When the fixed layout cannot hold it (a short phone, 375 x 667), the same
            // fixed layout without the band is next, so the pay button never moves. Only the scrolling layout of the
            // largest text sizes keeps the band and scrolls.
            ViewThatFits(in: .vertical) {
                fixedLayout(band: band?.amount)
                if band != nil { fixedLayout(band: nil) }
                scrollLayout(band: band?.amount)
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
            if entitlements.products.isEmpty, deadEnd == nil { Usage.shared.paywallCardsNotReady() }
        }
        .onDisappear { entitlements.paywallDisappeared() }
        .onChange(of: offeredNow, initial: true) { _, now in freeze(now) }
        // A product frozen while nothing showed an amount (payments off) shows it now.
        .onChange(of: deadEnd) { _, reason in
            if reason == nil, let frozen { entitlements.noteShownPrice(frozen.id) }
        }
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
        .modifier(PaywallPurchaseHandlers(entitlements: entitlements, onOutcome: handleOutcome))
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
            if !isShown, Self.alertClosesPrice(entitlements.access) { entitlements.clearPaywall() }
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
                if Self.alertClosesPrice(entitlements.access) { entitlements.clearPaywall() }
            }
                .accessibilityIdentifier("paywall_restore_alert")
        } message: {
            Text(restoreAlertMessage)
        }
        // Catches every outbound `Link` on this screen in one place, the
        // same pattern `SettingsView` uses for its own links.
        .environment(\.openURL, Self.paywallOpenURL())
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

    // MARK: - Links and outcomes

    /// Catches every outbound `Link` of the price screen in one place, the same pattern `SettingsView` uses.
    static func paywallOpenURL() -> OpenURLAction {
        OpenURLAction { url in
            countLinkTap(url, usage: .shared)
            return .systemAction
        }
    }

    /// What one link tap counts. Pure on `usage`, so a test reads the counts.
    static func countLinkTap(_ url: URL, usage: Usage) {
        switch url {
        case termsURL: usage.paywallLink(.terms); usage.paywallLeavingViaLink(.terms)
        case privacyURL: usage.paywallLink(.privacy); usage.paywallLeavingViaLink(.privacy)
        case supportURL: usage.paywallLink(.support); usage.paywallLeavingViaLink(.support)
        case supportPageURL: usage.paywallLink(.supportPage); usage.paywallLeavingViaLink(.supportPage)
        default: break
        }
    }

    /// Does the price go when the restore alert or Apple's manage sheet closes? Only for a person who has access now.
    /// Not the gate: before the store facts settle it is full for a person who bought nothing.
    static func alertClosesPrice(_ access: Access) -> Bool {
        access.isUnlocked && access != .unknown
    }

    /// What the price screen does with a purchase outcome.
    private func handleOutcome(_ product: Product, _ outcome: Entitlements.PurchaseOutcome) {
        switch outcome {
        case .success, .busy, .userCancelled:
            break   // a success: `handlePurchase` already unlocked and cleared `paywallRequest`
        case .successCancelTrialPrompt:
            showCancelTrialAlert = true
        case .unverified, .failed:
            showPurchaseFailedAlert = true
        case .pending:
            showAskToBuyPendingDeadEnd = true
        }
    }

    /// The hard paywall without a scroll view: hero, price card, Message Marshall box, flexible
    /// space, then the pay button and the links pinned at the bottom.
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
        .onChange(of: self.band, initial: true) { _, _ in reportSavingBand(shown: band != nil) }
        // A one-point marker carries `paywall_root`: an identifier on the stack would overwrite its children's.
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("paywall_root")
        }
    }

    /// The column fills the screen. The purchase controls and the link row are pinned at the
    /// bottom, where the onboarding's primary button is, so a habit tap lands on the pay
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
                            .reveal(revealed, order: 3, reduceMotion: reduceMotion)
                    }
                }
                .accessibilityIdentifier("paywall_root")
                .onChange(of: self.band, initial: true) { _, _ in reportSavingBand(shown: band != nil) }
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
            noAnswerCard(text: deadEndText(deadEnd), identifier: deadEndIdentifier(deadEnd),
                         retryIdentifier: "paywall_try_again")
        } else if oneTimeMissing {
            // The monthly plan loaded and the one-time product did not: there is no price to show and nothing to tap.
            noAnswerCard(text: PaywallCopy.deadEndProductsFailed, identifier: "paywall_dead_end_products",
                         retryIdentifier: "paywall_lifetime_try_again")
                .onAppear { reportUnavailable(.lifetime) }
        } else {
            // The card shows only the wording (no button inside). The pay button is a `ProductView` of its own
            // in `bottomBlock`, for the same product.
            productCard(id: shownID, style: PaywallOneTimeCardStyle(
                priceSize: headlineSize, savingBand: band,
                onUnavailable: reportUnavailable, retry: retryProducts))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("paywall_lifetime")
        }
    }

    /// A plain message and Try Again, in place of the price card.
    private func noAnswerCard(text: String, identifier: String, retryIdentifier: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
            Text(text)
                .font(.body.weight(.medium))
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier(identifier)
            Button(PaywallCopy.tryAgain) {
                Usage.shared.paywallLink(.tryAgain)
                retryProducts()
            }
            .buttonStyle(PaywallPlanButtonStyle())
            .accessibilityIdentifier(retryIdentifier)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
    }

    private func retryProducts() {
        Task { await entitlements.refresh() }
    }

    // MARK: - The product of this visit

    /// The product id that the card and the pay button sell.
    private var shownID: String { frozen?.id ?? entitlements.offeredOneTimeID }

    /// The app's products are in, and no one-time product is among them: there is nothing to sell. A card says so
    /// with "Try again" and there is no pay button.
    private var oneTimeMissing: Bool {
        !entitlements.products.isEmpty && !entitlements.products.contains { $0.id == shownID }
    }

    /// The offered product as it is now, or nil while it is not loaded.
    private var offeredNow: PaywallOffered? {
        let id = entitlements.offeredOneTimeID
        guard let product = entitlements.products.first(where: { $0.id == id }) else { return nil }
        return PaywallOffered(id: id, currency: product.priceFormatStyle.currencyCode,
                              laterBand: entitlements.laterSavingBand)
    }

    private func freeze(_ now: PaywallOffered?) {
        if let frozen, let product = entitlements.products.first(where: { $0.id == frozen.id }),
           product.priceFormatStyle.currencyCode == frozen.currency { return }
        if let now {
            frozen = now
            // A dead end shows no amount, so this person has seen no price.
            if deadEnd == nil { entitlements.noteShownPrice(now.id) }
        }
    }

    // MARK: - The saving band

    /// The saving for the band in the price card, or nil.
    private var band: PaywallBand? {
        Self.savingBand(path: entitlements.savingBand, priceCurrency: frozen?.currency ?? offeredNow?.currency,
                        later: frozen?.laterBand, source: entitlements.paywallRequest ?? source,
                        hasDeadEnd: !canSell)
    }

    /// A price is on the screen or on its way: no dead end, and the one-time product is not missing.
    private var canSell: Bool { deadEnd == nil && !oneTimeMissing }

    /// The rule for the band, pure for the tests. The paywall that the savings path raises (`Entitlements.savingBand`,
    /// the two onboarding sources) shows the path's saving. Every other price screen, also an onboarding one with no
    /// path this time, shows the later band, which exists only for a person who saw the path once. The path's saving
    /// shows only next to a price in its own currency: after a new App Store country it does not. A dead end shows
    /// no card, so it shows no band.
    static func savingBand(path: SavingsPathBand?, priceCurrency: String?, later: String?,
                           source: Entitlements.PaywallSource, hasDeadEnd: Bool) -> PaywallBand? {
        if hasDeadEnd { return nil }
        if let path, !path.amount.isEmpty, path.currency == priceCurrency,
           source == .onboardingEnd || source == .hardReplay { return .path(path.amount) }
        if let later, !later.isEmpty { return .later(later) }
        return nil
    }

    /// The layout that was drawn tells the truth. The path's band counts `paywall.savingsBand.shown` once per visit,
    /// or `.droppedCompact` when the fixed layout could not hold it. A later band counts `paywall.savingsBand.later`.
    private func reportSavingBand(shown: Bool) {
        // A test price of a sandbox install counts nothing.
        guard !entitlements.isTestPrice else { return }
        switch band {
        case .path:
            if shown {
                guard !savingBandShownReported else { return }
                savingBandShownReported = true
                Usage.shared.savingsBandShown(source: entitlements.paywallRequest ?? source)
            } else {
                guard !savingBandDroppedReported else { return }
                savingBandDroppedReported = true
                Usage.shared.savingsBandDroppedCompact()
            }
        case .later:
            guard shown, !savingBandShownReported else { return }
            savingBandShownReported = true
            Usage.shared.savingsBandShownLater(source: entitlements.paywallRequest ?? source)
        case nil:
            break
        }
    }

    /// The text sizes from which the pinned bottom block would eat the screen. Then it scrolls.
    private var pinsBottom: Bool { typeSize < .accessibility1 }

    /// The link row goes under the button, in the home-indicator zone, when the phone has one, the bottom block is
    /// pinned, and the four links fit ONE row at this text size and width. Otherwise it is part of `bottomBlock`.
    private var linksBelow: Bool {
        Self.linksBelow(pinsBottom: pinsBottom, hasDeadEnd: !canSell, safeBottom: safeBottom,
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

    /// The pay button (and the link row, when it is not under it). Pinned at the bottom, with the button at the
    /// onboarding primary button's position.
    private var bottomBlock: some View {
        VStack(spacing: 0) {
            if !linksBelow, pinsBottom {
                linkRow.padding(.bottom, canSell ? 8 : 0)   // no home-indicator zone: above the button
            }
            if canSell {
                productCard(id: shownID, style: PaywallPayButtonStyle())
                    .padding(.horizontal, OnboardingStyle.columnInset - PaywallMetrics.sideInset)
                    .padding(.bottom, pinsBottom ? 0 : 14)
            }
            if !pinsBottom { linkRow }
        }
        .padding(.horizontal, pinsBottom ? PaywallMetrics.sideInset : 0)
    }

    /// K21: one plan card is unavailable. Counted once per plan and visit.
    private func reportUnavailable(_ plan: Usage.PurchaseProduct) {
        if reportedUnavailable.insert(plan.rawValue).inserted { Usage.shared.paywallCardUnavailable(plan) }
    }

    @ViewBuilder
    private func productCard<S: ProductViewStyle>(id: String, style: S) -> some View {
        if let product = entitlements.products.first(where: { $0.id == id }) {
            // Made new when the price changes (a new App Store country): the same id is a new product.
            ProductView(product).productViewStyle(style).id(product.displayPrice)
        } else {
            ProductView(id: id).productViewStyle(style)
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
                .foregroundStyle(OnboardingStyle.navy)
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
    /// no sales voice.
    private var messageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            PaywallSupportText()
            Link(destination: Self.supportURL) {
                HStack(spacing: 6) {
                    Image(systemName: "envelope.fill")
                    Text(PaywallCopy.supportLinkLabel)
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

/// The support sentence. One line when it fits; at the default type sizes on
/// a narrow screen two lines with a forced break, so no line holds only 1 or
/// 2 words. Above `.large` type it wraps naturally. Internal for the layout tests.
struct PaywallSupportText: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize <= .large {
            ViewThatFits(in: .horizontal) {
                line(PaywallCopy.support)
                line(PaywallMetrics.supportBreaks)
                line(PaywallCopy.support)
            }
        } else {
            line(PaywallCopy.support)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .accessibilityLabel(PaywallCopy.support)
            .font(PaywallMetrics.messageFont)
            .foregroundStyle(OnboardingStyle.body)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The saving band (1.3.12)

/// The navy band at the bottom of the price card: "Cloudfull can save you $84 a year", with the amount in a heavier
/// weight. Internal for the layout tests.
struct PaywallSavingBand: View {
    /// The formatted saving, for example "$84": the amount of the savings path.
    let amount: String

    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 22
    /// One point of the designed text, with Dynamic Type.
    @ScaledMetric(relativeTo: .headline) private var point: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The text sizes of the one line: 17 down to 14 in half points.
    static let sizes: [CGFloat] = Array(stride(from: 17.0, through: 14.0, by: -0.5))

    /// The localized sentence with the markdown bold part (`**%@**`) set in heavy (800).
    static func sentence(_ amount: String, size: CGFloat = 17, bundle: Bundle = .main) -> AttributedString {
        var text = AttributedString(localized: "Cloudfull can save you **\(amount)** a year", bundle: bundle)
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].font = .system(size: size, weight: .heavy)
        }
        return text
    }

    private func line(_ size: CGFloat) -> Text {
        Text(Self.sentence(amount, size: size * point)).font(.system(size: size * point, weight: .semibold))
    }

    var body: some View {
        HStack(spacing: 10) {
            // At the accessibility sizes the words take the icon's room, so a long word is not cut in two.
            if !typeSize.isAccessibilitySize {
                Image(systemName: "wallet.bifold")
                    .font(.system(size: iconSize))
                    .accessibilityHidden(true)
            }
            // ONE line, the same weights at every size: a long sentence or a wide amount shrinks in small steps, and
            // wraps only when the smallest step does not fit.
            ViewThatFits(in: .horizontal) {
                ForEach(Self.sizes, id: \.self) { size in
                    line(size).lineLimit(1).fixedSize(horizontal: true, vertical: true)
                }
                line(17)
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

// MARK: - The product of a visit and its band

/// The one-time product a visit sells, with the currency it was priced in and the later band decided with it.
struct PaywallOffered: Equatable {
    let id: String
    let currency: String
    let laterBand: String?
}

/// The saving in the price card, and where it comes from.
enum PaywallBand: Equatable {
    /// The savings path raised this paywall.
    case path(String)
    /// A later price screen of a person who saw the path once.
    case later(String)

    var amount: String {
        switch self {
        case .path(let amount), .later(let amount): amount
        }
    }
}

// MARK: - Product styles

/// The price card as Apple's `ProductView` draws it: price and failure come from the product's own state.
private struct PaywallOneTimeCardStyle: ProductViewStyle {
    let priceSize: CGFloat
    let savingBand: String?
    let onUnavailable: (Usage.PurchaseProduct) -> Void
    let retry: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        let unavailable: Bool = switch configuration.state {
        case .failure, .unavailable: true
        default: false
        }
        PaywallOneTimeCard(price: PaywallOncePrice.price(configuration), priceSize: priceSize, savingBand: savingBand,
                           unavailable: unavailable, onUnavailable: onUnavailable, retry: retry)
    }
}

/// The price card: "One time", "$9.99 once", the caption, and the band at its bottom. No button: the pay button is
/// at the bottom of the screen.
private struct PaywallOneTimeCard: View {
    let price: String
    let priceSize: CGFloat
    /// The saving ("$84") for the navy band at the bottom of the card. nil = no band.
    let savingBand: String?
    /// The product did not load: the card says so and offers Try again.
    let unavailable: Bool
    let onUnavailable: (Usage.PurchaseProduct) -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PaywallCopy.oneTimeEyebrow.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(OnboardingStyle.body)

            PaywallOncePrice(text: price == PaywallCopy.pricePlaceholder ? price : PaywallCopy.priceOnce(price),
                             size: priceSize + 2)
                .accessibilityIdentifier("paywall_price_line")

            if unavailable { unavailableRow }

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

    private var unavailableRow: some View {
        HStack(spacing: 10) {
            Text(PaywallCopy.deadEndProductsFailed)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
            Button(PaywallCopy.tryAgain, action: retry)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
                .accessibilityIdentifier("paywall_lifetime_try_again")
        }
        .onAppear { onUnavailable(.lifetime) }
    }
}

/// "$9.99 once": one line that shrinks to fit; from `.accessibility3` it wraps, so the price never truncates.
struct PaywallOncePrice: View {
    let text: String
    let size: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    #if DEBUG
    /// Picture tests only: an amount in another country's money, shown in place of the loaded product's own, because
    /// the simulated store sells in US dollars. Nothing outside the tests sets it.
    static var picturePrice: (amount: Decimal, style: Decimal.FormatStyle.Currency)?
    #endif

    /// The product's price in its own style with no thousands separator, or "—" while it is not loaded.
    static func price(_ configuration: ProductViewStyleConfiguration) -> String {
        if case .success(let product) = configuration.state {
            #if DEBUG
            if let picturePrice { return PriceText.offer(picturePrice.amount, style: picturePrice.style) }
            #endif
            return PriceText.offer(product.price, style: product.priceFormatStyle)
        }
        return PaywallCopy.pricePlaceholder
    }

    var body: some View {
        let line = Text(text)
            .font(.system(size: size, weight: .bold).monospacedDigit())
            .foregroundStyle(OnboardingStyle.navy)
        if typeSize >= .accessibility3 {
            line.fixedSize(horizontal: false, vertical: true)
        } else {
            line.lineLimit(1).minimumScaleFactor(0.5)
        }
    }
}

/// The primary button: "Pay $9.99 once".
private struct PaywallPayButtonStyle: ProductViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        let price = PaywallOncePrice.price(configuration)
        Button {
            configuration.purchase()
        } label: {
            // With no price the button is off and names no amount.
            PaywallPayLabel(text: price == PaywallCopy.pricePlaceholder ? PaywallCopy.hardTitle : PaywallCopy.payOnce(price))
        }
        .buttonStyle(PaywallPlanButtonStyle())
        .disabled(configuration.product == nil)
        .accessibilityIdentifier("paywall_lifetime_button")
    }
}

/// The pay button's words: one line, and as many as they need at the accessibility text sizes, never cut.
private struct PaywallPayLabel: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Text(text)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
            .padding(.horizontal, 12)
            // Room above and below the words at the largest text sizes.
            .padding(.vertical, 12)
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

/// The price card's caption: two lines, never an orphan word. Above `.large` type it wraps naturally. Internal for
/// the layout tests.
struct PaywallCaptionText: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize <= .large {
            ViewThatFits(in: .horizontal) {
                line(PaywallMetrics.captionBreaks)
                line(PaywallCopy.onceCaption)
            }
        } else {
            line(PaywallCopy.onceCaption)
        }
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .accessibilityLabel(PaywallCopy.onceCaption)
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
            // A capsule at the designed height; words on several lines at large text keep a box's sides.
            .background(shape.fill(OnboardingStyle.navy))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: PaywallMetrics.planButtonHeight / 2, style: .circular)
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

/// The purchase chain of a screen that holds `ProductView`s: the start, the sale marker and the outcome. The card
/// and the button are two `ProductView`s, and a tap counts exactly one start and one outcome.
struct PaywallPurchaseHandlers: ViewModifier {
    let entitlements: Entitlements
    let onOutcome: (Product, Entitlements.PurchaseOutcome) -> Void

    func body(content: Content) -> some View {
        content
            // `Usage.purchase(_:.started)` fires from `purchaseStarted`, not from `Entitlements.handlePurchase`,
            // so a start is counted once.
            .onInAppPurchaseStart { product in
                entitlements.purchaseStarted(product)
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
