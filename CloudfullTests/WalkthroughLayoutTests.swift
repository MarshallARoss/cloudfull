import Testing
import SwiftUI
@testable import Cloudfull

@Suite("WalkthroughLayout")
struct WalkthroughLayoutTests {

    // MARK: Card scale

    // The view calls `cardScale(regionHeight:regionWidth:)` with its measured
    // region; these give it the region the column leaves on each phone.

    @Test func cardIsFullSizeOnTheMockUpPhone() {
        // 402 x 874, iPhone 17 Pro: safe area 62 top, 34 bottom.
        let region = WalkthroughLayout.regionHeight(screenHeight: 874, safeTop: 62, safeBottom: 34)
        #expect(region - WalkthroughLayout.regionChrome >= WalkthroughLayout.cardSize.height)
        #expect(WalkthroughLayout.cardScale(regionHeight: region, regionWidth: 402) == 1)
    }

    @Test func cardShrinksOnAShortPhone() {
        // 375 x 667: safe area 20 top, 0 bottom. With no dots under the card
        // only the 12 pt above it and a 16 pt gap below it are kept.
        let region = WalkthroughLayout.regionHeight(screenHeight: 667, safeTop: 20, safeBottom: 0)
        let s = WalkthroughLayout.cardScale(regionHeight: region, regionWidth: 375)
        #expect(abs(s - (region - WalkthroughLayout.regionChrome) / WalkthroughLayout.cardSize.height) < 0.001)
        #expect(s > 0.7 && s < 0.9)
    }

    @Test func cardDrawsFullSizeBeforeTheFirstMeasure() {
        #expect(WalkthroughLayout.cardScale(regionHeight: 0, regionWidth: 0) == 1)
        #expect(WalkthroughLayout.cardScale(regionHeight: 500, regionWidth: 0) == 1)
    }

    @Test func cardScaleNeverGrowsAndIsPure() {
        #expect(WalkthroughLayout.cardScale(available: 2000) == 1)
        #expect(WalkthroughLayout.cardScale(available: 513) == 1)
        #expect(abs(WalkthroughLayout.cardScale(available: 256.5) - 0.5) < 0.0001)
        // A narrow width limits the scale too.
        #expect(abs(WalkthroughLayout.cardScale(available: 1000, width: 153) - 0.5) < 0.0001)
    }

    // MARK: Rings

    @Test func ringCentresSitInsideTheCardAndTheirHalosStayClose() {
        let card = CGRect(origin: .zero, size: WalkthroughLayout.cardSize)
        // The overlay is not clipped, so a halo may pass the card edge a
        // little (the Bin and the mode button), but never far.
        let reach = card.insetBy(dx: -12, dy: -12)
        for (target, centre) in WalkthroughLayout.ringCentres {
            #expect(card.contains(centre), "\(target) centre is outside the card")
            let size = WalkthroughLayout.ringSize(for: target)
            let halo = WalkthroughLayout.halo
            let ring = CGRect(x: centre.x - size.width / 2 - halo, y: centre.y - size.height / 2 - halo,
                              width: size.width + 2 * halo, height: size.height + 2 * halo)
            #expect(reach.contains(ring), "\(target) halo reaches too far past the card")
        }
        #expect(WalkthroughLayout.ringCentres.count == TapRingLayer.targets.count)
    }

    @Test func railItemCentresMatchTheMotionSpec() {
        #expect(WalkthroughLayout.railCentresY == [197, 253, 309, 365, 421])
        #expect(WalkthroughLayout.ringCentres[.keep]?.y == WalkthroughLayout.railCentresY[0])
        #expect(WalkthroughLayout.ringCentres[.share]?.y == WalkthroughLayout.railCentresY[1])
        #expect(WalkthroughLayout.ringCentres[.shrink]?.y == WalkthroughLayout.railCentresY[3])
        #expect(WalkthroughLayout.ringCentres[.delete]?.y == WalkthroughLayout.railCentresY[4])
    }

    @Test func standardRingArrivesPressesAndLeaves() {
        let spec = RingSpec(target: .shrink, reduceMotion: false)
        let timeline = spec.timeline
        // Before the arrive: invisible, at 1.25.
        #expect(timeline.value(time: 0).opacity == 0)
        #expect(abs(timeline.value(time: 0).scale - 1.25) < 0.001)
        // Dwell (t0 - 0.10): fully in, at 1.
        #expect(abs(timeline.value(time: 0.45).opacity - 1) < 0.001)
        #expect(abs(timeline.value(time: 0.45).scale - 1) < 0.001)
        // Pressed (t0 + 0.10): 0.90.
        #expect(abs(timeline.value(time: 0.65).scale - 0.90) < 0.001)
        // Ripple starts at release.
        #expect(timeline.value(time: 0.60).rippleOpacity == 0)
        #expect(timeline.value(time: 0.655).rippleOpacity > 0.5)
        // Gone after the leave (t0 + 0.90).
        #expect(timeline.value(time: spec.duration + 0.01).opacity < 0.001)
        #expect(abs(spec.leaveStart - (0.55 + 0.70)) < 0.0001)
    }

