//
//  SavingsScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The numbers screen (1.3.12, spec section 5): what the person's library costs in iCloud, what Cloudfull can save,
/// and a year control (1, 5 or 10 years). The period words appear ONLY on the year control; every other value is an
/// amount alone. The flow passes the offer, the selected years, the busy flag, the year tap and the button tap.
struct SavingsScreen: View {
    let offer: SavingsOffer
    let years: Int
    let isBusy: Bool
    let onYears: (Int) -> Void
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) {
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
    /// Headline line 2: the amount and a full stop (a translator may move or drop the stop).
    static func headlineAmount(_ amount: String) -> String { String(localized: "\(amount).") }

    static func yearsLabel(_ years: Int) -> String {
        switch years {
        case 1: return String(localized: "1 year")
        case 10: return String(localized: "10 years")
        default: return String(localized: "5 years")
        }
    }
    static var yearsControl: String { String(localized: "Years") }

    static var yourLibrary: String { String(localized: "Your library") }
    static func videosLine(_ count: Int) -> String { grouped(String(localized: "From \(count) videos"), count: count) }
    static func photosLine(_ count: Int) -> String { grouped(String(localized: "And \(count) photos"), count: count) }
    static var cheapestTier: String { String(localized: "Cheapest iCloud tier") }
    static func fitsLine(_ size: String) -> String { String(localized: "\(size) fits your library") }
    static var deleteWithCloudfull: String { String(localized: "Delete with Cloudfull") }
    static var youCanSave: String { String(localized: "You can save") }
    static var startSaving: String { String(localized: "Start saving") }

    /// "87 GB". The number is grouped by the phone's locale ("2,450 GB").
    static func gb(_ gigabytes: Int) -> String { String(localized: "\(gigabytes.formatted()) GB") }

    // VoiceOver: the periods the screen does not show.
    static func spoken(_ amount: String, years: Int) -> String {
        years == 1 ? String(localized: "\(amount) a year") : String(localized: "\(amount) in \(years) years")
    }
    static func spokenTierRow(size: String, cost: String) -> String {
        String(localized: "Cheapest iCloud tier, \(size) fits your library, \(cost)")
    }
    static func spokenSave(_ spokenAmount: String) -> String { String(localized: "You can save \(spokenAmount)") }

    /// `String(localized:)` writes an Int with no grouping ("3412"). The plural form is already chosen, so only
    /// the digits change: the first run of `count`'s digits becomes the grouped number ("3,412").
    static func grouped(_ line: String, count: Int) -> String {
        let plain = String(count)
        guard count >= 1_000, let range = line.range(of: plain) else { return line }
        return line.replacingCharacters(in: range, with: count.formatted())
    }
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
    @ScaledMetric(relativeTo: .title2) private var bandValueSize: CGFloat = 22
    @AccessibilityFocusState private var headlineFocused: Bool

    private var animation: Animation? { reduceMotion ? nil : .easeOut(duration: 0.26) }
    private var saving: String { offer.money(offer.saving(years: years)) }
    private var cost: String { offer.money(offer.cost(years: years)) }
    /// What VoiceOver reads for the headline: line 1 and the saving with its period.
    private var headlineSpoken: String { SavingsCopy.headlineLine1 + " " + SavingsCopy.spoken(saving, years: years) }

    var body: some View {
        CloudMascot(width: smallCloud(compact))
            .padding(.bottom, 16)
        headline
        SavingsYearsControl(years: years, onYears: onYears)
            .padding(.top, 18)
        card
            .padding(.top, 20)
    }

    // Headline 1 uses the title metrics of `SkyTitle` (30 pt, 26 pt on a short phone). Headline 2 is 64 pt
    // (56 pt on a short phone) with a 70 pt line.
    private var headline: some View {
        VStack(spacing: 0) {
            Text(SavingsCopy.headlineLine1)
                .font(.system(size: (compact ? 26 : 30) * scale, weight: .black))
                .tracking(-0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(SavingsCopy.headlineAmount(saving))
                .font(.system(size: (compact ? 56 : 64) * scale, weight: .black))
                .tracking(-2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: (compact ? 62 : 70) * scale)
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

    private var card: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                SavingsRow(title: SavingsCopy.yourLibrary,
                           lines: [SavingsCopy.videosLine(offer.videos), SavingsCopy.photosLine(offer.photos)],
                           value: SavingsCopy.gb(offer.libraryGB)) { size in
                    Image(systemName: "photo").font(.system(size: size))
                }
                SavingsRow(title: SavingsCopy.cheapestTier,
                           lines: [SavingsCopy.fitsLine(offer.fits.displaySize)],
                           value: cost,
                           spokenLabel: SavingsCopy.spokenTierRow(size: offer.fits.displaySize,
                                                                  cost: SavingsCopy.spoken(cost, years: years))) { size in
                    AppleOutlineIcon(size: size)
                }
                SavingsRow(title: SavingsCopy.deleteWithCloudfull, value: SavingsCopy.gb(offer.deleteGB)) { size in
                    Image(systemName: "trash").font(.system(size: size))
                }
            }
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)

            SavingsRow(title: SavingsCopy.youCanSave, value: saving,
                       spokenLabel: SavingsCopy.spokenSave(SavingsCopy.spoken(saving, years: years)),
                       onNavy: true, valueSize: bandValueSize) { size in
                Image(systemName: "wallet.bifold").font(.system(size: size))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OnboardingStyle.navy,
                        in: UnevenRoundedRectangle(bottomLeadingRadius: OnboardingStyle.listCardRadius,
                                                   bottomTrailingRadius: OnboardingStyle.listCardRadius,
                                                   style: .continuous))
        }
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
        .clipShape(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous)
                .stroke(Color.black.opacity(0.12), lineWidth: 1)
        )
        .animation(animation, value: years)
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

