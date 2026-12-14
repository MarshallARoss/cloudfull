//
//  WalkthroughScriptTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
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
}
