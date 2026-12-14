import Testing
import SwiftUI
@testable import Cloudfull

@Suite("KeepCloud")
struct KeepCloudTests {
    private let rect = CGRect(x: 0, y: 0, width: 834, height: 544)

    // The union of the circles spans x 109...925 and y 247...775 inside the
    // 834 x 544 design box, so the ink is 816 x 528 design units.
    @Test func boundsHaveTheUnionAspectRatio() {
        let b = CloudShape().path(in: rect).boundingRect
        #expect(abs(b.width / b.height - 816.0 / 528.0) / (816.0 / 528.0) < 0.005)
    }

    @Test func outlineHasARimAndAnEmptyCentre() {
        let outline = CloudOutline(thickness: 30).path(in: rect)
        // Left edge of the left circle: inside the rim.
        #expect(outline.contains(CGPoint(x: 5 + 10, y: 612 - 240)))
        // Centre of the cloud: cut out.
        #expect(!outline.contains(CGPoint(x: 417 , y: 400)))
    }

    @Test func filledShapeContainsTheCentre() {
        let filled = CloudShape().path(in: rect)
        #expect(filled.contains(CGPoint(x: 417, y: 400)))
        #expect(!filled.contains(CGPoint(x: 2, y: 2)))
    }

    @Test func zeroInsetMatchesTheUnionBounds() {
        let b = CloudShape(inset: 0).path(in: rect).boundingRect
        #expect(abs(b.width - 816) < 2)
        #expect(abs(b.height - 528) < 2)
        #expect(abs(b.midX - 417) < 2)
    }

    @Test func thicknessIsOneSmoothFunctionOfTheWidth() {
        #expect(KeepCloudGlyph.outlineThickness(forWidth: 18) == 56)
        #expect(KeepCloudGlyph.outlineThickness(forWidth: 30) == 56)
        #expect(KeepCloudGlyph.outlineThickness(forWidth: 90) == 43)
        #expect(KeepCloudGlyph.outlineThickness(forWidth: 150) == 30)
        #expect(KeepCloudGlyph.outlineThickness(forWidth: 400) == 30)
        var last = CGFloat.greatestFiniteMagnitude
        for w in stride(from: CGFloat(10), through: 200, by: 1) {
            let t = KeepCloudGlyph.outlineThickness(forWidth: w)
            #expect(t <= last)
            last = t
        }
    }

    @Test func animatesOnlyForAFreshTokenBump() {
        let now = Date()
        #expect(!KeepCloudGlyph.shouldAnimate(bumpedAt: nil, now: now))
        #expect(KeepCloudGlyph.shouldAnimate(bumpedAt: now, now: now))
        #expect(KeepCloudGlyph.shouldAnimate(bumpedAt: now.addingTimeInterval(-0.9), now: now))
        #expect(!KeepCloudGlyph.shouldAnimate(bumpedAt: now.addingTimeInterval(-1.1), now: now))
        // The token and `isOn` changed in the same update: animate, with or without a pending bump.
        #expect(KeepCloudGlyph.shouldAnimate(bumpedAt: nil, now: now, tokenChangedNow: true))
        #expect(KeepCloudGlyph.shouldAnimate(bumpedAt: now.addingTimeInterval(-5), now: now, tokenChangedNow: true))
    }

    @Test func outlineRingIsCachedPerThickness() {
        let t: CGFloat = 17.25
        let a = CloudOutline(thickness: t).path(in: rect)
        #expect(CloudOutline.cachedThicknesses.contains(t))
        let b = CloudOutline(thickness: t).path(in: rect)
        #expect(a == b)
        #expect(!a.isEmpty)
        #expect(CloudOutline(thickness: t).path(in: CGRect(x: 0, y: 0, width: 30, height: 20)).boundingRect.width <= 30.5)
    }

    @Test func reduceMotionUsesACrossfadeNotARise() {
        #expect(KeepCloudGlyph.fillTransition(animate: false, reduceMotion: false) == .none)
        #expect(KeepCloudGlyph.fillTransition(animate: false, reduceMotion: true) == .none)
        #expect(KeepCloudGlyph.fillTransition(animate: true, reduceMotion: false) == .rise)
        #expect(KeepCloudGlyph.fillTransition(animate: true, reduceMotion: true) == .crossfade)
    }

    @Test func ringIsTheInnerStrokeOfTheOuterShape() {
        let t: CGFloat = 30
        let outer = CloudShape().path(in: rect)
        let ring = CloudOutline(thickness: t).path(in: rect)
        var inRing = 0
        for x in stride(from: CGFloat(0), through: rect.width, by: 6) {
            for y in stride(from: CGFloat(0), through: rect.height, by: 6) {
                let point = CGPoint(x: x, y: y)
                if ring.contains(point) {
                    inRing += 1
                    #expect(outer.contains(point))   // the ring never leaves the cloud
                }
            }
        }
        #expect(inRing > 100)
        // The centre of the cloud is further than the thickness from the edge, so it is empty.
        #expect(!ring.contains(CGPoint(x: rect.midX, y: rect.midY)))
        // A point just inside the left edge of the left circle (the rim) is inside the ring.
        #expect(ring.contains(CGPoint(x: 15, y: 372)))
    }
}