    @Test func ringVariantsLeaveAtTheirMotionTimes() {
        #expect(abs(RingSpec(target: .delete, reduceMotion: false).leaveStart - 1.20) < 0.0001)
        #expect(abs(RingSpec(target: .bin, reduceMotion: false).leaveStart - 0.85) < 0.0001)
        #expect(abs(RingSpec(target: .share, reduceMotion: false).leaveStart - 0.85) < 0.0001)
        #expect(abs(RingSpec(target: .mode, reduceMotion: false).leaveStart - 0.65) < 0.0001)
        #expect(abs(RingSpec(target: .photosSettings, reduceMotion: false).leaveStart - 1.95) < 0.0001)
        #expect(!RingSpec(target: .mode, reduceMotion: false).hasRipple)
        #expect(!RingSpec(target: .photosSettings, reduceMotion: false).hasRipple)
        #expect(RingSpec(target: .emptyBin, reduceMotion: false).isCapsule)
    }

    @Test func reducedMotionRingOnlyFades() {
        let spec = RingSpec(target: .delete, reduceMotion: true)
        let timeline = spec.timeline
        for t in stride(from: 0.0, through: spec.duration, by: 0.05) {
            #expect(timeline.value(time: t).scale == 1)
            #expect(timeline.value(time: t).rippleOpacity == 0)
        }
        #expect(abs(timeline.value(time: 0.6).opacity - 1) < 0.001)
    }

    @Test func lastBeatTimeFindsThePressForStills() {
        #expect(WalkthroughScript.lastBeatTime(.press(.delete), atOrBefore: 2.0) == 1.85)
        #expect(WalkthroughScript.lastBeatTime(.press(.delete), atOrBefore: 1.0) == nil)
        #expect(WalkthroughScript.lastBeatTime(.ring(.keep), atOrBefore: 30) == 20.35)
    }
    // MARK: Press stops and ripples (MOTION section 3)

    private static func pressTimeline(_ target: WalkTarget, reduceMotion: Bool = false) -> KeyframeTimeline<CGFloat> {
        let stops = RingKeyframes.pressStops(for: target)
        return KeyframeTimeline(initialValue: CGFloat(1)) {
            RingKeyframes.press(down: stops.down, over: stops.over, reduceMotion: reduceMotion)
        }
    }

    @Test func pressOvershootStopsPerControl() {
        let plan: [(WalkTarget, CGFloat, CGFloat)] = [
            (.delete, 0.85, 1.12), (.shrink, 0.85, 1.12), (.share, 0.85, 1.12), (.keep, 0.85, 1.12),
            (.bin, 0.92, 1.06), (.emptyBin, 0.97, 1.02),
        ]
        for (target, down, over) in plan {
            let t = Self.pressTimeline(target)
            // Down at t0 + 0.10, overshoot at t0 + 0.24, settled by t0 + 0.65.
            #expect(abs(t.value(time: 0.10) - down) < 0.001, "\(target) down")
            #expect(abs(t.value(time: 0.24) - over) < 0.001, "\(target) overshoot")
            #expect(abs(t.value(time: 0.65) - 1) < 0.01, "\(target) settle")
            #expect(abs(t.duration - 0.65) < 0.001, "\(target) length")
        }
    }

    @Test func reducedMotionHasNoPress() {
        for target in [WalkTarget.delete, .bin, .emptyBin] {
            let t = Self.pressTimeline(target, reduceMotion: true)
            for time in stride(from: 0.0, through: 0.7, by: 0.05) {
                #expect(t.value(time: time) == 1)
            }
        }
    }

