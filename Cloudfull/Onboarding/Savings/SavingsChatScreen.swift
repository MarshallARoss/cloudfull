//
//  SavingsChatScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The last screen of the `chat` path: a short chat that ends in our price, once.
struct SavingsChatScreen: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let area: CGSize
    let shown: Bool

    static let delays = [0.10, 0.50, 0.90, 1.30, 1.70]
    static let cloudWidth: CGFloat = 116

    /// Our price's size: smaller from 6 characters ("$29.99").
    static func priceSize(_ price: String) -> CGFloat { price.count < 6 ? 84 : 71 }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var bigScale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var smallScale: CGFloat = 1

    var body: some View {
        SavingsColumn(height: area.height) {
            SavingsGap(22)
            saveBubble
            SavingsGap(15)
            myBubble(words.whatCost, index: 1)
            SavingsGap(16)
            askBubble
            SavingsGap(16)
            myBubble(words.everyMonth(offer.month(offer.appleMonth)), index: 3)
            SavingsGap(16)
            priceBubble
            SavingsGap(18, stretch: 1)
            SavingsCloud(width: Self.cloudWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SavingsMetrics.inset)
                .savingsPicture(height: SavingsCloud.height(Self.cloudWidth), minScale: 0.6)
            SavingsGap(71)
        }
    }

    private var saveBubble: some View {
        bubble(index: 0, mine: false, radius: 30, padding: EdgeInsets(top: 15, leading: 24, bottom: 17, trailing: 24),
               spoken: words.canSaveSpoken(offer.savingText), identifier: "onboarding_savingsChat_title") {
            VStack(alignment: .leading, spacing: 0) {
                line(words.canSave, size: 22 * bigScale, height: 28.0 / 22, tracking: -0.023)
                line(words.savingEveryYear(offer.savingText), size: 35 * bigScale, height: 41.0 / 35, tracking: -0.031)
            }
        }
    }

    private var askBubble: some View {
        bubble(index: 2, mine: false, radius: 26, padding: EdgeInsets(top: 13, leading: 21, bottom: 15, trailing: 21),
               spoken: words.whatCharge.replacingOccurrences(of: "\n", with: " ")) {
            line(words.whatCharge, size: 24 * bigScale, height: 30.0 / 24, tracking: -0.022)
        }
    }

    private func myBubble(_ text: String, index: Int) -> some View {
        bubble(index: index, mine: true, radius: 26, padding: EdgeInsets(top: 14, leading: 22, bottom: 14, trailing: 22),
               spoken: text) {
            line(text, size: 20 * smallScale, height: 26.0 / 20, tracking: -0.022, weight: .semibold, color: .white)
        }
    }

    private var priceBubble: some View {
        let size = Self.priceSize(offer.ourPrice) * bigScale
        return bubble(index: 4, mine: false, radius: 36,
                      padding: EdgeInsets(top: 17, leading: 24, bottom: 21, trailing: 28),
                      spoken: words.oneTimeSpoken(offer.ourPrice)) {
            VStack(spacing: 2) {
                Text(offer.ourPrice)
                    .font(.system(size: size, weight: .black))
                    .tracking(-size * 0.045)
                    .foregroundStyle(OnboardingStyle.navy)
                    .lineLimit(1)
                    .minimumScaleFactor(SavingsMetrics.chatPriceFloor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, size * (1.02 - SavingsMetrics.systemLine) / 2)
                    .padding(.trailing, 4)
                line(words.oneTime, size: 34 * bigScale, height: 40.0 / 34, tracking: -0.029)
            }
        }
    }

    /// Lines that hug their words, so the bubble is as wide as they are. `height` is the line box over the size.
    private func line(_ text: String, size: CGFloat, height: CGFloat, tracking: CGFloat, weight: Font.Weight = .black,
                      color: Color = OnboardingStyle.navy) -> some View {
        SavingsFitted(size: size) { size in
            Text(typeSize.isAccessibilitySize ? SavingsText.flow(text) : text)
                .font(.system(size: size, weight: weight))
                .tracking(size * tracking)
                .foregroundStyle(color)
                .savingsLines(size, height: size * height)
        }
    }

    private func bubble<Content: View>(index: Int, mine: Bool, radius: CGFloat, padding: EdgeInsets, spoken: String,
                                       identifier: String? = nil,
                                       @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(padding)
            .background(SavingsBubbleShape(radius: radius, mine: mine)
                .fill(mine ? OnboardingStyle.navy : Color.white))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .optionalIdentifier(identifier)
            .savingsAppear(shown, delay: Self.delays[index], duration: 0.26, scale: 0.94,
                           anchor: mine ? .bottomTrailing : .bottomLeading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            .padding(.horizontal, SavingsMetrics.inset)
    }
}

/// A round box with its tail at the bottom, at the left for their words and at the right for mine.
struct SavingsBubbleShape: Shape {
    let radius: CGFloat
    let mine: Bool

    func path(in rect: CGRect) -> Path {
        let box = Path(roundedRect: rect, cornerRadius: radius, style: .circular)
        // The tail in its 44 x 40 box, drawn for the right side: 9 outside the bubble, 1 below its bottom.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let across = rect.maxX + 9 - 44 + x
            return CGPoint(x: mine ? across : rect.minX + rect.maxX - across, y: rect.maxY + 1 - 40 + y)
        }
        var tail = Path()
        tail.move(to: point(35, 10))
        tail.addCurve(to: point(44, 38.5), control1: point(35, 24), control2: point(37, 33))
        tail.addCurve(to: point(20, 32), control1: point(35, 40.5), control2: point(26, 38))
        tail.addLine(to: point(8, 18))
        tail.closeSubpath()
        // A union, so the mirrored tail cannot cut a hole where it lies over the box.
        return box.union(tail)
    }
}
