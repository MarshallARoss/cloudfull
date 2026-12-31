//
//  SavingsLayout.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import NaturalLanguage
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
    /// False for an amount: one line at every text size, down to `floor` and never wrapped.
    var wraps = true
    @ViewBuilder let line: (CGFloat) -> Line

    @Environment(\.dynamicTypeSize) private var typeSize

    static func sizes(_ size: CGFloat, floor: CGFloat) -> [CGFloat] {
        Array(stride(from: size, through: size * floor, by: -Swift.max(0.5, size * 0.025)))
    }

    var body: some View {
        let floor = wraps && typeSize.isAccessibilitySize
            ? Swift.max(self.floor, SavingsMetrics.accessibilityFloor) : floor
        ViewThatFits(in: .horizontal) {
            ForEach(Self.sizes(size, floor: floor), id: \.self) { line($0).fixedSize() }
            if wraps {
                line(size * floor).fixedSize(horizontal: false, vertical: true)
            } else {
                line(size * floor).lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
            }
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

    /// The same sentence for drawing at the accessibility sizes: `flow`, and in Japanese and Chinese a word joiner
    /// between the characters of a phrase, so a line never breaks inside one. Never spoken.
    static func wrapped(_ text: String) -> String { joiningPhrases(flow(text)) }

    /// Short Japanese particles and endings, and the Chinese particles that must not start a line.
    private static let attaching: Set<String> = ["の", "は", "が", "を", "に", "で", "と", "も", "へ", "や", "か", "ね",
                                                 "よ", "ば", "て", "た", "だ", "い", "ます", "です", "だけ", "から",
                                                 "まで", "たち", "られ", "れ", "まま", "し", "そう", "的", "了", "吗", "嗎"]
    private static let numerals: Set<Character> = Set("0123456789一二三四五六七八九十")

    static func joiningPhrases(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isUnspaced) else { return text }
        // Where a line may break: before a word, unless it belongs to the word before it.
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var breaks: Set<String.Index> = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            guard range.lowerBound > text.startIndex else { return true }
            let before = text[text.index(before: range.lowerBound)]
            let counts = numerals.contains(before) && text[range].count == 1
            if !attaching.contains(String(text[range])), !before.isCurrencySymbol, !counts {
                breaks.insert(range.lowerBound)
            }
            return true
        }
        var joined = ""
        var previous: Character?
        for index in text.indices {
            let character = text[index]
            if let previous, !breaks.contains(index), !previous.isWhitespace, !character.isWhitespace,
               (previous.unicodeScalars.contains(where: isUnspaced) || character.unicodeScalars.contains(where: isUnspaced)) {
                joined.append("\u{2060}")
            }
            joined.append(character)
            previous = character
        }
        return joined
    }

    /// The parts of `text` that a line cannot break inside: words, and in Japanese and Chinese phrases.
    static func phrases(_ text: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        var joined = false
        for scalar in joiningPhrases(text).unicodeScalars {
            if scalar == "\u{2060}" { joined = true; continue }
            let space = scalar == " " || scalar == "\n"
            let free = !joined && current.last.map { isUnspaced($0) || isUnspaced(scalar) } == true
            if space || free, !current.isEmpty {
                parts.append(String(current))
                current = String.UnicodeScalarView()
            }
            if !space { current.append(scalar) }
            joined = false
        }
        if !current.isEmpty { parts.append(String(current)) }
        return parts
    }

    /// The size to give `SavingsFitted` at the accessibility sizes: `size`, or less, so that its smallest step (which
    /// wraps) still holds the longest part of `text` on one line of `width`. No word or phrase then breaks in two.
    static func fitting(_ text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        let parts = phrases(flow(text))
        func widest(_ size: CGFloat) -> CGFloat {
            let font = UIFont.systemFont(ofSize: size, weight: .black)
            return parts.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        }
        let wide = widest(size)
        let floor = SavingsMetrics.accessibilityFloor
        guard wide * floor > width else { return size }
        // The system font spaces small sizes wider, so the first guess may still be too big.
        var fitted = (size * width / wide).rounded(.down)
        while fitted > 12, widest(fitted) > width { fitted -= 1 }
        return Swift.min(size, fitted / floor)
    }

    /// Kana, Han and full-width punctuation. Not Hangul: Korean puts spaces between words.
    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        (0x3000...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value)
            || (0xFF00...0xFF60).contains(scalar.value)
    }
}

// MARK: - The frame of a savings screen

/// The screen under the status bar: the content gets the whole space above the button and scrolls only when it does not
/// fit. The button sits where every onboarding button sits, and nothing goes under it: a clear strip stays above it,
/// and content that scrolls fades out before that strip.
struct SavingsScaffold<Content: View>: View {
    let screen: OnboardingScreen
    let buttonTitle: String
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void
    /// The content for a visible area of the given size. The proxy scrolls that content.
    @ViewBuilder let content: (CGSize, ScrollViewProxy) -> Content

    /// The clear space between the scrolling content and the button.
    static var clearStrip: CGFloat { 14 }
    /// The height over which scrolling content fades out, above the clear strip.
    static var fadeHeight: CGFloat { 22 }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView {
                        content(CGSize(width: Swift.min(geo.size.width, SavingsMetrics.maxWidth), height: geo.size.height),
                                proxy)
                            .frame(maxWidth: SavingsMetrics.maxWidth)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // The soft edge would blur a cloud that starts near the status bar; large text scrolls and keeps it.
                    .scrollEdgeEffectHidden(!typeSize.isAccessibilitySize, for: .top)
                    // Every column ends in a gap at least this high, so a page that fits loses nothing to the fade.
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: Self.fadeHeight)
                        }
                        // Scrolled content still shows under the status bar.
                        .padding(.top, -200)
                    }
                }
            }
            .padding(.bottom, Self.clearStrip)
            Button { onButton(.continue) } label: {
                Text(typeSize.isAccessibilitySize ? SavingsText.wrapped(buttonTitle) : buttonTitle)
                    .accessibilityLabel(buttonTitle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    // A title on two lines has the same air as one line.
                    .padding(.vertical, 13)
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
