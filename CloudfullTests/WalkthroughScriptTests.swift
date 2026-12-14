//
//  WalkthroughScriptTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import SwiftUI
@testable import Cloudfull

@Suite("WalkthroughScriptTests")
struct WalkthroughScriptTests {

    @Test("Beats are sorted by time")
    func sorted() {
        let times = WalkthroughScript.beats.map(\.at)
        #expect(times == times.sorted())
    }

    @Test("Step starts are exactly the six planned times")
    func stepStarts() {
        let starts = WalkthroughScript.beats.compactMap { entry -> Double? in
            if case .step = entry.beat { return entry.at }
            return nil
        }
        #expect(starts == [0, 3.75, 7.70, 14.25, 19.45, 23.50])
    }

    @Test("continueShown is at 26.2 and is the last beat")
    func continueLast() {
        let last = WalkthroughScript.beats.last
        #expect(last?.beat == .continueShown)
        #expect(last?.at == 26.2)
        #expect(WalkthroughScript.continueAt == 26.2)
    }

    @Test("Each press follows its ring by 0.55 s; Photos and Settings has no press")
    func pressAfterRing() {
        let beats = WalkthroughScript.beats
        for entry in beats {
            guard case .ring(let target) = entry.beat else { continue }
            let press = beats.first { $0.beat == .press(target) }
            if target == .photosSettings {
                #expect(press == nil)
            } else {
                #expect(press != nil)
                #expect(abs((press?.at ?? 0) - entry.at - 0.55) < 0.001)
            }
        }
    }

    @Test("State at 30 s is the finished state")
    func endState() {
        let s = WalkthroughScript.state(at: 30)
        #expect(s.page == 2)
        #expect(s.binCount == 0)
        #expect(s.keepFilled)
        #expect(s.continueShown)
        #expect(!s.binSheetOpen)
        #expect(!s.shareSheetOpen)
        #expect(!s.modeExpanded)
        #expect(s.spotlight == [.delete, .keep])
    }

    @Test("State at 10 s has the Bin sheet open with 2 items")
    func midState() {
        let s = WalkthroughScript.state(at: 10)
        #expect(s.binSheetOpen)
        #expect(s.binCount == 2)
    }

    @Test("Ring and press beats bump tokens")
    func tokens() {
        let s = WalkthroughScript.state(at: 2)
        #expect(s.ringTokens[.delete] == 1)
        #expect(s.pressTokens[.delete] == 1)
    }

    @Test("Pill words match exactly")
    func pillWords() {
        #expect(WalkthroughStep.delete.pillWords == "to delete")
        #expect(WalkthroughStep.shrink.pillWords == "to shrink")
        #expect(WalkthroughStep.emptyBin.pillWords == "empty bin")
        #expect(WalkthroughStep.photosSettings.pillWords == "Photos and Settings")
        #expect(WalkthroughStep.share.pillWords == "to share")
        #expect(WalkthroughStep.keep.pillWords == "to keep")
        #expect(WalkthroughStep.photosSettings.pillIcons == ["photo.on.rectangle", "gearshape"])
        #expect(WalkthroughStep.keep.usesCloudIcon)
    }

    @Test("Ring variants follow the plan")
    func variants() {
        #expect(WalkthroughScript.variant(for: .bin) == .earlyLeave)
        #expect(WalkthroughScript.variant(for: .share) == .earlyLeave)
        #expect(WalkthroughScript.variant(for: .mode) == .modeButton)
        #expect(WalkthroughScript.variant(for: .photosSettings) == .pointOnly(hold: 1.60))
        #expect(WalkthroughScript.variant(for: .delete) == .standard)
    }

    @Test("Ring and press beats have no animation; reduced motion uses one for all others")
    func animations() {
        #expect(WalkthroughScript.animation(for: .ring(.delete), reduceMotion: false) == nil)
        #expect(WalkthroughScript.animation(for: .press(.delete), reduceMotion: false) == nil)
        #expect(WalkthroughScript.animation(for: .page(1), reduceMotion: false) != nil)
        #expect(WalkthroughScript.animation(for: .page(1), reduceMotion: true) == .easeInOut(duration: 0.25))
    }

    // MARK: - Animation table

    /// One beat of every kind, with both values where the kind has two.
    static let everyBeat: [WalkBeat] = [
        .step(.delete), .ring(.delete), .press(.delete),
        .spotlight(.delete, on: true), .spotlight(.delete, on: false),
        .deleteQueued, .binCount(1), .page(1), .chip(true), .chip(false),
        .binSheet(open: true), .binSheet(open: false), .binItemsCleared,
        .modeExpand(true), .modeExpand(false),
        .shareSheet(open: true), .shareSheet(open: false),
        .keepFill, .continueShown,
    ]

