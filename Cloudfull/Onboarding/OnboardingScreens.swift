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

/// The time wheel of screen 5: the time on it, and whether the person moved it. A value, so a test can drive it.
struct ReminderWheel: Equatable {
    /// 9:00 each time the screen comes, not the saved 9:02 (owner, 2026-12-30). The system shows 12 or 24 hours.
    private(set) var time = Calendar.current.date(from: DateComponents(hour: 9, minute: 0)) ?? Date()
    private(set) var moved = false
    /// A button was pressed and the screen can still be up: Enable with the status `denied` opens iOS Settings.
    private(set) var pressed = false

    /// The wheel set a time, or a drag touched it (nil: also a move that lands on 9:00 again). The first move brings
    /// the buttons and is counted, once per showing.
    @MainActor
    mutating func move(to newTime: Date? = nil, reminder: DailyReminder = .shared,
                       counted: @MainActor () -> Void = { Usage.shared.notificationsTimePicked() }) {
        if let newTime {
            time = newTime
            // After a press the flow can turn the reminder on with no second press, so the saved time follows the wheel.
            if pressed { reminder.time = newTime }
        }
        guard !moved else { return }
        moved = true
        counted()
    }

    /// Both buttons save the picked time first, so Settings shows it. Only the flow turns the reminder on.
    @MainActor
    func press(_ button: OnboardingButton, reminder: DailyReminder = .shared,
               onButton: (OnboardingButton) -> Void) {
        reminder.time = time
        onButton(button)
    }

    mutating func notePress() { pressed = true }
}

struct DailyCleanUpScreen: View {
    /// The "10x" of the band. Read the number again before each release and change it if it is not 10 any more.
    static let cleanTimes = 10

    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    @State private var wheel = ReminderWheel()

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content(wheel: $wheel) } buttons: {
            Self.buttons(isBusy: isBusy, wheel: wheel) { button in
                wheel.notePress()
                onButton(button)
            }
        }
    }

    /// The words of the screen. A layout test reads them from each language's bundle.
    struct Words {
        let title, text, textBreaks, header, band, bandBreaks, skip, enable: String

        init(bundle: Bundle = .main, locale: Locale = .current) {
            title = String(localized: "Daily clean up", bundle: bundle, locale: locale)
            text = String(localized: "Set a daily notification to sort what you shot on this date.",
                          bundle: bundle, locale: locale)
            textBreaks = String(localized: "Set a daily notification to sort\nwhat you shot on this date.",
                                bundle: bundle, locale: locale)
            header = String(localized: "Pick a reminder time", bundle: bundle, locale: locale)
            band = String(localized: "People with a daily reminder clean \(DailyCleanUpScreen.cleanTimes)x more storage and pay less for iCloud.",
                          bundle: bundle, locale: locale)
            bandBreaks = String(localized: "People with a daily reminder\nclean \(DailyCleanUpScreen.cleanTimes)x more storage and\npay less for iCloud.",
                                bundle: bundle, locale: locale)
            skip = String(localized: "I like overpaying. Skip", bundle: bundle, locale: locale)
            enable = String(localized: "Enable notifications", bundle: bundle, locale: locale)
        }
    }

    static func content(wheel: Binding<ReminderWheel>, words: Words = Words()) -> some View {
        Content(wheel: wheel, words: words)
    }

    private struct Content: View {
        @Binding var wheel: ReminderWheel
        let words: Words
        @Environment(\.onboardingCompact) private var compact

        var body: some View {
            // A short phone has a smaller cloud, tighter gaps and a lower wheel, so that nothing scrolls.
            CloudMascot(width: compact ? 64 : smallCloud(false))
                .padding(.bottom, compact ? 8 : 16)
            SkyTitle(text: words.title, size: .medium, identifier: "onboarding_title_notifications")
                .padding(.bottom, 8)
            SkyBodyText(text: words.text, forcedBreaks: words.textBreaks)
                .padding(.bottom, compact ? 12 : 22)
            NotificationDrawing()
            ReminderWheelCard(wheel: $wheel, words: words)
                .padding(.top, compact ? 10 : 16)
        }
    }

    static func buttons(isBusy: Bool, wheel: ReminderWheel, words: Words = Words(),
                        onButton: @escaping (OnboardingButton) -> Void) -> some View {
        // Skip sits above Enable (owner, 2026-12-13); each keeps its own style.
        // No button before the wheel moved (owner, 2026-12-30). Their space stays, so nothing moves when they come.
        // `hidden()` keeps the space; the buttons that can be seen, tapped and read exist only after the move.
        // Opacity 0 with `accessibilityHidden` left both buttons in the accessibility tree.
        let stack = VStack(spacing: 8) {
            Button(words.skip) { wheel.press(.skip, onButton: onButton) }
                .buttonStyle(SkySecondaryButtonStyle())
                .accessibilityIdentifier("onboarding_skip")
                .disabled(isBusy)
            Button(words.enable) { wheel.press(.enableNotifications, onButton: onButton) }
                .buttonStyle(SkyPrimaryButtonStyle())
                .accessibilityIdentifier("onboarding_enable_notifications")
                .disabled(isBusy)
        }
        return stack
            .hidden()
            .overlay {
                if wheel.moved { stack.transition(.opacity) }
            }
            .animation(.easeIn(duration: 0.25), value: wheel.moved)
    }
}

