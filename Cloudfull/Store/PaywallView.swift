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
    static let planButtonHeight: CGFloat = 56
    /// Today's paywall draws this sentence in the rounded design; it is the one
    /// text that fits one line at 15 pt without tighter letter spacing.
    static let messageFont = Font.system(.subheadline, design: .rounded)
    static let linkFont = Font.footnote.weight(.semibold)
    static let linkSpacing: CGFloat = 18
    static let bodyBreaks = "Subscribe or buy to delete, keep, share, organize\nyour media, shrink videos, and more."
    /// Three lines for a narrow screen (375 pt): none holds 1 or 2 words.
    static let bodyNarrowBreaks = "Subscribe or buy to delete, keep,\nshare, organize your media,\nshrink videos, and more."
    /// The support sentence in two lines, for a narrow screen.
    static let supportBreaks = "Questions about Cloudfull\nor pricing? Message me."
}

/// Shown as a `.fullScreenCover(item:)` from `PermissionGateView` (or
/// from `TrashView`, for Empty Bin), dismissable by its close button
/// only (a full-screen cover has no swipe), above whichever screen raised it
/// — a rail tap in either feed, on any Duo pose, or a row in Settings.
/// Every later rail tap reopens it until `Entitlements.access` unlocks.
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
    private static let supportURL = URL(string: "mailto:fluffy@cloudfull.app")!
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

            // The column fills the screen; a flexible spacer only at the
            // bottom. On a short screen or with large text the column
            // grows past it and scrolls.
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero
                        if showsPaymentIssueBanner {
                            paymentIssueBanner
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 26)
                            productSection
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 16)
                        } else {
                            productSection
                                .reveal(revealed, order: 1, reduceMotion: reduceMotion)
                                .padding(.top, 30)
                        }
                        messageCard
                            .reveal(revealed, order: 2, reduceMotion: reduceMotion)
                            .padding(.top, 29)
                        linkRow
                            .reveal(revealed, order: 3, reduceMotion: reduceMotion)
                            .padding(.top, 22)
                        Spacer(minLength: 20)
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
                .accessibilityIdentifier("paywall_root")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingStyle.sky)
        .preferredColorScheme(.light)
        .onAppear {
            revealed = true
            // K22: the plans are not loaded yet, so the cards use the slower fallback (not when a dead end shows instead).
            if entitlements.products.isEmpty, deadEnd == nil { Usage.shared.paywallCardsNotReady() }
        }
        // K20: a plain message in place of the plan cards, once per visit and reason.
        .onChange(of: deadEnd, initial: true) { _, reason in
            guard let reason else { return }
            switch reason {
            case .productsFailed: entitlements.paywallDeadEndShown(.productsFailed)
            case .paymentsOff: entitlements.paywallDeadEndShown(.paymentsOff)
            case .askToBuyPending: entitlements.paywallDeadEndShown(.askToBuyPending)
            }
        }
        // `paywall_root` goes on the ScrollView above, not on the ZStack:
        // an identifier on a bare stack is pushed down onto every child,
        // and would overwrite the close button's `paywall_close`.
        // `Usage.purchase(_:.started)` fires from `purchaseStarted`, not
        // from `Entitlements.handlePurchase`, so a start is counted once.
        .onInAppPurchaseStart { product in
            entitlements.purchaseStarted(product)
        }
        // Marks each sale with this install's token. A purchase that StoreKit later delivers to
        // another device of the same buyer carries it, so that device does not count it again.
        .inAppPurchaseOptions { _ in AdEvents.purchaseOptions() }
        .onInAppPurchaseCompletion { product, result in
            Task {
                let outcome = await entitlements.handlePurchase(product, result)
                switch outcome {
                case .success:
                    break   // `handlePurchase` already unlocked and cleared `paywallRequest` (it set `.lifetime`/`.monthly` itself)
                case .successCancelTrialPrompt:
                    showCancelTrialAlert = true
                case .unverified, .failed:
                    showPurchaseFailedAlert = true
                case .userCancelled:
                    break
                case .pending:
                    showAskToBuyPendingDeadEnd = true
                }
            }
        }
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
            if !isShown, entitlements.access.isUnlocked { entitlements.clearPaywall() }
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
                if entitlements.access.isUnlocked { entitlements.clearPaywall() }
            }
                .accessibilityIdentifier("paywall_restore_alert")
        } message: {
            Text(restoreAlertMessage)
        }
        // Catches every outbound `Link` on this screen in one place, the
        // same pattern `SettingsView` uses for its own links.
        .environment(\.openURL, OpenURLAction { url in
            switch url {
            case Self.termsURL: Usage.shared.paywallLink(.terms); Usage.shared.paywallLeavingViaLink(.terms)
            case Self.privacyURL: Usage.shared.paywallLink(.privacy); Usage.shared.paywallLeavingViaLink(.privacy)
            case Self.supportURL: Usage.shared.paywallLink(.support); Usage.shared.paywallLeavingViaLink(.support)
            case Self.supportPageURL: Usage.shared.paywallLink(.supportPage); Usage.shared.paywallLeavingViaLink(.supportPage)
            default: break
            }
            return .systemAction
        })
    }

    // MARK: - Close

    private var closeButton: some View {
        Button {
            entitlements.dismissPaywall()
            Usage.shared.paywallLink(.close)
        } label: {
            // Subtle X (owner's pick "J", 2026-12-16): same size, weight and color as light secondary text; full 44 pt tap target.
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(OnboardingStyle.navy.opacity(0.55))
                .frame(width: 44, height: 44)   // the 44 pt minimum tap target
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("paywall_close")
        .accessibilityLabel("Close")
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
                Text(PaywallCopy.title)
                    .font(.system(size: headlineSize, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(OnboardingStyle.navy)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)
                SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks,
                            narrowBreaks: PaywallMetrics.bodyNarrowBreaks)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PaywallCopy.body)
            }
            .frame(maxWidth: .infinity)
            .reveal(revealed, order: 0, reduceMotion: reduceMotion)

            // Not part of the reveal: the close button is there at once.
            HStack {
                Spacer()
                closeButton
            }
            .padding(.top, 2)
            .padding(.trailing, -2)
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
        case productsFailed, paymentsOff, askToBuyPending
    }

    private var deadEnd: DeadEnd? {
        if showAskToBuyPendingDeadEnd { return .askToBuyPending }
        if entitlements.productsLoadFailed { return .productsFailed }
        if !entitlements.canMakePayments { return .paymentsOff }
        return nil
    }

    @ViewBuilder
    private var productSection: some View {
        if let deadEnd {
            VStack(spacing: 14) {
                Image(systemName: deadEnd == .askToBuyPending ? "hourglass" : "icloud.slash")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
                Text(deadEndText(deadEnd))
                    .font(.body.weight(.medium))
                    .foregroundStyle(OnboardingStyle.navy)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier(deadEndIdentifier(deadEnd))
                if deadEnd != .askToBuyPending {
                    Button(PaywallCopy.tryAgain) {
                        Usage.shared.paywallLink(.tryAgain)
                        Task { await entitlements.refresh() }
                    }
                    .buttonStyle(PaywallPlanButtonStyle())
                    .accessibilityIdentifier("paywall_try_again")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .padding(.horizontal, 20)
            .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
        } else {
            VStack(spacing: PaywallMetrics.cardGap) {
                // Built from the `Product` Entitlements already loaded, so
                // the card never does a second load of its own that could
                // fail on its own; `ProductView(id:)` is only the fallback
                // while that first load is still in flight.
                productCard(id: StoreProducts.monthly, style: PaywallCardStyle(
                    eyebrow: PaywallCopy.monthlyEyebrow,
                    period: PaywallCopy.monthlyPeriod,
                    caption: subscribeCaption,
                    button: PaywallCopy.subscribeButton,
                    priceSize: headlineSize,
                    captionIdentifier: "paywall_terms_text",
                    plan: .monthly,
                    onUnavailable: reportUnavailable,
                    retry: { Task { await entitlements.refresh() } }
                ))
                .accessibilityIdentifier("paywall_monthly")
                productCard(id: StoreProducts.lifetime, style: PaywallCardStyle(
                    eyebrow: PaywallCopy.lifetimeEyebrow,
                    period: PaywallCopy.lifetimePeriod,
                    caption: PaywallCopy.buyLabel,
                    button: PaywallCopy.buyButton,
                    priceSize: headlineSize,
                    plan: .lifetime,
                    onUnavailable: reportUnavailable,
                    retry: { Task { await entitlements.refresh() } }
                ))
                .accessibilityIdentifier("paywall_lifetime")
            }
        }
    }

    /// K21: one plan card is unavailable. Counted once per plan and visit.
    private func reportUnavailable(_ plan: Usage.PurchaseProduct) {
        if reportedUnavailable.insert(plan.rawValue).inserted { Usage.shared.paywallCardUnavailable(plan) }
    }

    @ViewBuilder
    private func productCard(id: String, style: PaywallCardStyle) -> some View {
        if let product = entitlements.products.first(where: { $0.id == id }) {
            ProductView(product).productViewStyle(style)
        } else {
            ProductView(id: id).productViewStyle(style)
        }
    }

    /// `PaywallCopy.subscribeLabel` with the trial length and the price
    /// filled from the loaded product, or the no-trial sentence when the
    /// user is not eligible. Falls back to the plain price when the
    /// product has not loaded.
    private var subscribeCaption: String {
        let monthly = entitlements.products.first { $0.id == StoreProducts.monthly }
        let price = monthly?.displayPrice ?? ""
        guard entitlements.isEligibleForTrial, let offer = monthly?.subscription?.introductoryOffer else {
            return String(format: PaywallCopy.subscribeNoTrialLabel, price)
        }
        return String(format: PaywallCopy.subscribeLabel, Self.trialLengthText(offer.period), price)
    }

    /// "7 days" for a `P1W` or `P7D` offer; falls back to the unit name
    /// for anything else, so no trial length is ever hard-coded.
    private static func trialLengthText(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day: return "\(period.value) day\(period.value == 1 ? "" : "s")"
        case .week: return "\(period.value * 7) days"
        case .month: return "\(period.value) month\(period.value == 1 ? "" : "s")"
        case .year: return "\(period.value) year\(period.value == 1 ? "" : "s")"
        @unknown default: return "\(period.value)"
        }
    }

    private func deadEndText(_ deadEnd: DeadEnd) -> String {
        switch deadEnd {
        case .productsFailed: return PaywallCopy.deadEndProductsFailed
        case .paymentsOff: return PaywallCopy.deadEndPaymentsOff
        case .askToBuyPending: return PaywallCopy.deadEndAskToBuyPending
        }
    }

    private func deadEndIdentifier(_ deadEnd: DeadEnd) -> String {
        switch deadEnd {
        case .productsFailed: return "paywall_dead_end_products"
        case .paymentsOff: return "paywall_dead_end_payments"
        case .askToBuyPending: return "paywall_dead_end_ask_to_buy"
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

// MARK: - Product card style

/// A Cloudfull product card around Apple's own purchase flow. StoreKit
/// loads the product, draws the purchase sheet, and reports the result
/// through the `.onInAppPurchase…` modifiers on `PaywallView`; this style
/// only draws the card and calls `configuration.purchase()`.
///
/// The price shares the title's scaled size (the title is black weight, the
/// price bold), and the trial wording stays at footnote size. That is what
/// App Review's price-prominence rule asks for.
private struct PaywallCardStyle: ProductViewStyle {
    let eyebrow: String
    let period: String
    let caption: String
    let button: String
    let priceSize: CGFloat
    var captionIdentifier: String = ""
    /// Which plan this card is, for the `paywall.cardUnavailable.<plan>` count.
    var plan: Usage.PurchaseProduct = .monthly
    /// Runs when this card first shows its unavailable row.
    var onUnavailable: (Usage.PurchaseProduct) -> Void = { _ in }
    /// Runs when StoreKit reports `.failure`/`.unavailable` for this one
    /// product and the user taps Try again.
    var retry: () -> Void = {}

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(OnboardingStyle.body)

            // Price and period side by side when they fit; the period
            // drops under the price at large text sizes. The price never
            // truncates.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    price(configuration)
                    periodText
                }
                VStack(alignment: .leading, spacing: 2) {
                    price(configuration)
                    periodText
                }
            }

            if case .failure = configuration.state {
                unavailableRow
            } else if case .unavailable = configuration.state {
                unavailableRow
            }

            // The monthly card's caption is the owner's "cancel or
            // purchase anytime" line under Apple's own price.
            Text(caption)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(OptionalIdentifier(id: captionIdentifier))

            Button {
                configuration.purchase()
            } label: {
                Text(button)
            }
            .buttonStyle(PaywallPlanButtonStyle())
            .disabled(configuration.product == nil)
            .padding(.top, 3)
        }
        .padding(PaywallMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PaywallMetrics.cardRadius, style: .continuous).fill(.white))
    }

    private func price(_ configuration: Configuration) -> some View {
        priceText(configuration)
            .font(.system(size: priceSize, weight: .bold))
            .foregroundStyle(OnboardingStyle.navy)
            .monospacedDigit()
            .fixedSize()
            .layoutPriority(1)
    }

    private var periodText: some View {
        Text(period)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(OnboardingStyle.body)
    }

    /// This one product did not load, even though the others might have:
    /// say so in the card and offer the same Try again as the dead-end card.
    private var unavailableRow: some View {
        HStack(spacing: 10) {
            Text(PaywallCopy.deadEndProductsFailed)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
            Button(PaywallCopy.tryAgain, action: retry)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
        }
        .onAppear { onUnavailable(plan) }
    }

    @ViewBuilder
    private func priceText(_ configuration: Configuration) -> some View {
        switch configuration.state {
        case .success(let product):
            Text(product.displayPrice)
        case .loading:
            Text("—").redacted(reason: .placeholder)
        default:
            Text("—")
        }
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

/// Sets an accessibility identifier only when one is given, so a card
/// without one keeps whatever identifier it inherits.
private struct OptionalIdentifier: ViewModifier {
    let id: String
    func body(content: Content) -> some View {
        if id.isEmpty { content } else { content.accessibilityIdentifier(id) }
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
