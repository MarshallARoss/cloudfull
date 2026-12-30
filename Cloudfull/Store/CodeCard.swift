//
//  CodeCard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// The two small cards of the price screen (pictures 1, 4, 6, 15, 19): "Questions about Cloudfull or pricing?"
/// with "Message me" on the left, and the friend's month on the right. With the friend feature off the screen
/// keeps its one card (`PaywallView.messageCard`).
struct PaywallCodeCards: View {
    /// What the price screen shows now: which words the right card has.
    let state: ReferralPriceState
    var onEnterCode: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CodeCardsLayout(texts: Self.texts(for: state), typeSize: typeSize) {
            PaywallSmallCard(question: ReferralCopy.Price.questionsCard) {
                Link(destination: PaywallView.supportURL) {
                    PaywallCardRow(symbol: "envelope.fill", title: ReferralCopy.Price.messageMe)
                }
                .accessibilityIdentifier("paywall_support")
            }
            rightCard
        }
    }

    @ViewBuilder private var rightCard: some View {
        switch state {
        case .normal:
            PaywallSmallCard(question: ReferralCopy.Price.codeCard) {
                Button(action: onEnterCode) {
                    PaywallCardRow(symbol: "link", title: ReferralCopy.Price.enterCode)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("paywall_enter_code")
            }
        case .codeAdded:
            PaywallSmallCard(question: ReferralCopy.Price.codeReadyCard) {
                PaywallCardRow(symbol: "checkmark.circle.fill", title: ReferralCopy.Price.codeAdded)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("paywall_code_added")
            }
        case let .friendPaid(friends, months):
            PaywallSmallCard(question: ReferralCopy.Price.friendPaidCard(friends: friends, months: months)) {
                PaywallCardRow(symbol: "checkmark.circle.fill", title: ReferralCopy.Price.addedCheck(months: months))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("paywall_month_added")
            }
        }
    }

    /// The lines that must fit half the column: the two question lines and the row of each card.
    static func texts(for state: ReferralPriceState) -> CodeCardsFit.Texts {
        let left = (ReferralCopy.Price.questionsCard, ReferralCopy.Price.messageMe)
        let right: (String, String)
        switch state {
        case .normal: right = (ReferralCopy.Price.codeCard, ReferralCopy.Price.enterCode)
        case .codeAdded: right = (ReferralCopy.Price.codeReadyCard, ReferralCopy.Price.codeAdded)
        case let .friendPaid(friends, months):
            right = (ReferralCopy.Price.friendPaidCard(friends: friends, months: months),
                     ReferralCopy.Price.addedCheck(months: months))
        }
        return CodeCardsFit.Texts(
            lines: [left.0, right.0].flatMap { $0.components(separatedBy: "\n") },
            rows: [left.1, right.1])
    }
}

/// The rule for side by side or stacked, pure for the layout tests. The cards stack at the accessibility text
/// sizes, and when a line or a row would not fit half the column at 88 percent of its size.
enum CodeCardsFit {
    static let spacing: CGFloat = 10
    /// The same room left and right of the words.
    static let leading: CGFloat = 12
    static let trailing: CGFloat = 12
    /// With 88 percent the two cards stay side by side at 375 points in every language that did before.
    static let minimumScale: CGFloat = 0.88
    /// The icon of a row and the gap after it, at the default text size. The icon does not shrink.
    static let iconAndGap: CGFloat = 30
    /// The room that stays free: SwiftUI's own width of a text can be a little over UIKit's.
    static let slack: CGFloat = 1.5

    struct Texts: Equatable {
        var lines: [String]
        var rows: [String]
    }

    /// The text width of one card when the two stand side by side in `column`.
    static func textWidth(column: CGFloat) -> CGFloat {
        (column - spacing) / 2 - leading - trailing
    }

    static func stacks(_ texts: Texts, column: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        if typeSize.isAccessibilitySize { return true }
        return needed(texts, typeSize: typeSize) > textWidth(column: column)
    }

    /// The width that the longest line or row needs at 88 percent of its text size.
    static func needed(_ texts: Texts, typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let question = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let callout = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: traits)
        let row = UIFont.systemFont(ofSize: callout.pointSize, weight: .semibold)
        let scale = callout.pointSize / 16
        func width(_ text: String, _ font: UIFont) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: font]).width)
        }
        let lines = texts.lines.map { width($0, question) * minimumScale }
        let rows = texts.rows.map { width($0, row) * minimumScale + iconAndGap * scale }
        return ((lines + rows).max() ?? 0) + slack
    }
}

