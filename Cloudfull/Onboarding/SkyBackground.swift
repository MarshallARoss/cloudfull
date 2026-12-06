//
//  SkyBackground.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The sky: a full-bleed blue fill and four soft cloud silhouettes, partly
/// off the edges. Same placement on every screen. When `step` grows and
/// `drifts` is true, the silhouettes drift one period to the left, slower
/// than the content (parallax), then rest at the same placement again.
struct SkyBackground: View {
    let step: Int
    let drifts: Bool

    @State private var offset: CGFloat = 0

    /// Placement from the mock-up (402 x 874): width, distance from the
    /// trailing edge or x from the leading edge, and y as a fraction of the height.
    private struct Spec {
        let width: CGFloat
        let fromTrailing: Bool
        let x: CGFloat
        let yFraction: CGFloat
    }
    private static let specs: [Spec] = [
        Spec(width: 200, fromTrailing: true, x: 127, yFraction: -75 / 874),
        Spec(width: 170, fromTrailing: false, x: -95, yFraction: 150 / 874),
        Spec(width: 170, fromTrailing: true, x: 67, yFraction: 470 / 874),
        Spec(width: 230, fromTrailing: false, x: -115, yFraction: 650 / 874),
    ]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // The gap keeps the off-edge clouds of one copy out of the next.
            let period = w + 140
            ZStack(alignment: .topLeading) {
                ForEach(-1..<2, id: \.self) { copy in
                    silhouettes(width: w, height: h)
                        .offset(x: CGFloat(copy) * period)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .offset(x: offset)
            .frame(width: w, height: h, alignment: .topLeading)
            .clipped()
            .onChange(of: step) { old, new in
                guard drifts, new > old else { return }
                withAnimation(.easeInOut(duration: 0.7), completionCriteria: .logicallyComplete) {
                    offset = -period
                } completion: {
                    // The copies are identical: the reset cannot be seen.
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { offset = 0 }
                }
            }
        }
        .background(OnboardingStyle.sky)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func silhouettes(width w: CGFloat, height h: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Self.specs.count, id: \.self) { i in
                let s = Self.specs[i]
                Image("OnboardingSilhouette")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: s.width)
                    .foregroundStyle(OnboardingStyle.skyLight)
                    .offset(x: s.fromTrailing ? w - s.x : s.x, y: s.yFraction * h)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }
}
