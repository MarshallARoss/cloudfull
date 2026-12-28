//
//  YouClearedView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Path B, after the first Empty Bin: what the person cleared, in the look of the onboarding. Continue closes it.
struct YouClearedView: View {
    let bytes: Int64
    let isEstimated: Bool

    private var title: String {
        guard bytes > 0 else { return String(localized: "Your bin is empty!") }
        let size = Fmt.bytes(bytes)
        return isEstimated
            ? String(localized: "You cleared about \(size)!")
            : String(localized: "You cleared \(size)!")
    }

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)

            OnboardingScaffold(layout: .hero) {
                CloudMascot(width: 180, floats: true)
                    .padding(.bottom, 24)
                SkyTitle(text: title, size: .large)
                    .padding(.bottom, 12)
                SkyBodyText(text: String(localized: "Your iPhone frees the space when it empties Recently Deleted."))
            } buttons: {
                Button("Continue") { StartPathStore.shared.clearedClosed() }
                    .buttonStyle(SkyPrimaryButtonStyle())
                    .accessibilityIdentifier("start_cleared_continue")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingStyle.sky.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        // Without `.contain`, the identifier would replace the button's own.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("start_cleared")
    }
}
