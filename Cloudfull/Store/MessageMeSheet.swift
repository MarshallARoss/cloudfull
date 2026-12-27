//
//  MessageMeSheet.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKit
import SwiftUI

/// The small "Message me" sheet (1.3.12). `PaywallView` shows it once per install, after a person closes Apple's
/// payment sheet for the monthly trial without buying. Two options only: write to Marshall, or start the trial.
/// A plain white system sheet, sized to its content. The system swipe-down closes it; there is no other close control.
struct MessageMeSheet: View {
    @ObservedObject var entitlements: Entitlements
    /// The live trial words, the same string as the price screen's button ("Start 7-day free trial").
    let trialTitle: String
    /// Runs when the person taps "Message Marshall", so the sheet's close is not counted as a refusal.
    var onMessage: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @State private var contentHeight: CGFloat = 330

    static let sideInset: CGFloat = 28
    static let mascotWidth: CGFloat = 56

    /// At the accessibility sizes the content can be taller than a small sheet: then the sheet is large and scrolls.
    private var fitsSmallDetent: Bool { typeSize < .accessibility1 }

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.white)
        .environment(\.openURL, PaywallView.paywallOpenURL(inMessageSheet: true, onMessage: onMessage))
        .preferredColorScheme(.light)
        .presentationDetents(fitsSmallDetent ? [.height(contentHeight)] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.white)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(PaywallCopy.messageSheetTitle)
                    .font(.system(size: titleSize, weight: .black))
                    .tracking(-0.7)
                    .foregroundStyle(OnboardingStyle.navy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                // A fine edge and a soft shadow, so the white cloud shows on the white sheet. Decorative.
                CloudMascot(width: Self.mascotWidth)
                    .frame(height: 36)
                    .shadow(color: .black.opacity(0.12), radius: 1, x: 0, y: 0)
            }
            .padding(.top, 22)

            MessageMeBody(text: PaywallCopy.messageSheetBody)
                .padding(.top, 10)

            Link(destination: PaywallView.supportURL) {
                HStack(spacing: 8) {
                    Image(systemName: "envelope")
                    Text(PaywallCopy.supportLinkLabel)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(OnboardingStyle.navy)
                .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
                .contentShape(Capsule())
            }
            .padding(.top, 26)
            .accessibilityIdentifier("paywall_message_sheet_support")

            trialButton
                .padding(.top, 12)
        }
        .padding(.horizontal, Self.sideInset)
        .padding(.bottom, 34)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var trialButton: some View {
        let id = entitlements.offeredMonthlyID
        let style = PaywallMonthlyButtonStyle(title: trialTitle, identifier: "paywall_message_sheet_trial")
        if let product = entitlements.products.first(where: { $0.id == id }) {
            ProductView(product).productViewStyle(style)
        } else {
            ProductView(id: id).productViewStyle(style)
        }
    }
}

/// The sheet's one line. Centered, in two even lines when the width allows, so no word stands alone.
/// Falls back to the natural wrap for a long translation or a large text size.
struct MessageMeBody: View {
    let text: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(Self.balanced(text))
            line(text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func line(_ s: String) -> some View {
        Text(s)
            .font(.body)
            .foregroundStyle(OnboardingStyle.body)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The text in two even lines: the space nearest the middle becomes a line break. A text with no space
    /// (Japanese, Chinese) or a short one is returned unchanged.
    static func balanced(_ s: String) -> String {
        let chars = Array(s)
        guard chars.count > 24 else { return s }
        let middle = chars.count / 2
        var best: Int?
        for (i, c) in chars.enumerated() where c == " " {
            if best == nil || abs(i - middle) < abs((best ?? 0) - middle) { best = i }
        }
        guard let at = best else { return s }
        var out = chars
        out[at] = "\n"
        return String(out)
    }
}
