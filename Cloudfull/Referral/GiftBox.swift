//
//  GiftBox.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The gift box of the referral screens (spec 5.1): a light sky box with a white ribbon drops in, wiggles, the cloud
/// jumps out and lands in front of it. It plays one time. With Reduce Motion it is the last picture only.
/// Decorative, so hidden from VoiceOver and it takes no touch.
///
/// The layout size is `width` by `width * 294 / 260`. The fall, the open lid and the jump go outside it on purpose.
struct GiftBox: View {
    /// The width of the approved film, in points.
    var width: CGFloat = GiftBoxState.designSize.width

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = GiftBoxClock()
    @State private var done = false

    var body: some View {
        Group {
            if reduceMotion || done {
                GiftBoxPicture(state: .at(GiftBoxState.duration), width: width)
            } else {
                TimelineView(.animation) { timeline in
                    GiftBoxPicture(state: .at(GiftBoxState.time(elapsed: clock.elapsed(at: timeline.date),
                                                                reduceMotion: false)),
                                   width: width, onDraw: clock.pictureDrawn)
                }
            }
        }
        .task(id: reduceMotion) { await play() }
    }

    /// Waits until the animation is over, then the timeline goes away. A second appearance of the same screen keeps
    /// the first start time, so nothing plays again.
    private func play() async {
        guard !done else { return }
        guard !reduceMotion else {
            done = true
            return
        }
        do {
            while clock.start == nil { try await Task.sleep(for: .milliseconds(50)) }
            let left = GiftBoxState.duration - Date().timeIntervalSince(clock.start ?? Date())
            try await Task.sleep(for: .seconds(max(0, left)))
        } catch {
            return
        }
        done = true
    }
}

/// The clock of the animation. The first drawing can take some seconds to prepare, so the clock starts at the first
/// frame after a picture was drawn, not when the view appears: else the fall is cut.
final class GiftBoxClock {
    private(set) var start: Date?
    private var drawn = false

    func pictureDrawn() { drawn = true }

    /// The seconds since the start at the frame of `date`. Nil while no picture was drawn.
    func elapsed(at date: Date) -> Double? {
        guard drawn else { return nil }
        let began = start ?? date
        start = began
        return date.timeIntervalSince(began)
    }
}

/// The gift box at one moment: a pure function of the time. It is a port of the script that made the approved film.
/// All lengths are design points: the drawing is 260 wide, x from 0 to 260 and y from -24 to 270, y down.
/// Angles are degrees, clockwise.
struct GiftBoxState: Equatable {
    static let duration: Double = 4.6
    static let fallStart = 0.12
    static let landing = 0.50
    static let wiggleStart = 0.98
    /// The lid opens and the cloud leaves the box.
    static let jump = 1.34
    /// How long the cloud is in the air.
    static let travel = 0.80
    /// How high the cloud goes above its start.
    static let jumpHeight = 165.0

    static let designSize = CGSize(width: 260, height: 294)
    static let designTop: CGFloat = -24
    /// The design rectangle: at rest, everything is inside it.
    static let frame = CGRect(x: 0, y: designTop, width: designSize.width, height: designSize.height)
    /// What the drawing can paint. It is larger than `frame`, for the fall from the top, the open lid and the shadows.
    static let stage = CGRect(x: -60, y: -600, width: 380, height: 920)

    static let bodyRect = CGRect(x: 40, y: 112, width: 180, height: 150)
    static let lidRect = CGRect(x: 28, y: 90, width: 204, height: 46)
    /// The knot of the bow. The two loops start here.
    static let bowCenter = CGPoint(x: 130, y: 92)
    /// The cloud picture (1603 x 1039) at the size of the drawing.
    static let cloudSize = CGSize(width: 110, height: 110.0 * 1039 / 1603)

    /// The cloud, after it left the box.
    struct Cloud: Equatable {
        /// The top left corner before the turn and the stretch.
        var x: Double
        var y: Double
        var rotation: Double
        var scaleX: Double
        var scaleY: Double
        /// On the way up it is still behind the front of the box, and it moves with the box.
        var behindBox: Bool

        /// The turn and the stretch are around the bottom middle of the cloud.
        var transform: CGAffineTransform {
            CGAffineTransform(translationX: x + 55, y: y + 71)
                .rotated(by: rotation * .pi / 180)
                .scaledBy(x: scaleX, y: scaleY)
                .translatedBy(x: -(x + 55), y: -(y + 71))
        }

        var rect: CGRect { CGRect(origin: CGPoint(x: x, y: y), size: GiftBoxState.cloudSize) }
    }

    /// How far the whole box is above its place.
    var boxDrop: Double
    var boxRotation: Double
    var boxScaleX: Double
    var boxScaleY: Double
    var lidHop: Double
    var lidAngle: Double
    /// The thin shadow under the lid.
    var shadeOpacity: Double
    var cloud: Cloud?

