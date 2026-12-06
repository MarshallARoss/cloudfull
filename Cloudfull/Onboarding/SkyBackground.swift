//
//  SkyBackground.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The sky: a full-bleed blue fill and four soft cloud silhouettes, partly
/// off the edges. Same placement on every screen.
///
/// `step` is a counter of forward moves of the flow. Each time it grows and
/// `drifts` is true, the silhouettes drift exactly one period to the left over
/// 1.3 s (ease in-out), about half the speed of the 0.5 s content slide
/// (parallax). Nothing else moves them: a lower or equal `step`, or
/// `drifts == false` (Reduce Motion), changes nothing.
///
/// `position` counts whole periods and grows without limit. `SkyDrawing`
/// (an `Animatable` view) draws two copies of the silhouettes at the
/// fractional part of `position`, so at every whole number the picture is the
/// rest placement, and a drift that is still running when the next one starts
/// never needs a jump back.
struct SkyBackground: View {
    let step: Int
    let drifts: Bool

    @State private var position: Double = 0

    init(step: Int, drifts: Bool) {
        self.step = step
        self.drifts = drifts
    }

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
        SkyDrawing(position: position)
            .background(OnboardingStyle.sky)
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .onChange(of: step) { old, new in
                guard drifts, new > old else { return }
                withAnimation(.easeInOut(duration: 1.3)) { position += 1 }
            }
    }

    /// The x offsets of the two copies, in points, for a position and a period.
    /// At a whole-number position the first copy sits at 0 (the rest placement)
    /// and the second one a full period to the right, outside the screen.
    static func copyOffsets(position: Double, period: CGFloat) -> (first: CGFloat, second: CGFloat) {
        let phase = position - position.rounded(.down)
        return (CGFloat(0 - phase) * period, CGFloat(1 - phase) * period)
    }

    /// Draws the silhouettes for an animated `position`. SwiftUI calls `body`
    /// on every frame of the animation because `animatableData` is `position`.
    private struct SkyDrawing: View, Animatable {
        var position: Double

        var animatableData: Double {
            get { position }
            set { position = newValue }
        }

        var body: some View {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                // The gap keeps the off-edge clouds of one copy out of the next.
                let period = w + 140
                let offsets = SkyBackground.copyOffsets(position: position, period: period)
                ZStack(alignment: .topLeading) {
                    SkyBackground.silhouettes(width: w, height: h).offset(x: offsets.first)
                    SkyBackground.silhouettes(width: w, height: h).offset(x: offsets.second)
                }
                .frame(width: w, height: h, alignment: .topLeading)
                .clipped()
            }
        }
    }

    fileprivate static func silhouettes(width w: CGFloat, height h: CGFloat) -> some View {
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
