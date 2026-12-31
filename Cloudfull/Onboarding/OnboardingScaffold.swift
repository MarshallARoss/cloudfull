//
//  OnboardingScaffold.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

enum OnboardingLayout {
    /// Screens 1 and 2: the big cloud sits about a fifth of the way down.
    case hero
    /// Screens 3 to 6 and the gates: small cloud at the top.
    case top

    /// A short phone (375 x 667 pt) is compact. Large text does not change it.
    static func isCompact(containerHeight: CGFloat) -> Bool { containerHeight < 700 }
}

/// A centred column that scrolls when it does not fit, with the buttons
/// pinned at the bottom. The compact value comes from the environment: this
/// view never measures or sets it. The background is not part of it.
struct OnboardingScaffold<Content: View, Buttons: View>: View {
    let layout: OnboardingLayout
    /// Only for the next plan and streak screens: at an accessibility text size the button area gets a solid sky
    /// background, so no text shows between or behind the buttons. Off by default: other screens never change.
    var solidButtonArea: Bool = false
    /// Replaces the layout's own space above the content (the numbers screen starts right under the status bar).
    var topPadding: CGFloat? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    @State private var availableHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var layoutTopPadding: CGFloat {
        switch layout {
        case .hero: max(16, 0.20 * availableHeight)
        case .top: 24
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) { content }
                .padding(.horizontal, OnboardingStyle.columnInset)
                .frame(maxWidth: OnboardingStyle.maxColumnWidth)
                .frame(maxWidth: .infinity)
                .padding(.top, topPadding ?? layoutTopPadding)
                .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        // With its own top padding the content starts at the status bar, where the soft edge would blur the cloud
        // on a short phone. The edge stays at the accessibility text sizes, where the content scrolls.
        .scrollEdgeEffectHidden(topPadding != nil && !dynamicTypeSize.isAccessibilitySize, for: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) { buttons }
                .padding(.horizontal, OnboardingStyle.columnInset)
                .frame(maxWidth: OnboardingStyle.maxColumnWidth)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
                .background {
                    if solidButtonArea && dynamicTypeSize.isAccessibilitySize {
                        OnboardingStyle.sky.ignoresSafeArea(edges: .bottom)
                            .accessibilityIdentifier("button_area_solid")
                    }
                }
        }
    }
}