    /// An open lid, or a cloud that comes out, is behind the front of the box.
    var lidBehindBody: Bool { cloud?.behindBox == true || lidAngle < -12 }

    /// Around the bottom middle of the box.
    var boxTransform: CGAffineTransform {
        CGAffineTransform(translationX: 130, y: 262 + boxDrop)
            .rotated(by: boxRotation * .pi / 180)
            .scaledBy(x: boxScaleX, y: boxScaleY)
            .translatedBy(x: -130, y: -262)
    }

    /// Around the bottom left corner of the lid, inside the box.
    var lidTransform: CGAffineTransform {
        CGAffineTransform(translationX: 0, y: lidHop)
            .translatedBy(x: 28, y: 136)
            .rotated(by: lidAngle * .pi / 180)
            .translatedBy(x: -28, y: -136)
    }

    /// The time the view draws. `elapsed` is nil before the first appearance. Reduce Motion: always the end.
    static func time(elapsed: Double?, reduceMotion: Bool) -> Double {
        if reduceMotion { return duration }
        return min(max(elapsed ?? 0, 0), duration)
    }

    static func at(_ time: Double) -> GiftBoxState {
        let t = min(max(time, 0), duration)

        // The box: fall, squash, wiggle, push.
        var drop = 0.0
        if t < landing {
            let k = min(max((t - fallStart) / (landing - fallStart), 0), 1)
            drop = -520 * (1 - k * k)
        }
        var scaleY = 1 - ring(t - landing, 0.13, 8, 21)
        var rotation = 0.0
        if wiggleStart <= t && t < jump {
            let k = (t - wiggleStart) / (jump - wiggleStart)
            rotation = 2.6 * sin(k * .pi * 5) * sin(k * .pi)
            scaleY = 1 - 0.09 * k * k * k
        }
        if t >= jump { scaleY = 1 - ring(t - jump, 0.09, 9, 20) }

        // The lid: a small hop on landing, open for the jump, then it falls closed.
        var hop = 0.0
        if t > landing && t < wiggleStart {
            hop = -abs(sin((t - landing) * 13)) * 13 * exp(-6 * (t - landing))
        }
        var angle = 0.0
        let open = t - jump + 0.03
        let hold = 0.52
        if open >= 0 && open < hold {
            angle = -56 * (1 - exp(-20 * open) * cos(16 * open))
        } else if open >= hold {
            let q = (open - hold) / 0.20
            angle = q < 1 ? -56 * (1 - q * q) : -5 * abs(sin((q - 1) * 3.4)) * exp(-2.2 * (q - 1))
        }

        // The cloud: up out of the box, down in front of it, a bounce, then a slow breath.
        var cloud: Cloud?
        let c = t - jump
        if c >= 0 {
            let startX = 75.0, endX = 142.0, startY = 125.0, endY = 190.0
            let gravity = 2 * pow((jumpHeight.squareRoot() + (jumpHeight + endY - startY).squareRoot()) / travel, 2)
            let speed = (2 * gravity * jumpHeight).squareRoot()
            let flying = c < travel
            let k = min(max(c / travel, 0), 1)
            let x = startX + (endX - startX) * k
            let y = flying ? startY - speed * c + gravity * c * c / 2 : endY
            var stretch: Double
            if flying {
                stretch = 1 + 0.13 * abs(-speed + gravity * c) / speed
            } else {
                stretch = 1 - ring(c - travel, 0.18, 7, 17)
                if c - travel > 0.9 { stretch += 0.012 * sin((c - travel - 0.9) * 2.5) }
            }
            cloud = Cloud(x: x, y: y,
                          rotation: flying ? -10 * sin(k * .pi) : 0,
                          scaleX: 1 / pow(stretch, 0.7), scaleY: stretch,
                          behindBox: c < speed / gravity && y + 71 > 109)
        }

        let shade = 0.12 * min(max(1 - abs(angle) / 12 - abs(hop) / 8, 0), 1)
        return GiftBoxState(boxDrop: drop, boxRotation: rotation,
                            boxScaleX: 1 / pow(scaleY, 0.7), boxScaleY: scaleY,
                            lidHop: hop, lidAngle: angle, shadeOpacity: shade, cloud: cloud)
    }

    /// A damped swing that starts at time 0.
    private static func ring(_ t: Double, _ amount: Double, _ damping: Double, _ speed: Double) -> Double {
        t >= 0 ? amount * exp(-damping * t) * cos(speed * t) : 0
    }

    // MARK: Shapes

