//
//  CloudMascot.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The white smiling cloud. Decorative, so hidden from VoiceOver.
/// With `floats` it moves slowly up and down, unless Reduce Motion is on.
struct CloudMascot: View {
    let width: CGFloat
    var floats: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false

    var body: some View {
        Image("OnboardingMascot")
            .resizable()
            .scaledToFit()
            .frame(width: width)
            .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 6)
            .offset(y: floats && !reduceMotion ? (up ? 4 : -4) : 0)
            .accessibilityHidden(true)
            .onAppear {
                guard floats, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) {
                    up = true
                }
            }
    }
}
