//
//  SavingsScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The numbers screen (1.3.12). PLACEHOLDER from the flow step: builder 3 replaces the body with the real layout
/// (spec section 5). The signature is final: the flow passes the offer, the selected years (1, 5 or 10), the busy
/// flag, the year tap and the button tap (`.startSaving`).
struct SavingsScreen: View {
    let offer: SavingsOffer
    let years: Int
    let isBusy: Bool
    let onYears: (Int) -> Void
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top) {
            Text(verbatim: offer.money(offer.saving(years: years)))
                .font(.largeTitle.weight(.black))
                .foregroundStyle(OnboardingStyle.navy)
                .accessibilityIdentifier("onboarding_title_savings")
        } buttons: {
            Button { onButton(.startSaving) } label: {
                Text(verbatim: "Start saving")
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("onboarding_savings_start")
            .disabled(isBusy)
        }
    }
}
