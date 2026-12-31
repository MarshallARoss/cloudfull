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

    @Test("375 pt: the body is two lines; the three-line form is for a narrower screen, its last line has more than two words")
    func bodyNarrow() {
        let lines = PaywallMetrics.bodyNarrowBreaks.components(separatedBy: "\n")
        #expect(lines.count == 3)
        #expect((lines.last ?? "").split(separator: " ").count > 2)
        let one = lineHeight(.body.leading(.tight))
        func height(_ width: CGFloat) -> CGFloat {
            size(SkyBodyText(text: PaywallCopy.body, forcedBreaks: PaywallMetrics.bodyBreaks,
                             narrowBreaks: PaywallMetrics.bodyNarrowBreaks).frame(width: width), width: width).height
        }
        #expect(height(narrowColumn) > one * 1.5 && height(narrowColumn) < one * 2.5)
        let smallest = 320 - 2 * PaywallMetrics.sideInset
        #expect(height(smallest) > one * 2.5 && height(smallest) < one * 3.5)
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

    @Test("The caption: the broken version equals the copy and no line holds 1 or 2 words")
    func captionBreaksEqualCopy() {
        let broken = PaywallMetrics.captionBreaks
        #expect(broken.replacingOccurrences(of: "\n", with: " ") == PaywallCopy.onceCaption)
        for line in broken.components(separatedBy: "\n") { #expect(line.split(separator: " ").count > 2) }
    }

    @Test("402 and 375 pt: the caption takes two lines, none cut")
    func captionTwoLines() {
        for width in [column - 2 * PaywallMetrics.cardPadding, narrowColumn - 2 * PaywallMetrics.cardPadding] {
            let s = size(PaywallCaptionText().frame(width: width), width: width)
            let one = lineHeight(.caption2)
            #expect(s.height > one * 1.5, "\(width) pt")
            #expect(s.height < one * 2.5, "\(width) pt")
            for line in PaywallMetrics.captionBreaks.components(separatedBy: "\n") {
                #expect(size(Text(line).font(.caption2).fixedSize(), width: nil).width <= width)
            }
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

    @Test("The price and the pay button's words are ONE line at 402 and 375 pt, also with a wide price")
    func priceOneLine() {
        for price in ["$9.99", "$59.99", "\u{00A5}8800", "R$\u{00A0}349,90", "59,99\u{00A0}\u{20AC}"] {
            for width in [column - 2 * PaywallMetrics.cardPadding, narrowColumn - 2 * PaywallMetrics.cardPadding] {
                let view = PaywallOncePrice(text: PaywallCopy.priceOnce(price), size: 34).frame(width: width)
                #expect(size(view, width: width).height < 34 * 1.6, "\(price) at \(width) pt")
            }
            let button = size(Text(PaywallCopy.payOnce(price)).font(.body.weight(.bold)).fixedSize(), width: nil)
            #expect(button.width <= 375 - 2 * OnboardingStyle.columnInset - 24, "\(price): \(button.width)")
        }
    }

    // MARK: - The saving band (1.3.12)

    @Test("The saving band is one line at 402 pt and at most two lines at 375 pt, in USD, JPY, BRL and EUR")
    func savingBandFits() {
        let oneLine = lineHeight(.headline)
        for amount in ["$84", "$240", "\u{FFE5}12600", "R$\u{00A0}480", "84\u{00A0}\u{20AC}"] {
            // The band spans the whole card: the column's width.
            let wide = size(PaywallSavingBand(amount: amount).frame(width: column), width: column)
            #expect(wide.height < oneLine + 28 + 8, "\(amount) at 402 pt: height \(wide.height)")
            let narrow = size(PaywallSavingBand(amount: amount).frame(width: narrowColumn), width: narrowColumn)
            #expect(narrow.height < oneLine * 2 + 28 + 8, "\(amount) at 375 pt: height \(narrow.height)")
        }
    }

    @Test("The band sentence has the amount in it, in a heavier weight than the rest")
    func savingBandSentence() {
        let text = PaywallSavingBand.sentence("$84")
        #expect(String(text.characters) == "Cloudfull can save you $84 a year")
        #expect(!String(text.characters).contains("**"))
        let fonts = text.runs.compactMap { $0.font }
        #expect(fonts.count == 1)
    }

    @Test("Every language: the band sentence shows no markdown marks, with the amount in it")
    func savingBandSentenceInEveryLanguage() throws {
        for language in ["en", "de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"] {
            var bundle = Bundle.main
            if language != "en" {
                let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "no \(language).lproj")
                bundle = try #require(Bundle(path: path))
            }
            for amount in ["$84", "\u{00A5}15120", "84 \u{20AC}", "CHF 84", "R$ 84"] {
                let text = String(PaywallSavingBand.sentence(amount, bundle: bundle).characters)
                #expect(!text.contains("*"), "\(language) \(amount): \(text)")
                #expect(text.contains(amount), "\(language) \(amount): \(text)")
            }
        }
    }
}
