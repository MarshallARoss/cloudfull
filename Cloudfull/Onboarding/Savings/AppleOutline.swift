//
//  AppleOutline.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// A plain outline apple: a whole fruit with a stem and a leaf, no bite and no face. It is a fruit drawn by hand,
/// NEVER Apple's logo and never the SF Symbol of it (App Review 5.2.5). Drawn in a 24-unit box, then cut to the part
/// that the drawing covers.
struct AppleOutlineShape: Shape {
    /// The stroke width in the 24-unit box.
    static let strokeUnits: CGFloat = 1.3
    /// The part of the 24-unit box that the drawing covers, stroke included.
    static let box = CGRect(x: 3.2, y: 2, width: 17.6, height: 19.4)

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        var path = Path()
        // The body.
        path.move(to: point(12, 8.2))
        path.addCurve(to: point(7, 7.5), control1: point(10.6, 6.9), control2: point(8.6, 6.6))
        path.addCurve(to: point(4.2, 12.8), control1: point(5.2, 8.5), control2: point(4.2, 10.5))
        path.addCurve(to: point(9.1, 20.5), control1: point(4.2, 16.6), control2: point(6.6, 20.5))
        path.addCurve(to: point(12, 19.9), control1: point(10.1, 20.5), control2: point(10.8, 19.9))
        path.addCurve(to: point(14.9, 20.5), control1: point(13.2, 19.9), control2: point(13.9, 20.5))
        path.addCurve(to: point(19.8, 12.8), control1: point(17.4, 20.5), control2: point(19.8, 16.6))
        path.addCurve(to: point(17, 7.5), control1: point(19.8, 10.5), control2: point(18.8, 8.5))
        path.addCurve(to: point(12, 8.2), control1: point(15.4, 6.6), control2: point(13.4, 6.9))
        path.closeSubpath()
        // The stem.
        path.move(to: point(12, 8.2))
        path.addLine(to: point(12, 5.4))
        // The leaf.
        path.move(to: point(12, 5.8))
        path.addCurve(to: point(15.1, 3.1), control1: point(13.2, 5.7), control2: point(14.8, 4.9))
        path.addCurve(to: point(12, 5.8), control1: point(13.3, 2.9), control2: point(12, 4))
        path.closeSubpath()
        let scale = min(rect.width / Self.box.width, rect.height / Self.box.height)
        let transform = CGAffineTransform(translationX: rect.midX - Self.box.midX * scale,
                                          y: rect.midY - Self.box.midY * scale)
        return path.applying(CGAffineTransform(scaleX: scale, y: scale).concatenating(transform))
    }
}

/// The outline apple in navy. It takes the space it is offered and keeps its shape; its line grows with it.
/// Decorative, so hidden from VoiceOver.
struct AppleOutline: View {
    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / AppleOutlineShape.box.width, geo.size.height / AppleOutlineShape.box.height)
            AppleOutlineShape()
                .stroke(OnboardingStyle.navy, style: StrokeStyle(lineWidth: AppleOutlineShape.strokeUnits * scale,
                                                                 lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
