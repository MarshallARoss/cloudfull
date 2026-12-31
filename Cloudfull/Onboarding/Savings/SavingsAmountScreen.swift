//
//  SavingsAmountScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 3 (pile only): the yearly saving, very big, under the smiling cloud.
struct SavingsAmountScreen: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let area: CGSize

    static let cloudWidth: CGFloat = 172

    /// The amount's size: bigger for a short amount ("$84").
    static func amountSize(_ amount: String) -> CGFloat { amount.count < 4 ? 132 : 116 }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        SavingsColumn(height: area.height) {
            SavingsGap(96, stretch: 1)
            // Large text: the picture goes under the words.
            if !typeSize.isAccessibilitySize {
                cloud
                SavingsGap(33)
            }
            sentence
            if typeSize.isAccessibilitySize {
                SavingsGap(33)
                cloud
            }
            SavingsGap(280, stretch: 2.9)
        }
    }

    private var cloud: some View {
        SavingsCloud(width: Self.cloudWidth)
            .savingsPicture(height: SavingsCloud.height(Self.cloudWidth), minScale: 0.6)
    }

    private var sentence: some View {
        VStack(spacing: 0) {
            line(words.thatsSaving)
            amount
            line(words.everyYear)
        }
        .padding(.horizontal, SavingsMetrics.inset)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.savingSpoken(offer.savingText))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("onboarding_savingsAmount_title")
    }

    private func line(_ text: String) -> some View {
        SavingsFitted(size: 29 * scale) { size in
            Text(text)
                .font(.system(size: size, weight: .black))
                .tracking(-size * 0.021)
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .savingsLines(size, height: size * 36 / 29)
        }
    }

    private var amount: some View {
        let size = Self.amountSize(offer.savingText) * scale
        return Text(offer.savingText)
            .font(.system(size: size, weight: .black))
            .tracking(-size * 0.045)
            .foregroundStyle(OnboardingStyle.navy)
            .lineLimit(1)
            .minimumScaleFactor(SavingsMetrics.amountFloor)
            .fixedSize(horizontal: false, vertical: true)
            // The line box of the drawing (120 for 132) is shorter than the font's own.
            .padding(.vertical, size * (120.0 / 132 - SavingsMetrics.systemLine) / 2)
    }
}

/// The smiling cloud at the width it is offered, up to `width`.
struct SavingsCloud: View {
    let width: CGFloat

    static func height(_ width: CGFloat) -> CGFloat { width * 1039 / 1603 }

    var body: some View {
        Image("OnboardingMascot")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: width)
            .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 6)
            .accessibilityHidden(true)
    }
}
