//
//  SavingsScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The numbers screen: what Cloudfull can save, a year control (1, 5 or 10 years), and two cards side by side:
/// what the person pays Apple before Cloudfull and after it, over the picked years. Before minus after is always
/// the saving of the headline. The flow passes the offer, the selected years, the busy flag, the year tap and the button tap.
struct SavingsScreen: View {
    let offer: SavingsOffer
    let years: Int
    let isBusy: Bool
    let onYears: (Int) -> Void
    let onButton: (OnboardingButton) -> Void

    @Environment(\.onboardingCompact) private var compact

    /// The space above the cloud. The approved picture starts right under the status bar.
    static func topPadding(compact: Bool) -> CGFloat { compact ? 8 : 0 }

    var body: some View {
        // At the accessibility text sizes the content scrolls: the solid button area keeps it from showing behind the button.
        OnboardingScaffold(layout: .top, solidButtonArea: true, topPadding: Self.topPadding(compact: compact)) {
            Self.content(offer: offer, years: years, onYears: onYears)
        } buttons: {
            Self.buttons(isBusy: isBusy, onButton: onButton)
        }
    }

    /// The scrolling part. Internal so the layout tests measure it without the scaffold.
    static func content(offer: SavingsOffer, years: Int, onYears: @escaping (Int) -> Void) -> some View {
        SavingsContent(offer: offer, years: years, onYears: onYears)
    }

    /// The pinned button. One navy capsule, as on "Keep the best".
    static func buttons(isBusy: Bool, onButton: @escaping (OnboardingButton) -> Void) -> some View {
        Button { onButton(.startSaving) } label: {
            Text(SavingsCopy.startSaving)
        }
        .buttonStyle(SkyPrimaryButtonStyle())
        .accessibilityIdentifier("onboarding_savings_start")
        .disabled(isBusy)
    }
}

// MARK: - Words

/// Every word of the numbers screen. Amounts are never strings in the catalog: `SavingsOffer.money` makes them.
enum SavingsCopy {
    static var headlineLine1: String { String(localized: "Cloudfull can save you") }

    static func yearsLabel(_ years: Int) -> String {
        switch years {
        case 1: return String(localized: "1 year")
        case 10: return String(localized: "10 years")
        default: return String(localized: "5 years")
        }
    }
    static var yearsControl: String { String(localized: "Years") }

    static var startSaving: String { String(localized: "Start saving") }

    /// "87 GB". The number is grouped by the phone's locale ("2,450 GB").
    static func gb(_ gigabytes: Int) -> String { String(localized: "\(gigabytes.formatted()) GB") }

    // VoiceOver: the periods the screen does not show.
    static func spoken(_ amount: String, years: Int) -> String {
        years == 1 ? String(localized: "\(amount) a year") : String(localized: "\(amount) in \(years) years")
    }
    static func spokenSave(_ spokenAmount: String) -> String { String(localized: "You can save \(spokenAmount)") }

    // The two cards. The titles carry their own line break.
    static var beforeTitle: String { String(localized: "Before\nCloudfull") }
    static var afterTitle: String { String(localized: "After\nCloudfull") }
    static var toApple: String { String(localized: "to Apple") }
    static func period(_ years: Int) -> String {
        switch years {
        case 1: return String(localized: "over 1 year")
        case 10: return String(localized: "over 10 years")
        default: return String(localized: "over 5 years")
        }
    }
    static var icloudPlan: String { String(localized: "iCloud plan") }
    /// VoiceOver: one whole card. "Before Cloudfull, $180 to Apple over 5 years, 200 GB iCloud plan".
    static func spokenCard(title: String, amount: String, years: Int, size: String) -> String {
        let name = title.replacingOccurrences(of: "\n", with: " ")
        return String(localized: "\(name), \(amount) to Apple \(period(years)), \(size) iCloud plan")
    }

