//
//  SkyGateScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The words of the two photo gates. One source for the app and the review
/// shots in the tests.
enum GateCopy {
    static let limitedTitle = String(localized: "Cloudfull Needs Your Whole Library")
    static let limitedMessage = String(localized: "You picked a few photos to share. Cloudfull shuffles everything you have, so it needs full access to find your videos.")
    static let limitedFootnote = String(localized: "In Settings, choose Photos \u{2192} Full Access.")
    static let deniedTitle = String(localized: "Photo Access Is Off")
    static let deniedMessage = String(localized: "Cloudfull shows the photos and videos in your library. It never uploads them.")
    static let deniedFootnote = String(localized: "In Settings, choose Photos \u{2192} Full Access.")
}

/// The numbered step list shown in the `.limited` and `.denied` states. Without it,
/// "Open Settings" alone leaves the user in Settings with no indication which
/// toggle to change.
struct LimitedGateSteps: View {
    var identifier = "permission_limited_steps"     // do not change this default; tests depend on it

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("1.  Tap Open Settings")
            Text("2.  Choose Photos")
            Text("3.  Choose Full Access")
        }
        .font(.subheadline)
        .foregroundStyle(OnboardingStyle.navy)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel("Step 1, tap Open Settings. Step 2, choose Photos. Step 3, choose Full Access.")
    }
}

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
