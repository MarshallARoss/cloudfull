//
//  OnboardingSkyTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
@testable import Cloudfull

/// The cloud drift rules: when the flow counts a forward move, and where the
/// two silhouette copies sit for a position.
@Suite("OnboardingSkyTests")
@MainActor
struct OnboardingSkyTests {
    private let period: CGFloat = 542   // 402 + 140

    @Test("Whole-number positions give the rest placement")
    func restPlacement() {
        for position in [0.0, 1, 5, 123] {
            let o = SkyBackground.copyOffsets(position: position, period: period)
            #expect(o.first == 0)
            #expect(o.second == period)
        }
    }

    @Test("Half a period puts the copies at -0.5 and +0.5 period")
    func halfPeriod() {
        let o = SkyBackground.copyOffsets(position: 0.5, period: period)
        #expect(o.first == -0.5 * period)
        #expect(o.second == 0.5 * period)
        let late = SkyBackground.copyOffsets(position: 122.5, period: period)
        #expect(late.first == -0.5 * period)
        #expect(late.second == 0.5 * period)
    }

    @Test("The sky drifts only for a non-nil to higher-order change")
    func driftRule() {
        let drifts = OnboardingFlowView.drifts(from:to:)
        #expect(drifts(nil, .subscribe) == false)            // nil -> 5: first screen after a nil start
        #expect(drifts(.notifications, nil) == false)        // 4 -> nil
        #expect(drifts(.subscribe, .welcome) == false)       // 5 -> 0: backward
        #expect(drifts(.whatItDoes, .whatItDoes) == false)   // same screen
        #expect(drifts(.whatItDoes, .howItWorks) == true)    // 2 -> 3
        // 4 -> nil -> 5: the nil changes nothing and `last` keeps 4.
        var step = OnboardingFlowView.advance(last: .notifications, moves: 0, to: nil)
        #expect(step.last == .notifications && step.moves == 0)
        step = OnboardingFlowView.advance(last: step.last, moves: step.moves, to: .subscribe)
        #expect(step.last == .subscribe && step.moves == 1)
        // A nil start, then 5: no move, `last` becomes 5.
        step = OnboardingFlowView.advance(last: nil, moves: 0, to: .subscribe)
        #expect(step.last == .subscribe && step.moves == 0)
        // 5 -> 0: no move, `last` becomes 0.
        step = OnboardingFlowView.advance(last: .subscribe, moves: 3, to: .welcome)
        #expect(step.last == .welcome && step.moves == 3)
    }
}