    /// The box under the lid, with round bottom corners.
    static let bodyPath: Path = {
        let r = bodyRect
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 18))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - 18, y: r.maxY),
                    radius: 18)
        path.addLine(to: CGPoint(x: r.minX + 18, y: r.maxY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - 18),
                    radius: 18)
        path.closeSubpath()
        return path
    }()

    /// The two loops of the bow. They are drawn as a line, `bowLineWidth` wide.
    static let bowPath: Path = {
        let c = bowCenter
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x, y: c.y + y) }
        var path = Path()
        for side in [CGFloat(-1), 1] {
            path.move(to: c)
            path.addCurve(to: p(52 * side, -26), control1: p(20 * side, 0), control2: p(50 * side, -6))
            path.addCurve(to: c, control1: p(53 * side, -46), control2: p(24 * side, -48))
            path.closeSubpath()
        }
        return path
    }()

    static let bowLineWidth: CGFloat = 11

    /// What each part covers now, without its shadow. For the tests: nothing is ever cut off.
    var partBounds: [CGRect] {
        let box = boxTransform
        let bow = Self.bowPath.boundingRect.insetBy(dx: -Self.bowLineWidth / 2, dy: -Self.bowLineWidth / 2)
        var parts = [Self.bodyRect.applying(box),
                     Self.lidRect.union(bow).applying(lidTransform.concatenating(box))]
        if let cloud {
            let transform = cloud.behindBox ? cloud.transform.concatenating(box) : cloud.transform
            parts.append(cloud.rect.applying(transform))
        }
        return parts
    }
}

/// Draws one state. The same cloud picture as `CloudMascot`.
struct GiftBoxPicture: View {
    let state: GiftBoxState
    var width: CGFloat = GiftBoxState.designSize.width
    /// Runs each time the drawing was made.
    var onDraw: (() -> Void)?

    private var unit: CGFloat { width / GiftBoxState.designSize.width }

    var body: some View {
        let stage = GiftBoxState.stage
        Color.clear
            .frame(width: width, height: GiftBoxState.designSize.height * unit)
            .overlay(alignment: .topLeading) {
                Canvas { context, _ in
                    context.scaleBy(x: unit, y: unit)
                    context.translateBy(x: -stage.minX, y: -stage.minY)
                    draw(context)
                    onDraw?()
                }
                .frame(width: stage.width * unit, height: stage.height * unit)
                .offset(x: stage.minX * unit, y: (stage.minY - GiftBoxState.designTop) * unit)
            }
            // The drawing is not text: it does not mirror in a right to left language.
            .environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext) {
        // A soft shadow under the whole box, so that it stands out on the sky. Shadow sizes do not follow the
        // scale of the context, so they are multiplied here.
        var shadowed = context
        shadowed.addFilter(.shadow(color: .black.opacity(0.18), radius: 10 * unit, x: 0, y: 8 * unit))
        shadowed.drawLayer { layer in
            layer.concatenate(state.boxTransform)
            if state.lidBehindBody { drawLid(layer) }
            if let cloud = state.cloud, cloud.behindBox { drawCloud(cloud, in: layer) }
            drawBody(layer)
            drawShade(layer)
            if !state.lidBehindBody { drawLid(layer) }
        }
        if let cloud = state.cloud, !cloud.behindBox { drawCloud(cloud, in: context) }
    }

    private func drawBody(_ context: GraphicsContext) {
        let r = GiftBoxState.bodyRect
        context.fill(GiftBoxState.bodyPath, with: .color(OnboardingStyle.skyLight))
        context.fill(Path(CGRect(x: 117, y: r.minY, width: 26, height: r.height)), with: .color(.white))
    }

    private func drawShade(_ context: GraphicsContext) {
        context.fill(Path(CGRect(x: 40, y: 134, width: 180, height: 9)),
                     with: .color(OnboardingStyle.navy.opacity(state.shadeOpacity)))
    }

    private func drawLid(_ context: GraphicsContext) {
        var lid = context
        lid.concatenate(state.lidTransform)
        let r = GiftBoxState.lidRect
        let knot = GiftBoxState.bowCenter
        lid.stroke(GiftBoxState.bowPath, with: .color(.white),
                   style: StrokeStyle(lineWidth: GiftBoxState.bowLineWidth, lineJoin: .round))
        lid.fill(Path(roundedRect: CGRect(x: knot.x - 12, y: knot.y - 12, width: 24, height: 20), cornerRadius: 8,
                      style: .circular), with: .color(.white))
        lid.fill(Path(roundedRect: r, cornerRadius: 11, style: .circular), with: .color(OnboardingStyle.skyLight))
        lid.fill(Path(CGRect(x: 117, y: r.minY, width: 26, height: r.height)), with: .color(.white))
    }

    private func drawCloud(_ cloud: GiftBoxState.Cloud, in context: GraphicsContext) {
        var one = context
        one.addFilter(.shadow(color: .black.opacity(0.22), radius: 6 * unit, x: 0, y: 4 * unit))
        one.concatenate(cloud.transform)
        one.draw(Image("OnboardingMascot"), in: cloud.rect)
    }
}
