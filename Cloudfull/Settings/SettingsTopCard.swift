//
//  SettingsTopCard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The blue card at the top of Settings: the storage saved all time, the white cloud, and the streak, side by side with
/// their bottoms in line. The cloud shrinks and moves to make room for big numbers (see `StatCardFit`).
/// At the accessibility text sizes, and when the three columns do not fit, the three parts sit below each other.
struct SettingsTopCard: View {
    @ObservedObject var trashService: TrashService
    @ObservedObject var streak: StreakStore

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Sizes of the stacked layout, which follows the text size. Side by side keeps fixed sizes.
    @ScaledMetric(relativeTo: .subheadline) private var scaledText: CGFloat = 14
    @ScaledMetric(relativeTo: .largeTitle) private var numberScale: CGFloat = 1
    /// Width of the card, 0 before the first layout.
    @State private var cardWidth: CGFloat = 0

    /// Height of the row of three columns. The cloud column is the tallest one (cloud, then the word).
    private let columnsHeight: CGFloat = 80
    private var barState: BestStreakBar { BestStreakBar.state(current: streak.current, best: streak.best) }

    private var savedBytes: Int64 { StreakLaunch.savedBytes ?? trashService.reclaimedBytes }
    private var saved: StatBytes.Parts { StatBytes.parts(savedBytes) }
    private var dayText: String { streak.current.formatted() }
    private var dayCaption: String { StreakCopy.daysInARowLabel(streak.current) }

    var body: some View {
        VStack(spacing: 0) {
            // The width of the card, for the choice between the two layouts.
            Color.clear.frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
            if typeSize.isAccessibilitySize || (cardWidth > 0 && !fit(width: cardWidth).fits) { stacked } else { sideBySide }
            if barState != .hidden {
                bestBar.padding(.top, 20).padding(.bottom, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(OnboardingStyle.navy)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(OnboardingStyle.sky))
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings_top_card")
    }

    // MARK: Side by side

    private func fit(width: CGFloat) -> StatCardFit {
        StatCardFit.fit(
            width: width,
            left: .init(number: StatCardFit.bigWidth(number: saved.number, unit: saved.unitText),
                        caption: StatCardFit.captionWidth(StreakCopy.savedAllTime)),
            right: .init(number: StatCardFit.boltWidth + StatCardFit.bigWidth(number: dayText, unit: nil),
                         caption: StatCardFit.captionWidth(dayCaption))
        )
    }

    private var sideBySide: some View {
        // The GeometryReader keeps the columns out of the size of the card: a column that is a little wider than
        // computed must not widen the card, or the gaps grow with it and the layout never ends.
        GeometryReader { proxy in
            let fit = fit(width: proxy.size.width)
            HStack(alignment: .bottom, spacing: 0) {
                Spacer().frame(width: fit.gap)
                savedColumn(size: fit.fontSize)
                Spacer().frame(width: fit.gap)
                cloudColumn(fit)
                Spacer().frame(width: fit.gap)
                streakColumn(size: fit.fontSize)
                Spacer().frame(width: fit.gap)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .frame(height: columnsHeight)
        // Equal space above the cloud and below the captions (to the bar, or to the card edge).
        .padding(.top, 22)
        .padding(.bottom, barState == .hidden ? 22 : 0)
    }

    private func savedColumn(size: CGFloat) -> some View {
        VStack(spacing: 7) {
            bigNumber(saved.number, unit: saved.unitText, size: size)
            caption(StreakCopy.savedAllTime)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(StatBytes.spoken(savedBytes)), \(StreakCopy.savedAllTime)")
        .accessibilityIdentifier("settings_saved_total")
    }

    private func streakColumn(size: CGFloat) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                StreakBolt(size: size * 0.8, color: OnboardingStyle.navy)
                bigNumber(dayText, unit: nil, size: size)
            }
            caption(dayCaption)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StreakCopy.daysInARow(streak.current))
        .accessibilityIdentifier("settings_streak_current")
    }

    private func cloudColumn(_ fit: StatCardFit) -> some View {
        VStack(spacing: 7) {
            CloudMascot(width: fit.cloud)
            if fit.showsWord { word }
        }
        // Without the word the cloud sits a little higher, in line with the middle of the two numbers.
        .padding(.bottom, fit.showsWord ? 0 : max(0, 36 - fit.cloud * 0.324))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Cloudfull"))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("settings_cloud")
    }

    // MARK: Stacked (accessibility text sizes, or no room side by side)

    private var stacked: some View {
        // The big numbers grow less than the small text, so that they stay on one line.
        let number = 40 * min(numberScale, 1.6)
        return VStack(spacing: 20) {
            VStack(spacing: 6) {
                bigNumber(saved.number, unit: saved.unitText, size: number)
                wrappingCaption(StreakCopy.savedAllTime)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(StatBytes.spoken(savedBytes)), \(StreakCopy.savedAllTime)")
            .accessibilityIdentifier("settings_saved_total")
            VStack(spacing: 6) {
                CloudMascot(width: StatCardFit.maxCloud)
                Text(verbatim: "Cloudfull")
                    .font(.system(size: scaledText, weight: .semibold))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Cloudfull"))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("settings_cloud")
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    StreakBolt(size: number * 0.8, color: OnboardingStyle.navy)
                    bigNumber(dayText, unit: nil, size: number)
                }
                wrappingCaption(dayCaption)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(StreakCopy.daysInARow(streak.current))
            .accessibilityIdentifier("settings_streak_current")
        }
        .padding(.top, 22)
        .padding(.bottom, barState == .hidden ? 22 : 0)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    // MARK: Best streak bar

    private var bestBar: some View {
        let lead: String
        let trail: String
        let fraction: Double
        let spoken: String
        switch barState {
        case .progress(let f, let toGo):
            lead = StreakCopy.bestLine(streak.best)
            trail = StreakCopy.daysToGo(toGo)
            fraction = f
            spoken = "\(lead), \(trail)"
        case .record(let days):
            lead = StreakCopy.bestYet
            trail = StreakCopy.daysLabel(days)
            fraction = 1
            spoken = "\(lead), \(trail)"
        case .hidden:
            return AnyView(EmptyView())
        }
        return AnyView(
            VStack(spacing: 8) {
                track(fraction: fraction)
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lead).fixedSize(horizontal: false, vertical: true)
                            Text(trail).fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { Text(lead); Spacer(minLength: 8); Text(trail) }
                            VStack(alignment: .leading, spacing: 2) { Text(lead); Text(trail) }
                        }
                    }
                }
                .font(.system(size: typeSize.isAccessibilitySize ? scaledText : 14, weight: .semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("settings_streak_best")
        )
    }

    /// The round track with a white fill. The fill is 12 pt wide at least and grows from the leading side.
    private func track(fraction: Double) -> some View {
        Capsule()
            .fill(Color.white.opacity(0.38))
            .frame(height: 12)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(Color.white)
                        .frame(width: max(12, proxy.size.width * fraction))
                }
            }
            .accessibilityHidden(true)
    }

    // MARK: Parts

    private var word: some View {
        Text(verbatim: "Cloudfull")
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
    }

    /// The caption of the stacked layout: it grows with the text size and wraps.
    private func wrappingCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: scaledText, weight: .semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bigNumber(_ number: String, unit: String?, size: CGFloat) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 4) {
            Text(number)
                .font(.system(size: size, weight: .heavy))
                .tracking(-1)
            if let unit {
                Text(verbatim: unit)
                    .font(.system(size: size / 2, weight: .heavy))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .environment(\.layoutDirection, .leftToRight)
    }
}
