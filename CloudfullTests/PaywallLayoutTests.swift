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
}