    // The two sentences under the cards.
    static func deleteSentence(_ size: String) -> String {
        tied(String(localized: "Delete \(unbroken(size)) with Cloudfull."))
    }
    static func planSentence(from: String, to: String) -> String {
        tied(String(localized: "Go from the \(unbroken(from)) plan to \(unbroken(to))."))
    }

    /// The label of the navy band. It has its own key: a headline with a colon does not fit in the band.
    static var bandTitle: String {
        String(localized: "Cloudfull can save you (band)", defaultValue: "Cloudfull can save you")
    }

    /// "200 GB" never breaks between the number and the unit.
    static func unbroken(_ size: String) -> String { size.replacingOccurrences(of: " ", with: "\u{00A0}") }
    /// Ties the last two words, so a wrapped sentence never ends with one word alone.
    static func tied(_ sentence: String) -> String {
        guard let space = sentence.range(of: " ", options: .backwards) else { return sentence }
        return sentence.replacingCharacters(in: space, with: "\u{00A0}")
    }
}

// MARK: - Amounts

extension SavingsOffer {
    /// What the person still pays with the smaller plan: the cost minus the saving, so the two cards and the
    /// headline always add up.
    func costAfter(years: Int) -> Decimal { cost(years: years) - saving(years: years) }
}

// MARK: - Content

private struct SavingsContent: View {
    let offer: SavingsOffer
    let years: Int
    let onYears: (Int) -> Void

    @Environment(\.onboardingCompact) private var compact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One scale for the headline lines, so both follow Dynamic Type together.
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @AccessibilityFocusState private var headlineFocused: Bool

    private var animation: Animation? { reduceMotion ? nil : .easeOut(duration: 0.26) }
    private var saving: String { offer.savingText(years: years) }
    /// What VoiceOver reads for the headline: line 1 and the saving with its period.
    private var headlineSpoken: String { SavingsCopy.headlineLine1 + " " + SavingsCopy.spoken(saving, years: years) }

    var body: some View {
        CloudMascot(width: compact ? 72 : 104)
            .padding(.bottom, compact ? 4 : 8)
        headline
        SavingsYearsControl(years: years, onYears: onYears)
            .padding(.top, compact ? 10 : 12)
        SavingsCards(offer: offer, years: years)
            .padding(.top, compact ? 12 : 16)
            // Two narrow columns: the text stops growing before a word no longer fits.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(animation, value: years)
        sentences
        SavingsBand(amount: saving,
                    spoken: SavingsCopy.spokenSave(SavingsCopy.spoken(saving, years: years)))
            .animation(animation, value: years)
    }

    // Headline 1 uses the title metrics of `SkyTitle` (30 pt, 26 pt on a short phone). The amount is 72 pt
    // (56 pt on a short phone).
    private var headline: some View {
        VStack(spacing: 0) {
            Text(SavingsCopy.headlineLine1)
                .font(.system(size: (compact ? 26 : 30) * scale, weight: .black))
                .tracking(-0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(saving)
                .font(.system(size: (compact ? 56 : 72) * scale, weight: .black))
                .tracking(-2.5)
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: (compact ? 60 : 74) * scale)
                .contentTransition(.numericText())
        }
        .foregroundStyle(OnboardingStyle.navy)
        .frame(maxWidth: .infinity)
        .animation(animation, value: years)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headlineSpoken)
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($headlineFocused)
        .accessibilityIdentifier("onboarding_title_savings")
        .onAppear { DispatchQueue.main.async { headlineFocused = true } }
        .onChange(of: years) { _, new in
            AccessibilityNotification.Announcement(
                SavingsCopy.spokenSave(SavingsCopy.spoken(offer.money(offer.saving(years: new)), years: new))
            ).post()
        }
    }

    private var sentences: some View {
        VStack(spacing: 0) {
            sentence(SavingsCopy.deleteSentence(SavingsCopy.gb(offer.deleteGB)))
            sentence(SavingsCopy.planSentence(from: offer.fits.displaySize, to: offer.smaller.displaySize))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, compact ? 10 : 18)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding_savings_sentences")
    }

    private func sentence(_ text: String) -> some View {
        Text(text)
            .font(.system(size: (compact ? 15 : 17) * scale, weight: .semibold))
            .lineSpacing(2)
            .foregroundStyle(OnboardingStyle.navy)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: (compact ? 20 : 23) * scale)
    }
}

