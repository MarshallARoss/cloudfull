//
//  OnboardingScreens.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

// The six first-run screens (spec section 2: the words are the owner's, do
// not change them). Each screen reports its button taps through `onButton`
// and is not wired into the app yet. `content` and `buttons` are exposed as
// static builders so a layout test can measure them.

private func bigCloud(_ compact: Bool) -> CGFloat { compact ? 150 : 200 }
func smallCloud(_ compact: Bool) -> CGFloat { compact ? 84 : 120 }

// MARK: 1 Welcome

struct WelcomeScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .hero) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: bigCloud(compact), floats: true)
                .padding(.bottom, 28)
            SkyTitle(text: String(localized: "Welcome to\nCloudfull"), size: .large,
                     identifier: "onboarding_title_welcome")
        }
    }

    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        // The Continue buttons carry no identifier: FeedUITestCase finds them by label.
        Button("Continue") { onButton(.continue) }
            .buttonStyle(SkyPrimaryButtonStyle())
            .disabled(isBusy)
    }
}

// MARK: 2 What it does

struct WhatItDoesScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .hero) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: bigCloud(compact), floats: true)
                .padding(.bottom, 24)
            SkyTitle(text: String(localized: "Cloudfull shuffles\nyour camera roll"), size: .medium,
                     identifier: "onboarding_title_whatItDoes")
                .padding(.bottom, 20)
            VStack(spacing: 10) {
                FeaturePill(symbol: "memories", text: String(localized: "Rediscover memories"))
                FeaturePill(symbol: "arrowshape.turn.up.right", text: String(localized: "Share with friends"))
                FeaturePill(symbol: "trash", text: String(localized: "Clear storage"))
            }
        }
    }

    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        Button("Continue") { onButton(.continue) }
            .buttonStyle(SkyPrimaryButtonStyle())
            .disabled(isBusy)
    }
}

// MARK: 3 How it works

struct HowItWorksScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: smallCloud(compact))
                .padding(.bottom, 16)
            // Keeps the id of the old tour title: the old tour lives on as this screen.
            SkyTitle(text: String(localized: "How it works"), size: .large, identifier: "onboarding_title")
                .padding(.bottom, 20)
            FeatureCard {
                FeatureRow(symbol: "hand.draw", title: String(localized: "Scroll your camera roll"),
                           identifier: "onboarding_row_scroll")
                FeatureRow(keepCloudTitle: String(localized: "Keep your favorites safe"),
                           identifier: "onboarding_row_keep")
                FeatureRow(symbol: "arrowshape.turn.up.right", title: String(localized: "Share with friends"),
                           identifier: "onboarding_row_share")
                FeatureRow(symbol: "plus.rectangle.on.rectangle", title: String(localized: "Add to your albums"),
                           identifier: "onboarding_row_album")
                FeatureRow(symbol: "arrow.down.right.and.arrow.up.left", title: String(localized: "Shrink"),
                           subtitle: String(localized: "Turn a 4K video into HD"),
                           identifier: "onboarding_row_shrink")
                FeatureRow(symbol: "trash", title: String(localized: "Delete media you don't want"),
                           identifier: "onboarding_row_delete")
                FeatureRow(symbol: "photo.on.rectangle", title: String(localized: "Photos too"),
                           identifier: "onboarding_row_photos")
            }
        }
    }

    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        Button("Continue") { onButton(.continue) }
            .buttonStyle(SkyPrimaryButtonStyle())
            .disabled(isBusy)
    }
}

// MARK: 4 Allow full access

struct AllowAccessScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: smallCloud(compact))
                .padding(.bottom, 16)
            SkyTitle(text: String(localized: "Allow full access"), size: .medium,
                     identifier: "onboarding_title_allowAccess")
                .padding(.bottom, 8)
            SkyBodyText(
                text: String(localized: "Cloudfull shuffles your whole library, so it needs full access. It never uploads your photos or videos."),
                forcedBreaks: String(localized: "Cloudfull shuffles your whole library,\nso it needs full access. It never\nuploads your photos or videos."))
                .padding(.bottom, 22)
            PhotosAlertDrawing()
            ScrolledFootnote()
        }
    }

    /// At accessibility text sizes the footnote is taller than a quarter of the
    /// screen. It then moves into the scrolling content, so that only the
    /// button stays pinned (spec 1: content scrolls, the buttons stay).
    private struct ScrolledFootnote: View {
        @Environment(\.dynamicTypeSize) private var typeSize
        var body: some View {
            if typeSize.isAccessibilitySize {
                QuotedFootnote().padding(.top, 20)
            }
        }
    }

    private struct PinnedFootnote: View {
        @Environment(\.dynamicTypeSize) private var typeSize
        var body: some View {
            if !typeSize.isAccessibilitySize { QuotedFootnote() }
        }
    }

    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        VStack(spacing: 12) {
            PinnedFootnote()
            Button("Continue") { onButton(.continue) }
                .buttonStyle(SkyPrimaryButtonStyle())
                .disabled(isBusy)
        }
    }
}

// MARK: 5 Daily clean up

