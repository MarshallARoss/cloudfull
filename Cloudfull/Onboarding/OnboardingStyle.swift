//
//  OnboardingStyle.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Colours and metrics of the sky look (spec section 1). These screens are
/// light whatever the system appearance, so every colour is explicit.
enum OnboardingStyle {
    static let sky = Color(hex: 0x81D3FE)
    static let skyLight = Color(hex: 0x9EDDFE)
    static let navy = Color(hex: 0x1B1E2D)
    /// Body text: black at 68 percent.
    static let body = Color.black.opacity(0.68)
    /// iOS alert grey button fill and label (the Photos alert drawing).
    static let alertFill = Color(hex: 0xF2F2F7)
    static let alertText = Color(hex: 0x8E8E93)

    /// Space left and right of the column on a phone.
    static let columnInset: CGFloat = 28
    /// Widest the column, with its inset, grows on a wide display.
    static let maxColumnWidth: CGFloat = 440
    static let buttonHeight: CGFloat = 50
    static let listCardRadius: CGFloat = 20
    static let alertRadius: CGFloat = 30
    static let notificationRadius: CGFloat = 24
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}
