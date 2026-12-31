//
//  SavingsLayout.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Sizes shared by the savings screens and their tests. Designed for 402 x 874.
enum SavingsMetrics {
    static let inset = OnboardingStyle.columnInset
    static let maxWidth = OnboardingStyle.maxColumnWidth
    /// The line height of the system font, as a part of its size.
    static let systemLine: CGFloat = 1.193
    /// Lowest scale of a text before it wraps.
    static let textFloor: CGFloat = 0.7
    /// The floor of screen 1's headline, whose amount must stay on one line.
    static let headlineFloor: CGFloat = 0.5
    static let amountFloor: CGFloat = 0.25
    static let chatPriceFloor: CGFloat = 0.4
    static let pileFloor: CGFloat = 0.5
    /// From the accessibility text sizes a text wraps sooner than it shrinks: it must stay large.
    static let accessibilityFloor: CGFloat = 0.8
}

extension EnvironmentValues {
    /// False draws every savings screen in its final state at once (the picture tests).
    @Entry var savingsMotion: Bool = true
}

// MARK: - The column

/// What one child of `SavingsColumn` is.
enum SavingsSlot: Equatable {
    /// Text and cards: they keep their size.
    case content
    /// Space: `ideal` on the designed phone, never under `min`. Extra height goes to the gaps with a `stretch`.
    case gap(ideal: CGFloat, min: CGFloat, stretch: CGFloat)
    /// A picture: it gets smaller after the gaps did, down to `minScale` of its ideal height.
    case picture(minScale: CGFloat)
}

private struct SavingsSlotKey: LayoutValueKey {
    static let defaultValue = SavingsSlot.content
}

extension View {
    func savingsSlot(_ slot: SavingsSlot) -> some View { layoutValue(key: SavingsSlotKey.self, value: slot) }

    /// A picture of the column: `height` on the designed phone.
    func savingsPicture(height: CGFloat, minScale: CGFloat) -> some View {
        frame(idealHeight: height, maxHeight: height).savingsSlot(.picture(minScale: minScale))
    }

    /// The line box of the drawing: `height` for each line of a font of `size`.
    func savingsLines(_ size: CGFloat, height: CGFloat) -> some View {
        let extra = height - size * SavingsMetrics.systemLine
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }

    /// Appears once, when `shown` turns true: fades in, and may grow from `anchor` or fall from above.
    func savingsAppear(_ shown: Bool, delay: Double, duration: Double, scale: CGFloat = 1, anchor: UnitPoint = .center,
                       rise: CGFloat = 0) -> some View {
        opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : scale, anchor: anchor)
            .offset(y: shown ? 0 : rise)
            .animation(.easeOut(duration: duration).delay(delay), value: shown)
    }
}

struct SavingsGap: View {
    let ideal: CGFloat
    var min: CGFloat = 12
    var stretch: CGFloat = 0

    init(_ ideal: CGFloat, min: CGFloat = 12, stretch: CGFloat = 0) {
        self.ideal = ideal
        self.min = min
        self.stretch = stretch
    }

    var body: some View {
        Color.clear.savingsSlot(.gap(ideal: ideal, min: Swift.min(min, ideal), stretch: stretch))
    }
}

/// A column that fills `height`. Too little room: the gaps shrink first (to their minimum), then the pictures, and then
/// the column is taller than `height`, so the page scrolls. More room: the gaps with a `stretch` share it.
struct SavingsColumn: Layout {
    let height: CGFloat