struct DailyCleanUpScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: smallCloud(compact))
                .padding(.bottom, 16)
            SkyTitle(text: String(localized: "Daily clean up"), size: .medium,
                     identifier: "onboarding_title_notifications")
                .padding(.bottom, 8)
            SkyBodyText(
                text: String(localized: "Want a daily notification to sort what you shot on this date?"),
                forcedBreaks: String(localized: "Want a daily notification to sort\nwhat you shot on this date?"))
                .padding(.bottom, 22)
            NotificationDrawing()
            FreeOffersLine()
                .padding(.top, compact ? 12 : 18)
        }
    }

    /// The consent line for the plan messages (App Review 4.5.4): one tap on "Enable notifications" covers them.
    /// Two even lines, so no word stands alone.
    private struct FreeOffersLine: View {
        private let text = String(localized: "We also tell you about free offers. You can turn this off in Settings.")

        var body: some View {
            ViewThatFits(in: .horizontal) {
                line(MessageMeBody.balanced(text))
                line(text)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityIdentifier("onboarding_free_offers_line")
        }

        private func line(_ s: String) -> some View {
            Text(s)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        // Skip sits above Enable (owner, 2026-12-13); each keeps its own style.
        VStack(spacing: 8) {
            Button("Skip") { onButton(.skip) }
                .buttonStyle(SkySecondaryButtonStyle())
                .accessibilityIdentifier("onboarding_skip")
                .disabled(isBusy)
            Button("Enable notifications") { onButton(.enableNotifications) }
                .buttonStyle(SkyPrimaryButtonStyle())
                .accessibilityIdentifier("onboarding_enable_notifications")
                .disabled(isBusy)
        }
    }
}

// MARK: 6 Subscribe or try

struct SubscribeOrTryScreen: View {
    let isBusy: Bool
    var alreadyPaid: Bool = false
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, alreadyPaid: alreadyPaid, onButton: onButton)
        }
    }

    static var content: some View { Content() }

    private struct Content: View {
        @Environment(\.onboardingCompact) private var compact
        var body: some View {
            CloudMascot(width: smallCloud(compact))
                .padding(.bottom, 16)
            SkyTitle(text: String(localized: "Keep the best.\nDelete the rest."), size: .medium,
                     identifier: "onboarding_title_subscribe")
                .padding(.bottom, 20)
            FeatureCard {
                FeatureRow(symbol: "trash", title: String(localized: "Free up space to save on iCloud costs."))
                FeatureRow(symbol: "arrow.down.right.and.arrow.up.left",
                           title: String(localized: "Shrink 4K videos to save even more space."))
                FeatureRow(symbol: "memories", title: String(localized: "Relive priceless memories."))
                FeatureRow(symbol: "hand.draw", title: String(localized: "Hopescroll your camera roll."))
            }
        }
    }

    static func buttons(isBusy: Bool, alreadyPaid: Bool = false,
                        onButton: @escaping (OnboardingButton) -> Void) -> some View {
        // One button: the paywall follows for every new person. Someone who
        // already has access (subscription, purchase, legacy) sees "Continue".
        // While the flow waits for the settled facts (busy), the label is a spinner.
        Button { onButton(.continue) } label: {
            if isBusy {
                ProgressView().tint(.white)
            } else {
                Text(alreadyPaid ? String(localized: "Continue") : String(localized: "The money part"))
            }
        }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("onboarding_subscribe_continue")
            .disabled(isBusy)
    }
}

// MARK: - Previews

#if DEBUG
/// Sky plus one screen at a fixed phone size, for Xcode previews.
private struct OnboardingPreviewShell<Screen: View>: View {
    let width: CGFloat
    let height: CGFloat
    let compact: Bool
    @ViewBuilder let screen: Screen

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            screen
        }
        .environment(\.onboardingCompact, compact)
        .frame(width: width, height: height)
    }
}

private let noop: (OnboardingButton) -> Void = { _ in }

#Preview("1 Welcome 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { WelcomeScreen(isBusy: false, onButton: noop) }
}
#Preview("2 What it does 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { WhatItDoesScreen(isBusy: false, onButton: noop) }
}
#Preview("3 How it works 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { HowItWorksScreen(isBusy: false, onButton: noop) }
}
#Preview("4 Allow full access 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { AllowAccessScreen(isBusy: false, onButton: noop) }
}
#Preview("5 Daily clean up 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { DailyCleanUpScreen(isBusy: false, onButton: noop) }
}
#Preview("6 Subscribe or try 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { SubscribeOrTryScreen(isBusy: false, onButton: noop) }
}
#Preview("1 Welcome 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { WelcomeScreen(isBusy: false, onButton: noop) }
}
#Preview("2 What it does 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { WhatItDoesScreen(isBusy: false, onButton: noop) }
}
#Preview("3 How it works 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { HowItWorksScreen(isBusy: false, onButton: noop) }
}
#Preview("4 Allow full access 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { AllowAccessScreen(isBusy: false, onButton: noop) }
}
#Preview("5 Daily clean up 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { DailyCleanUpScreen(isBusy: false, onButton: noop) }
}
#Preview("6 Subscribe or try 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    OnboardingPreviewShell(width: 375, height: 667, compact: true) { SubscribeOrTryScreen(isBusy: false, onButton: noop) }
}
#Preview("3 How it works, large text", traits: .fixedLayout(width: 402, height: 874)) {
    OnboardingPreviewShell(width: 402, height: 874, compact: false) { HowItWorksScreen(isBusy: false, onButton: noop) }
        .dynamicTypeSize(.accessibility2)
}
#Preview("Duo inner display 720x874", traits: .fixedLayout(width: 720, height: 874)) {
    OnboardingPreviewShell(width: 720, height: 874, compact: false) { AllowAccessScreen(isBusy: false, onButton: noop) }
}
#endif
