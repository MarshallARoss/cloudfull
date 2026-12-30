//
//  OnboardingComponents.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

// MARK: - Compact (short phone) environment value

extension EnvironmentValues {
    /// True on a short phone (375 x 667 pt). `PermissionGateView` measures the
    /// full container once and sets it for the whole flow. Default `false`.
    @Entry var onboardingCompact: Bool = false
}

// MARK: - Text

/// Title style: SF Pro Black, tracking about -0.8, tight lines, centred, navy.
struct SkyTitle: View {
    /// `gift`: only the headline of the gift and share screens of "Give a month, get a month".
    enum Size { case gift, large, medium }

    let text: String
    var size: Size = .medium
    var identifier: String? = nil

    @Environment(\.onboardingCompact) private var compact
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @AccessibilityFocusState private var focused: Bool

    private var base: CGFloat {
        switch (size, compact) {
        case (.gift, false): 42
        case (.gift, true): 35
        case (.large, false): 38
        case (.large, true): 32
        case (.medium, false): 30
        case (.medium, true): 26
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: base * scale, weight: .black))
            .tracking(-0.8)
            // The mock-up uses a small negative line spacing. SwiftUI may ignore it.
            .lineSpacing(size == .medium ? -0.6 : -0.8)
            .foregroundStyle(OnboardingStyle.navy)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($focused)
            .optionalIdentifier(identifier)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// Body text: `.body`, black at 68 percent, centred. With `forcedBreaks` the
/// mock-up line breaks are used when they fit and the text size is at most
/// Large; otherwise the text flows freely. The words never change.
struct SkyBodyText: View {
    let text: String
    var forcedBreaks: String? = nil
    /// A second forced-break version for a narrow column, tried after `forcedBreaks`.
    var narrowBreaks: String? = nil

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let forced = forcedBreaks, typeSize <= .large {
                ViewThatFits(in: .horizontal) {
                    line(forced)
                    if let narrow = narrowBreaks { line(narrow) }
                    line(text)
                }
            } else {
                line(text)
            }
        }
        // Tight leading: the mock-up lines sit closer than the default (59 px
        // against 65 px per line at 3x).
        .font(.body.leading(.tight))
        .foregroundStyle(OnboardingStyle.body)
        .multilineTextAlignment(.center)
    }

    private func line(_ s: String) -> some View {
        Text(s).fixedSize(horizontal: false, vertical: true)
    }
}

/// The screen 4 line above the button. The quoted words are navy semibold and
/// never split across lines (no-break spaces).
struct QuotedFootnote: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize <= .large {
                ViewThatFits(in: .horizontal) {
                    line("Choose \(quoted) on the next screen,\nor Cloudfull is just a fluffy brick.")
                    line("Choose \(quoted) on the next screen, or Cloudfull is just a fluffy brick.")
                }
            } else {
                line("Choose \(quoted) on the next screen, or Cloudfull is just a fluffy brick.")
            }
        }
        .font(.subheadline)
        .foregroundStyle(OnboardingStyle.body)
        .multilineTextAlignment(.center)
    }

    private var quoted: Text {
        Text("\u{201C}Allow\u{00A0}Full\u{00A0}Access\u{201D}")
            .fontWeight(.semibold)
            .foregroundStyle(OnboardingStyle.navy)
    }

    private func line(_ s: LocalizedStringKey) -> some View {
        Text(s).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Buttons

/// Full-width navy capsule, white 17 pt semibold label, 50 pt tall.
struct SkyPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
            .background(Capsule().fill(OnboardingStyle.navy))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            // Pinned buttons must never eat the screen.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// Full-width white capsule, navy label. A full button, not a text link.
struct SkySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(OnboardingStyle.navy)
            .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
            .background(Capsule().fill(Color.white))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

// MARK: - Pill, card, row

/// White capsule with an icon and words (screen 2). Not tilted.
struct FeaturePill: View {
    let symbol: String
    let text: String

    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: iconSize))
                .accessibilityHidden(true)
            Text(text)
                .font(.headline)
        }
        .featurePillChrome()
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The white capsule of a `FeaturePill`: padding, height, shadow and
    /// navy foreground. Shared with the walk-through pill.
    func featurePillChrome() -> some View {
        foregroundStyle(OnboardingStyle.navy)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Capsule().fill(Color.white))
            .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 3)
    }
}

/// White rounded card (radius 20) with a thin outline, as in the mock-up.
struct FeatureCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.onboardingCompact) private var compact

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous)
                        .stroke(Color.black.opacity(0.12), lineWidth: 1)
                )
        )
    }
}

/// One row of a `FeatureCard`: icon, navy title, optional small line.
enum FeatureRowIcon {
    case system(String)
    case keepCloud
}

struct FeatureRow: View {
    let icon: FeatureRowIcon
    let title: String
    var subtitle: String? = nil
    var identifier: String? = nil

    init(symbol: String, title: String, subtitle: String? = nil, identifier: String? = nil) {
        self.icon = .system(symbol)
        self.title = title
        self.subtitle = subtitle
        self.identifier = identifier
    }

    init(keepCloudTitle title: String, identifier: String? = nil) {
        self.icon = .keepCloud
        self.title = title
        self.subtitle = nil
        self.identifier = identifier
    }

    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @ScaledMetric(relativeTo: .headline) private var iconFrame: CGFloat = 34