// MARK: - The two cards

/// "Before Cloudfull" and "After Cloudfull", equal in width and height, with a round arrow over the gap.
private struct SavingsCards: View {
    let offer: SavingsOffer
    let years: Int

    var body: some View {
        let before = offer.money(offer.cost(years: years))
        let after = offer.money(offer.costAfter(years: years))
        HStack(spacing: 10) {
            SavingsPlanCard(title: SavingsCopy.beforeTitle, price: before, otherPrice: after,
                            years: years, size: offer.fits.displaySize)
                .accessibilityIdentifier("onboarding_savings_before")
            SavingsPlanCard(title: SavingsCopy.afterTitle, price: after, otherPrice: before,
                            years: years, size: offer.smaller.displaySize)
                .accessibilityIdentifier("onboarding_savings_after")
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            Circle()
                .fill(OnboardingStyle.navy)
                .frame(width: 40, height: 40)
                .overlay {
                    SavingsArrow()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                .accessibilityHidden(true)
        }
    }
}

private struct SavingsPlanCard: View {
    let title: String
    let price: String
    /// The price of the other card. Both cards measure both prices, so they pick the same font size.
    let otherPrice: String
    let years: Int
    let size: String

    @Environment(\.onboardingCompact) private var compact
    @ScaledMetric(relativeTo: .headline) private var scale: CGFloat = 1
    @ScaledMetric(relativeTo: .largeTitle) private var priceScale: CGFloat = 1

    /// The sizes the price tries, from the picture's size down.
    private var priceSizes: [CGFloat] {
        stride(from: (compact ? 36 : 42) * priceScale, through: 12, by: -2).map { $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(title.components(separatedBy: "\n").enumerated()), id: \.offset) { _, part in
                line(part, size: compact ? 15 : 16, weight: .heavy)
            }
            priceView
                .padding(.horizontal, 6)
                .padding(.top, compact ? 4 : 8)
                .padding(.bottom, compact ? 0 : 2)
            // The arrow reaches into the card here, so these two lines keep clear of it.
            line(SavingsCopy.toApple, size: compact ? 14 : 15, weight: .bold)
                .padding(.horizontal, 8)
            line(SavingsCopy.period(years), size: compact ? 14 : 15, weight: .regular, quiet: true)
                .padding(.horizontal, 8)
            Rectangle()
                .fill(Color.black.opacity(0.12))
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, compact ? 8 : 12)
            line(size, size: compact ? 14 : 15, weight: .bold)
            line(SavingsCopy.icloudPlan, size: compact ? 14 : 15, weight: .regular, quiet: true)
        }
        .padding(.vertical, compact ? 12 : 16)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
        .overlay(
            RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous)
                .stroke(Color.black.opacity(0.12), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SavingsCopy.spokenCard(title: title, amount: price, years: years, size: size))
    }

    private func line(_ text: String, size: CGFloat, weight: Font.Weight, quiet: Bool = false) -> some View {
        Text(text)
            .font(.system(size: size * scale, weight: weight))
            .foregroundStyle(quiet ? OnboardingStyle.body : OnboardingStyle.navy)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(minHeight: (compact ? 18 : 20) * scale)
    }

    private var priceView: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(priceSizes, id: \.self) { size in
                ZStack {
                    priceText(otherPrice, size: size).hidden()
                    priceText(price, size: size).contentTransition(.numericText())
                }
            }
        }
        .frame(height: (compact ? 36 : 44) * priceScale)
    }

    private func priceText(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: .black))
            .tracking(-size / 30)
            .foregroundStyle(OnboardingStyle.navy)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The white arrow in the round button, drawn in its 40 pt box as in the picture.