    @Test func rippleEndValues() {
        // Circle: 1.32 -> 1.75, opacity 0.7 -> 0, ending 0.50 after release.
        let circle = RingSpec(target: .delete, reduceMotion: false).timeline
        let start = circle.value(time: 0.60)
        #expect(start.rippleOpacity == 0)
        #expect(abs(start.rippleX - 1.32) < 0.001 && abs(start.rippleY - 1.32) < 0.001)
        let end = circle.value(time: 0.65 + 0.50)
        #expect(abs(end.rippleX - 1.75) < 0.001 && abs(end.rippleY - 1.75) < 0.001)
        #expect(end.rippleOpacity < 0.001)
        // Empty Bin capsule: (1.06, 1.27) -> (1.11, 1.5).
        let capsule = RingSpec(target: .emptyBin, reduceMotion: false).timeline
        let c0 = capsule.value(time: 0.60)
        #expect(abs(c0.rippleX - 1.06) < 0.001 && abs(c0.rippleY - 1.27) < 0.001)
        let c1 = capsule.value(time: 1.15)
        #expect(abs(c1.rippleX - 1.11) < 0.001 && abs(c1.rippleY - 1.5) < 0.001)
        // No ripple on the mode button and on Photos and Settings.
        for target in [WalkTarget.mode, .photosSettings] {
            let t = RingSpec(target: target, reduceMotion: false).timeline
            for time in stride(from: 0.0, through: 2.5, by: 0.05) {
                #expect(t.value(time: time).rippleOpacity == 0, "\(target)")
            }
        }
    }

    @Test func ringLeavesAtTheBeatSheetTimes() {
        // Script time of the leave start = ring beat + leaveStart.
        let plan: [(WalkTarget, Double)] = [
            (.delete, 2.50), (.shrink, 5.90), (.bin, 9.45), (.emptyBin, 12.30),
            (.mode, 15.80), (.photosSettings, 18.60), (.keep, 21.60), (.share, 23.95),
        ]
        for (target, leave) in plan {
            let spec = RingSpec(target: target, reduceMotion: false)
            guard let at = WalkthroughScript.lastBeatTime(.ring(target), atOrBefore: 30) else {
                Issue.record("no ring beat for \(target)"); continue
            }
            #expect(abs(at + spec.leaveStart - leave) < 0.0001, "\(target)")
            let t = spec.timeline
            #expect(abs(t.value(time: spec.leaveStart).opacity - 1) < 0.001, "\(target) still in at leave start")
            #expect(t.value(time: spec.leaveStart + 0.20).opacity < 0.001, "\(target) gone after the leave")
            #expect(abs(t.value(time: spec.leaveStart + 0.20).scale - spec.leaveTo) < 0.001, "\(target) leave scale")
        }
    }

    @Test func reducedMotionRingFadesForEveryTarget() {
        for target in TapRingLayer.targets {
            let spec = RingSpec(target: target, reduceMotion: true)
            #expect(!spec.hasRipple)
            let t = spec.timeline
            #expect(t.value(time: 0).opacity == 0)
            #expect(abs(t.value(time: 0.25).opacity - 1) < 0.001, "\(target) in after 0.25")
            #expect(t.value(time: spec.duration).opacity < 0.001, "\(target) out")
            for time in stride(from: 0.0, through: spec.duration, by: 0.05) {
                #expect(t.value(time: time).scale == 1, "\(target) scale")
            }
        }
    }
    // MARK: Pill on one line

    @Test func everyPillFitsOnOneLineAtEveryTextSize() {
        // Column = screen width minus the 28 pt insets; 320 is Display Zoom.
        for screen in [CGFloat(320), 375, 402] {
            let column = screen - 2 * OnboardingStyle.columnInset
            let limit = WalkthroughLayout.pillTypeLimit(columnWidth: column)
            for size in DynamicTypeSize.allCases {
                let used = min(size, limit)
                for step in WalkthroughLayout.pillSteps {
                    let width = WalkthroughLayout.pillWidth(step, size: used)
                    #expect(width <= column, "\(step) at \(size) on \(screen) pt: \(width) > \(column)")
                }
            }
        }
    }

    @Test func pillLimitNeverPassesXXXLarge() {
        for column in stride(from: CGFloat(200), through: 600, by: 20) {
            #expect(WalkthroughLayout.pillTypeLimit(columnWidth: column) <= .xxxLarge)
        }
        // A regular phone keeps at least the default size.
        #expect(WalkthroughLayout.pillTypeLimit(columnWidth: 375 - 56) >= .large)
        // A wide column gets the full cap.
        #expect(WalkthroughLayout.pillTypeLimit(columnWidth: 600) == .xxxLarge)
    }

    @Test func widestPillIsEmptyTrash() {
        // "Empty trash to clear storage" (owner, 2026-12-14) is the widest pill;
        // the type limit is chosen from the widest pill, so it never clips.
        let widths = WalkthroughLayout.pillSteps.map { WalkthroughLayout.pillWidth($0, size: .large) }
        #expect(widths.max() == WalkthroughLayout.pillWidth(.emptyBin, size: .large))
        // The mock-up measured 256.5 pt for this pill at the default size.
        #expect(abs(WalkthroughLayout.pillWidth(.photosSettings, size: .large) - 256.5) < 16)
    }
}