// MARK: - The apple outline (a fruit, not Apple's logo)

/// A plain outline apple, drawn from the three paths of the approved picture (viewBox 0 0 24 24): the body, the
/// stem and the leaf. A whole fruit with no bite. NEVER the SF Symbol for Apple's logo (App Review 5.2.5).
struct AppleOutlineShape: Shape {
    /// The picture's stroke width in its 24-unit box. If the icon looks lighter than `photo` and `trash`, set 2.0.
    static let strokeUnits: CGFloat = 1.7

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        var path = Path()
        // Body: M12 8.2 c-1.4-1.3-3.4-1.6-5-.7 ... z
        path.move(to: point(12, 8.2))
        path.addCurve(to: point(7, 7.5), control1: point(10.6, 6.9), control2: point(8.6, 6.6))
        path.addCurve(to: point(4.2, 12.8), control1: point(5.2, 8.5), control2: point(4.2, 10.5))
        path.addCurve(to: point(9.1, 20.5), control1: point(4.2, 16.6), control2: point(6.6, 20.5))
        path.addCurve(to: point(12, 19.9), control1: point(10.1, 20.5), control2: point(10.8, 19.9))
        path.addCurve(to: point(14.9, 20.5), control1: point(13.2, 19.9), control2: point(13.9, 20.5))
        path.addCurve(to: point(19.8, 12.8), control1: point(17.4, 20.5), control2: point(19.8, 16.6))
        path.addCurve(to: point(17, 7.5), control1: point(19.8, 10.5), control2: point(18.8, 8.5))
        path.addCurve(to: point(12, 8.2), control1: point(15.4, 6.6), control2: point(13.4, 6.9))
        path.closeSubpath()
        // Stem: M12 8.2 V5.4
        path.move(to: point(12, 8.2))
        path.addLine(to: point(12, 5.4))
        // Leaf: M12 5.8 c1.2-.1 2.8-.9 3.1-2.7 -1.8-.2-3.1.9-3.1 2.7 z
        path.move(to: point(12, 5.8))
        path.addCurve(to: point(15.1, 3.1), control1: point(13.2, 5.7), control2: point(14.8, 4.9))
        path.addCurve(to: point(12, 5.8), control1: point(13.3, 2.9), control2: point(12, 4))
        path.closeSubpath()
        let scale = CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)
        return path.applying(scale.concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

/// The apple outline as a row icon: a square of `size`, stroked like the SF Symbols next to it.
struct AppleOutlineIcon: View {
    let size: CGFloat
    var color: Color = OnboardingStyle.navy

    var body: some View {
        AppleOutlineShape()
            .stroke(color, style: StrokeStyle(lineWidth: AppleOutlineShape.strokeUnits * size / 24,
                                              lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

// MARK: - Previews

#if DEBUG
private let previewOffer = SavingsOffer(
    libraryGB: 87, photos: 44_801, videos: 3_412, fits: .gb200, smaller: .gb50, deleteGB: 40,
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
