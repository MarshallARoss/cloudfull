//
//  FreeMonthSheet.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKit
import SwiftUI

/// The small sheet on the price screen after a tap on the month message. `PaywallView` shows it. The button opens
/// Apple's redeem page; the store read on the return to the app finds the plan. The look is `MessageMeSheet`'s.
struct FreeMonthSheet: View {
    @ObservedObject var entitlements: Entitlements
    let redeemURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @State private var contentHeight: CGFloat = 260
    /// The start button was tapped, so the close of the sheet is not a refusal.
    @State private var started = false

    /// At the accessibility sizes the content can be taller than a small sheet: then the sheet is large and scrolls.
    private var fitsSmallDetent: Bool { typeSize < .accessibility1 }

    /// The price of the offered monthly plan, or nil while it is not loaded.
    private var price: String? {
        entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID })?.displayPrice
    }

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.white)
        .preferredColorScheme(.light)
        .presentationDetents(fitsSmallDetent ? [.height(contentHeight)] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.white)
        .onAppear { Usage.shared.planReminderMonth(.shown) }
        .onDisappear { if !started { Usage.shared.planReminderMonth(.closed) } }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Text(PaywallCopy.freeMonthTitle)
                .font(.system(size: titleSize, weight: .black))
                .tracking(-0.7)
                .foregroundStyle(OnboardingStyle.navy)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 30)

            // No price yet: a spinner stands in for the line, and the button is off.
            if let price {
                // One line when it fits, so "Cancel anytime." does not stand alone.
                ViewThatFits(in: .horizontal) {
                    Text(PaywallCopy.freeMonthBody(price: price))
                        .font(.body)
                        .foregroundStyle(OnboardingStyle.body)
                        .lineLimit(1)
                    MessageMeBody(text: PaywallCopy.freeMonthBody(price: price))
                }
                .padding(.top, 10)
            } else {
                ProgressView()
                    .padding(.top, 10)
            }

            Button(PaywallCopy.freeMonthStart) {
                started = true
                Usage.shared.planReminderMonth(.start)
                openURL(redeemURL)
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .disabled(price == nil)
            .padding(.top, 26)
            .accessibilityIdentifier("free_month_start")

            Button(PaywallCopy.freeMonthNotNow) { dismiss() }
                .buttonStyle(SkySecondaryButtonStyle())
                .padding(.top, 4)
                .accessibilityIdentifier("free_month_not_now")
        }
        .padding(.horizontal, MessageMeSheet.sideInset)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }
}
