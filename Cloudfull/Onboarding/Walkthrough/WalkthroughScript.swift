//
//  WalkthroughScript.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// A control the walk-through points at.
enum WalkTarget: Hashable, Sendable {
    case delete, shrink, bin, emptyBin, mode, photosSettings, share, keep
}

/// How a tap ring behaves (MOTION section 3).
enum RingVariant: Equatable, Sendable {
    case standard
    case earlyLeave
    case modeButton
    case pointOnly(hold: Double)
}

/// Everything the walk-through card shows at one moment. Pure data.
struct WalkState: Equatable, Sendable {
    var page = 0
    var pill: WalkthroughStep = .delete
    var ringTokens: [WalkTarget: Int] = [:]
    var pressTokens: [WalkTarget: Int] = [:]
    var spotlight: Set<WalkTarget> = []
    var deleteQueued = false
    var chipShown = false
    var binCount = 0
    var binSheetOpen = false
    var binItemsShown = true
    var modeExpanded = false
    var shareSheetOpen = false
    var keepFilled = false
    var continueShown = false
}

/// One change on the timeline.
enum WalkBeat: Equatable, Sendable {
    case step(WalkthroughStep)
    case ring(WalkTarget)
    case press(WalkTarget)
    case spotlight(WalkTarget, on: Bool)
    case deleteQueued
    case binCount(Int)
    case page(Int)
    case chip(Bool)
    case binSheet(open: Bool)
    case binItemsCleared
    case modeExpand(Bool)
    /// The end of the demo: the card dims (`shareSheetOpen`) and the view
    /// shows Continue and the share link. The name is from the old design,
    /// which presented the share sheet here.
    case presentShare
    case keepFill
}

/// The walk-through timeline: a beat table, a pure reducer and the
/// animation for each beat. The view owns the clock.
enum WalkthroughScript {

    static func variant(for target: WalkTarget) -> RingVariant {
        switch target {
        case .bin, .share: return .earlyLeave
        case .mode: return .modeButton
        case .photosSettings: return .pointOnly(hold: 1.60)
        case .delete, .shrink, .emptyBin, .keep: return .standard
        }
    }

    static let beats: [(at: Double, beat: WalkBeat)] = [
        // Delete
        (0.00, .step(.delete)),
        (1.30, .ring(.delete)),
        (1.30, .spotlight(.delete, on: true)),
        (1.85, .press(.delete)),
        (1.95, .deleteQueued),
        (2.45, .binCount(1)),
        (3.40, .page(1)),
        // Shrink
        (3.75, .step(.shrink)),
        (4.65, .ring(.shrink)),
        (4.65, .spotlight(.shrink, on: true)),
        (5.20, .press(.shrink)),
        (5.50, .chip(true)),
        (5.90, .spotlight(.shrink, on: false)),
        (6.20, .binCount(2)),
        // Empty Bin
        (7.70, .step(.emptyBin)),
        (7.70, .chip(false)),
        (8.60, .ring(.bin)),
        (9.15, .press(.bin)),
        (9.40, .binSheet(open: true)),
        (11.05, .ring(.emptyBin)),
        (11.60, .press(.emptyBin)),
        (11.80, .binItemsCleared),
        (12.55, .binSheet(open: false)),
        (12.95, .binCount(0)),
        (13.90, .page(2)),
        // Photos and Settings
        (14.25, .step(.photosSettings)),
        (15.15, .ring(.mode)),
        (15.70, .press(.mode)),
        (15.84, .modeExpand(true)),
        (16.65, .ring(.photosSettings)),
        (18.90, .modeExpand(false)),
        // Keep
        (19.45, .step(.keep)),
        (20.35, .ring(.keep)),
        (20.35, .spotlight(.keep, on: true)),
        (20.90, .press(.keep)),
        (21.00, .keepFill),
        // Share: the last beat. The demo ends here: the view shows Continue and
        // the "Share with a friend" link, and the timeline stops. Nothing
        // opens the share sheet by itself.
        (22.20, .step(.share)),
        (23.10, .ring(.share)),
        (23.10, .spotlight(.share, on: true)),
        (23.65, .press(.share)),
        (23.95, .spotlight(.share, on: false)),
        (24.00, .presentShare),
    ]

    /// Applies one beat. Ring and press beats bump a token; the view's
    /// keyframe animators fire when a token changes.
    static func apply(_ b: WalkBeat, to s: inout WalkState) {
        switch b {
        case .step(let step): s.pill = step
        case .ring(let t): s.ringTokens[t, default: 0] += 1
        case .press(let t): s.pressTokens[t, default: 0] += 1
        case .spotlight(let t, let on):
            if on { s.spotlight.insert(t) } else { s.spotlight.remove(t) }
        case .deleteQueued: s.deleteQueued = true
        case .binCount(let n): s.binCount = n
        case .page(let n): s.page = n
        case .chip(let on): s.chipShown = on
        case .binSheet(let open): s.binSheetOpen = open
        case .binItemsCleared: s.binItemsShown = false
        case .modeExpand(let on): s.modeExpanded = on
        case .presentShare: s.shareSheetOpen = true
        case .keepFill: s.keepFilled = true
        }
    }

    private static func out(_ d: Double) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: d)
    }

    private static func drawer(_ d: Double) -> Animation {
        .timingCurve(0.32, 0.72, 0, 1, duration: d)
    }

    /// The animation to wrap around `apply` for one beat.
    ///
    /// - Ring and press beats always return nil, with or without Reduce
    ///   Motion: their keyframes run inside the view, and under Reduce
    ///   Motion the view shows no press and no ripple (MOTION 6).
    /// - With Reduce Motion, every other beat is `.easeInOut(0.25)`
    ///   (opacity only).
    /// - Otherwise each beat has its own curve below.
    static func animation(for beat: WalkBeat, reduceMotion: Bool) -> Animation? {
        switch beat {
        case .ring, .press: return nil
        default: break
        }
        if reduceMotion { return .easeInOut(duration: 0.25) }
        switch beat {
        case .step: return .snappy(duration: 0.35)
        case .spotlight(_, let on): return out(on ? 0.35 : 0.20)
        case .deleteQueued: return out(0.20)
        case .binCount: return .snappy(duration: 0.35)
        case .page: return .timingCurve(0.77, 0, 0.175, 1, duration: 0.45)
        case .chip(let on): return out(on ? 0.30 : 0.20)
        case .binSheet(let open):
            return open ? .smooth(duration: 0.45) : drawer(0.30)
        case .presentShare: return out(0.30)
        case .binItemsCleared: return out(0.25)
        // Collapse: the tabs clear first (18.90-19.05, in the view), the glass
        // follows 0.05 s later (MOTION 4.5: 18.95-19.35).
        case .modeExpand(let on): return on ? .snappy(duration: 0.35) : drawer(0.40).delay(0.05)
        case .keepFill: return out(0.45)
        case .ring, .press: return nil
        }
    }

    /// The animation for `Continue` appearing, once the share ends.
    static func continueAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : out(0.40)
    }

    /// The state after every beat with `at <= t`.
    static func state(at t: Double) -> WalkState {
        var s = WalkState()
        for entry in beats where entry.at <= t {
            apply(entry.beat, to: &s)
        }
        return s
    }
}
