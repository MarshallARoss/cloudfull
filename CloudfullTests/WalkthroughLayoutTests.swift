import Testing
import SwiftUI
@testable import Cloudfull

@Suite("WalkthroughLayout")
struct WalkthroughLayoutTests {

    // MARK: Card scale

    @Test func cardIsFullSizeOnTheMockUpPhone() {
        // 402 x 874, iPhone 17 Pro: safe area 62 top, 34 bottom.
        let available = WalkthroughLayout.cardAvailableHeight(screenHeight: 874, safeTop: 62, safeBottom: 34)
        #expect(available >= WalkthroughLayout.cardSize.height)
        #expect(WalkthroughLayout.cardScale(available: available, width: 402) == 1)
    }

    @Test func cardShrinksToAboutThreeQuartersOnAShortPhone() {
        // 375 x 667: safe area 20 top, 0 bottom.
        let available = WalkthroughLayout.cardAvailableHeight(screenHeight: 667, safeTop: 20, safeBottom: 0)
        let s = WalkthroughLayout.cardScale(available: available, width: 375)
        #expect(abs(s - 0.75) <= 0.03)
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
        #expect(WalkthroughScript.lastBeatTime(.ring(.keep), atOrBefore: 30) == 24.40)
    }
}
