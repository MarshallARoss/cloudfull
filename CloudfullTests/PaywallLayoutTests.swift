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
        let s = size(Text(PaywallCopy.support).font(PaywallMetrics.messageFont).tracking(PaywallMetrics.messageTracking).fixedSize(), width: nil)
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
}
