//
//  WalkthroughRings.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

// The pretend tap of the walk-through (MOTION section 3): the ring, its
// static halo, the release ripple, and the press feedback of the control
// under it. Every ring lives in ONE overlay on the card, placed after the
// card's clip, so the card edge never cuts a halo or a ripple.

// MARK: - Motion tokens

enum WalkMotion {
    /// `OUT` = cubic-bezier(0.23, 1, 0.32, 1).
    static let outCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1),
                                           endControlPoint: UnitPoint(x: 0.32, y: 1))
    /// `POP` = `.bouncy(duration: 0.35)`.
    static let pop = Spring.bouncy(duration: 0.35)

    static func out(_ d: Double) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: d) }
    static func drawer(_ d: Double) -> Animation { .timingCurve(0.32, 0.72, 0, 1, duration: d) }
    /// The one animation of the Reduce Motion branch.
    static let reduced: Animation = .easeInOut(duration: 0.25)

    static let ringColor = OnboardingStyle.sky
}

// MARK: - Target anchors

/// The bounds of each real control a ring points at, in card space.
struct WalkTargetKey: PreferenceKey {
    static let defaultValue: [WalkTarget: Anchor<CGRect>] = [:]
    static func reduce(value: inout [WalkTarget: Anchor<CGRect>],
                       nextValue: () -> [WalkTarget: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Reports this view's bounds as the position of `target`. A nil target
    /// reports nothing (the same control on a page that is not the target's).
    @ViewBuilder
    func walkTarget(_ target: WalkTarget?) -> some View {
        if let target {
            anchorPreference(key: WalkTargetKey.self, value: .bounds) { [target: $0] }
        } else {
            self
        }
    }
}

extension WalkthroughScript {
    /// The time of the last `beat` at or before `t`, if any. The DEBUG
    /// still-frame path uses it to place a ring or a press inside its keyframes.
    static func lastBeatTime(_ beat: WalkBeat, atOrBefore t: Double) -> Double? {
        beats.last { $0.beat == beat && $0.at <= t }?.at
    }
}

// MARK: - Ring keyframes

/// One frame of a ring and its ripple.
struct RingValue: Equatable {
    var scale: CGFloat
    var opacity: Double
    var rippleX: CGFloat
    var rippleY: CGFloat
    var rippleOpacity: Double
}

/// The numbers of one target's ring. Time 0 is the `ring` beat (arrive
/// start = t0 - 0.55, where t0 is the press).
struct RingSpec {
    enum Kind { case standard, earlyLeave, modeButton, pointOnly }

    let target: WalkTarget
    let reduceMotion: Bool

    var variant: RingVariant { WalkthroughScript.variant(for: target) }
    var kind: Kind {
        switch variant {
        case .standard: .standard
        case .earlyLeave: .earlyLeave
        case .modeButton: .modeButton
        case .pointOnly: .pointOnly
        }
    }
    var hold: Double {
        if case .pointOnly(let h) = variant { return h }
        return 0
    }

    /// Ring box in design units: a 52 circle, or a capsule (MOTION 4.0 3b).
    var size: CGSize { WalkthroughLayout.ringSize(for: target) }
    var isCapsule: Bool { size.width != size.height }

    var arriveFrom: CGFloat { isCapsule ? 1.06 : 1.25 }
    var pressTo: CGFloat { isCapsule ? 0.97 : 0.90 }
    var leaveTo: CGFloat { isCapsule ? 1.06 : 1.15 }
    var rippleFrom: (x: CGFloat, y: CGFloat) { isCapsule ? (1.06, 1.27) : (1.32, 1.32) }
    var rippleTo: (x: CGFloat, y: CGFloat) { isCapsule ? (1.11, 1.5) : (1.75, 1.75) }
    var hasRipple: Bool { !reduceMotion && (kind == .standard || kind == .earlyLeave) }

    /// Seconds from the ring beat to the start of the leave.
    /// Standard leaves at t0 + 0.70, except Delete at t0 + 0.65 (beat sheet
    /// 4.2: the ring leaves before the page moves).
    var leaveStart: Double {
        switch kind {
        case .standard: 0.55 + (target == .delete ? 0.65 : 0.70)
        case .earlyLeave: 0.55 + 0.30
        case .modeButton: 0.55 + 0.10
        case .pointOnly: 0.35 + hold
        }
    }

    var duration: Double { leaveStart + (reduceMotion ? 0.25 : 0.20) }

    var initial: RingValue {
        RingValue(scale: reduceMotion ? 1 : arriveFrom, opacity: 0,
                  rippleX: rippleFrom.x, rippleY: rippleFrom.y, rippleOpacity: 0)
    }

    var timeline: KeyframeTimeline<RingValue> {
        KeyframeTimeline(initialValue: initial) { RingKeyframes.ring(self) }
    }
}

enum RingKeyframes {
    // `KeyframesBuilder` allows `if` only inside one track, so every ring
    // has the same five tracks and each track branches on its own.

    /// MOTION section 3: arrive 0.35 OUT, dwell 0.20, press 0.10 OUT,
    /// release (POP 0.55, or OUT 0.20 for early leave), leave 0.20 OUT.
    /// Ripple from t0 + 0.10, 0.50 OUT. Reduce Motion: opacity only.
    @KeyframesBuilder<RingValue>
    static func ring(_ s: RingSpec) -> some Keyframes<RingValue> {
        KeyframeTrack(\RingValue.scale) { scale(s) }
        KeyframeTrack(\RingValue.opacity) { opacity(s) }
        KeyframeTrack(\RingValue.rippleOpacity) { rippleOpacity(s) }
        KeyframeTrack(\RingValue.rippleX) { rippleScale(s, from: s.rippleFrom.x, to: s.rippleTo.x) }
        KeyframeTrack(\RingValue.rippleY) { rippleScale(s, from: s.rippleFrom.y, to: s.rippleTo.y) }
    }

    @KeyframeTrackContentBuilder<CGFloat>
    private static func scale(_ s: RingSpec) -> some KeyframeTrackContent<CGFloat> {
        if s.reduceMotion {
            LinearKeyframe(1, duration: s.duration)
        } else if s.kind == .pointOnly {
            // Point only: arrive, hold, leave. No press.
            LinearKeyframe(1, duration: 0.35, timingCurve: WalkMotion.outCurve)
            LinearKeyframe(1, duration: s.hold)
            LinearKeyframe(s.leaveTo, duration: 0.20, timingCurve: WalkMotion.outCurve)
        } else {
            LinearKeyframe(1, duration: 0.35, timingCurve: WalkMotion.outCurve)
            LinearKeyframe(1, duration: 0.20)
            LinearKeyframe(s.pressTo, duration: 0.10, timingCurve: WalkMotion.outCurve)
            if s.kind == .standard {
                // The POP segment runs to the leave (0.55, or 0.60 where the
                // leave is at t0 + 0.70); the spring has settled by then.
                SpringKeyframe(1, duration: s.leaveStart - 0.65, spring: WalkMotion.pop)
            } else if s.kind == .earlyLeave {
                LinearKeyframe(1, duration: 0.20, timingCurve: WalkMotion.outCurve)
            } else {
                // Mode button: no release; it leaves from the pressed size.
                MoveKeyframe(s.pressTo)
            }
            LinearKeyframe(s.leaveTo, duration: 0.20, timingCurve: WalkMotion.outCurve)
        }
    }

    @KeyframeTrackContentBuilder<Double>
    private static func opacity(_ s: RingSpec) -> some KeyframeTrackContent<Double> {
        if s.reduceMotion {
            LinearKeyframe(1, duration: 0.25, timingCurve: .easeInOut)
            LinearKeyframe(1, duration: s.leaveStart - 0.25)
            LinearKeyframe(0, duration: 0.25, timingCurve: .easeInOut)
        } else {
            LinearKeyframe(1, duration: 0.35, timingCurve: WalkMotion.outCurve)
            LinearKeyframe(1, duration: s.leaveStart - 0.35)
            LinearKeyframe(0, duration: 0.20, timingCurve: WalkMotion.outCurve)
        }
    }

    /// Starts at release, t0 + 0.10 = 0.65 after the ring beat.
    @KeyframeTrackContentBuilder<Double>
    private static func rippleOpacity(_ s: RingSpec) -> some KeyframeTrackContent<Double> {
        if s.hasRipple {
            LinearKeyframe(0, duration: 0.65)
            MoveKeyframe(0.7)
            LinearKeyframe(0, duration: 0.50, timingCurve: WalkMotion.outCurve)
        } else {
            LinearKeyframe(0, duration: 0.01)
        }
    }

    @KeyframeTrackContentBuilder<CGFloat>
    private static func rippleScale(_ s: RingSpec, from: CGFloat, to: CGFloat) -> some KeyframeTrackContent<CGFloat> {
        if s.hasRipple {
            LinearKeyframe(from, duration: 0.65)
            LinearKeyframe(to, duration: 0.50, timingCurve: WalkMotion.outCurve)
        } else {
            LinearKeyframe(from, duration: 0.01)
        }
    }

    /// The press stops of each control (MOTION section 3, "Control
    /// feedback"): rail glyphs 0.85 / 1.12, the Bin 0.92 / 1.06, `Empty Bin`
    /// 0.97 / 1.02. The mode button has no scale (its glyph dims instead).
    static func pressStops(for target: WalkTarget) -> (down: CGFloat, over: CGFloat) {
        switch target {
        case .bin: (0.92, 1.06)
        case .emptyBin: (0.97, 1.02)
        case .mode, .photosSettings: (1, 1)
        case .delete, .shrink, .share, .keep: (0.85, 1.12)
        }
    }

    /// Control press, relative to the press beat t0: down 0.10 OUT, overshoot
    /// 0.14 OUT, settle 0.41 POP (MOTION section 3, "Control feedback").
    @KeyframesBuilder<CGFloat>
    static func press(down: CGFloat, over: CGFloat, reduceMotion: Bool) -> some Keyframes<CGFloat> {
        if reduceMotion {
            LinearKeyframe(1, duration: 0.01)
        } else {
            LinearKeyframe(down, duration: 0.10, timingCurve: WalkMotion.outCurve)
            LinearKeyframe(over, duration: 0.14, timingCurve: WalkMotion.outCurve)
            SpringKeyframe(1, duration: 0.41, spring: WalkMotion.pop)
        }
    }

    /// The mode button press: glyph opacity 1 -> 0.5, no scale (MOTION 4.5).
    /// It holds while the morph hides the glyph, then resets out of sight.
    @KeyframesBuilder<Double>
    static func modeGlyphPress(reduceMotion: Bool) -> some Keyframes<Double> {
        if reduceMotion {
            LinearKeyframe(1, duration: 0.01)
        } else {
            LinearKeyframe(0.5, duration: 0.10, timingCurve: WalkMotion.outCurve)
            LinearKeyframe(0.5, duration: 0.40)
            LinearKeyframe(1, duration: 0.05)
        }
    }
}

// MARK: - Ring views

/// The drawing of one ring: 3 pt `#81D3FE` border, a static 8 pt halo at
/// 25 % outside it, and the 2 pt ripple under it.
struct RingDrawing: View {
    let spec: RingSpec
    let value: RingValue

    var body: some View {
        let size = spec.size
        ZStack {
            if spec.hasRipple {
                Capsule()
                    .strokeBorder(WalkMotion.ringColor.opacity(0.9), lineWidth: 2)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(x: value.rippleX, y: value.rippleY)
                    .opacity(value.rippleOpacity)
            }
            ZStack {
                // Halo: an 8 pt band just outside the border box (box-shadow
                // spread 8). Static: it scales with the ring, never alone.
                Capsule()
                    .inset(by: -4)
                    .stroke(WalkMotion.ringColor.opacity(0.25), lineWidth: 8)
                Capsule()
                    .strokeBorder(WalkMotion.ringColor, lineWidth: 3)
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(value.scale)
            .opacity(value.opacity)
        }
    }
}

/// One ring, fired by its token. With `frozenLocalTime` (DEBUG stills) it
/// shows the keyframe value at that time instead of animating.
struct TapRing: View {
    let spec: RingSpec
    let trigger: Int
    let frozenLocalTime: Double?

    var body: some View {
        if let frozenLocalTime {
            RingDrawing(spec: spec, value: spec.timeline.value(time: frozenLocalTime))
        } else {
            KeyframeAnimator(initialValue: spec.initial, trigger: trigger) { value in
                RingDrawing(spec: spec, value: value)
            } keyframes: { _ in
                RingKeyframes.ring(spec)
            }
        }
    }
}

/// Every ring of the walk-through, in card space. Lives in the card's
/// `overlayPreferenceValue`, after the clip. Never hit-testable, never read.
struct TapRingLayer: View {
    static let targets: [WalkTarget] = [.delete, .shrink, .bin, .emptyBin, .mode, .photosSettings, .share, .keep]

    let anchors: [WalkTarget: Anchor<CGRect>]
    let tokens: [WalkTarget: Int]
    /// The script time of a DEBUG still, or nil when live.
    let frozenTime: Double?
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(Self.targets, id: \.self) { target in
                    TapRing(spec: RingSpec(target: target, reduceMotion: reduceMotion),
                            trigger: tokens[target] ?? 0,
                            frozenLocalTime: localTime(target))
                        .position(centre(of: target, proxy: proxy))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The real control's centre, or the MOTION design centre before the
    /// control has reported its bounds.
    private func centre(of target: WalkTarget, proxy: GeometryProxy) -> CGPoint {
        if let anchor = anchors[target] {
            let r = proxy[anchor]
            return CGPoint(x: r.midX, y: r.midY)
        }
        return WalkthroughLayout.ringCentres[target] ?? .zero
    }

    private func localTime(_ target: WalkTarget) -> Double? {
        guard let frozenTime else { return nil }
        // Before the first ring beat: the initial (invisible) value.
        guard let at = WalkthroughScript.lastBeatTime(.ring(target), atOrBefore: frozenTime) else { return -1 }
        return frozenTime - at
    }
}

// MARK: - Control press

/// The press of a real control: scale down, overshoot, settle. Put it on the
/// glyph wrapper (rail) or on the control (Bin, `Empty Bin`).
struct PressBounce: ViewModifier {
    let trigger: Int
    let down: CGFloat
    let over: CGFloat
    /// Seconds since the press beat for a DEBUG still, or nil when live.
    let frozenLocalTime: Double?
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if let frozenLocalTime {
            let timeline = KeyframeTimeline(initialValue: CGFloat(1)) {
                RingKeyframes.press(down: down, over: over, reduceMotion: reduceMotion)
            }
            content.scaleEffect(frozenLocalTime < 0 ? 1 : timeline.value(time: frozenLocalTime))
        } else {
            content.keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                RingKeyframes.press(down: down, over: over, reduceMotion: reduceMotion)
            }
        }
    }
}