    private static func out(_ d: Double) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: d) }
    private static func drawer(_ d: Double) -> Animation { .timingCurve(0.32, 0.72, 0, 1, duration: d) }

    @Test("Reduce Motion: ring and press are nil, every other beat is easeInOut 0.25")
    func reduceMotionTable() {
        for beat in Self.everyBeat {
            let animation = WalkthroughScript.animation(for: beat, reduceMotion: true)
            switch beat {
            case .ring, .press:
                #expect(animation == nil, "\(beat)")
            default:
                #expect(animation == .easeInOut(duration: 0.25), "\(beat)")
            }
        }
    }

    @Test("Full motion: each beat kind has its planned curve")
    func fullMotionTable() {
        let expected: [(WalkBeat, Animation?)] = [
            (.step(.delete), .snappy(duration: 0.35)),
            (.ring(.delete), nil),
            (.press(.delete), nil),
            (.spotlight(.delete, on: true), Self.out(0.35)),
            (.spotlight(.delete, on: false), Self.out(0.20)),
            (.deleteQueued, Self.out(0.20)),
            (.binCount(1), .snappy(duration: 0.35)),
            (.page(1), .timingCurve(0.77, 0, 0.175, 1, duration: 0.45)),
            (.chip(true), Self.out(0.30)),
            (.chip(false), Self.out(0.20)),
            (.binSheet(open: true), .smooth(duration: 0.45)),
            (.binSheet(open: false), Self.drawer(0.30)),
            (.binItemsCleared, Self.out(0.25)),
            (.modeExpand(true), .snappy(duration: 0.35)),
            (.modeExpand(false), Self.drawer(0.40).delay(0.05)),
            (.shareSheet(open: true), .smooth(duration: 0.45)),
            (.shareSheet(open: false), Self.drawer(0.30)),
            (.keepFill, Self.out(0.45)),
            (.continueShown, Self.out(0.40)),
        ]
        #expect(expected.count == Self.everyBeat.count)
        for (beat, animation) in expected {
            #expect(WalkthroughScript.animation(for: beat, reduceMotion: false) == animation, "\(beat)")
        }
    }

    // MARK: - Spotlight

    @Test("Spotlight turns on and off at the planned time for each target")
    func spotlightTimes() {
        // (target, on, off); nil off = stays on to the end.
        let plan: [(WalkTarget, Double, Double?)] = [
            (.delete, 1.30, nil),
            (.shrink, 4.65, 5.90),
            (.share, 20.35, 21.20),
            (.keep, 24.40, nil),
        ]
        for (target, on, off) in plan {
            #expect(!WalkthroughScript.state(at: on - 0.01).spotlight.contains(target), "\(target) before on")
            #expect(WalkthroughScript.state(at: on).spotlight.contains(target), "\(target) at on")
            if let off {
                #expect(WalkthroughScript.state(at: off - 0.01).spotlight.contains(target), "\(target) before off")
                #expect(!WalkthroughScript.state(at: off).spotlight.contains(target), "\(target) at off")
            } else {
                #expect(WalkthroughScript.state(at: 30).spotlight.contains(target), "\(target) at end")
            }
        }
        let others: [WalkTarget] = [.bin, .emptyBin, .mode, .photosSettings]
        for t in stride(from: 0.0, through: 30, by: 0.05) {
            let lit = WalkthroughScript.state(at: t).spotlight
            for target in others { #expect(!lit.contains(target), "\(target) at \(t)") }
        }
    }

    // MARK: - Step boundaries

    @Test("State at 3.75: the Shrink step on page 2 with one item in the Bin")
    func boundaryShrink() {
        #expect(WalkthroughScript.state(at: 3.74).pill == .delete)
        let s = WalkthroughScript.state(at: 3.75)
        #expect(s.pill == .shrink)
        #expect(s.page == 1)
        #expect(s.binCount == 1)
        #expect(s.deleteQueued)
        #expect(!s.chipShown)
        #expect(s.spotlight == [.delete])
    }

    @Test("State at 7.70: the Empty Bin step, chip gone, two items in the Bin")
    func boundaryEmptyBin() {
        let before = WalkthroughScript.state(at: 7.69)
        #expect(before.pill == .shrink)
        #expect(before.chipShown)
        let s = WalkthroughScript.state(at: 7.70)
        #expect(s.pill == .emptyBin)
        #expect(!s.chipShown)
        #expect(s.binCount == 2)
        #expect(!s.binSheetOpen)
        #expect(s.page == 1)
    }

    @Test("State at 13.90: page 3, the Bin empty and closed")
    func boundaryPageThree() {
        #expect(WalkthroughScript.state(at: 13.89).page == 1)
        let s = WalkthroughScript.state(at: 13.90)
        #expect(s.page == 2)
        #expect(s.binCount == 0)
        #expect(!s.binSheetOpen)
        #expect(!s.binItemsShown)
        #expect(s.pill == .emptyBin)
    }

    @Test("State at 14.25: the Photos and Settings step, mode control collapsed")
    func boundaryPhotosSettings() {
        let s = WalkthroughScript.state(at: 14.25)
        #expect(s.pill == .photosSettings)
        #expect(!s.modeExpanded)
        #expect(s.ringTokens[.mode] == nil)
    }

    @Test("State at 19.45: the Share step, mode control collapsed again")
    func boundaryShare() {
        #expect(WalkthroughScript.state(at: 19.44).pill == .photosSettings)
        let s = WalkthroughScript.state(at: 19.45)
        #expect(s.pill == .share)
        #expect(!s.modeExpanded)
        #expect(s.ringTokens[.mode] == 1)
        #expect(s.ringTokens[.photosSettings] == 1)
        #expect(!s.shareSheetOpen)
    }

    @Test("State at 23.50: the Keep step, share sheet closed, not yet filled")
    func boundaryKeep() {
        #expect(WalkthroughScript.state(at: 23.49).pill == .share)
        let s = WalkthroughScript.state(at: 23.50)
        #expect(s.pill == .keep)
        #expect(!s.shareSheetOpen)
        #expect(!s.keepFilled)
        #expect(!s.continueShown)
        #expect(s.spotlight == [.delete])
    }
}