/// The white box of screen 5: a header, the time wheel, and the navy band at the bottom.
private struct ReminderWheelCard: View {
    @Binding var wheel: ReminderWheel
    let words: DailyCleanUpScreen.Words

    @Environment(\.onboardingCompact) private var compact
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 22

    private var radius: CGFloat { OnboardingStyle.notificationRadius }

    var body: some View {
        VStack(spacing: 0) {
            Text(words.header)
                .font(.headline)
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, compact ? 10 : 18)
                .padding(.bottom, compact ? 2 : 6)
            DatePicker(words.header,
                       selection: Binding(get: { wheel.time }, set: { wheel.move(to: $0) }),
                       displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                // The box is white in dark mode too, so the wheel keeps black digits.
                .environment(\.colorScheme, .light)
                .frame(maxWidth: .infinity)
                .frame(height: compact ? 100 : 156)
                .clipped()
                // A drag that ends on the same time may set nothing: it is a move too.
                .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in
                    if !wheel.moved { wheel.move() }
                })
            band
        }
        .frame(maxWidth: 322)
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.14), radius: 16, x: 0, y: 8)
        )
    }

    private var band: some View {
        HStack(spacing: 12) {
            Image(systemName: "wallet.bifold")
                .font(.system(size: iconSize))
                .accessibilityHidden(true)
            // The mock-up lines when they fit and the text size is at most Large, as `SkyBodyText` does.
            Group {
                if typeSize <= .large {
                    ViewThatFits(in: .horizontal) {
                        line(words.bandBreaks)
                        line(words.band)
                    }
                } else {
                    line(words.band)
                }
            }
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.leading)
        }
        .foregroundStyle(Color.white)
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OnboardingStyle.navy,
                    in: UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius,
                                               style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding_reminder_band")
    }

    private func line(_ s: String) -> some View {
        Text(s).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: 6 Subscribe or try

struct SubscribeOrTryScreen: View {
    let isBusy: Bool
    var saysContinue: Bool = false
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) { Self.content } buttons: {
            Self.buttons(isBusy: isBusy, saysContinue: saysContinue, onButton: onButton)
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

    static func buttons(isBusy: Bool, saysContinue: Bool = false,
                        onButton: @escaping (OnboardingButton) -> Void) -> some View {
        // One button. In path A and old B the paywall follows it, and someone who
        // already has access (subscription, purchase, legacy) sees "Continue".
        // New B sees "Continue" too: the feed follows.
        // While the flow waits for the settled facts (busy), the label is a spinner.
        Button { onButton(.continue) } label: {
            if isBusy {
                ProgressView().tint(.white)
            } else {
                Text(saysContinue ? String(localized: "Continue") : String(localized: "The money part"))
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
