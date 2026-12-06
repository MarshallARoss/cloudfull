//
//  SkyGateScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The limited-access and no-access screens in the sky look: small cloud,
/// title, message, an optional extra view, one primary button, a footnote.
/// The caller passes the words and the identifiers unchanged.
struct SkyGateScreen<Extra: View>: View {
    let title: String
    let message: String
    let buttonTitle: String
    let buttonIdentifier: String
    let footnote: String
    let action: () -> Void
    @ViewBuilder let extra: Extra

    @Environment(\.onboardingCompact) private var compact

    var body: some View {
        OnboardingScaffold(layout: .top) {
            CloudMascot(width: compact ? 84 : 120)
                .padding(.bottom, 16)
            SkyTitle(text: title, size: .medium)
                .padding(.bottom, 8)
            SkyBodyText(text: message)
            extra
                .padding(.top, 20)
        } buttons: {
            Button(buttonTitle, action: action)
                .buttonStyle(SkyPrimaryButtonStyle())
                .accessibilityIdentifier(buttonIdentifier)
            Text(footnote)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }
}

#if DEBUG
#Preview("Gate 402x874", traits: .fixedLayout(width: 402, height: 874)) {
    ZStack {
        SkyBackground(step: 0, drifts: false)
        SkyGateScreen(title: "Preview title", message: "Preview message.",
                      buttonTitle: "Open Settings", buttonIdentifier: "preview_gate_button",
                      footnote: "Preview footnote.", action: {}) {
            EmptyView()
        }
    }
    .frame(width: 402, height: 874)
}
#endif
