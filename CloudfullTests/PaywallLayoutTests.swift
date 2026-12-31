//
//  PaywallLayoutTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import UIKit
@testable import Cloudfull

/// The paywall keeps today's line counts in the onboarding look, proved by
/// measuring each text with SwiftUI's own sizing at the default text size.
@Suite("PaywallLayoutTests", .serialized)
@MainActor
struct PaywallLayoutTests {

    private let column: CGFloat = 402 - 2 * PaywallMetrics.sideInset

    private func size<V: View>(_ view: V, width: CGFloat?) -> CGSize {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .large))
        return host.sizeThatFits(in: CGSize(width: width ?? 10_000, height: .greatestFiniteMagnitude))
    }

    private func lineHeight(_ font: Font) -> CGFloat {
        size(Text("Ag").font(font), width: nil).height
    }

    @Test("Body: each of the two forced lines fits the column, so it is two lines")
    func bodyTwoLines() {
        let lines = PaywallMetrics.bodyBreaks.components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines.joined(separator: " ") == PaywallCopy.body)
        for line in lines {
            let s = size(Text(line).font(.body.leading(.tight)).fixedSize(), width: nil)
            #expect(s.width <= column)
        }
        let whole = size(SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks)
            .frame(width: column), width: column)
        #expect(whole.height < lineHeight(.body) * 3)
    }

    @Test("Message sentence fits on one line inside the card padding")
    func messageOneLine() {
        let s = size(Text(PaywallCopy.support).font(PaywallMetrics.messageFont).fixedSize(), width: nil)
        #expect(s.width <= column - 2 * PaywallMetrics.cardPadding)
    }

    @Test("The four links fit on one row")
    func linksOneRow() {
        let labels = [PaywallCopy.settingsRowRestore, PaywallCopy.termsLinkLabel,
                      PaywallCopy.privacyLinkLabel, PaywallCopy.supportPageLinkLabel]
        let widths = labels.map { size(Text($0).font(PaywallMetrics.linkFont).fixedSize(), width: nil).width }
        let total = widths.reduce(0, +) + PaywallMetrics.linkSpacing * CGFloat(labels.count - 1)
        #expect(total <= column)
    }

    @Test("Title fits on one line")
    func titleOneLine() {
        let s = size(Text(PaywallCopy.title).font(.system(size: 32, weight: .black)).tracking(-0.8).fixedSize(), width: nil)
        #expect(s.width <= column)
    }

    // MARK: - Narrow screen (375 pt)

    private let narrowColumn: CGFloat = 375 - 2 * PaywallMetrics.sideInset

    @Test("The broken texts, with the newlines taken out, equal the copy")
    func brokenTextsEqualCopy() {
        #expect(PaywallMetrics.bodyBreaks.replacingOccurrences(of: "\n", with: " ") == PaywallCopy.body)
        #expect(PaywallMetrics.bodyNarrowBreaks.replacingOccurrences(of: "\n", with: " ") == PaywallCopy.body)
        #expect(PaywallMetrics.supportBreaks.replacingOccurrences(of: "\n", with: " ") == PaywallCopy.support)
    }

    @Test("375 pt: the support sentence is not cut and takes two lines")
    func supportTwoLinesNarrow() {
        let width = narrowColumn - 2 * PaywallMetrics.cardPadding
        let s = size(PaywallSupportText().frame(width: width), width: width)
        let one = lineHeight(PaywallMetrics.messageFont)
        #expect(s.height > one * 1.5)
        #expect(s.height < one * 2.5)
        for line in PaywallMetrics.supportBreaks.components(separatedBy: "\n") {
            #expect(line.split(separator: " ").count > 2)
            let w = size(Text(line).font(PaywallMetrics.messageFont).fixedSize(), width: nil).width
            #expect(w <= width)
        }
    }

    @Test("402 pt: the support sentence stays on one line")
    func supportOneLineWide() {
        let width = column - 2 * PaywallMetrics.cardPadding
        let s = size(PaywallSupportText().frame(width: width), width: width)
        #expect(s.height < lineHeight(PaywallMetrics.messageFont) * 1.5)
    }

    @Test("375 pt: the body takes three lines and the last line has more than two words")
    func bodyThreeLinesNarrow() {
        let lines = PaywallMetrics.bodyNarrowBreaks.components(separatedBy: "\n")
        #expect(lines.count == 3)
        #expect((lines.last ?? "").split(separator: " ").count > 2)
        let whole = size(SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks,
                                     narrowBreaks: PaywallMetrics.bodyNarrowBreaks)
            .frame(width: narrowColumn), width: narrowColumn)
        let one = lineHeight(.body.leading(.tight))
        #expect(whole.height > one * 2.5)
        #expect(whole.height < one * 3.5)
    }

    // MARK: - 1.3.3 hard paywall layout (402 x 874 and 375 pt, no orphan words)

    @Test("The new body is two lines at 402 pt, each line has more than 2 words")
    func newBodyTwoLinesNoOrphan() {
        let lines = PaywallMetrics.bodyBreaks.components(separatedBy: "\n")
        #expect(lines.count == 2)
        for line in lines { #expect(line.split(separator: " ").count > 2) }
        let whole = size(SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks,
                                     narrowBreaks: PaywallMetrics.bodyNarrowBreaks).frame(width: column), width: column)
        #expect(whole.height > lineHeight(.body.leading(.tight)) * 1.5)
        #expect(whole.height < lineHeight(.body.leading(.tight)) * 2.5)
    }

    @Test("The caption: broken versions equal the copy and no line holds 1 or 2 words")
    func captionBreaksEqualCopy() {
        for broken in [PaywallMetrics.captionBreaks, PaywallMetrics.captionNarrowBreaks] {
            #expect(broken.replacingOccurrences(of: "\n", with: " ") == PaywallCopy.monthlyCaption)
            for line in broken.components(separatedBy: "\n") { #expect(line.split(separator: " ").count > 2) }
        }
    }

    @Test("402 pt: the caption takes two lines, and the two lines are even (the second is at least 60% of the first)")
    func captionTwoLinesWide() {
        let width = column - 2 * PaywallMetrics.cardPadding
        let s = size(PaywallCaptionText().frame(width: width), width: width)
        let one = lineHeight(.caption2)
        #expect(s.height > one * 1.5)
        #expect(s.height < one * 2.5)
        let lines = PaywallMetrics.captionBreaks.components(separatedBy: "\n")
        let w = lines.map { size(Text($0).font(.caption2).fixedSize(), width: nil).width }
        #expect(w.allSatisfy { $0 <= width }, "widths \(w) of \(width)")
        #expect(w[1] >= w[0] * 0.6)
    }

    @Test("375 pt: the caption takes three lines, none cut")
    func captionThreeLinesNarrow() {
        let width = narrowColumn - 2 * PaywallMetrics.cardPadding
        let s = size(PaywallCaptionText().frame(width: width), width: width)
        let one = lineHeight(.caption2)
        #expect(s.height > one * 2.5)
        #expect(s.height < one * 3.5)
        for line in PaywallMetrics.captionNarrowBreaks.components(separatedBy: "\n") {
            #expect(size(Text(line).font(.caption2).fixedSize(), width: nil).width <= width)
        }
    }

    @Test("The hard title fits one line at 402 and 375 pt, and stays one line at a large text size")
    func hardTitleOneLine() {
        let natural = size(Text(PaywallCopy.hardTitle).font(.system(size: 32, weight: .black)).tracking(-0.8).fixedSize(), width: nil)
        #expect(natural.width <= narrowColumn)
        let big = UIHostingController(rootView: Text(PaywallCopy.hardTitle)
            .font(.system(size: 52, weight: .black)).tracking(-0.8)
            .lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
            .frame(width: narrowColumn))
        let h = big.sizeThatFits(in: CGSize(width: narrowColumn, height: .greatestFiniteMagnitude)).height
        #expect(h < 52 * 1.5)
    }

    @Test("The price line is ONE line at 402 and 375 pt (it scales down, never wraps) with a 7-day trial")
    func priceLineOneLine() {
        func bigText(_ s: String) -> Text { Text(s).font(.system(size: 32, weight: .bold)).monospacedDigit() }
        func smallText(_ s: String, _ w: Font.Weight) -> Text { Text(s).font(.subheadline.weight(w)) }
        for width in [column - 2 * PaywallMetrics.cardPadding, narrowColumn - 2 * PaywallMetrics.cardPadding] {
            let line = Text("\(bigText("7 days free"))\(smallText(" then ", .semibold))\(bigText("$2.99"))\(smallText("/month", .medium))")
            let view = line.lineLimit(1).minimumScaleFactor(0.5).frame(width: width)
            let h = size(view, width: width).height
            #expect(h < 32 * 1.6, "price line wrapped at \(width) pt: height \(h)")
        }
    }

    @Test("The new prices fit: \"7 days free then $1 / month\" stays one line at 402 and 375 pt; \"Lifetime: $10 one payment. Buy now\" fits one line at 375 pt")
    func newPricesFit() {
        func bigText(_ s: String) -> Text { Text(s).font(.system(size: 32, weight: .bold)).monospacedDigit() }
        func smallText(_ s: String, _ w: Font.Weight) -> Text { Text(s).font(.subheadline.weight(w)) }
        for width in [column - 2 * PaywallMetrics.cardPadding, narrowColumn - 2 * PaywallMetrics.cardPadding] {
            let line = Text("\(bigText("7 days free"))\(smallText(" then ", .semibold))\(bigText("$1"))\(smallText(" / month", .medium))")
            let h = size(line.lineLimit(1).minimumScaleFactor(0.5).frame(width: width), width: width).height
            #expect(h < 32 * 1.6, "price line wrapped at \(width) pt: height \(h)")
        }
        let lifetime = Text(String(format: PaywallCopy.lifetimeLine, "$10").trimmingCharacters(in: .whitespaces) + "\u{00A0}" + PaywallCopy.lifetimeBuyNow)
            .font(.subheadline)
        let h = size(lifetime.frame(width: narrowColumn), width: narrowColumn).height
        #expect(h < lineHeight(.subheadline) * 1.5, "the lifetime line wrapped at 375 pt")
    }

    // MARK: - The saving band (1.3.12)

    @Test("The saving band is one line at 402 pt and at most two lines at 375 pt, in USD, JPY, BRL and EUR")
    func savingBandFits() {
        let oneLine = lineHeight(.headline)
        for amount in ["$24", "$120", "\u{FFE5}3,600", "R$\u{00A0}132", "24\u{00A0}\u{20AC}"] {
            // The band spans the whole card: the column's width.
            let wide = size(PaywallSavingBand(amount: amount).frame(width: column), width: column)
            #expect(wide.height < oneLine + 28 + 8, "\(amount) at 402 pt: height \(wide.height)")
            let narrow = size(PaywallSavingBand(amount: amount).frame(width: narrowColumn), width: narrowColumn)
            #expect(narrow.height < oneLine * 2 + 28 + 8, "\(amount) at 375 pt: height \(narrow.height)")
        }
    }

    @Test("The band sentence has the amount in it, in a heavier weight than the rest")
    func savingBandSentence() {
        let text = PaywallSavingBand.sentence("$24")
        #expect(String(text.characters).contains("$24"))
        #expect(!String(text.characters).contains("**"))
        let fonts = text.runs.compactMap { $0.font }
        #expect(fonts.count == 1)
    }
}