    var body: some View {
        HStack(alignment: subtitle == nil ? .center : .top, spacing: 16) {
            Group {
                switch icon {
                case .system(let symbol):
                    Image(systemName: symbol)
                        .font(.system(size: iconSize))
                case .keepCloud:
                    KeepCloudGlyph(isOn: false, width: iconSize * 1.15, offColor: OnboardingStyle.navy)
                }
            }
            .frame(width: iconFrame)
            .foregroundStyle(OnboardingStyle.navy)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.leading(.tight))
                    .foregroundStyle(OnboardingStyle.navy)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(OnboardingStyle.body)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .optionalIdentifier(identifier)
    }
}

/// One row of the numbers screen's card (1.3.12): an icon, a navy label with optional quiet lines under it, and a
/// value on the right. The value shares the label's first line, so the quiet lines may use the whole width. At the
/// accessibility text sizes, or when the label and the value do not fit side by side, the value sits under the label.
/// `onNavy` draws it for the navy band: white, with a larger heavy value. `spokenLabel` replaces the combined
/// words for VoiceOver (the periods the screen does not show).
struct SavingsRow<Icon: View>: View {
    let title: String
    var lines: [String] = []
    let value: String
    var spokenLabel: String? = nil
    var onNavy = false
    /// The value's size in the band (22 pt scaled). Rows on white use the headline size, bold.
    var valueSize: CGFloat = 22
    /// Draws the icon at the given size (26 pt scaled).
    @ViewBuilder let icon: (CGFloat) -> Icon

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.onboardingCompact) private var compact
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @ScaledMetric(relativeTo: .headline) private var iconFrame: CGFloat = 34

    private var ink: Color { onNavy ? .white : OnboardingStyle.navy }

    var body: some View {
        let row = HStack(alignment: lines.isEmpty ? .center : .top, spacing: compact ? 12 : 16) {
            icon(iconSize)
                .frame(width: iconFrame)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                head
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(OnboardingStyle.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        if let spokenLabel {
            row.accessibilityElement(children: .ignore).accessibilityLabel(spokenLabel)
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private var titleText: some View {
        Text(title).font(.headline.leading(.tight)).foregroundStyle(ink)
    }

    private var valueText: some View {
        Text(value)
            .font(onNavy ? .system(size: valueSize, weight: .heavy) : .headline.weight(.bold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
    }

    @ViewBuilder
    private var head: some View {
        if typeSize >= .accessibility1 {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: onNavy ? .center : .firstTextBaseline, spacing: 8) {
                    titleText.lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    valueText.fixedSize()
                }
                // A long value (for example "2,450 GB" or a yearly amount in rupees) on a small phone: the same
                // line with a smaller title and a tighter gap, so the row keeps its height. Stacked is the last resort.
                HStack(alignment: onNavy ? .center : .firstTextBaseline, spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 6)
                    valueText.fixedSize()
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            titleText.fixedSize(horizontal: false, vertical: true)
            valueText
        }
    }
}

// MARK: - Drawings (pictures, not controls)

/// The words of `PhotosAlertDrawing`. They follow the alert the running iOS
/// shows: iOS 27 has a different title and `Select Photos` as the first button.
enum PhotosAlertCopy {
    static var title: String {
        if #available(iOS 27, *) { return String(localized: "Allow \u{201C}Cloudfull\u{201D} to access your photo library?") }
        return String(localized: "\u{201C}Cloudfull\u{201D} Would Like to Access Your Photo Library")
    }
    static var limitedButton: String {
        if #available(iOS 27, *) { return String(localized: "Select Photos") }
        return String(localized: "Limit Access\u{2026}")
    }
}

/// A drawing of the iOS Photos alert. Not tappable, hidden from VoiceOver
/// (the footnote already says what to choose). The rows are `Text` in
/// shapes, never `Button`.
struct PhotosAlertDrawing: View {
    var body: some View {
        VStack(spacing: 0) {
            Text(PhotosAlertCopy.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
                .padding(.horizontal, 16)
            VStack(spacing: 8) {
                answer(PhotosAlertCopy.limitedButton, primary: false)
                answer(String(localized: "Allow Full Access"), primary: true)
                    .scaleEffect(1.06)
                    .shadow(color: OnboardingStyle.navy.opacity(0.3), radius: 10)
                answer(String(localized: "Don\u{2019}t Allow"), primary: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: 300)
        .background(
            RoundedRectangle(cornerRadius: OnboardingStyle.alertRadius, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.14), radius: 16, x: 0, y: 8)
        )
        .accessibilityHidden(true)
    }

    private func answer(_ title: String, primary: Bool) -> some View {
        HStack(spacing: 6) {
            if primary {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
            }
            Text(title)
                .font(.body.weight(primary ? .semibold : .regular))
                .foregroundStyle(primary ? Color.white : OnboardingStyle.alertText)
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(Capsule().fill(primary ? OnboardingStyle.navy : OnboardingStyle.alertFill))
    }
}

/// A drawing of the daily notification banner. Not tappable, hidden from VoiceOver.
struct NotificationDrawing: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(OnboardingStyle.skyLight)
                Image("OnboardingMascot")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("On this date")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                    Spacer(minLength: 0)
                    Text("now")
                        .font(.footnote)
                        .foregroundStyle(OnboardingStyle.alertText)
                }
                Text("See what you shot on this day in past years.")
                    .font(.subheadline)
                    .foregroundStyle(.black)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: 322)
        .background(
            RoundedRectangle(cornerRadius: OnboardingStyle.notificationRadius, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.14), radius: 16, x: 0, y: 8)
        )
        .accessibilityHidden(true)
    }
}

// MARK: - Helpers

extension View {
    /// Adds an identifier only when there is one. Put it on a real element,
    /// never on a bare stack (it would overwrite the children's identifiers).
    @ViewBuilder
    func optionalIdentifier(_ id: String?) -> some View {
        if let id { accessibilityIdentifier(id) } else { self }
    }
}