    /// The height of each child, pure for the tests. `content` children pass their measured height as `ideal`.
    static func heights(_ items: [(slot: SavingsSlot, ideal: CGFloat)], in height: CGFloat) -> [CGFloat] {
        var heights = items.map { item -> CGFloat in
            if case .gap(let ideal, _, _) = item.slot { return ideal }
            return item.ideal
        }
        let total = heights.reduce(0, +)
        if total <= height {
            let weights = items.map { item -> CGFloat in
                if case .gap(_, _, let stretch) = item.slot { return stretch }
                return 0
            }
            let sum = weights.reduce(0, +)
            if sum > 0 {
                for i in heights.indices { heights[i] += (height - total) * weights[i] / sum }
            }
            return heights
        }
        var deficit = total - height
        // First the gaps, then the pictures, each in proportion to what it can give.
        for pictures in [false, true] {
            let slack = items.indices.map { i -> CGFloat in
                switch items[i].slot {
                case .gap(let ideal, let min, _): return pictures ? 0 : ideal - min
                case .picture(let minScale): return pictures ? items[i].ideal * (1 - minScale) : 0
                case .content: return 0
                }
            }
            let sum = slack.reduce(0, +)
            guard sum > 0, deficit > 0 else { continue }
            let share = Swift.min(1, deficit / sum)
            for i in heights.indices { heights[i] -= slack[i] * share }
            deficit -= sum * share
        }
        return heights
    }

    private func resolved(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let items = subviews.map { subview -> (slot: SavingsSlot, ideal: CGFloat) in
            let slot = subview[SavingsSlotKey.self]
            if case .gap = slot { return (slot, 0) }
            return (slot, subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
        return Self.heights(items, in: height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? SavingsMetrics.maxWidth
        return CGSize(width: width, height: resolved(width: width, subviews: subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, resolved(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top,
                          proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

// MARK: - Text that never cuts

/// A block of lines that never breaks a word and never cuts one: the largest size, from `size` down to `floor` times
/// it, at which no line has to wrap. Under the floor the lines wrap.
struct SavingsFitted<Line: View>: View {
    let size: CGFloat
    var floor: CGFloat = SavingsMetrics.textFloor
    @ViewBuilder let line: (CGFloat) -> Line

    @Environment(\.dynamicTypeSize) private var typeSize

    static func sizes(_ size: CGFloat, floor: CGFloat) -> [CGFloat] {
        Array(stride(from: size, through: size * floor, by: -Swift.max(0.5, size * 0.025)))
    }

    var body: some View {
        let floor = typeSize.isAccessibilitySize ? Swift.max(self.floor, SavingsMetrics.accessibilityFloor) : floor
        ViewThatFits(in: .horizontal) {
            ForEach(Self.sizes(size, floor: floor), id: \.self) { line($0).fixedSize() }
            line(size * floor).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The forced line breaks are made for the designed size. Large text flows as one sentence: a space takes a break's
/// place, or nothing between two Japanese or Chinese characters.
enum SavingsText {
    static func flow(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        return lines.dropFirst().reduce(lines[0]) { joined, line in
            let unspaced = joined.unicodeScalars.last.map(isUnspaced) == true
                && line.unicodeScalars.first.map(isUnspaced) == true
            return joined + (unspaced ? "" : " ") + line
        }
    }

    /// Kana, Han and full-width punctuation. Not Hangul: Korean puts spaces between words.
    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        (0x3000...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value)
            || (0xFF00...0xFF60).contains(scalar.value)
    }
}

// MARK: - The frame of a savings screen

/// The screen under the status bar: the content gets the whole space above the button and scrolls only when it does not
/// fit. The button sits where every onboarding button sits, and nothing goes under it.
struct SavingsScaffold<Content: View>: View {
    let screen: OnboardingScreen
    let buttonTitle: String
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void
    /// The content for a visible area of the given size.
    @ViewBuilder let content: (CGSize) -> Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView {
                    content(CGSize(width: Swift.min(geo.size.width, SavingsMetrics.maxWidth), height: geo.size.height))
                        .frame(maxWidth: SavingsMetrics.maxWidth)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                // The soft edge would blur a cloud that starts near the status bar; large text scrolls and keeps it.
                .scrollEdgeEffectHidden(!typeSize.isAccessibilitySize, for: .top)
            }
            Button { onButton(.continue) } label: {
                Text(buttonTitle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("onboarding_\(screen.rawValue)_button")
            .disabled(isBusy)
            .padding(.horizontal, SavingsMetrics.inset)
            .frame(maxWidth: SavingsMetrics.maxWidth)
            .padding(.bottom, 16)
        }
    }
}
