//
//  SavingsPileScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The last screen of the `pile` path: twelve payments to Apple next to one payment to us.
struct SavingsPileScreen: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let area: CGSize
    let shown: Bool

    /// The height of the drawing on the designed phone, from the apple's top to the boxes' bottom.
    static let canvasHeight: CGFloat = 635
    static let billSize = CGSize(width: 104, height: 39)
    static let yearBox = CGSize(width: 126, height: 60)
    static let priceBox = CGSize(width: 152, height: 60)
    static let billStep: CGFloat = 42.5
    /// The side step and the turn of each bill, from the bottom one.
    static let jitter: [(x: CGFloat, turn: Double)] = [(0, 0), (3, 0.7), (-3, -0.6), (2, 0.5), (-3, -0.8), (3, 0.7),
                                                       (-2, -0.5), (4, 0.8), (-1, -0.6), (3, 0.6), (-3, -0.7), (1, 0.5)]

    /// The size of the month price on a bill: smaller from 6 characters.
    static func billTextSize(_ amount: String) -> CGFloat { amount.count < 6 ? 22 : 20.5 }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1

    private var month: String { offer.month(offer.appleMonth) }

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            SavingsColumn(height: area.height) {
                SavingsGap(25, stretch: 1)
                GeometryReader { geo in
                    // On a narrow phone the drawing is also a little smaller, so the bills stay clear of the words.
                    canvas(width: geo.size.width, factor: min(1, geo.size.height / Self.canvasHeight,
                                                              1 - max(0, 402 - geo.size.width) / 270))
                }
                .savingsPicture(height: Self.canvasHeight, minScale: 0.72)
                // The two boxes stay well clear of the button.
                SavingsGap(52, min: 28, stretch: 1)
            }
        }
    }

    /// The drawing, `factor` times its designed height. The words keep their place and size.
    private func canvas(width: CGFloat, factor: CGFloat) -> some View {
        // On a wide phone the right column takes the extra width. On a narrow one it moves half the missing width left.
        let shift = width > 402 ? width - 402 : (width - 402) / 2
        let textLeft = shift + 170
        let textWidth = max(0, width - textLeft - 20)
        // The left pile keeps its place on the left edge of the column, also when it shrinks.
        func left(_ x: CGFloat) -> CGFloat { 28 + (x - 28) * factor }
        return ZStack(alignment: .topLeading) {
            bills(factor: factor)
                .offset(x: left(39), y: 0)
            yearBox(factor: factor)
                .offset(x: left(28), y: 575 * factor)
            SavingsCloud(width: 180 * factor)
                .frame(width: 180 * factor, height: SavingsCloud.height(180) * factor)
                .offset(x: shift + 182, y: 458 * factor)
            priceBox(factor: factor)
                .offset(x: shift + 196, y: 575 * factor)
            appleWords
                .frame(width: textWidth, alignment: .leading)
                .offset(x: textLeft, y: 25 * factor)
            // Its last line stays above the cloud, however many lines it has.
            ourWords
                .frame(width: textWidth, alignment: .leading)
                .frame(height: 442 * factor, alignment: .bottom)
                .offset(x: textLeft)
        }
        .frame(width: width, height: Self.canvasHeight * factor, alignment: .topLeading)
    }

    /// Large text: both texts first, then the pile, then the two boxes.
    private var stacked: some View {
        VStack(spacing: 20) {
            appleWords
            ourWords
            bills(factor: 1)
                .frame(width: Self.billSize.width + 16, height: 565, alignment: .topLeading)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { yearBox(factor: 1); priceBox(factor: 1) }
                VStack(spacing: 12) { yearBox(factor: 1); priceBox(factor: 1) }
            }
            SavingsCloud(width: 180)
        }
        .padding(.horizontal, SavingsMetrics.inset)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
    }

    private var appleWords: some View {
        words(self.words.appleCharges)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(self.words.appleSpoken(month: month, year: offer.yearText))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("onboarding_savingsPile_title")
    }

    private var ourWords: some View {
        words(self.words.weCharge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(self.words.weChargeSpoken(offer.ourPrice))
    }

    private func words(_ text: String) -> some View {
        SavingsFitted(size: 27 * scale) { size in
            Text(typeSize.isAccessibilitySize ? SavingsText.wrapped(text) : text)
                .font(.system(size: size, weight: .black))
                .tracking(-size * 0.008)
                .foregroundStyle(OnboardingStyle.navy)
                .savingsLines(size, height: size * 33 / 27)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The apple over twelve bills. Its origin is the left edge of the middle bill and the apple's top.
    private func bills(factor: CGFloat) -> some View {
        let text = Self.billTextSize(month) * factor
        let height = Self.billSize.height * factor
        return ZStack(alignment: .topLeading) {
            ForEach(Array(Self.jitter.enumerated()), id: \.offset) { index, jitter in
                Text(month)
                    .font(.system(size: text, weight: .black))
                    .tracking(-text * 0.02)
                    .foregroundStyle(OnboardingStyle.navy)
                    .lineLimit(1)
                    .minimumScaleFactor(SavingsMetrics.pileFloor)
                    .padding(.horizontal, 4 * factor)
                    .frame(width: Self.billSize.width * factor, height: height)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 11 * factor, style: .continuous))
                    .rotationEffect(.degrees(jitter.turn))
                    .offset(x: jitter.x * factor, y: (565 - Self.billStep * CGFloat(index + 1) + 3.5) * factor)
                    // They fall one after the other, from the bottom one.
                    .savingsAppear(shown, delay: 0.05 * Double(index), duration: 0.2, rise: -28)
            }
            AppleOutline()
                .frame(width: 52 * factor, height: 57.3 * factor)
                .rotationEffect(.degrees(2))
                .offset(x: 26 * factor)
                .savingsAppear(shown, delay: 0.6, duration: 0.2)
        }
        .accessibilityHidden(true)
    }

    private func yearBox(factor: CGFloat) -> some View {
        box(offer.yearText, size: Self.yearBox, factor: factor)
    }

    private func priceBox(factor: CGFloat) -> some View {
        box(offer.ourPrice, size: Self.priceBox, factor: factor)
    }

    private func box(_ amount: String, size: CGSize, factor: CGFloat) -> some View {
        let text = 33 * factor
        return Text(amount)
            .font(.system(size: text, weight: .black))
            .tracking(-text * 0.02)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(SavingsMetrics.pileFloor)
            .padding(.horizontal, 8 * factor)
            .frame(width: size.width * factor, height: size.height * factor)
            .background(OnboardingStyle.navy, in: RoundedRectangle(cornerRadius: 16 * factor, style: .continuous))
            .savingsAppear(shown, delay: 0.8, duration: 0.2)
            .accessibilityHidden(true)
    }
}