/// Side by side with equal height, or one above the other.
struct CodeCardsLayout: Layout {
    let texts: CodeCardsFit.Texts
    let typeSize: DynamicTypeSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 378, height: 0)).width
        if CodeCardsFit.stacks(texts, column: width, typeSize: typeSize) {
            let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
            return CGSize(width: width, height: heights.reduce(0, +) + CodeCardsFit.spacing * CGFloat(max(0, subviews.count - 1)))
        }
        return CGSize(width: width, height: sideHeight(width: width, subviews: subviews))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if CodeCardsFit.stacks(texts, column: bounds.width, typeSize: typeSize) {
            var y = bounds.minY
            for view in subviews {
                let height = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
                view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
                y += height + CodeCardsFit.spacing
            }
            return
        }
        let width = (bounds.width - CodeCardsFit.spacing) / 2
        let height = sideHeight(width: bounds.width, subviews: subviews)
        var x = bounds.minX
        for view in subviews {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: height))
            x += width + CodeCardsFit.spacing
        }
    }

    private func sideHeight(width: CGFloat, subviews: Subviews) -> CGFloat {
        let half = (width - CodeCardsFit.spacing) / 2
        return subviews.map { $0.sizeThatFits(ProposedViewSize(width: half, height: nil)).height }.max() ?? 0
    }
}

/// One small card: two lines of text and one row under them.
struct PaywallSmallCard<Row: View>: View {
    /// The words with their forced line break.
    let question: String
    @ViewBuilder let row: Row

    @Environment(\.dynamicTypeSize) private var typeSize

    static var radius: CGFloat { 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if typeSize.isAccessibilitySize {
                    BalancedText(text: PaywallCardText.joined(question), alignment: .leading)
                } else {
                    // One text with the forced lines: when one line is long, both get smaller together.
                    Text(question)
                        .lineSpacing(2)
                        .lineLimit(question.components(separatedBy: "\n").count)
                        .minimumScaleFactor(CodeCardsFit.minimumScale)
                        .accessibilityLabel(PaywallCardText.joined(question))
                }
            }
            .font(.subheadline)
            .foregroundStyle(OnboardingStyle.body)
            .fixedSize(horizontal: false, vertical: true)

            row
        }
        .padding(EdgeInsets(top: 15, leading: CodeCardsFit.leading, bottom: 17, trailing: CodeCardsFit.trailing))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Color.white.opacity(0.6)))
    }
}

/// The row under a card's text: an icon and a few words.
struct PaywallCardRow: View {
    let symbol: String
    let title: String

    @Environment(\.dynamicTypeSize) private var typeSize
    /// The check mark is 20 pt in the pictures.
    @ScaledMetric(relativeTo: .callout) private var checkSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if symbol == "checkmark.circle.fill" {
                    Image(systemName: symbol).resizable().scaledToFit().frame(width: checkSize, height: checkSize)
                } else {
                    Image(systemName: symbol)
                }
            }
            .accessibilityHidden(true)
            Group {
                if typeSize.isAccessibilitySize {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(title).lineLimit(1).minimumScaleFactor(CodeCardsFit.minimumScale)
                }
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(OnboardingStyle.navy)
        .contentShape(Rectangle().inset(by: -11))   // a 44 pt tap target, no layout change
    }
}

/// Text helpers of the cards.
enum PaywallCardText {
    /// The forced lines as one sentence. Chinese and Japanese join with no space.
    static func joined(_ forced: String) -> String {
        let lines = forced.components(separatedBy: "\n")
        return lines.dropFirst().reduce(lines.first ?? "") { sentence, line in
            let tight = isWide(sentence.last) && isWide(line.first)
            return sentence + (tight ? "" : " ") + line
        }
    }

    /// Kana, Han and full-width punctuation. Korean writes spaces, so Hangul is not here.
    private static func isWide(_ character: Character?) -> Bool {
        guard let scalar = character?.unicodeScalars.first else { return false }
        return (0x3000...0x30FF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
            || (0xFF00...0xFFEF).contains(scalar.value)
    }
}
