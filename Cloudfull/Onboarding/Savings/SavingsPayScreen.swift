//
//  SavingsPayScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 1: what the person pays Apple in a year, the amount in a white box, over the outline apple.
struct SavingsPayScreen: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let area: CGSize

    static let textSize: CGFloat = 42
    static let appleSize = CGSize(width: 168, height: 185)
    /// Where the amount goes while the sentence is split around it. Not a character of any language.
    static let marker = "\u{E000}"

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        SavingsColumn(height: area.height) {
            SavingsGap(42)
            headline
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, SavingsMetrics.inset)
            SavingsGap(98, stretch: 1)
            AppleOutline()
                .frame(maxWidth: Self.appleSize.width)
                .savingsPicture(height: Self.appleSize.height, minScale: 96 / Self.appleSize.width)
            SavingsGap(127, min: 24)
        }
    }

    private var headline: some View {
        let written = words.payHeadline(Self.marker)
        let sentence = typeSize.isAccessibilitySize ? Self.wrapped(written) : written
        var full = Self.textSize * scale
        if typeSize.isAccessibilitySize {
            // No word or phrase wider than the column, with room for the box around the amount.
            // A line may break before the amount's box.
            full = SavingsText.fitting(written.replacingOccurrences(of: Self.marker, with: " " + offer.yearText),
                                       size: full, width: area.width - 2 * SavingsMetrics.inset - 24)
        }
        return SavingsFitted(size: full, floor: SavingsMetrics.headlineFloor) { size in
            let factor = size / Self.textSize
            Self.text(sentence, amount: offer.yearText, tracking: 0, gap: 10 * factor)
                .font(.system(size: size, weight: .black))
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.leading)
                .textRenderer(SavingsBoxRenderer(factor: factor, trailing: Self.trails(sentence) ? 10 * factor : 0))
                .savingsLines(size, height: 52 * factor)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SavingsText.flow(written).replacingOccurrences(of: Self.marker, with: offer.yearText))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("onboarding_savingsPay_title")
    }

    /// `SavingsText.wrapped` for the sentence around the amount: each side on its own, and a Japanese particle after
    /// the amount stays with it.
    static func wrapped(_ written: String) -> String {
        var parts = SavingsText.flow(written).components(separatedBy: marker).map(SavingsText.joiningPhrases)
        if parts.count > 1, let first = parts[1].first, "をはがの".contains(first) { parts[1] = "\u{2060}" + parts[1] }
        return parts.joined(separator: marker)
    }

    /// True when words follow the amount on its line: the box needs room on that side.
    static func trails(_ sentence: String) -> Bool {
        guard let range = sentence.range(of: marker) else { return false }
        let after = sentence[range.upperBound...]
        return !after.isEmpty && !after.hasPrefix("\n")
    }

    /// The one sentence with the amount as its own run, so that the box can be drawn behind it on whatever line the
    /// language puts it. `gap` is the room the box takes next to words on its line.
    static func text(_ sentence: String, amount: String, tracking: CGFloat, gap: CGFloat) -> Text {
        let parts = sentence.components(separatedBy: marker)
        let before = parts.first ?? sentence
        let after = parts.dropFirst().joined(separator: marker)
        let leads = !before.isEmpty && !before.hasSuffix("\n")

        let head = Text(verbatim: String(before.dropLast(leads ? 1 : 0))).tracking(tracking)
        let joint = Text(verbatim: leads ? String(before.suffix(1)) : "").tracking(tracking + gap)
        let spaced = trails(sentence)
        let value = Text(verbatim: String(amount.dropLast(spaced ? 1 : 0))).tracking(tracking)
            .customAttribute(SavingsBoxAttribute())
        let last = Text(verbatim: spaced ? String(amount.suffix(1)) : "").tracking(tracking + gap)
            .customAttribute(SavingsBoxAttribute())
        let tail = Text(verbatim: after).tracking(tracking)
        return Text("\(head)\(joint)\(value)\(last)\(tail)")
    }
}

struct SavingsBoxAttribute: TextAttribute {}

/// Draws the white box behind the amount's run, then the line.
struct SavingsBoxRenderer: TextRenderer {
    /// The text size over the designed one.
    let factor: CGFloat
    /// The room after the amount that is part of its run and not of the box.
    let trailing: CGFloat

    // No side padding here: SwiftUI adds it to the width the text wraps at, and large text then passes the column.
    var displayPadding: EdgeInsets { EdgeInsets(top: 4 * factor, leading: 0, bottom: 4 * factor, trailing: 0) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var box: CGRect?
            for run in line where run[SavingsBoxAttribute.self] != nil {
                box = box?.union(run.typographicBounds.rect) ?? run.typographicBounds.rect
            }
            if var box {
                box.size.width -= trailing
                // At most 12 to a side, so that large text keeps the box clear of the screen's edge.
                context.fill(RoundedRectangle(cornerRadius: 14 * factor, style: .continuous)
                    .path(in: box.insetBy(dx: -min(10 * factor, 12), dy: 0)), with: .color(.white))
            }
            context.draw(line)
        }
    }
}
