//
//  WalkthroughPickerTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// A seeded generator, so the shuffles repeat.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@Suite("WalkthroughPickerTests")
struct WalkthroughPickerTests {

    private typealias C = WalkthroughPicker.Candidate

    @Test("Prefers local videos")
    func prefersLocal() {
        let c = [C(id: "r1", isLocal: false), C(id: "l1", isLocal: true), C(id: "r2", isLocal: false),
                 C(id: "l2", isLocal: true), C(id: "l3", isLocal: true), C(id: "l4", isLocal: true)]
        var rng = SplitMix64(seed: 1)
        let chosen = WalkthroughPicker.choose(c, using: &rng)
        #expect(chosen.count == 3)
        #expect(chosen.allSatisfy { $0.hasPrefix("l") })
    }

    @Test("Fills with non-local videos")
    func fillsRemote() {
        let c = [C(id: "l1", isLocal: true), C(id: "r1", isLocal: false), C(id: "r2", isLocal: false), C(id: "r3", isLocal: false)]
        var rng = SplitMix64(seed: 2)
        let chosen = WalkthroughPicker.choose(c, using: &rng)
        #expect(chosen.count == 3)
        #expect(chosen.first == "l1")
        #expect(Set(chosen).count == 3)
    }

    @Test("Fewer than 3 candidates returns all of them")
    func fewer() {
        var rng = SplitMix64(seed: 3)
        #expect(WalkthroughPicker.choose([C(id: "a", isLocal: true), C(id: "b", isLocal: false)], using: &rng).count == 2)
        #expect(WalkthroughPicker.choose([], using: &rng).isEmpty)
    }

    @Test("Same seed gives the same choice")
    func deterministic() {
        let c = (0..<10).map { C(id: "v\($0)", isLocal: $0 % 2 == 0) }
        var a = SplitMix64(seed: 42)
        var b = SplitMix64(seed: 42)
        #expect(WalkthroughPicker.choose(c, using: &a) == WalkthroughPicker.choose(c, using: &b))
    }

    @Test("VideosFound buckets")
    func buckets() {
        #expect(VideosFound(count: 0) == .zero)
        #expect(VideosFound(count: 1) == .one)
        #expect(VideosFound(count: 2) == .two)
        #expect(VideosFound(count: 3) == .threePlus)
        #expect(VideosFound(count: 500) == .threePlus)
        #expect(VideosFound.threePlus.rawValue == "3plus")
    }
}
