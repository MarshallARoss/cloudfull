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
    /// The amount's color: the picture test gives it another one, to tell its digits from the lines around it.
    var amountColor = OnboardingStyle.navy

    static let cloudWidth: CGFloat = 172

    /// The amount's size: bigger for a short amount ("$84").
    static func amountSize(_ amount: String) -> CGFloat { amount.count < 4 ? 132 : 116 }
    /// The drawing's line box of the amount, the same for both designed sizes. Shorter than the font's own.
    static let amountBox: CGFloat = 120
    /// The height of the digits and the currency sign, over the font size.
    static let amountInk: CGFloat = 0.9
    /// The least space above and below the digits of an amount that shrank.
    static let amountClear: CGFloat = 6

    /// Above and below the amount drawn at `size`, where `full` is its size before any shrink: the line box is the
    /// drawing's, and it gets smaller only with the text, never so small that the digits meet the lines around them.
    static func amountPadding(size: CGFloat, full: CGFloat, designed: CGFloat) -> CGFloat {
        var box = amountBox * size / designed
        if size < full - 0.5 { box = max(box, size * amountInk + 2 * amountClear) }
        return (box - size * SavingsMetrics.systemLine) / 2
    }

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
            SavingsGap(280, min: 24, stretch: 2.9)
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
            Text(typeSize.isAccessibilitySize ? SavingsText.wrapped(text) : text)
                .font(.system(size: size, weight: .black))
                .tracking(size * 0.01)
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .savingsLines(size, height: size * 36 / 29)
        }
    }

    private var amount: some View {
        let designed = Self.amountSize(offer.savingText)
        let full = designed * scale
        // Font, tracking and line box all come from the size that is really drawn.
        return SavingsFitted(size: full, floor: SavingsMetrics.amountFloor, wraps: false) { size in
            Text(offer.savingText)
                .font(.system(size: size, weight: .black))
                .tracking(-size * 0.031)
                .foregroundStyle(amountColor)
                .padding(.vertical, Self.amountPadding(size: size, full: full, designed: designed))
        }
    }
}

/// The smiling cloud at the width it is offered, up to `width`. When it gets smaller it keeps to `alignment`.
struct SavingsCloud: View {
    let width: CGFloat
    var alignment: Alignment = .center

    static func height(_ width: CGFloat) -> CGFloat { width * 1039 / 1603 }

    var body: some View {
        Image("OnboardingMascot")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: width, alignment: alignment)
            .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 6)
            .accessibilityHidden(true)
    }
}