private struct SavingsArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 40
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        path.move(to: point(12, 20))
        path.addLine(to: point(27, 20))
        path.move(to: point(21, 13))
        path.addLine(to: point(28, 20))
        path.addLine(to: point(21, 27))
        return path
    }
}

// MARK: - The navy band

/// Wallet, "Cloudfull can save you", and the saving on the right. When a long amount leaves no room for the words
/// beside it, and at the accessibility text sizes, the amount sits under the words.
private struct SavingsBand: View {
    let amount: String
    let spoken: String

    @Environment(\.onboardingCompact) private var compact
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var scale: CGFloat = 1

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    row(titleSize: compact ? 15 : 16)
                    row(titleSize: 14)
                    stacked
                }
            }
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, compact ? 14 : 17)
        .padding(.vertical, compact ? 12 : 15)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous)
            .fill(OnboardingStyle.navy))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("onboarding_savings_band")
    }

    /// One line: the wallet, the words, the amount at the right edge.
    private func row(titleSize: CGFloat) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            wallet
            title(size: titleSize).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            value.fixedSize()
        }
    }

    private var stacked: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                wallet
                title(size: 16)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            value
        }
        .frame(maxWidth: .infinity)
    }

    private var wallet: some View {
        Image(systemName: "wallet.bifold")
            .font(.system(size: (compact ? 22 : 24) * scale))
            .frame(width: (compact ? 30 : 34) * scale)
            .accessibilityHidden(true)
    }

    private func title(size: CGFloat) -> Text {
        Text(SavingsCopy.bandTitle).font(.system(size: size * scale, weight: .semibold))
    }

    private var value: some View {
        Text(amount)
            .font(.system(size: 24 * scale, weight: .heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.numericText())
            .frame(minHeight: 26 * scale)
    }
}

// MARK: - Year control

/// "1 year | 5 years | 10 years". A custom look (white track, navy pill) with the semantics of Apple's segmented
/// picker for VoiceOver (`accessibilityRepresentation`). The period words exist only here.
struct SavingsYearsControl: View {
    static let options = [1, 5, 10]

    let years: Int
    let onYears: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var segmentHeight: CGFloat = 32

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.options, id: \.self) { option in
                let selected = option == years
                Button { onYears(option) } label: {
                    Text(SavingsCopy.yearsLabel(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(selected ? Color.white : OnboardingStyle.navy)
                        .frame(maxWidth: .infinity, minHeight: segmentHeight)
                        .background { if selected { Capsule().fill(OnboardingStyle.navy) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding_savings_years_\(option)")
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.6)))
        // The control is a short strip: it stops growing before the labels shrink to nothing.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: years)
        .accessibilityRepresentation {
            Picker(SavingsCopy.yearsControl, selection: Binding(get: { years }, set: { onYears($0) })) {
                ForEach(Self.options, id: \.self) { option in
                    Text(SavingsCopy.yearsLabel(option)).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

// MARK: - Previews

#if DEBUG
private let previewOffer = SavingsOffer(
    libraryGB: 190, photos: 12_000, videos: 900, fits: .gb200, smaller: .gb50, deleteGB: 155,
    currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 36, yearlySaving: 24)

#Preview("Savings 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    ZStack {
        SkyBackground(step: 0, drifts: false)
        SavingsScreen(offer: previewOffer, years: 5, isBusy: false, onYears: { _ in }, onButton: { _ in })
    }
    .frame(width: 402, height: 874)
}

#Preview("Savings 375x667", traits: .fixedLayout(width: 375, height: 667)) {
    ZStack {
        SkyBackground(step: 0, drifts: false)
        SavingsScreen(offer: previewOffer, years: 10, isBusy: false, onYears: { _ in }, onButton: { _ in })
    }
    .environment(\.onboardingCompact, true)
    .frame(width: 375, height: 667)
}
#endif
